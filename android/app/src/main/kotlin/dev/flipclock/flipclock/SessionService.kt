package dev.flipclock.flipclock

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper

/**
 * Keeps a running session alive and runs the focus guard: every 500 ms it checks which app is
 * in front and brings the clock back if you left it. Calls switch the guard off for the whole
 * call; the clock comes back 2 seconds after hang-up.
 */
class SessionService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private lateinit var store: Store
    private lateinit var fg: Foreground
    private var inCallBefore = false
    private var callEndedAt = 0L
    private var strikes = 0
    private var pausedBefore = false
    private var running = false

    private val tick = object : Runnable {
        override fun run() {
            guard()
            if (running) handler.postDelayed(this, TICK_MS)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        store = Store(this)
        fg = Foreground(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val launch = intent?.getBooleanExtra(EXTRA_LAUNCH, false) == true
        val inCall = Calls.inCall(this)
        // Never pop the clock full screen over a call; it opens when the call ends.
        val n = Notifier.session(this, store.activeEnd, fullScreen = launch && !inCall)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(Notifier.SESSION_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(Notifier.SESSION_ID, n)
        }
        // Fail-safe: nothing to guard, or a stale session found on restart.
        if (!store.isActive || System.currentTimeMillis() >= store.activeEnd) {
            stopSelf()
            Scheduler.sync(this)
            return START_NOT_STICKY
        }
        if (launch) {
            if (inCall) inCallBefore = true else openClock(this)
        }
        if (!running) {
            running = true
            handler.post(tick)
        }
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        handler.removeCallbacks(tick)
        super.onDestroy()
    }

    private fun guard() {
        val now = System.currentTimeMillis()
        if (!store.isActive || now >= store.activeEnd) {
            running = false
            Scheduler.sync(this) // ends the session and re-arms the next one
            return
        }
        if (Calls.inCall(this)) {
            inCallBefore = true
            callEndedAt = 0
            strikes = 0
            return
        }
        if (inCallBefore) {
            if (callEndedAt == 0L) callEndedAt = now
            if (now - callEndedAt < AFTER_CALL_MS) return // time to see who called, or decline-and-text
            inCallBefore = false
            openClock(this)
            return
        }
        val top = fg.top()
        val paused = store.guardPausedUntil
        if (paused > now) {
            // SOS: off while the phone app is in front (and 10 minutes after its last use, so it
            // can be reopened); leaving it for any other app ends the pause at once.
            pausedBefore = true
            when (Sos.step(top, packageName, phoneApps(this))) {
                Sos.Step.EXTEND -> {
                    strikes = 0
                    store.guardPausedUntil = maxOf(paused, now + SOS_PAUSE_MS)
                }
                Sos.Step.KEEP -> strikes = 0
                // Same two-tick grace as below, so the switch into a call isn't caught mid-way.
                Sos.Step.END -> if (++strikes >= 2) {
                    strikes = 0
                    store.guardPausedUntil = 0
                    pausedBefore = false
                    openClock(this)
                }
            }
            return
        }
        if (pausedBefore) {
            pausedBefore = false
            openClock(this)
            return
        }
        // Two ticks in a row (about 1 s) before acting, so an app call that is being answered
        // has time to switch the audio mode and count as a call.
        if (top != null && top !in alwaysAllowed(this)) {
            if (++strikes >= 2) {
                strikes = 0
                openClock(this)
            }
        } else {
            strikes = 0
        }
    }

    companion object {
        private const val EXTRA_LAUNCH = "launch"
        private const val TICK_MS = 500L
        private const val AFTER_CALL_MS = 2_000L
        const val SOS_PAUSE_MS = 10 * 60_000L

        fun start(ctx: Context, launch: Boolean) {
            val i = Intent(ctx, SessionService::class.java).putExtra(EXTRA_LAUNCH, launch)
            try {
                ctx.startForegroundService(i)
            } catch (e: Exception) {
                // Android refused a background start (for example after a non-exact alarm).
                Notifier.problem(ctx, "Study session couldn't open", "Tap to open the clock.")
                if (launch) openClock(ctx)
            }
        }
    }
}
