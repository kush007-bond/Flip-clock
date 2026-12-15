package dev.flipclock.flipclock

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import java.text.DateFormat
import java.util.Date

object Notifier {
    const val SESSION_ID = 1
    private const val PROBLEM_ID = 2
    private const val SESSION_CHANNEL = "study_session"
    private const val PROBLEM_CHANNEL = "study_problems"

    private fun channels(ctx: Context) {
        val nm = ctx.getSystemService(NotificationManager::class.java)
        // High importance so the start notification can open the clock full screen; silent, the clock is the alert.
        nm.createNotificationChannel(NotificationChannel(SESSION_CHANNEL, "Study session", NotificationManager.IMPORTANCE_HIGH).apply {
            setSound(null, null)
            enableVibration(false)
            setBypassDnd(true)
        })
        nm.createNotificationChannel(NotificationChannel(PROBLEM_CHANNEL, "Study session problems", NotificationManager.IMPORTANCE_DEFAULT))
    }

    private fun openApp(ctx: Context, code: Int) = PendingIntent.getActivity(
        ctx, code,
        Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP).putExtra("session", true),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    /** The foreground-service notification. With [fullScreen], it also opens the clock when the phone is locked. */
    fun session(ctx: Context, endMs: Long, fullScreen: Boolean): Notification {
        channels(ctx)
        val until = DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(endMs))
        val open = openApp(ctx, 10)
        return Notification.Builder(ctx, SESSION_CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_session)
            .setContentTitle("Study session")
            .setContentText("Until $until")
            .setCategory(Notification.CATEGORY_ALARM)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(open)
            .apply { if (fullScreen) setFullScreenIntent(open, true) }
            .build()
    }

    fun problem(ctx: Context, title: String, text: String) {
        channels(ctx)
        val n = Notification.Builder(ctx, PROBLEM_CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_session)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(openApp(ctx, 11))
            .setAutoCancel(true)
            .build()
        runCatching { ctx.getSystemService(NotificationManager::class.java).notify(PROBLEM_ID, n) }
    }
}
