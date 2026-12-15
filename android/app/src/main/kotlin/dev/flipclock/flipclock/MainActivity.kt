package dev.flipclock.flipclock

import android.Manifest
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pendingPermission: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A desk clock is useless if the screen sleeps.
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        applySessionWindow()
    }

    override fun onNewIntent(intent: Intent) {
        applySessionWindow()
        super.onNewIntent(intent)
        channel?.invokeMethod("changed", null)
    }

    override fun onResume() {
        super.onResume()
        // Re-arm on every open: repairs alarms a force stop or a battery manager cancelled.
        Scheduler.sync(this)
    }

    override fun onDestroy() {
        Scheduler.onChange = null
        super.onDestroy()
    }

    /** While a session runs, the clock shows over the lock screen and wakes the screen. */
    private fun applySessionWindow() {
        val active = Store(this).isActive
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(active)
            setTurnScreenOn(active)
        } else {
            @Suppress("DEPRECATION")
            val f = WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            if (active) window.addFlags(f) else window.clearFlags(f)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "flipclock/session")
        channel = ch
        ch.setMethodCallHandler(::handle)
        Scheduler.onChange = {
            runOnUiThread {
                applySessionWindow()
                channel?.invokeMethod("changed", null)
            }
        }
        // Streams {level: 0-100, charging: bool}. ACTION_BATTERY_CHANGED is sticky, so the
        // current state arrives immediately on listen, then on every change.
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "flipclock/battery").setStreamHandler(
            object : EventChannel.StreamHandler {
                private var receiver: BroadcastReceiver? = null

                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    receiver = object : BroadcastReceiver() {
                        override fun onReceive(context: Context, intent: Intent) {
                            val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
                            val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, 100)
                            val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
                            if (level < 0 || scale <= 0) return
                            events.success(
                                mapOf(
                                    "level" to level * 100 / scale,
                                    "charging" to (status == BatteryManager.BATTERY_STATUS_CHARGING ||
                                        status == BatteryManager.BATTERY_STATUS_FULL),
                                )
                            )
                        }
                    }
                    registerReceiver(receiver, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
                }

                override fun onCancel(arguments: Any?) {
                    receiver?.let { unregisterReceiver(it) }
                    receiver = null
                }
            }
        )
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val store = Store(this)
        when (call.method) {
            "status" -> result.success(status(store))
            "saveSessions" -> {
                val list = runCatching { (call.arguments as List<*>).map { Store.fromMap(it as Map<*, *>) } }.getOrNull()
                result.success(if (list == null) "Couldn't read the study hours." else Scheduler.save(this, list))
            }
            "endEarly" -> {
                Scheduler.endEarly(this)
                result.success(null)
            }
            "sos" -> {
                // No friction, ever: guard off at once, dialer open with 112 filled in.
                store.guardPausedUntil = System.currentTimeMillis() + SessionService.SOS_PAUSE_MS
                runCatching { startActivity(Intent(Intent.ACTION_DIAL, Uri.parse("tel:112"))) }
                result.success(null)
            }
            "setDnd" -> {
                store.dnd = call.arguments as Boolean
                if (store.isActive) {
                    if (store.dnd) Dnd.apply(this, store) else Dnd.restore(this, store)
                }
                result.success(null)
            }
            "setBrightness" -> {
                val v = (call.arguments as? Number)?.toFloat()
                window.attributes = window.attributes.apply {
                    screenBrightness = v ?: WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                }
                result.success(null)
            }
            "openSetting" -> {
                openSetting(call.arguments as String)
                result.success(null)
            }
            "requestPermission" -> requestPermission(call.arguments as String, result)
            else -> result.notImplemented()
        }
    }

    private fun status(store: Store): Map<String, Any?> {
        val bm = getSystemService(BatteryManager::class.java)
        return mapOf(
            "sessions" to store.sessions.map(Store::toMap),
            "active" to if (store.isActive) mapOf(
                "start" to store.activeStart, "end" to store.activeEnd,
                "opensOn" to store.activeOpensOn, "label" to store.activeLabel,
            ) else null,
            "permissions" to permissions(),
            "restrictedLikely" to restrictedLikely(),
            "motorola" to Build.MANUFACTURER.equals("motorola", ignoreCase = true),
            "battery" to bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY),
            "charging" to bm.isCharging,
            "dnd" to store.dnd,
            "log" to store.log,
        )
    }

    private fun granted(p: String) = checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    private fun permissions(): Map<String, Boolean> {
        val nm = getSystemService(NotificationManager::class.java)
        return mapOf(
            "exactAlarm" to Scheduler.canScheduleExact(this),
            "notifications" to nm.areNotificationsEnabled(),
            "overlay" to Perms.overlay(this),
            "usage" to Perms.usage(this),
            "phone" to granted(Manifest.permission.READ_PHONE_STATE),
            "fullScreen" to (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE || nm.canUseFullScreenIntent()),
            "battery" to getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName),
            "dnd" to Dnd.granted(this),
        )
    }

    /**
     * Android 13+ greys out "Display over other apps" and "Usage access" for apps installed from
     * a file or browser until "Allow restricted settings" is chosen in App info. adb and Play
     * installs aren't affected.
     */
    private fun restrictedLikely(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return false
        val installer = runCatching { packageManager.getInstallSourceInfo(packageName).installingPackageName }.getOrNull()
        return installer != null && installer != "com.android.vending"
    }

    private fun openSetting(which: String) {
        val pkg = Uri.parse("package:$packageName")
        val appInfo = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkg)
        val intent = when (which) {
            "overlay" -> Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, pkg)
            "usage" -> Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS)
            "exactAlarm" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, pkg) else appInfo
            "fullScreen" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, pkg) else appInfo
            "notifications" -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            "dnd" -> Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS)
            "batterySettings" -> Intent(Intent.ACTION_POWER_USAGE_SUMMARY)
            else -> appInfo // "appInfo", "battery": App battery usage and "Allow restricted settings" live here
        }
        try {
            startActivity(intent)
        } catch (_: Exception) {
            runCatching { startActivity(appInfo) }
        }
    }

    private fun requestPermission(which: String, result: MethodChannel.Result) {
        val perm = when (which) {
            "phone" -> Manifest.permission.READ_PHONE_STATE
            "notifications" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) Manifest.permission.POST_NOTIFICATIONS else null
            else -> null
        }
        if (perm == null || granted(perm)) {
            if (perm == null) openSetting(which)
            result.success(perm != null)
            return
        }
        if (!shouldShowRequestPermissionRationale(perm) && pendingAskedBefore(which)) {
            // Denied twice already: Android won't show the prompt again, so go to the setting.
            openSetting(if (which == "notifications") "notifications" else "appInfo")
            result.success(false)
            return
        }
        pendingPermission?.success(false)
        pendingPermission = result
        requestPermissions(arrayOf(perm), PERMISSION_REQUEST)
    }

    private fun pendingAskedBefore(which: String): Boolean {
        val p = getSharedPreferences("flipclock_session", MODE_PRIVATE)
        val asked = p.getBoolean("asked_$which", false)
        p.edit().putBoolean("asked_$which", true).apply()
        return asked
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != PERMISSION_REQUEST) return
        pendingPermission?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        pendingPermission = null
    }

    companion object {
        private const val PERMISSION_REQUEST = 41
    }
}
