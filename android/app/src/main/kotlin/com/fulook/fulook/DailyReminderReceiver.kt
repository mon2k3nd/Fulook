package com.fulook.fulook

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.math.roundToInt

class DailyReminderReceiver : BroadcastReceiver() {

    companion object {
        private const val CHANNEL_ID = "fulook_daily_21h"
        private const val CHANNEL_NAME_VI = "Nhắc nhở 21:00 hằng ngày"
        private const val CHANNEL_DESC_VI = "Tổng kết ảnh/video trong ngày và dự báo thời tiết ngày mai"
        private const val CHANNEL_NAME_EN = "Daily 21:00 reminder"
        private const val CHANNEL_DESC_EN = "Daily photo/video summary and tomorrow's weather forecast"
        private const val NOTIFICATION_ID = 2100

        private const val KEY_ENABLED = "flutter.fulook_daily_reminder_enabled_v1"
        private const val KEY_RESOLVED_LANG = "flutter.fulook_resolved_lang_v1"
        private const val KEY_SENT_DATE = "flutter.fulook_daily_reminder_sent_date_v1"
        private const val KEY_COUNT_DATE = "flutter.fulook_daily_count_date_v1"
        private const val KEY_PHOTO_COUNT = "flutter.fulook_daily_photo_count_v1"
        private const val KEY_VIDEO_COUNT = "flutter.fulook_daily_video_count_v1"

        private const val KEY_CACHED_LAT = "flutter.fulook_cached_lat"
        private const val KEY_CACHED_LNG = "flutter.fulook_cached_lng"

        private const val KEY_FORECAST_DATE = "flutter.fulook_tomorrow_forecast_date_v1"
        private const val KEY_FORECAST_TEMP_MIN = "flutter.fulook_tomorrow_forecast_temp_min_v1"
        private const val KEY_FORECAST_TEMP_MAX = "flutter.fulook_tomorrow_forecast_temp_max_v1"
        private const val KEY_FORECAST_CODE = "flutter.fulook_tomorrow_forecast_code_v1"
        private const val KEY_FORECAST_PRECIP = "flutter.fulook_tomorrow_forecast_precip_prob_v1"
        private const val KEY_FORECAST_PLACE = "flutter.fulook_tomorrow_forecast_place_v1"
        private const val KEY_FORECAST_LAT = "flutter.fulook_forecast_lat_v1"
        private const val KEY_FORECAST_LNG = "flutter.fulook_forecast_lng_v1"
        private const val KEY_CACHED_ADDRESS = "flutter.fulook_cached_address"

        private const val FLUTTER_DOUBLE_PREFIX = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBEb3VibGUu"
        private const val WEATHER_TIMEOUT_MS = 3500
        private const val BROADCAST_BUDGET_MS = 7500L

        private val networkExecutor = Executors.newFixedThreadPool(2)
    }

    override fun onReceive(context: Context, intent: Intent?) {
        val pendingResult = goAsync()
        val appContext = context.applicationContext
        val finished = java.util.concurrent.atomic.AtomicBoolean(false)
        fun finishOnce() {
            if (finished.compareAndSet(false, true)) {
                try {
                    pendingResult.finish()
                } catch (_: Throwable) {}
            }
        }
        // Hard watchdog so captive-portal DNS stalls can never trigger a 10s BroadcastReceiver ANR.
        val watchdog = android.os.Handler(android.os.Looper.getMainLooper())
        val watchdogTask = Runnable { finishOnce() }
        watchdog.postDelayed(watchdogTask, BROADCAST_BUDGET_MS)

        networkExecutor.execute {
            try {
                SeasonalIconManager.syncScheduledIconInBackground(appContext)
                handleAlarm(appContext)
            } catch (_: Throwable) {
                // Never crash BroadcastReceiver
            } finally {
                watchdog.removeCallbacks(watchdogTask)
                finishOnce()
            }
        }
    }

