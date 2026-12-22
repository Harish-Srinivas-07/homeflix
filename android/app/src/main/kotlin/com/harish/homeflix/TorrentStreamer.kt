package com.harish.homeflix

import org.libtorrent4j.AlertListener
import org.libtorrent4j.FileStorage
import org.libtorrent4j.Priority
import org.libtorrent4j.SessionHandle
import org.libtorrent4j.SessionManager
import org.libtorrent4j.SessionParams
import org.libtorrent4j.SettingsPack
import org.libtorrent4j.TorrentFlags
import org.libtorrent4j.TorrentHandle
import org.libtorrent4j.alerts.AddTorrentAlert
import org.libtorrent4j.alerts.Alert
import org.libtorrent4j.alerts.AlertType
import org.libtorrent4j.swig.settings_pack.bool_types
import org.libtorrent4j.swig.settings_pack.int_types
import java.io.BufferedOutputStream
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.io.RandomAccessFile
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketTimeoutException
import java.net.URLEncoder
import java.security.SecureRandom
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/**
 * Plays one torrent at a time: downloads the pieces the player asks for first
 * and serves them to it over HTTP on this device. No Android code in here, so
 * it can be tested on a computer.
 */
class TorrentStreamer(
    private val root: File,
    private val tune: (SettingsPack) -> Unit = {},
) {
    data class VideoFile(val index: Int, val name: String, val size: Long)

    data class Status(
        val hasMetadata: Boolean,
        val name: String?,
        val peers: Int,
        val rate: Int,
        val error: String?,
        val files: List<VideoFile>,
    )

    private class Stream(
        val index: Int,
        val file: File,
        val size: Long,
        val offset: Long, // Of the file inside the torrent.
        val pieceLength: Int,
        val firstPiece: Int,
        val lastPiece: Int,
        val pieceCount: Int,
        val token: String,
    ) {
        fun pieceAt(position: Long) = ((offset + position) / pieceLength).toInt()
    }

    // Native calls on a removed torrent crash the app, so every use of the
    // handle holds this lock and close() clears it first.
    private val lock = Any()
    private var session: SessionManager? = null
    private var handle: TorrentHandle? = null
    private var files: List<VideoFile> = emptyList()

    @Volatile
    private var stream: Stream? = null
    private var server: ServerSocket? = null
    private val sockets = CopyOnWriteArraySet<Socket>()

    fun open(magnet: String) {
        close()
        root.mkdirs()
        val settings = SettingsPack()
            .uploadRateLimit(UPLOAD_LIMIT)
            .connectionsLimit(100)
            // Until a file is picked nothing is wanted, and by default every
            // peer would be dropped for that and not called again for a minute.
            .setBoolean(bool_types.close_redundant_connections.swigValue(), false)
            .setInteger(int_types.min_reconnect_time.swigValue(), 5)
        tune(settings)
        // Plain file writes: a finished piece can be read straight from disk,
        // and nothing maps whole videos into a 32-bit TV's memory.
        val params = SessionParams(settings).apply { setPosixDiskIO() }
        val added = CountDownLatch(1)
        val next = SessionManager(false)
        var problem: String? = null
        next.addListener(object : AlertListener {
            override fun types() = intArrayOf(AlertType.ADD_TORRENT.swig())

            override fun alert(alert: Alert<*>) {
                val event = alert as AddTorrentAlert
                if (event.error().isError) {
                    problem = event.error().message
                } else {
                    // Looked up again: the alert's own handle is freed with
                    // the alert, and using it later crashes the app.
                    val own = next.find(event.handle().infoHash())
                    synchronized(lock) { if (session === next) handle = own }
                }
                added.countDown()
            }
        })
        synchronized(lock) { session = next }
        next.start(params)
        try {
            next.download(magnet, root, TorrentFlags.DEFAULT_DONT_DOWNLOAD)
        } catch (e: IllegalArgumentException) {
            close()
            throw IOException("That magnet link does not work.", e)
        }
        if (!added.await(10, TimeUnit.SECONDS) || synchronized(lock) { handle } == null) {
            close()
            throw IOException(problem ?: "Could not open that torrent.")
        }
    }

    fun status(): Status = synchronized(lock) {
        val torrent = handle ?: return Status(false, null, 0, 0, null, emptyList())
        val now = torrent.status()
        if (now.hasMetadata() && files.isEmpty()) {
            files = torrent.torrentFile()?.let { listFiles(it.files()) } ?: emptyList()
        }
        val error = now.errorCode()
        Status(
            hasMetadata = now.hasMetadata() && files.isNotEmpty(),
            name = now.name(),
            peers = now.numPeers(),
            rate = now.downloadPayloadRate(),
            error = if (error.isError) error.message else null,
            files = files,
        )
    }

    private fun listFiles(storage: FileStorage) = (0 until storage.numFiles())
        .filter { storage.fileFlags(it).and_(FileStorage.FLAG_PAD_FILE).to_int() == 0 }
        .map { VideoFile(it, storage.fileName(it), storage.fileSize(it)) }

    /** Starts serving one file and returns its address for the player. */
    fun stream(index: Int): String {
        dropConnections()
        val next = synchronized(lock) {
            val torrent = handle ?: throw IOException("The torrent is not open.")
            val info = torrent.torrentFile() ?: throw IOException("The torrent is not ready yet.")
            val storage = info.files()
            if (index !in 0 until storage.numFiles() || storage.fileSize(index) <= 0) {
                throw IOException("That file is not in the torrent.")
            }
            val offset = storage.fileOffset(index)
            val size = storage.fileSize(index)
            Stream(
                index = index,
                file = File(storage.filePath(index, root.absolutePath)),
                size = size,
                offset = offset,
                pieceLength = info.pieceLength(),
                firstPiece = (offset / info.pieceLength()).toInt(),
                lastPiece = ((offset + size - 1) / info.pieceLength()).toInt(),
                pieceCount = info.numPieces(),
                token = ByteArray(16).also(SecureRandom()::nextBytes)
                    .joinToString("") { "%02x".format(it) },
            ).also {
                torrent.clearPieceDeadlines()
                torrent.prioritizeFiles(
                    Array(storage.numFiles()) { i ->
                        if (i == index) Priority.DEFAULT else Priority.IGNORE
                    },
                )
                torrent.setFlags(TorrentFlags.SEQUENTIAL_DOWNLOAD)
                // The start and the end hold what a player reads first.
                hurry(torrent, it, it.firstPiece)
                torrent.setPieceDeadline(it.lastPiece, 1000)
            }
        }
        stream = next
        val listening = server ?: ServerSocket(0, 16, InetAddress.getByName("127.0.0.1")).also {
            server = it
            thread(isDaemon = true, name = "torrent-http") { accept(it) }
        }
        val name = URLEncoder.encode(next.file.name, "UTF-8").replace("+", "%20")
        return "http://127.0.0.1:${listening.localPort}/${next.token}/$name"
    }

    fun close() {
        stream = null
        server?.let { runCatching { it.close() } }
        server = null
        dropConnections()
        val old: SessionManager?
        synchronized(lock) {
            old = session
            handle?.let { torrent ->
                runCatching { old?.remove(torrent, SessionHandle.DELETE_FILES) }
            }
            handle = null
            session = null
            files = emptyList()
        }
        old?.stop()
        root.listFiles()?.forEach { it.deleteRecursively() }
    }

    private fun dropConnections() {
        sockets.forEach { runCatching { it.close() } }
        sockets.clear()
    }

    private fun accept(listening: ServerSocket) {
        while (true) {
            val socket = try {
                listening.accept()
            } catch (_: IOException) {
                return
            }
            sockets.add(socket)
            thread(isDaemon = true, name = "torrent-http-client") {
                try {
                    socket.use(::serve)
                } catch (_: IOException) {
                    // The player hung up, which it does on every seek.
                } finally {
                    sockets.remove(socket)
                }
            }
        }
    }

    private fun serve(socket: Socket) {
        socket.soTimeout = 10_000
        val input = socket.getInputStream().bufferedReader(Charsets.ISO_8859_1)
        val request = (input.readLine() ?: return).split(' ')
        var range: String? = null
        while (true) {
            val line = input.readLine() ?: return
            if (line.isEmpty()) break
            if (line.startsWith("Range:", ignoreCase = true)) range = line.substring(6).trim()
        }
        val out = BufferedOutputStream(socket.getOutputStream(), 64 * 1024)
        val current = stream
        val method = request.first()
        if (current == null || request.getOrNull(1)?.startsWith("/${current.token}/") != true) {
            return head(out, "404 Not Found")
        }
        if (method != "GET" && method != "HEAD") return head(out, "405 Method Not Allowed")

        val span = if (range == null) 0L until current.size else parseRange(range, current.size)
        if (span == null) {
            return head(out, "416 Range Not Satisfiable", "Content-Range: bytes */${current.size}")
        }
        head(
            out,
            if (range == null) "200 OK" else "206 Partial Content",
            "Accept-Ranges: bytes",
            "Content-Type: ${contentType(current.file.name)}",
            "Content-Length: ${span.last - span.first + 1}",
            if (range == null) null else "Content-Range: bytes ${span.first}-${span.last}/${current.size}",
        )
        if (method == "GET") send(socket, out, current, span)
    }

    private fun head(out: OutputStream, status: String, vararg headers: String?) {
        val text = listOf("HTTP/1.1 $status", *headers, "Connection: close", "", "")
        out.write(text.filterNotNull().joinToString("\r\n").toByteArray(Charsets.ISO_8859_1))
        out.flush()
    }

    private fun send(socket: Socket, out: OutputStream, current: Stream, span: LongRange) {
        val buffer = ByteArray(64 * 1024)
        var position = span.first
        var moved = false
        var source: RandomAccessFile? = null
        try {
            while (position <= span.last) {
                val piece = current.pieceAt(position)
                out.flush()
                waitFor(socket, current, piece)
                // Only real playback moves the download point; short looks at
                // the index at the end of a file do not.
                if (!moved && position - span.first >= MOVE_AFTER_BYTES) {
                    moved = true
                    downloadFrom(current, piece)
                }
                val pieceEnd = (piece + 1L) * current.pieceLength - current.offset
                val end = minOf(pieceEnd, span.last + 1)
                // The file exists once the first piece has been written.
                val file = source ?: RandomAccessFile(current.file, "r").also { source = it }
                file.seek(position)
                while (position < end) {
                    val count = file.read(buffer, 0, minOf(buffer.size.toLong(), end - position).toInt())
                    if (count <= 0) throw IOException("The download is incomplete.")
                    out.write(buffer, 0, count)
                    position += count
                }
            }
            out.flush()
        } finally {
            source?.close()
        }
    }

    private fun waitFor(socket: Socket, current: Stream, piece: Int) {
        var asked = false
        while (true) {
            synchronized(lock) {
                val torrent = handle
                if (torrent == null || stream !== current) throw IOException("The stream was closed.")
                if (!asked) {
                    asked = true
                    hurry(torrent, current, piece)
                }
                if (torrent.havePiece(piece)) return
            }
            if (hungUp(socket)) throw IOException("The player hung up.")
        }
    }

    /** Waits up to 50 ms. The player sends nothing more, so any end is a hang-up. */
    private fun hungUp(socket: Socket): Boolean {
        socket.soTimeout = 50
        return try {
            socket.getInputStream().read() < 0
        } catch (_: SocketTimeoutException) {
            false
        }
    }

    /** Asks for the next stretch of pieces right away, nearest first. */
    private fun hurry(torrent: TorrentHandle, current: Stream, from: Int) {
        val ahead = (AHEAD_BYTES / current.pieceLength).toInt().coerceIn(3, 40)
        for (i in 0..ahead) {
            val piece = from + i
            if (piece > current.lastPiece) return
            if (!torrent.havePiece(piece)) torrent.setPieceDeadline(piece, i * 250)
        }
    }

    /** After a seek, stops spending data on the part that was skipped. */
    private fun downloadFrom(current: Stream, from: Int) {
        synchronized(lock) {
            val torrent = handle ?: return
            if (stream !== current) return
            torrent.prioritizePieces(
                Array(current.pieceCount) {
                    if (it in from..current.lastPiece) Priority.DEFAULT else Priority.IGNORE
                },
            )
            // Changing priorities can drop deadlines.
            hurry(torrent, current, from)
        }
    }

    companion object {
        private const val UPLOAD_LIMIT = 256 * 1024
        private const val AHEAD_BYTES = 24L * 1024 * 1024
        private const val MOVE_AFTER_BYTES = 2L * 1024 * 1024

        /** Bytes asked for by one Range header, or null when impossible. */
        fun parseRange(header: String, size: Long): LongRange? {
            val match = Regex("""bytes=(\d*)-(\d*)""").matchEntire(header.trim()) ?: return null
            val (from, to) = match.destructured
            val first: Long
            val last: Long
            if (from.isEmpty()) {
                val count = to.toLongOrNull()?.takeIf { it > 0 } ?: return null
                first = maxOf(0, size - count)
                last = size - 1
            } else {
                first = from.toLongOrNull() ?: return null
                last = if (to.isEmpty()) size - 1 else minOf(to.toLongOrNull() ?: return null, size - 1)
            }
            return if (first < size && first <= last) first..last else null
        }

        private fun contentType(name: String) = when (name.substringAfterLast('.').lowercase()) {
            "mp4", "m4v", "mov" -> "video/mp4"
            "mkv" -> "video/x-matroska"
            "webm" -> "video/webm"
            "avi" -> "video/x-msvideo"
            "ts", "m2ts" -> "video/mp2t"
            else -> "application/octet-stream"
        }
    }
}
