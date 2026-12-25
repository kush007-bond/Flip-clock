package dev.flipclock.flipclock

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Start and end alarms. */
class SessionAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = Scheduler.sync(context)
}

/**
 * Re-arms the alarms after anything that clears or shifts them: boot, time or time zone
 * changes, app updates and the exact-alarm permission changing. On boot inside a study
 * window the session starts straight away.
 */
class RescheduleReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = Scheduler.sync(context)
}
