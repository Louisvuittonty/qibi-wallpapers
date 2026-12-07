package io.github.louisvuittonty.qibi.core

internal fun imageMime(prefix: ByteArray): String {
    fun at(index: Int): Int = prefix.getOrNull(index)?.toInt()?.and(255) ?: -1
    return when {
        at(0) == 255 && at(1) == 216 && at(2) == 255 -> "image/jpeg"
        prefix.size >= 8 && prefix.copyOfRange(0, 8).contentEquals(byteArrayOf(137.toByte(), 80, 78, 71, 13, 10, 26, 10)) -> "image/png"
        prefix.size >= 12 && prefix.copyOfRange(0, 4).toString(Charsets.US_ASCII) == "RIFF" &&
            prefix.copyOfRange(8, 12).toString(Charsets.US_ASCII) == "WEBP" -> "image/webp"
        else -> throw failure(ErrorKind.INVALID_DATA)
    }
}
