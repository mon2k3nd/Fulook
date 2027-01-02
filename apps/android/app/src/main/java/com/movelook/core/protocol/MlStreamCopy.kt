package com.movelook.core.protocol

/**
 * Native streaming byte pump matching native/core/ml_copy.h & ml_copy.c invariants:
 * - Bounded 256 KiB buffer, zero stream ownership, reads EXACTLY [length] bytes.
 * - Handles partial writes, short reads, negative error codes, and cancellation.
 * - ML_OK means bytes copied across streams — NOT durable storage, integrity, or user receipt.
 */
object MlStreamCopy {
    const val ML_OK = 0
    const val ML_INVALID = 1
    const val ML_SHORT = 2
    const val ML_INPUT = 3
    const val ML_OUTPUT = 4
    const val ML_CANCELLED = 5

    private const val BUFFER_LIMIT = 256 * 1024

    data class CopyOutcome(
        val status: Int,
        val written: Long,
    )

    fun copy(
        length: Long,
        src: ((ByteArray, Int) -> Int)?,
        dst: ((ByteArray, Int, Int) -> Int)?,
        progress: ((Long) -> Boolean)? = null,
    ): CopyOutcome {
        if (src == null || dst == null || length < 0L) {
            return CopyOutcome(ML_INVALID, 0L)
        }
        if (progress != null && progress(0L)) {
            return CopyOutcome(ML_CANCELLED, 0L)
        }
        if (length == 0L) {
            return CopyOutcome(ML_OK, 0L)
        }

        val buffer = ByteArray(minOf(length, BUFFER_LIMIT.toLong()).toInt())
        var written = 0L

        while (written < length) {
            val want = minOf(length - written, buffer.size.toLong()).toInt()
            val n = try {
                src(buffer, want)
            } catch (_: Exception) {
                return CopyOutcome(ML_INPUT, written)
            }
            if (n == 0) {
                return CopyOutcome(ML_SHORT, written)
            }
            if (n < 0 || n > want) {
                return CopyOutcome(ML_INPUT, written)
            }

            var offset = 0
            while (offset < n) {
                val count = try {
                    dst(buffer, offset, n - offset)
                } catch (_: Exception) {
                    return CopyOutcome(ML_OUTPUT, written)
                }
                if (count <= 0 || count > (n - offset)) {
                    return CopyOutcome(ML_OUTPUT, written)
                }
                written += count.toLong()
                offset += count
                if (progress != null && progress(written)) {
                    return CopyOutcome(ML_CANCELLED, written)
                }
            }
        }
        return CopyOutcome(ML_OK, written)
    }
}
