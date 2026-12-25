package dev.flipclock.flipclock

import android.content.Context
import java.time.LocalDate
import org.json.JSONArray
import org.json.JSONObject

/**
 * Session state that must survive the process: the study hours list, the running session,
 * the saved Do Not Disturb state and the session log. Kept natively (not in Flutter) so the
 * alarm, boot and service code can read it before Flutter starts. Writes use commit() because
 * the process may be killed right after.
 */
class Store(context: Context) {
    private val p = context.applicationContext.getSharedPreferences("flipclock_session", Context.MODE_PRIVATE)

    var sessions: List<StudySession>
        get() = runCatching {
            val a = JSONArray(p.getString("sessions", "[]"))
            (0 until a.length()).map { fromJson(a.getJSONObject(it)) }
        }.getOrDefault(emptyList())
        set(v) {
            p.edit().putString("sessions", JSONArray(v.map(::toJson)).toString()).commit()
        }

    /** Epoch millis of the running session; 0 when none is running. */
    val activeStart get() = p.getLong("activeStart", 0)
    val activeEnd get() = p.getLong("activeEnd", 0)
    val activeOpensOn get() = p.getString("activeOpensOn", "pomodoro")!!
    val activeLabel get() = p.getString("activeLabel", "")!!
    val isActive get() = activeEnd > 0

    fun setActive(start: Long, end: Long, opensOn: String, label: String) {
        p.edit().putLong("activeStart", start).putLong("activeEnd", end)
            .putString("activeOpensOn", opensOn).putString("activeLabel", label).commit()
    }

    fun extendActive(end: Long) {
        p.edit().putLong("activeEnd", end).commit()
    }

    fun clearActive() {
        p.edit().remove("activeStart").remove("activeEnd").remove("activeOpensOn").remove("activeLabel")
            .remove("guardPausedUntil").commit()
    }

    /** Do Not Disturb during sessions (decision 6, default on). */
    var dnd: Boolean
        get() = p.getBoolean("dnd", true)
        set(v) {
            p.edit().putBoolean("dnd", v).commit()
        }

    /** The DND state from before the session, restored at the end. */
    var dndSaved: String?
        get() = p.getString("dndSaved", null)
        set(v) {
            p.edit().putString("dndSaved", v).commit()
        }

    /** The guard is off until this time (SOS button). */
    var guardPausedUntil: Long
        get() = p.getLong("guardPausedUntil", 0)
        set(v) {
            p.edit().putLong("guardPausedUntil", v).commit()
        }

    val log: List<String>
        get() = runCatching {
            val a = JSONArray(p.getString("log", "[]"))
            (0 until a.length()).map { a.getString(it) }
        }.getOrDefault(emptyList())

    fun addLog(line: String) {
        p.edit().putString("log", JSONArray((listOf(line) + log).take(50)).toString()).commit()
    }

    companion object {
        fun toJson(s: StudySession) = JSONObject().apply {
            put("id", s.id)
            put("label", s.label)
            put("weekly", s.weekly)
            put("days", JSONArray(s.days.sorted()))
            put("date", s.date?.toString() ?: JSONObject.NULL)
            put("start", s.start)
            put("end", s.end)
            put("opensOn", s.opensOn)
            put("enabled", s.enabled)
            put("skip", s.skip?.toString() ?: JSONObject.NULL)
        }

        fun fromJson(o: JSONObject): StudySession {
            val days = o.optJSONArray("days") ?: JSONArray()
            return StudySession(
                id = o.getString("id"),
                label = o.optString("label", ""),
                weekly = o.optBoolean("weekly", true),
                days = (0 until days.length()).map { days.getInt(it) }.toSet(),
                date = o.optDate("date"),
                start = o.getInt("start"),
                end = o.getInt("end"),
                opensOn = o.optString("opensOn", "pomodoro"),
                enabled = o.optBoolean("enabled", true),
                skip = o.optDate("skip"),
            )
        }

        private fun JSONObject.optDate(key: String): LocalDate? =
            if (isNull(key)) null else runCatching { LocalDate.parse(getString(key)) }.getOrNull()

        /** Platform-channel map (Dart side: StudySession.toMap). */
        fun toMap(s: StudySession): Map<String, Any?> = mapOf(
            "id" to s.id, "label" to s.label, "weekly" to s.weekly, "days" to s.days.sorted(),
            "date" to s.date?.toString(), "start" to s.start, "end" to s.end,
            "opensOn" to s.opensOn, "enabled" to s.enabled, "skip" to s.skip?.toString(),
        )

        fun fromMap(m: Map<*, *>): StudySession = StudySession(
            id = m["id"] as String,
            label = m["label"] as? String ?: "",
            weekly = m["weekly"] as? Boolean ?: true,
            days = (m["days"] as? List<*>)?.map { (it as Number).toInt() }?.toSet() ?: emptySet(),
            date = (m["date"] as? String)?.let(LocalDate::parse),
            start = (m["start"] as Number).toInt(),
            end = (m["end"] as Number).toInt(),
            opensOn = m["opensOn"] as? String ?: "pomodoro",
            enabled = m["enabled"] as? Boolean ?: true,
            skip = (m["skip"] as? String)?.let(LocalDate::parse),
        )
    }
}
