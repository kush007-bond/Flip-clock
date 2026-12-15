package dev.flipclock.flipclock

import android.Manifest
import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.os.Build
import android.os.Process
import android.provider.Settings
import android.telecom.TelecomManager

/** Is a phone or app call ringing or in progress? */
object Calls {
    private val callUsages = setOf(AudioAttributes.USAGE_NOTIFICATION_RINGTONE, AudioAttributes.USAGE_VOICE_COMMUNICATION)

    fun inCall(ctx: Context): Boolean {
        // Audio mode needs no permission and also covers WhatsApp and other app calls.
        val am = ctx.getSystemService(AudioManager::class.java)
        val mode = am.mode
        val callModes = buildSet {
            add(AudioManager.MODE_RINGTONE)
            add(AudioManager.MODE_IN_CALL)
            add(AudioManager.MODE_IN_COMMUNICATION)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) add(AudioManager.MODE_CALL_SCREENING)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                add(AudioManager.MODE_CALL_REDIRECT)
                add(AudioManager.MODE_COMMUNICATION_REDIRECT)
            }
        }
        if (mode in callModes) return true
        // An app call that is still ringing often leaves the audio mode at NORMAL until it is
        // answered, but its ringtone plays with a ringtone usage. Visible to every app, no permission.
        if (am.activePlaybackConfigurations.any { it.audioAttributes.usage in callUsages }) return true
        if (ctx.checkSelfPermission(Manifest.permission.READ_PHONE_STATE) != PackageManager.PERMISSION_GRANTED) return false
        return try {
            ctx.getSystemService(TelecomManager::class.java).isInCall
        } catch (_: SecurityException) {
            false
        }
    }
}

object Perms {
    fun overlay(ctx: Context) = Settings.canDrawOverlays(ctx)

    fun usage(ctx: Context): Boolean {
        val ops = ctx.getSystemService(AppOpsManager::class.java)
        @Suppress("DEPRECATION")
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), ctx.packageName)
        } else {
            ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), ctx.packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }
}

/** Reads which app is in front from usage events ("Usage access"). */
class Foreground(private val ctx: Context) {
    private var top: String? = null
    private var since = 0L

    /** The package of the app in front, or null when it can't be told. */
    fun top(): String? {
        if (!Perms.usage(ctx)) return null
        val usm = ctx.getSystemService(UsageStatsManager::class.java)
        val now = System.currentTimeMillis()
        val events = usm.queryEvents(if (since == 0L) now - 60_000 else since - 1_000, now) ?: return top
        val e = UsageEvents.Event()
        while (events.hasNextEvent()) {
            events.getNextEvent(e)
            if (e.eventType == UsageEvents.Event.ACTIVITY_RESUMED) top = e.packageName
        }
        since = now
        return top
    }
}

/** Brings the clock to the front. Allowed from the background because of "Display over other apps". */
fun openClock(ctx: Context) {
    val i = Intent(ctx, MainActivity::class.java)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        .putExtra("session", true)
    runCatching { ctx.startActivity(i) }
}

/**
 * Apps an SOS pause leaves open: whichever phone app is the default, the common dialers, and
 * contacts (to pick who to call). Anything else ends the pause (see [Sos]).
 */
fun phoneApps(ctx: Context): Set<String> = buildSet {
    runCatching { ctx.getSystemService(TelecomManager::class.java)?.defaultDialerPackage }.getOrNull()?.let(::add)
    addAll(listOf("com.google.android.dialer", "com.android.dialer", "com.google.android.contacts", "com.android.contacts"))
    addAll(alwaysAllowed(ctx))
}

/**
 * Apps the guard leaves alone outside calls. The phone app itself is not on the list, so
 * outgoing calls are blocked (decision 4); the SOS button pauses the guard for emergencies.
 */
fun alwaysAllowed(ctx: Context) = setOf(
    ctx.packageName,
    "com.android.phone", // emergency dialer from the lock screen
    "com.android.server.telecom",
    "com.android.permissioncontroller", // runtime permission prompts from the setup screen
    "com.google.android.permissioncontroller",
)