    private fun handleAlarm(context: Context) {
        val now = Calendar.getInstance()
        val hour = now.get(Calendar.HOUR_OF_DAY)

        // Allow 21:00..21:59 local time so inexact Doze-batched alarms on Android 12–15
        // still deliver instead of silently dropping after 21:20.
        if (hour != 21) {
            DailyReminderScheduler.schedule(context, forceNextDay = hour >= 21)
            return
        }

        val prefs = context.getSharedPreferences(
            DailyReminderScheduler.PREFS_NAME,
            Context.MODE_PRIVATE,
        )
        val all = prefs.all

        val enabled = (all[KEY_ENABLED] as? Boolean) ?: true
        if (!enabled) {
            DailyReminderScheduler.cancel(context)
            return
        }

        val resolvedLang = (all[KEY_RESOLVED_LANG] as? String)?.trim()?.lowercase(Locale.US)
        val isEnglish = resolvedLang != null && resolvedLang != "vi"

        val isoFmt = SimpleDateFormat("yyyy-MM-dd", Locale.US)
        val displayFmt = SimpleDateFormat(if (isEnglish) "MMM d" else "dd/MM", Locale.US)
        val todayStr = isoFmt.format(now.time)

        val sentDate = all[KEY_SENT_DATE] as? String
        if (sentDate == todayStr) {
            DailyReminderScheduler.schedule(context, forceNextDay = true)
            return
        }

        val countDate = all[KEY_COUNT_DATE] as? String
        val photoCount = if (countDate == todayStr) {
            (all[KEY_PHOTO_COUNT] as? Number)?.toInt() ?: 0
        } else {
            0
        }
        val videoCount = if (countDate == todayStr) {
            (all[KEY_VIDEO_COUNT] as? Number)?.toInt() ?: 0
        } else {
            0
        }

        val (title, body) = if (photoCount + videoCount >= 1) {
            buildCaptureSummaryCopy(photoCount, videoCount, isEnglish)
        } else {
            val tomorrowCal = (now.clone() as Calendar).apply {
                add(Calendar.DAY_OF_YEAR, 1)
            }
            val tomorrowStr = isoFmt.format(tomorrowCal.time)
            val tomorrowDisplay = displayFmt.format(tomorrowCal.time)

            val forecast = loadOrFetchTomorrowForecast(prefs, all, tomorrowStr)
            if (forecast != null) {
                buildWeatherCopy(forecast, tomorrowDisplay, isEnglish)
            } else {
                buildFallbackReminderCopy(isEnglish)
            }
        }

        postNotification(context, title, body, isEnglish)
        prefs.edit().putString(KEY_SENT_DATE, todayStr).commit()
        DailyReminderScheduler.schedule(context, forceNextDay = true)
    }

    private fun buildCaptureSummaryCopy(
        photoCount: Int,
        videoCount: Int,
        isEnglish: Boolean,
    ): Pair<String, String> {
        if (isEnglish) {
            val photoUnit = if (photoCount == 1) "photo" else "photos"
            val videoUnit = if (videoCount == 1) "video" else "videos"
            val title = "Fulook · Today's memories 📸"
            val summaryPart = when {
                photoCount > 0 && videoCount > 0 ->
                    "Today you captured $photoCount $photoUnit and $videoCount $videoUnit with Fulook ✨"
                photoCount > 0 ->
                    "Today you captured $photoCount memorable $photoUnit with Fulook ✨"
                else ->
                    "Today you captured $videoCount memorable $videoUnit with Fulook 🎬"
            }
            val body = "$summaryPart\nOpen Fulook to revisit your day's highlights!"
            return title to body
        }

        val title = "Fulook · Kỷ niệm hôm nay 📸"
        val summaryPart = when {
            photoCount > 0 && videoCount > 0 ->
                "Hôm nay bạn đã ghi lại $photoCount bức ảnh và $videoCount thước phim tuyệt đẹp cùng Fulook ✨"
            photoCount > 0 ->
                "Hôm nay bạn đã ghi lại $photoCount bức ảnh đáng nhớ cùng Fulook ✨"
            else ->
                "Hôm nay bạn đã ghi lại $videoCount thước phim đáng nhớ cùng Fulook 🎬"
        }
        val body = "$summaryPart\nMở lại xem thành quả một ngày của mình nhé!"
        return title to body
    }

