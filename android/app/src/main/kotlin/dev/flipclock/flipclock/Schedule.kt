package dev.flipclock.flipclock

import java.time.Duration
import java.time.LocalDate
import java.time.LocalDateTime

/**
 * One block of study hours. Times are minutes since midnight, local wall clock.
 * End before start means the block crosses midnight (22:00 to 01:00).
 */
data class StudySession(
    val id: String,
    val label: String = "",
    val weekly: Boolean = true,
    val days: Set<Int> = emptySet(), // 1 = Monday .. 7 = Sunday (java.time DayOfWeek values)
    val date: LocalDate? = null, // only for one-off sessions
    val start: Int,
    val end: Int,
    val opensOn: String = "pomodoro", // "pomodoro" or "clock"
    val enabled: Boolean = true,
    val skip: LocalDate? = null, // weekly only: the start date of one occurrence to skip
)

/** A concrete stretch of time the session lock is on. `end` is exclusive. */
data class Window(val start: LocalDateTime, val end: LocalDateTime, val opensOn: String, val label: String)

/** All schedule maths, shared by the alarm, boot and service code. Pure, so it is unit tested on the JVM. */
object Schedule {
    /** Hard cap per session, so a typo can't lock the phone for a day. */
    val MAX: Duration = Duration.ofHours(8)

    const val RUNNING_EDIT_ERROR = "This session is running. You can make it longer, but not shorter or deleted, until it ends."

    fun validate(s: StudySession): String? = when {
        s.start !in 0 until 1440 || s.end !in 0 until 1440 -> "Times must be within one day."
        s.start == s.end -> "Start and end can't be the same time."
        s.weekly && s.days.isEmpty() -> "Pick at least one day."
        s.weekly && s.days.any { it !in 1..7 } -> "Unknown day."
        !s.weekly && s.date == null -> "Pick a date."
        s.opensOn != "pomodoro" && s.opensOn != "clock" -> "Unknown opening page."
        else -> null
    }

    /** Length of one occurrence, capped at [MAX]. */
    fun length(s: StudySession): Duration = Duration.ofMinutes(((s.end - s.start + 1440) % 1440).toLong()).coerceAtMost(MAX)

    /** Occurrences of one session that start on a date in [from, to]. */
    fun occurrences(s: StudySession, from: LocalDate, to: LocalDate): List<Window> {
        if (!s.enabled || validate(s) != null) return emptyList()
        val dates = if (s.weekly) {
            generateSequence(from) { it.plusDays(1) }.takeWhile { !it.isAfter(to) }
                .filter { it.dayOfWeek.value in s.days && it != s.skip }.toList()
        } else {
            listOfNotNull(s.date?.takeIf { !it.isBefore(from) && !it.isAfter(to) })
        }
        return dates.map {
            val start = it.atStartOfDay().plusMinutes(s.start.toLong())
            Window(start, start.plus(length(s)), s.opensOn, s.label)
        }
    }

    /** Every occurrence starting in [from, to], with overlapping or touching ones merged into one. */
    fun windows(sessions: List<StudySession>, from: LocalDate, to: LocalDate): List<Window> {
        val all = sessions.flatMap { occurrences(it, from, to) }.sortedBy { it.start }
        val out = mutableListOf<Window>()
        for (w in all) {
            val last = out.lastOrNull()
            if (last != null && !w.start.isAfter(last.end)) {
                if (w.end.isAfter(last.end)) out[out.size - 1] = last.copy(end = w.end)
            } else {
                out += w
            }
        }
        return out
    }

    // Merged chains can start a couple of days back (e.g. two 8h blocks across midnight), so look back 2 days.
    private fun around(sessions: List<StudySession>, now: LocalDateTime) =
        windows(sessions, now.toLocalDate().minusDays(2), now.toLocalDate().plusDays(8))

    /** The window that contains [now], if any. */
    fun current(sessions: List<StudySession>, now: LocalDateTime): Window? =
        around(sessions, now).firstOrNull { !now.isBefore(it.start) && now.isBefore(it.end) }

    /** The first window that starts after [now] (never the one [now] is inside). */
    fun next(sessions: List<StudySession>, now: LocalDateTime): Window? =
        around(sessions, now).firstOrNull { it.start.isAfter(now) }

    /**
     * Checks a new list of sessions against a running session that ends at [activeEnd].
     * Returns an error, or null when the edit is allowed. A running session can be made longer,
     * never shorter or removed, so editing can't be used to escape it.
     */
    fun checkEdit(newList: List<StudySession>, now: LocalDateTime, activeEnd: LocalDateTime?): String? {
        newList.forEach { s -> validate(s)?.let { return it } }
        if (activeEnd == null || !now.isBefore(activeEnd)) return null
        val cur = current(newList, now) ?: return RUNNING_EDIT_ERROR
        return if (cur.end.isBefore(activeEnd)) RUNNING_EDIT_ERROR else null
    }
}
