package com.fulook.fulook

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import org.json.JSONObject
import java.util.Calendar
import java.util.TimeZone
import kotlin.math.floor
import kotlin.math.sin

/**
 * Safely switches Android launcher `<activity-alias>` icons across bundled
 * seasonal variants (`default`, `tet`, `mid_autumn`, `vietnam`, `christmas`).
 *
 * - Always enables the target alias BEFORE disabling inactive aliases so the
 *   launcher never temporarily loses Fulook's icon.
 * - Defers foreground switches until `MainActivity.onStop()` (when idle) so
 *   active camera/video/picker sessions are never disrupted.
 * - Includes an offline Vietnamese Solar & Lunar Calendar (Hồ Ngọc Đức UTC+7)
 *   resolver so background receivers (`DailyReminderReceiver`, `DATE_CHANGED`,
 *   `BOOT_COMPLETED`) can switch icons automatically even when the user hasn't
 *   opened Fulook for weeks.
 */
object SeasonalIconManager {
    private const val PREFS_NAME = "fulook_seasonal_icon_native"
    private const val KEY_PENDING_ICON = "pending_icon_key"

    private const val FLUTTER_PREFS_NAME = "FlutterSharedPreferences"
    private const val KEY_FLUTTER_AUTO_ENABLED = "flutter.fulook_seasonal_icon_auto_v1"
    private const val KEY_FLUTTER_REMOTE_CFG = "flutter.fulook_seasonal_remote_cfg_v1"

    private val ALIAS_BY_KEY: LinkedHashMap<String, String> = linkedMapOf(
        "default" to "com.fulook.fulook.MainActivityDefault",
        "tet" to "com.fulook.fulook.MainActivityTet",
        "mid_autumn" to "com.fulook.fulook.MainActivityMidAutumn",
        "vietnam" to "com.fulook.fulook.MainActivityVietnam",
        "christmas" to "com.fulook.fulook.MainActivityChristmas",
    )

    private data class Rule(
        val iconKey: String,
        val isLunar: Boolean,
        val startMonth: Int,
        val startDay: Int,
        val endMonth: Int,
        val endDay: Int,
        val priority: Int,
        val enabled: Boolean = true,
    )

    private val DEFAULT_RULES: List<Rule> = listOf(
        // Tết Nguyên Đán: 20 tháng Chạp -> hết mùng 10 tháng Giêng (Âm lịch)
        Rule("tet", isLunar = true, startMonth = 12, startDay = 20, endMonth = 1, endDay = 10, priority = 100),
        // Tết Trung Thu: mùng 1/8 -> hết 16/8 (Âm lịch)
        Rule("mid_autumn", isLunar = true, startMonth = 8, startDay = 1, endMonth = 8, endDay = 16, priority = 90),
        // Giáng Sinh: 15/12 -> hết 26/12 (Dương lịch)
        Rule("christmas", isLunar = false, startMonth = 12, startDay = 15, endMonth = 12, endDay = 26, priority = 80),
        // Quốc Khánh 2/9: 30/8 -> 3/9 (Dương lịch)
        Rule("vietnam", isLunar = false, startMonth = 8, startDay = 30, endMonth = 9, endDay = 3, priority = 70),
        // Giải phóng miền Nam & Quốc tế Lao động: 28/4 -> 2/5 (Dương lịch)
        Rule("vietnam", isLunar = false, startMonth = 4, startDay = 28, endMonth = 5, endDay = 2, priority = 60),
        // Giỗ Tổ Hùng Vương 10/3 ÂL: 9/3 -> 11/3 (Âm lịch)
        Rule("vietnam", isLunar = true, startMonth = 3, startDay = 9, endMonth = 3, endDay = 11, priority = 55),
    )

    fun normalizeKey(raw: String?): String {
        val k = raw?.trim()?.lowercase() ?: "default"
        return if (ALIAS_BY_KEY.containsKey(k)) k else "default"
    }

