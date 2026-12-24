package com.fulook.fulook

import android.app.AlarmManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class DailyReminderBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        val isSupportedAction = action == Intent.ACTION_BOOT_COMPLETED ||
            action == Intent.ACTION_MY_PACKAGE_REPLACED ||
            action == Intent.ACTION_TIMEZONE_CHANGED ||
            action == Intent.ACTION_TIME_CHANGED ||
            action == Intent.ACTION_DATE_CHANGED ||
            action == AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED
        if (!isSupportedAction) return

        // Evaluate & apply today's seasonal launcher icon cleanly on boot / date / package events.
        SeasonalIconManager.syncScheduledIconInBackground(context.applicationContext)

        if (DailyReminderScheduler.isEnabled(context)) {
            DailyReminderScheduler.schedule(context)
        } else {
            DailyReminderScheduler.cancel(context)
        }
    }
}
