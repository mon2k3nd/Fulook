package com.fulook.fulook

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

object DailyReminderScheduler {
    const val PREFS_NAME = "FlutterSharedPreferences"
    const val KEY_ENABLED = "flutter.fulook_daily_reminder_enabled_v1"
    private const val KEY_SENT_DATE = "flutter.fulook_daily_reminder_sent_date_v1"

    const val REQ_CODE_PRIMARY = 2100
    const val REQ_CODE_BACKUP = 2102

    const val EXTRA_IS_BACKUP = "fulook_is_backup_alarm"

    private const val TARGET_HOUR = 21
    private const val TARGET_MINUTE_PRIMARY = 0
    private const val TARGET_MINUTE_BACKUP = 2

    fun isEnabled(context: Context): Boolean {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getBoolean(KEY_ENABLED, true)
    }

    fun canScheduleExactAlarms(context: Context): Boolean {
        // Play Store compliance: Fulook intentionally uses Doze-safe inexact alarms
        // (setAndAllowWhileIdle) without declaring SCHEDULE_EXACT_ALARM.
        return false
    }

    fun schedule(
        context: Context,
        hour: Int = TARGET_HOUR,
        minute: Int = TARGET_MINUTE_PRIMARY,
        forceNextDay: Boolean = false,
    ) {
        if (!isEnabled(context)) {
            cancel(context)
            return
        }
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            ?: return

        val nowMs = System.currentTimeMillis()
        val nowCal = Calendar.getInstance().apply { timeInMillis = nowMs }
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val todayStr = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(nowCal.time)
        val sentToday = prefs.getString(KEY_SENT_DATE, null) == todayStr

        val nowHour = nowCal.get(Calendar.HOUR_OF_DAY)
        val nowMinute = nowCal.get(Calendar.MINUTE)
        val inGraceWindowUnsent = !forceNextDay && !sentToday && nowHour == hour && nowMinute in minute..(minute + 5)

        val primaryCal = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, hour)
            set(Calendar.MINUTE, minute)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            if (forceNextDay || timeInMillis <= nowMs) {
                add(Calendar.DAY_OF_YEAR, 1)
            }
        }

        val backupCal = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, hour)
            set(Calendar.MINUTE, minute + (TARGET_MINUTE_BACKUP - TARGET_MINUTE_PRIMARY))
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            if (!forceNextDay && inGraceWindowUnsent && timeInMillis <= nowMs) {
                val cutoffCal = Calendar.getInstance().apply {
                    set(Calendar.HOUR_OF_DAY, hour)
                    set(Calendar.MINUTE, minute + 5)
                    set(Calendar.SECOND, 30)
                    set(Calendar.MILLISECOND, 0)
                }
                val candidateMs = nowMs + 15_000L
                if (candidateMs <= cutoffCal.timeInMillis) {
                    timeInMillis = candidateMs
                } else {
                    add(Calendar.DAY_OF_YEAR, 1)
                }
            } else if (forceNextDay || timeInMillis <= nowMs) {
                add(Calendar.DAY_OF_YEAR, 1)
            }
        }

        scheduleSingleAlarm(
            context = context,
            alarmManager = alarmManager,
            triggerAtMillis = primaryCal.timeInMillis,
            requestCode = REQ_CODE_PRIMARY,
            isBackup = false,
        )
        scheduleSingleAlarm(
            context = context,
            alarmManager = alarmManager,
            triggerAtMillis = backupCal.timeInMillis,
            requestCode = REQ_CODE_BACKUP,
            isBackup = true,
        )
    }

    fun cancel(context: Context) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            ?: return
        cancelSingleAlarm(context, alarmManager, REQ_CODE_PRIMARY, isBackup = false)
        cancelSingleAlarm(context, alarmManager, REQ_CODE_BACKUP, isBackup = true)
    }

    private fun scheduleSingleAlarm(
        context: Context,
        alarmManager: AlarmManager,
        triggerAtMillis: Long,
        requestCode: Int,
        isBackup: Boolean,
    ) {
        val pi = buildPendingIntent(context, requestCode, isBackup)
        val allowExact = canScheduleExactAlarms(context)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                if (allowExact) {
                    alarmManager.setExactAndAllowWhileIdle(
                        AlarmManager.RTC_WAKEUP,
                        triggerAtMillis,
                        pi,
                    )
                } else {
                    alarmManager.setAndAllowWhileIdle(
                        AlarmManager.RTC_WAKEUP,
                        triggerAtMillis,
                        pi,
                    )
                }
            } else if (allowExact) {
                alarmManager.setExact(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi)
            } else {
                alarmManager.set(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi)
            }
        } catch (_: SecurityException) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi)
            } else {
                alarmManager.set(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi)
            }
        }
    }

    private fun cancelSingleAlarm(
        context: Context,
        alarmManager: AlarmManager,
        requestCode: Int,
        isBackup: Boolean,
    ) {
        val intent = Intent(context, DailyReminderReceiver::class.java).apply {
            putExtra(EXTRA_IS_BACKUP, isBackup)
        }
        val flags = PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        val existing = PendingIntent.getBroadcast(context, requestCode, intent, flags)
        if (existing != null) {
            alarmManager.cancel(existing)
            existing.cancel()
        }
    }

    private fun buildPendingIntent(
        context: Context,
        requestCode: Int,
        isBackup: Boolean,
    ): PendingIntent {
        val intent = Intent(context, DailyReminderReceiver::class.java).apply {
            putExtra(EXTRA_IS_BACKUP, isBackup)
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getBroadcast(context, requestCode, intent, flags)
    }
}
