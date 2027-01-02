package com.movelook.core.model

import java.text.DecimalFormat
import java.text.DecimalFormatSymbols
import java.util.Locale
import kotlin.math.roundToLong

object ViFormatters {
    private val viSymbols = DecimalFormatSymbols(Locale.forLanguageTag("vi-VN")).apply {
        groupingSeparator = '.'
        decimalSeparator = ','
    }

    fun formatCount(count: Int): String = formatCount(count.toLong())

    fun formatCount(count: Long): String {
        val df = DecimalFormat("#,###", viSymbols)
        return df.format(count)
    }

    /**
     * Formats megabytes (decimal SI: 1 MB = 1,000,000 bytes; 1 GB = 1,000 MB) in vi-VN locale.
     */
    fun formatMb(mb: Double): String {
        if (mb >= 1000.0) {
            val gb = mb / 1000.0
            val df = DecimalFormat("#,##0.##", viSymbols)
            return "${df.format(gb)} GB"
        }
        return "${formatCount(mb.roundToLong())} MB"
    }

    fun formatReportAmountMb(mb: Double): String {
        if (mb > 0.0 && mb < 0.5) return "< 1 MB"
        return formatMb(mb)
    }

    fun formatBytes(bytes: Long): String {
        if (bytes <= 0L) return "0 MB"
        val mb = bytes.toDouble() / 1_000_000.0
        if (mb < 0.5) {
            val kb = (bytes.toDouble() / 1_000.0).roundToLong().coerceAtLeast(1L)
            return if (kb < 500L) "${formatCount(kb)} KB" else "< 1 MB"
        }
        return formatMb(mb)
    }

    fun formatReportBytes(bytes: Long): String {
        if (bytes <= 0L) return "0 MB"
        val mb = bytes.toDouble() / 1_000_000.0
        return formatReportAmountMb(mb)
    }

    fun formatDurationSeconds(seconds: Int): String {
        val s = seconds.coerceAtLeast(1)
        return if (s >= 60) {
            val mins = s / 60
            val rem = s % 60
            if (rem != 0) "$mins phút $rem giây" else "$mins phút"
        } else {
            "$s giây"
        }
    }
}