    private fun buildFallbackReminderCopy(isEnglish: Boolean): Pair<String, String> {
        if (isEnglish) {
            val title = "Fulook · Capture today's moment 📸"
            val body = "You haven't taken any photos with Fulook today.\n" +
                "Open Fulook to capture a small moment before the day ends ✨"
            return title to body
        }

        val title = "Fulook · Lưu giữ khoảnh khắc hôm nay 📸"
        val body = "Hôm nay bạn chưa chụp bức ảnh nào cùng Fulook.\n" +
            "Mở Fulook ghi lại một khoảnh khắc nhỏ trước khi ngày mới bắt đầu nhé ✨"
        return title to body
    }

    private data class TomorrowForecast(
        val tempMin: Double,
        val tempMax: Double,
        val weatherCode: Int,
        val precipProb: Int?,
        val place: String?,
    )

    private fun loadOrFetchTomorrowForecast(
        prefs: android.content.SharedPreferences,
        all: Map<String, *>,
        tomorrowStr: String,
    ): TomorrowForecast? {
        val lat = readFlutterDouble(all, KEY_CACHED_LAT)
        val lng = readFlutterDouble(all, KEY_CACHED_LNG)
        val cachedForecastLat = readFlutterDouble(all, KEY_FORECAST_LAT)
        val cachedForecastLng = readFlutterDouble(all, KEY_FORECAST_LNG)
        val sameLocation = when {
            lat == null || lng == null -> true
            cachedForecastLat == null || cachedForecastLng == null -> false
            else -> kotlin.math.abs(lat - cachedForecastLat) < 0.05 &&
                kotlin.math.abs(lng - cachedForecastLng) < 0.05
        }
        val cachedAddr = (all[KEY_CACHED_ADDRESS] as? String)?.trim()?.takeIf { it.isNotEmpty() }
        val place = cachedAddr ?: if (sameLocation) {
            (all[KEY_FORECAST_PLACE] as? String)?.trim()?.takeIf { it.isNotEmpty() }
        } else {
            null
        }
        val cachedDate = all[KEY_FORECAST_DATE] as? String
        if (cachedDate == tomorrowStr && sameLocation) {
            val minT = readFlutterDouble(all, KEY_FORECAST_TEMP_MIN)
            val maxT = readFlutterDouble(all, KEY_FORECAST_TEMP_MAX)
            val code = (all[KEY_FORECAST_CODE] as? Number)?.toInt()
            val precip = (all[KEY_FORECAST_PRECIP] as? Number)?.toInt()
            if (minT != null && maxT != null && code != null) {
                return TomorrowForecast(
                    tempMin = minT,
                    tempMax = maxT,
                    weatherCode = code,
                    precipProb = precip,
                    place = place,
                )
            }
        }

        if (lat == null || lng == null || !lat.isFinite() || !lng.isFinite()) return null

        val fetched = fetchOpenMeteoTomorrow(lat, lng, tomorrowStr, place) ?: return null
        prefs.edit()
            .putString(KEY_FORECAST_DATE, tomorrowStr)
            .putString(KEY_FORECAST_TEMP_MIN, "$FLUTTER_DOUBLE_PREFIX${fetched.tempMin}")
            .putString(KEY_FORECAST_TEMP_MAX, "$FLUTTER_DOUBLE_PREFIX${fetched.tempMax}")
            .putString(KEY_FORECAST_LAT, "$FLUTTER_DOUBLE_PREFIX$lat")
            .putString(KEY_FORECAST_LNG, "$FLUTTER_DOUBLE_PREFIX$lng")
            .putLong(KEY_FORECAST_CODE, fetched.weatherCode.toLong())
            .apply {
                if (fetched.precipProb != null) {
                    putLong(KEY_FORECAST_PRECIP, fetched.precipProb.toLong())
                } else {
                    remove(KEY_FORECAST_PRECIP)
                }
                if (!fetched.place.isNullOrEmpty()) {
                    putString(KEY_FORECAST_PLACE, fetched.place)
                } else {
                    remove(KEY_FORECAST_PLACE)
                }
            }
            .commit()
        return fetched
    }

    private fun fetchOpenMeteoTomorrow(
        lat: Double,
        lng: Double,
        tomorrowStr: String,
        place: String?,
    ): TomorrowForecast? {
        val urlStr = String.format(
            Locale.US,
            "https://api.open-meteo.com/v1/forecast?latitude=%.6f&longitude=%.6f&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max&timezone=auto&forecast_days=2",
            lat,
            lng,
        )
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = WEATHER_TIMEOUT_MS
                readTimeout = WEATHER_TIMEOUT_MS
                useCaches = false
            }
            if (conn.responseCode !in 200..299) return null

