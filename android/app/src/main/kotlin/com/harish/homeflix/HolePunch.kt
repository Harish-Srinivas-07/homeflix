package com.harish.homeflix

import java.io.File

/** Frees parts of a file on disk without changing its length. */
object HolePunch {
    private val loaded = try {
        System.loadLibrary("holepunch")
        true
    } catch (_: LinkageError) {
        false
    }

    /** False when this device or disk cannot do it. */
    fun punch(file: File, offset: Long, length: Long): Boolean =
        loaded && nativePunch(file.absolutePath.toByteArray(), offset, length)

    private external fun nativePunch(path: ByteArray, offset: Long, length: Long): Boolean
}
