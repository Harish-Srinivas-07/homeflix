package com.harish.homeflix

import org.libtorrent4j.AddTorrentParams
import org.libtorrent4j.Address
import org.libtorrent4j.AlertListener
import org.libtorrent4j.FileStorage
import org.libtorrent4j.Priority
import org.libtorrent4j.SessionHandle
import org.libtorrent4j.SessionManager
import org.libtorrent4j.SessionParams
import org.libtorrent4j.SettingsPack
import org.libtorrent4j.TorrentFlags
import org.libtorrent4j.TorrentHandle
import org.libtorrent4j.TorrentInfo
import org.libtorrent4j.alerts.AddTorrentAlert
import org.libtorrent4j.alerts.Alert
import org.libtorrent4j.alerts.AlertType
import org.libtorrent4j.swig.error_code
import org.libtorrent4j.swig.ip_filter
import org.libtorrent4j.swig.peer_info_vector
import org.libtorrent4j.swig.settings_pack.bool_types
import org.libtorrent4j.swig.settings_pack.int_types
import org.libtorrent4j.swig.torrent_info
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
import java.util.BitSet
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/**
 * Plays one torrent at a time: downloads the pieces the player asks for first
 * and serves them to it over HTTP on this device. No Android code in here, so
 * it can be tested on a computer.
 *
 * With [punch] only a window of the video is kept on disk: pieces ahead of the
 * player are downloaded and pieces behind it are freed again. Without it (or
 * where the disk cannot do that) the whole file is downloaded.
 */