            val responseText = BufferedReader(InputStreamReader(conn.inputStream)).use { reader ->
                reader.readText()
            }
            val root = JSONObject(responseText)
            val daily = root.optJSONObject("daily") ?: return null
            val times = daily.optJSONArray("time") ?: return null
            var targetIdx = -1
            for (i in 0 until times.length()) {
                if (times.optString(i) == tomorrowStr) {
                    targetIdx = i
                    break
                }
            }
            if (targetIdx < 0) return null

            val codes = daily.optJSONArray("weather_code") ?: return null
            val tMaxArr = daily.optJSONArray("temperature_2m_max") ?: return null
            val tMinArr = daily.optJSONArray("temperature_2m_min") ?: return null
            val precipArr = daily.optJSONArray("precipitation_probability_max")

            if (codes.isNull(targetIdx) || tMaxArr.isNull(targetIdx) || tMinArr.isNull(targetIdx)) {
                return null
            }

            val code = codes.getInt(targetIdx)
            val tMax = tMaxArr.getDouble(targetIdx)
            val tMin = tMinArr.getDouble(targetIdx)
            val precip = if (precipArr != null && !precipArr.isNull(targetIdx)) {
                precipArr.getInt(targetIdx)
            } else {
                null
            }
            if (!tMax.isFinite() || !tMin.isFinite()) return null