    fun getActiveIconKey(context: Context): String {
        val pm = context.packageManager
        val pkg = context.packageName
        for ((key, className) in ALIAS_BY_KEY) {
            val cn = ComponentName(pkg, className)
            val state = try {
                pm.getComponentEnabledSetting(cn)
            } catch (_: Exception) {
                PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
            }
            if (state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
                return key
            }
        }
        return "default"
    }

    fun queuePendingIcon(context: Context, rawKey: String?) {
        val key = normalizeKey(rawKey)
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (getActiveIconKey(context) == key) {
            prefs.edit().remove(KEY_PENDING_ICON).apply()
            return
        }
        prefs.edit().putString(KEY_PENDING_ICON, key).apply()
    }

    fun applyPendingIfNeeded(context: Context): Boolean {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val pending = prefs.getString(KEY_PENDING_ICON, null) ?: return false
        prefs.edit().remove(KEY_PENDING_ICON).apply()
        return applyIcon(context, pending)
    }

    @Volatile
    var isAppForeground: Boolean = false

    /**
     * Evaluates any pending icon OR today's Vietnamese solar/lunar schedule
     * (respecting user toggle and cached PHD Developer remote config) and
     * applies the resolved launcher icon in background without requiring the
     * user to open the app.
     *
     * Never disables the active alias while [MainActivity] is foregrounded —
     * queues the target icon instead so [MainActivity.onStop] applies it safely.
     */
    fun syncScheduledIconInBackground(context: Context): Boolean {
        val pendingPrefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val pending = pendingPrefs.getString(KEY_PENDING_ICON, null)
        val targetKey = pending ?: resolveScheduledIconKeyForNow(context)
        if (isAppForeground) {
            queuePendingIcon(context, targetKey)
            return false
        }
        if (pending != null) {
            pendingPrefs.edit().remove(KEY_PENDING_ICON).apply()
        }
        return applyIcon(context, targetKey)
    }

    fun resolveScheduledIconKeyForNow(context: Context): String {
        return try {
            val flutterPrefs = context.getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
            val userAutoEnabled = flutterPrefs.getBoolean(KEY_FLUTTER_AUTO_ENABLED, true)
            if (!userAutoEnabled) return "default"

            val rawCfg = flutterPrefs.getString(KEY_FLUTTER_REMOTE_CFG, null)
            var cfgEnabled = true
            var mode = "auto"
            var forcedIcon = "default"
            var rules = DEFAULT_RULES

            if (!rawCfg.isNullOrBlank()) {
                try {
                    val obj = JSONObject(rawCfg)
                    cfgEnabled = obj.optBoolean("enabled", true)
                    mode = obj.optString("mode", "auto").trim().lowercase()
                    forcedIcon = normalizeKey(obj.optString("forcedIcon", "default"))
                    val arr = obj.optJSONArray("rules")
                    if (arr != null && arr.length() > 0) {
                        val parsed = ArrayList<Rule>(arr.length())
                        for (i in 0 until arr.length()) {
                            val rObj = arr.optJSONObject(i) ?: continue
                            val icon = normalizeKey(rObj.optString("icon", "default"))
                            val cal = rObj.optString("calendar", "solar").trim().lowercase()
                            val sm = rObj.optInt("startMonth", 0)
                            val sd = rObj.optInt("startDay", 0)
                            val em = rObj.optInt("endMonth", 0)
                            val ed = rObj.optInt("endDay", 0)
                            if (sm in 1..12 && sd in 1..31 && em in 1..12 && ed in 1..31) {
                                parsed.add(
                                    Rule(
                                        iconKey = icon,
                                        isLunar = cal == "lunar",
                                        startMonth = sm,
                                        startDay = sd,
                                        endMonth = em,
                                        endDay = ed,
                                        priority = rObj.optInt("priority", 50),
                                        enabled = rObj.optBoolean("enabled", true),
                                    )
                                )
                            }
                        }
                        if (parsed.isNotEmpty()) {
                            rules = parsed
                        }
                    }
                } catch (_: Exception) {
                    // Fall back cleanly to built-in rules on malformed cache.
                }
            }

            if (!cfgEnabled) return "default"
            if (mode == "manual") return forcedIcon

            val calVn = Calendar.getInstance(TimeZone.getTimeZone("GMT+07:00"))
            val sYear = calVn.get(Calendar.YEAR)
            val sMonth = calVn.get(Calendar.MONTH) + 1
            val sDay = calVn.get(Calendar.DAY_OF_MONTH)
            val lunar = solarToLunarVn(sDay, sMonth, sYear)

            var bestRule: Rule? = null
            for (r in rules) {
                if (!r.enabled) continue
                val cur = if (r.isLunar) {
                    if (lunar.isLeapMonth) continue
                    lunar.month * 100 + lunar.day
                } else {
                    sMonth * 100 + sDay
                }
                val start = r.startMonth * 100 + r.startDay
                val end = r.endMonth * 100 + r.endDay
                val matches = if (start <= end) {
                    cur in start..end
                } else {
                    cur >= start || cur <= end
                }
                if (matches && (bestRule == null || r.priority > bestRule.priority)) {
                    bestRule = r
                }
            }
            bestRule?.iconKey ?: "default"
        } catch (_: Exception) {
            "default"
        }
    }

