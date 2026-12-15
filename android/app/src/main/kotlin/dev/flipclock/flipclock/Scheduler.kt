package dev.flipclock.flipclock

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import java.text.DateFormat
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.Date

/**
 * Starts and stops sessions and keeps the start and end alarms set. Every entry point
 * (alarms, boot, time changes, app updates, the app opening, edits) calls [sync], which
 * works out what should be true right now from the stored schedule and makes it so.
 */
object Scheduler {
    const val ACTION_START = "dev.flipclock.flipclock.SESSION_START"
    const val ACTION_END = "dev.flipclock.flipclock.SESSION_END"
    private const val SLACK_MS = 2_000L // an alarm can land a moment early

    /** Set by MainActivity while it is alive, to tell Flutter that the session state changed. */
    @Volatile var onChange: (() -> Unit)? = null

    private fun zone() = ZoneId.systemDefault()
    fun toMillis(t: LocalDateTime) = t.atZone(zone()).toInstant().toEpochMilli()
    fun toLocal(ms: Long): LocalDateTime = LocalDateTime.ofInstant(Instant.ofEpochMilli(ms), zone())

    @Synchronized
    fun sync(context: Context) {
        val ctx = context.applicationContext
        val store = Store(ctx)
        val now = System.currentTimeMillis()

        // Fail-safe: a session past its end time always stops, even after a crash or a lost alarm.
        if (store.isActive && now >= store.activeEnd - SLACK_MS) endSession(ctx, store, early = false)

        val sessions = store.sessions
        if (!store.isActive) {
            Schedule.current(sessions, toLocal(now + SLACK_MS))?.let { startSession(ctx, store, it) }
        } else {
            SessionService.start(ctx, launch = false) // idempotent: restores the service after a kill or update
        }

        var next = Schedule.next(sessions, toLocal(now + SLACK_MS))
        if (next != null && store.isActive && toMillis(next.start) < store.activeEnd) {
            next = Schedule.next(sessions, toLocal(store.activeEnd))
        }
        setAlarm(ctx, ACTION_START, next?.let { toMillis(it.start) })
        setAlarm(ctx, ACTION_END, store.activeEnd.takeIf { store.isActive })
        onChange?.invoke()
    }

    private fun startSession(ctx: Context, store: Store, w: Window) {
        store.setActive(toMillis(w.start), toMillis(w.end), w.opensOn, w.label)
        Dnd.apply(ctx, store)
        SessionService.start(ctx, launch = true)
    }

    /** Ends the running session. [early] is true when you left before the end time. */
    fun endSession(ctx: Context, store: Store, early: Boolean) {
        val end = store.activeEnd
        if (early && end > 0) {
            val mins = ((end - System.currentTimeMillis()) / 60_000).coerceAtLeast(0)
            val day = DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date())
            store.addLog("Left $mins min early on $day" + store.activeLabel.takeIf { it.isNotEmpty() }?.let { " ($it)" }.orEmpty())
        }
        store.clearActive()
        Dnd.restore(ctx, store)
        ctx.stopService(Intent(ctx, SessionService::class.java))
    }

    /** Called from Flutter after the early-exit flow. */
    fun endEarly(context: Context) {
        val ctx = context.applicationContext
        val store = Store(ctx)
        if (store.isActive) endSession(ctx, store, early = true)
        sync(ctx)
    }

    /** Saves a new list of study hours. Returns an error message, or null when saved. */
    fun save(context: Context, list: List<StudySession>): String? {
        val ctx = context.applicationContext
        val store = Store(ctx)
        val now = System.currentTimeMillis()
        val activeEnd = store.activeEnd.takeIf { store.isActive && it > now }
        Schedule.checkEdit(list, toLocal(now), activeEnd?.let(::toLocal))?.let { return it }
        store.sessions = list
        if (activeEnd != null) {
            Schedule.current(list, toLocal(now))?.let { store.extendActive(maxOf(activeEnd, toMillis(it.end))) }
        }
        sync(ctx)
        return null
    }

    fun canScheduleExact(ctx: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            ctx.getSystemService(AlarmManager::class.java).canScheduleExactAlarms()

    private fun setAlarm(ctx: Context, action: String, at: Long?) {
        val am = ctx.getSystemService(AlarmManager::class.java)
        val pi = PendingIntent.getBroadcast(
            ctx, if (action == ACTION_START) 1 else 2,
            Intent(ctx, SessionAlarmReceiver::class.java).setAction(action),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        am.cancel(pi)
        if (at == null) return
        if (canScheduleExact(ctx)) {
            // setAlarmClock fires exactly, even in Doze and battery saver, and may start a foreground service.
            val show = PendingIntent.getActivity(
                ctx, 3, Intent(ctx, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            am.setAlarmClock(AlarmManager.AlarmClockInfo(at, show), pi)
        } else {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi)
            if (action == ACTION_START) Notifier.problem(ctx, "Study sessions may start late", "Allow \"Alarms & reminders\" for Flip Clock so sessions start on time.")
        }
    }
}