            TomorrowForecast(
                tempMin = tMin,
                tempMax = tMax,
                weatherCode = code,
                precipProb = precip,
                place = place,
            )
        } catch (_: Throwable) {
            null
        } finally {
            conn?.disconnect()
        }
    }

    private fun buildWeatherCopy(
        forecast: TomorrowForecast,
        tomorrowDisplay: String,
        isEnglish: Boolean,
    ): Pair<String, String> {
        val (emoji, condition) = describeWmoCode(forecast.weatherCode, isEnglish)
        val minC = forecast.tempMin.roundToInt()
        val maxC = forecast.tempMax.roundToInt()
        val tip = buildWeatherTip(forecast, isEnglish)

        if (isEnglish) {
            val placeSuffix = if (!forecast.place.isNullOrBlank()) " in ${forecast.place}" else ""
            val precipLine = if (forecast.precipProb != null) {
                " · Rain chance ${forecast.precipProb}%"
            } else {
                ""
            }
            val title = "Fulook · Tomorrow's weather ($tomorrowDisplay) $emoji"
            val body = "Tomorrow's forecast$placeSuffix: $condition, ${minC}°C–${maxC}°C$precipLine.\n$tip"
            return title to body
        }

        val placeSuffix = if (!forecast.place.isNullOrBlank()) " tại ${forecast.place}" else ""
        val precipLine = if (forecast.precipProb != null) {
            " · Khả năng mưa ${forecast.precipProb}%"
        } else {
            ""
        }

        val title = "Fulook · Thời tiết ngày mai ($tomorrowDisplay) $emoji"
        val body = "Dự báo ngày mai$placeSuffix: $condition, ${minC}°C – ${maxC}°C$precipLine.\n$tip"
        return title to body
    }

    private fun describeWmoCode(code: Int, isEnglish: Boolean): Pair<String, String> {
        if (isEnglish) {
            return when (code) {
                0 -> "☀️" to "Clear skies, sunny"
                1 -> "🌤️" to "Mainly clear, light sun"
                2 -> "⛅" to "Partly cloudy"
                3 -> "☁️" to "Overcast"
                45, 48 -> "🌫️" to "Foggy"
                51, 53, 55, 56, 57 -> "🌦️" to "Light drizzle"
                61, 63, 65, 66, 67 -> "🌧️" to "Rainy"
                71, 73, 75, 77, 85, 86 -> "❄️" to "Snowy"
                80, 81, 82 -> "🌦️" to "Rain showers"
                95, 96, 99 -> "⛈️" to "Thunderstorms"
                else -> "🌤️" to "Fair weather"
            }
        }
        return when (code) {
            0 -> "☀️" to "Trời quang, nắng đẹp"
            1 -> "🌤️" to "Ít mây, nắng nhẹ"
            2 -> "⛅" to "Có mây rải rác"
            3 -> "☁️" to "Nhiều mây"
            45, 48 -> "🌫️" to "Có sương mù"
            51, 53, 55, 56, 57 -> "🌦️" to "Mưa phùn nhẹ"
            61, 63, 65, 66, 67 -> "🌧️" to "Có mưa"
            71, 73, 75, 77, 85, 86 -> "❄️" to "Có tuyết"
            80, 81, 82 -> "🌦️" to "Mưa rào"
            95, 96, 99 -> "⛈️" to "Có dông"
            else -> "🌤️" to "Thời tiết ổn định"
        }
    }

    private fun buildWeatherTip(forecast: TomorrowForecast, isEnglish: Boolean): String {
        val precip = forecast.precipProb ?: 0
        val isRainyCode = forecast.weatherCode in listOf(51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82, 95, 96, 99)
        if (isEnglish) {
            return when {
                precip >= 50 || isRainyCode ->
                    "Remember to bring an umbrella or raincoat when heading out and keep your phone dry ☔"
                forecast.tempMin <= 18.0 ->
                    "It'll be a bit chilly in the early morning and evening—dress warmly when you head out 🧥"
                forecast.tempMax >= 34.0 ->
                    "It's going to be quite hot—stay hydrated and protect yourself from the sun 🧴"
                else ->
                    "Pleasant weather ahead—a great day to head out and capture some moments with Fulook ✨"
            }
        }
        return when {
            precip >= 50 || isRainyCode ->
                "Nhớ mang theo ô hoặc áo mưa khi ra ngoài và giữ máy khô ráo nhé ☔"
            forecast.tempMin <= 18.0 ->
                "Sáng sớm và tối hơi se lạnh, nhớ mặc ấm khi ra ngoài nhé 🧥"
            forecast.tempMax >= 34.0 ->
                "Trời khá nắng nóng, nhớ uống đủ nước và che chắn cẩn thận nhé 🧴"
            else ->
                "Thời tiết dễ chịu, rất hợp để ra ngoài lưu giữ vài khoảnh khắc đẹp cùng Fulook ✨"
        }
    }

    private fun readFlutterDouble(all: Map<String, *>, key: String): Double? {
        val raw = all[key] ?: return null
        return when (raw) {
            is Number -> raw.toDouble()
            is String -> {
                val stripped = if (raw.startsWith(FLUTTER_DOUBLE_PREFIX)) {
                    raw.removePrefix(FLUTTER_DOUBLE_PREFIX)
                } else {
                    raw
                }
                stripped.toDoubleOrNull()
            }
            else -> null
        }
    }

    private fun postNotification(
        context: Context,
        title: String,
        body: String,
        isEnglish: Boolean,
    ) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channelName = if (isEnglish) CHANNEL_NAME_EN else CHANNEL_NAME_VI
            val channelDesc = if (isEnglish) CHANNEL_DESC_EN else CHANNEL_DESC_VI
            val channel = NotificationChannel(
                CHANNEL_ID,
                channelName,
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = channelDesc
                enableVibration(true)
            }
            manager.createNotificationChannel(channel)
        }

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPendingIntent = PendingIntent.getActivity(
            context,
            NOTIFICATION_ID,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val largeIcon = try {
            android.graphics.BitmapFactory.decodeResource(
                context.resources,
                R.mipmap.ic_launcher,
            )
        } catch (_: Exception) {
            null
        }
        val subText = if (isEnglish) "9:00 PM Summary" else "Tổng kết 21:00"

        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_fulook)
            .apply {
                if (largeIcon != null) setLargeIcon(largeIcon)
            }
            .setColor(0xFF0284C7.toInt())
            .setSubText(subText)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(
                NotificationCompat.BigTextStyle()
                    .setBigContentTitle(title)
                    .bigText(body)
                    .setSummaryText("Fulook")
            )
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setAutoCancel(true)
            .setContentIntent(contentPendingIntent)
            .build()

        try {
            NotificationManagerCompat.from(context).notify(NOTIFICATION_ID, notification)
        } catch (_: SecurityException) {
            // POST_NOTIFICATIONS not granted on Android 13+
        }
    }
}
