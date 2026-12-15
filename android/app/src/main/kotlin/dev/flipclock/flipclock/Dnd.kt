package dev.flipclock.flipclock

import android.app.NotificationManager
import android.app.NotificationManager.Policy
import android.content.Context
import android.os.Build

/** Do Not Disturb during sessions: calls from anyone ring, everything else is silenced. */
object Dnd {
    fun granted(ctx: Context) = ctx.getSystemService(NotificationManager::class.java).isNotificationPolicyAccessGranted

    fun apply(ctx: Context, store: Store) {
        if (!store.dnd || store.dndSaved != null || !granted(ctx)) return
        val nm = ctx.getSystemService(NotificationManager::class.java)
        runCatching {
            val p = nm.notificationPolicy
            store.dndSaved = listOf(nm.currentInterruptionFilter, p.priorityCategories, p.priorityCallSenders, p.priorityMessageSenders, p.suppressedVisualEffects).joinToString(",")
            var cats = Policy.PRIORITY_CATEGORY_CALLS or Policy.PRIORITY_CATEGORY_REPEAT_CALLERS
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) cats = cats or Policy.PRIORITY_CATEGORY_ALARMS
            nm.notificationPolicy = Policy(cats, Policy.PRIORITY_SENDERS_ANY, Policy.PRIORITY_SENDERS_ANY)
            nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_PRIORITY)
        }
    }

    fun restore(ctx: Context, store: Store) {
        val saved = store.dndSaved ?: return
        store.dndSaved = null
        if (!granted(ctx)) return
        val v = saved.split(",").mapNotNull { it.toIntOrNull() }
        if (v.size != 5) return
        val nm = ctx.getSystemService(NotificationManager::class.java)
        runCatching {
            nm.notificationPolicy = Policy(v[1], v[2], v[3], v[4])
            nm.setInterruptionFilter(v[0])
        }
    }
}