    fun applyIcon(context: Context, rawKey: String?): Boolean {
        val targetKey = normalizeKey(rawKey)
        val targetClass = ALIAS_BY_KEY[targetKey] ?: return false
        if (getActiveIconKey(context) == targetKey) {
            return true
        }
        val pm = context.packageManager
        val pkg = context.packageName
        return try {
            // Enable the new launcher alias FIRST so Android never sees 0 launcher icons.
            pm.setComponentEnabledSetting(
                ComponentName(pkg, targetClass),
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                PackageManager.DONT_KILL_APP,
            )
            // Disable all other aliases.
            for ((key, className) in ALIAS_BY_KEY) {
                if (key == targetKey) continue
                pm.setComponentEnabledSetting(
                    ComponentName(pkg, className),
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP,
                )
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    // =========================================================================
    // Exact Vietnamese Lunar Calendar (Hồ Ngọc Đức algorithm, UTC+7)
    // =========================================================================

    private data class LunarDate(
        val day: Int,
        val month: Int,
        val year: Int,
        val isLeapMonth: Boolean,
    )

    private fun jdFromDate(dd: Int, mm: Int, yy: Int): Int {
        val a = (14 - mm) / 12
        val y = yy + 4800 - a
        val m = mm + 12 * a - 3
        var jd = dd + (153 * m + 2) / 5 + 365 * y + y / 4 - y / 100 + y / 400 - 32045
        if (jd < 2299161) {
            jd = dd + (153 * m + 2) / 5 + 365 * y + y / 4 - 32083
        }
        return jd
    }

    private fun getNewMoonDay(k: Int, timeZone: Double): Int {
        val t = k / 1236.85
        val t2 = t * t
        val t3 = t2 * t
        val dr = Math.PI / 180.0
        var jd1 = 2415020.75933 + 29.53058868 * k + 0.0001178 * t2 - 0.000000155 * t3
        jd1 += 0.00033 * sin((166.56 + 132.87 * t - 0.009173 * t2) * dr)
        val m = 359.2242 + 29.10535608 * k - 0.0000333 * t2 - 0.00000347 * t3
        val mpr = 306.0253 + 385.81691806 * k + 0.0107306 * t2 + 0.00001236 * t3
        val f = 21.2964 + 390.67050646 * k - 0.0016528 * t2 - 0.00000239 * t3
        var c1 = (0.1734 - 0.000393 * t) * sin(m * dr) + 0.0021 * sin(2 * dr * m)
        c1 -= 0.4068 * sin(mpr * dr) + 0.0161 * sin(dr * 2 * mpr)
        c1 -= 0.0004 * sin(dr * 3 * mpr)
        c1 += 0.0104 * sin(dr * 2 * f) - 0.0051 * sin(dr * (m + mpr))
        c1 -= 0.0074 * sin(dr * (m - mpr)) + 0.0004 * sin(dr * (2 * f + m))
        c1 -= 0.0004 * sin(dr * (2 * f - m)) - 0.0006 * sin(dr * (2 * f + mpr))
        c1 += 0.0010 * sin(dr * (2 * f - mpr)) + 0.0005 * sin(dr * (2 * mpr + m))
        val deltat = if (t < -11) {
            0.001 + 0.000839 * t + 0.0002261 * t2 - 0.00000845 * t3 - 0.000000081 * t * t3
        } else {
            -0.000278 + 0.000265 * t + 0.000262 * t2
        }
        val jdNew = jd1 + c1 - deltat
        return floor(jdNew + 0.5 + timeZone / 24.0).toInt()
    }

    private fun getSunLongitude(jdn: Int, timeZone: Double): Int {
        val t = (jdn - 2451545.5 - timeZone / 24.0) / 36525.0
        val t2 = t * t
        val dr = Math.PI / 180.0
        val m = 357.52910 + 35999.05030 * t - 0.0001559 * t2 - 0.00000048 * t * t2
        val l0 = 280.46645 + 36000.76983 * t + 0.0003032 * t2
        var dl = (1.914600 - 0.004817 * t - 0.000014 * t2) * sin(dr * m)
        dl += (0.019993 - 0.000101 * t) * sin(dr * 2 * m) + 0.000290 * sin(dr * 3 * m)
        var l = (l0 + dl) * dr
        l -= Math.PI * 2 * floor(l / (Math.PI * 2))
        return floor(l / Math.PI * 6).toInt()
    }

    private fun getLunarMonth11(yy: Int, timeZone: Double): Int {
        val off = jdFromDate(31, 12, yy) - 2415021
        val k = floor(off / 29.530588853).toInt()
        var nm = getNewMoonDay(k, timeZone)
        val sunLong = getSunLongitude(nm, timeZone)
        if (sunLong >= 9) {
            nm = getNewMoonDay(k - 1, timeZone)
        }
        return nm
    }

    private fun getLeapMonthOffset(a11: Int, timeZone: Double): Int {
        val k = floor((a11 - 2415021.076998695) / 29.530588853 + 0.5).toInt()
        var last: Int
        var i = 1
        var arc = getSunLongitude(getNewMoonDay(k + i, timeZone), timeZone)
        do {
            last = arc
            i++
            arc = getSunLongitude(getNewMoonDay(k + i, timeZone), timeZone)
        } while (arc != last && i < 14)
        return i - 1
    }

    private fun solarToLunarVn(dd: Int, mm: Int, yy: Int, timeZone: Double = 7.0): LunarDate {
        val dayNumber = jdFromDate(dd, mm, yy)
        val k = floor((dayNumber - 2415021.076998695) / 29.530588853).toInt()
        var monthStart = getNewMoonDay(k + 1, timeZone)
        if (monthStart > dayNumber) {
            monthStart = getNewMoonDay(k, timeZone)
        }
        var a11 = getLunarMonth11(yy, timeZone)
        var b11 = a11
        val lunarYear: Int
        if (a11 >= monthStart) {
            lunarYear = yy
            a11 = getLunarMonth11(yy - 1, timeZone)
        } else {
            lunarYear = yy + 1
            b11 = getLunarMonth11(yy + 1, timeZone)
        }
        val lunarDay = dayNumber - monthStart + 1
        val diff = floor((monthStart - a11) / 29.0).toInt()
        var lunarLeap = false
        var lunarMonth = diff + 11
        if (b11 - a11 > 365) {
            val leapMonthDiff = getLeapMonthOffset(a11, timeZone)
            if (diff >= leapMonthDiff) {
                lunarMonth = diff + 10
                if (diff == leapMonthDiff) {
                    lunarLeap = true
                }
            }
        }
        if (lunarMonth > 12) {
            lunarMonth -= 12
        }
        val adjustedYear = if (lunarMonth >= 11 && diff < 4) lunarYear - 1 else lunarYear
        return LunarDate(lunarDay, lunarMonth, adjustedYear, lunarLeap)
    }
}