class TorrentStreamer(
    private val root: File,
    private val tune: (SettingsPack) -> Unit = {},
    /** Frees a byte range of a file, keeping its length. False when it cannot. */
    private val punch: ((File, Long, Long) -> Boolean)? = null,
    private val aheadBytes: Long = WINDOW_AHEAD_BYTES,
    private val behindBytes: Long = WINDOW_BEHIND_BYTES,
    private val headBytes: Long = HEAD_BYTES,
    private val tailBytes: Long = TAIL_BYTES,
) {
    /** [needed] is the disk space playing this file takes. */
    data class VideoFile(val index: Int, val name: String, val size: Long, val needed: Long = size)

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
        val path: String, // Inside the save folder.
        val size: Long,
        val offset: Long, // Of the file inside the torrent.
        val pieceLength: Int,
        val firstPiece: Int,
        val lastPiece: Int,
        val pieceCount: Int,
        val token: String,
    ) {
        fun pieceAt(position: Long) = ((offset + position) / pieceLength).toInt()

        // Everything below is guarded by [lock].
        var dir = File("")
        val file get() = File(dir, path)

        /** Counts restarts, so open files are opened again. */
        var epoch = 0

        /** Pieces freed from disk. The torrent still thinks it has them. */
        val punched = BitSet()

        /** Where the player is. The window follows it. */
        var anchor = firstPiece

        /** Where each open connection is reading. */
        val readers = HashMap<Any, Int>()
        var applied: BitSet? = null
        val restarts = ArrayDeque<Long>()
        var keepAll = false
    }

    // Native calls on a removed torrent crash the app, so every use of the
    // handle holds this lock and close() clears it first.
    private val lock = Any()
    private var session: SessionManager? = null
    private var handle: TorrentHandle? = null
    private var files: List<VideoFile> = emptyList()
    private var magnet = ""
    private var folder = 0
    private var windowed = false
    private val peers = ConcurrentHashMap<String, org.libtorrent4j.swig.tcp_endpoint>()

    @Volatile
    private var stream: Stream? = null
    private var server: ServerSocket? = null
    private val sockets = CopyOnWriteArraySet<Socket>()

    fun open(magnet: String) {
        close()
        root.mkdirs()
        this.magnet = magnet
        windowed = canPunch()
        // Download only: no peer is ever allowed to ask for video data.
        val settings = SettingsPack()
            .setInteger(int_types.unchoke_slots_limit.swigValue(), 0)
            .setInteger(int_types.allowed_fast_set_size.swigValue(), 0)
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
                    val hash = event.handle().infoHash()
                    synchronized(lock) { if (session === next) handle = next.find(hash) }
                }
                added.countDown()
            }
        })
        synchronized(lock) { session = next }
        next.start(params)
        limitLocalPeers(next)
        try {
            next.download(magnet, newFolder(), TorrentFlags.DEFAULT_DONT_DOWNLOAD)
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
            files = torrent.torrentFile()?.let { listFiles(it.files(), it.pieceLength()) }
                ?: emptyList()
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

    private fun listFiles(storage: FileStorage, pieceLength: Int) = (0 until storage.numFiles())
        .filter { storage.fileFlags(it).and_(FileStorage.FLAG_PAD_FILE).to_int() == 0 }
        .map {
            val size = storage.fileSize(it)
            VideoFile(it, storage.fileName(it), size, neededBytes(size, pieceLength))
        }

    private fun neededBytes(size: Long, pieceLength: Int): Long {
        if (!windowed) return size
        // Two more pieces: the one being read and the one being freed.
        val window = listOf(aheadBytes, behindBytes, headBytes, tailBytes)
            .sumOf { pieces(it, pieceLength) + 0L } * pieceLength + 2L * pieceLength
        return minOf(size, window)
    }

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
                path = storage.filePath(index),
                size = size,
                offset = offset,
                pieceLength = info.pieceLength(),
                firstPiece = (offset / info.pieceLength()).toInt(),
                lastPiece = ((offset + size - 1) / info.pieceLength()).toInt(),
                pieceCount = info.numPieces(),
                token = ByteArray(16).also(SecureRandom()::nextBytes)
                    .joinToString("") { "%02x".format(it) },
            ).also {
                stream = it
                // Added afresh: this drops the data of the file played before,
                // and file priorities are set before any piece priority.
                restart(it)
            }
        }
        val listening = server ?: ServerSocket(0, 16, InetAddress.getByName("127.0.0.1")).also {
            server = it
            thread(isDaemon = true, name = "torrent-http") { accept(it) }
        }
        val name = URLEncoder.encode(File(next.path).name, "UTF-8").replace("+", "%20")
        return "http://127.0.0.1:${listening.localPort}/${next.token}/$name"
    }

    /**
     * Adds the torrent again with nothing downloaded. The only way to get back
     * pieces that were freed. Call with [lock] held.
     */
    private fun restart(current: Stream) {
        val manager = session ?: throw IOException("The stream was closed.")
        val old = handle ?: throw IOException("The stream was closed.")
        // A copy: the torrent's own is freed when it is removed.
        val info = old.torrentFile()?.let { TorrentInfo(torrent_info(it.swig())) }
            ?: throw IOException("The torrent is not ready yet.")
        remember(old)
        val params = AddTorrentParams.parseMagnetUri(magnet)
        params.torrentInfo = info
        val dir = newFolder()
        params.savePath = dir.absolutePath
        params.filePriorities(
            Array(info.files().numFiles()) { i ->
                if (i == current.index) Priority.DEFAULT else Priority.IGNORE
            },
        )
        manager.remove(old, SessionHandle.DELETE_FILES)
        handle = null
        val problem = error_code()
        val added = TorrentHandle(manager.swig().add_torrent(params.swig(), problem))
        if (problem.value() != 0 || !added.isValid) {
            throw IOException("Could not open that torrent.")
        }
        handle = added
        added.setFlags(TorrentFlags.SEQUENTIAL_DOWNLOAD)
        // Peers found so far, so that they are not searched for again.
        peers.values.forEach { added.swig().connect_peer(it) }
        current.dir = dir
        current.epoch++
        current.punched.clear()
        current.applied = null
        apply(current)
    }

    private fun remember(torrent: TorrentHandle) {
        val found = peer_info_vector()
        torrent.swig().get_peer_info(found)
        for (i in 0 until found.size) {
            val endpoint = found[i].remote_endpoint()
            peers["${endpoint.address()}:${endpoint.port()}"] = endpoint
        }
    }

    private fun newFolder() = File(root, "t${++folder}").apply { mkdirs() }

    /** Peers on the home network skip the upload limits unless told not to. */
    private fun limitLocalPeers(manager: SessionManager) {
        val filter = ip_filter()
        filter.add_rule(Address.parseIp("0.0.0.0").swig(), Address.parseIp("255.255.255.255").swig(), GLOBAL_PEERS)
        filter.add_rule(
            Address.parseIp("::").swig(),
            Address.parseIp("ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff").swig(),
            GLOBAL_PEERS,
        )
        manager.swig().set_peer_class_filter(filter)
    }

    private fun canPunch(): Boolean {
        val free = punch ?: return false
        val probe = File(root, "probe")
        return try {
            probe.writeBytes(ByteArray(64 * 1024))
            free(probe, 0, probe.length())
        } catch (_: Exception) {
            false
        } catch (_: LinkageError) {
            false
        } finally {
            probe.delete()
        }
    }

    private fun pieces(bytes: Long, pieceLength: Int) =
        ((bytes + pieceLength - 1) / pieceLength).toInt().coerceAtLeast(1)

    /** The pieces worth having now, and which of them are wanted first. */
    private fun wanted(current: Stream): Pair<BitSet, List<Int>> {
        val set = BitSet(current.pieceCount)
        val order = LinkedHashSet<Int>()
        fun add(from: Int, count: Int) {
            val first = from.coerceIn(current.firstPiece, current.lastPiece)
            val end = minOf(first.toLong() + count, current.lastPiece + 1L).toInt()
            set.set(first, end)
            for (i in first until end) order.add(i)
        }
        val near = pieces(NEAR_BYTES, current.pieceLength)
        current.readers.values.forEach { add(it, near) }
        // The start and the end hold what a player reads first.
        add(current.firstPiece, 1)
        add(current.lastPiece, 1)
        add(current.anchor, pieces(aheadBytes, current.pieceLength))
        if (!windowed) {
            set.set(current.anchor, current.lastPiece + 1)
        } else {
            set.set(current.firstPiece, minOf(headEnd(current), current.lastPiece + 1))
            set.set(maxOf(tailStart(current), current.firstPiece), current.lastPiece + 1)
        }
        return set to order.toList()
    }

    private fun headEnd(current: Stream) =
        current.firstPiece + pieces(headBytes, current.pieceLength)

    private fun tailStart(current: Stream) =
        current.lastPiece - pieces(tailBytes, current.pieceLength) + 1

    /** Tells the torrent what to download, if that changed. Call with [lock] held. */
    private fun apply(current: Stream) {
        val torrent = handle ?: return
        val (set, order) = wanted(current)
        if (set == current.applied) return
        current.applied = set
        torrent.clearPieceDeadlines()
        torrent.prioritizePieces(
            Array(current.pieceCount) { if (set[it]) Priority.DEFAULT else Priority.IGNORE },
        )
        val urgent = pieces(URGENT_BYTES, current.pieceLength).coerceIn(3, 40)
        order.asSequence().filterNot(torrent::havePiece).take(urgent).forEachIndexed { i, piece ->
            torrent.setPieceDeadline(piece, i * 250)
        }
    }

    /** Frees pieces the player has passed. Call with [lock] held. */
    private fun freeBehind(current: Stream) {
        val free = punch ?: return
        val torrent = handle ?: return
        if (!windowed || current.keepAll) return
        val head = headEnd(current)
        val tail = tailStart(current)
        val behind = current.anchor - pieces(behindBytes, current.pieceLength)
        // Do not free pieces another open HTTP connection is still reading.
        val oldest = behind - pieces(behindBytes, current.pieceLength)
        val minReader = current.readers.values
            .filter { it in maxOf(head, oldest) until tail }.minOrNull()
        val end = if (minReader != null) minOf(behind, minReader) else behind
        val file = current.file
        var piece = current.punched.nextClearBit(head)
        while (piece < end && piece < tail) {
            if (torrent.havePiece(piece)) {
                val start = maxOf(piece.toLong() * current.pieceLength - current.offset, 0)
                val stop = minOf((piece + 1L) * current.pieceLength - current.offset, current.size)
                if (stop > start && free(file, start, stop - start)) current.punched.set(piece)
            }
            piece = current.punched.nextClearBit(piece + 1)
        }
    }

    /**
     * A freed piece is needed again. A file whose parts are far apart would do
     * this over and over, so then nothing more is freed, if the disk has room.
     */
    private fun fetchAgain(current: Stream) {
        val now = System.nanoTime()
        current.restarts.addLast(now)
        while (now - current.restarts.first() > RESTART_WINDOW_NS) current.restarts.removeFirst()
        if (current.restarts.size >= MAX_RESTARTS && root.usableSpace > current.size + SPARE_BYTES) {
            current.keepAll = true
        }
        restart(current)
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
            peers.clear()
        }
        old?.stop()
        clear()
    }

    /** Deletes downloaded data, also what a killed app left behind. */
    fun clear() {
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
                } catch (_: RuntimeException) {
                    // From the torrent library; this thread must not take the app down.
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
            "Content-Type: ${contentType(current.path)}",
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
        var source: RandomAccessFile? = null
        var epoch = -1
        var last = -1
        try {
            while (position <= span.last) {
                val piece = current.pieceAt(position)
                if (piece != last) {
                    out.flush()
                    // Only real playback moves the window; short looks at the
                    // index at the end of a file do not.
                    val playing = position - span.first >= MOVE_AFTER_BYTES
                    synchronized(lock) {
                        check(current)
                        current.readers[socket] = piece
                        if (playing && piece < tailStart(current)) {
                            current.anchor = piece
                            freeBehind(current)
                        }
                        apply(current)
                    }
                    last = piece
                }
                val ready = waitFor(socket, current, piece)
                val pieceEnd = (piece + 1L) * current.pieceLength - current.offset
                val end = minOf(pieceEnd, span.last + 1, position + buffer.size)
                // Read under the lock, so the piece cannot be freed half way.
                val count = synchronized(lock) {
                    check(current)
                    // Freed, or started over by another connection: wait again.
                    if (current.punched[piece] || current.epoch != ready) return@synchronized 0
                    if (source == null || epoch != current.epoch) {
                        source?.close()
                        // The file exists once the first piece has been written.
                        source = RandomAccessFile(current.file, "r")
                        epoch = current.epoch
                    }
                    val file = source!!
                    file.seek(position)
                    file.read(buffer, 0, (end - position).toInt()).also {
                        if (it <= 0) throw IOException("The download is incomplete.")
                    }
                }
                out.write(buffer, 0, count)
                position += count
            }
            out.flush()
        } finally {
            source?.close()
            synchronized(lock) {
                current.readers.remove(socket)
                if (stream === current && handle != null) apply(current)
            }
        }
    }

    private fun check(current: Stream) {
        if (handle == null || stream !== current) throw IOException("The stream was closed.")
    }

    /** Returns the restart count for which the piece is on disk. */
    private fun waitFor(socket: Socket, current: Stream, piece: Int): Int {
        while (true) {
            synchronized(lock) {
                check(current)
                if (current.punched[piece]) fetchAgain(current)
                if (handle!!.havePiece(piece)) return current.epoch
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

    companion object {
        private const val MOVE_AFTER_BYTES = 2L * 1024 * 1024
        private const val WINDOW_AHEAD_BYTES = 192L * 1024 * 1024
        private const val WINDOW_BEHIND_BYTES = 192L * 1024 * 1024
        private const val HEAD_BYTES = 8L * 1024 * 1024
        private const val TAIL_BYTES = 16L * 1024 * 1024
        private const val NEAR_BYTES = 8L * 1024 * 1024
        private const val URGENT_BYTES = 24L * 1024 * 1024
        private const val MAX_RESTARTS = 4
        private const val RESTART_WINDOW_NS = 60_000_000_000L
        private const val SPARE_BYTES = 500L * 1024 * 1024
        private const val GLOBAL_PEERS = 1L // The bit of libtorrent's global class.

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
