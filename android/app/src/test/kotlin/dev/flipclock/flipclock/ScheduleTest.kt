package dev.flipclock.flipclock

import java.time.LocalDate
import java.time.LocalDateTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class ScheduleTest {
    // 15 Dec 2026 is a Tuesday.
    private val tue = LocalDate.of(2026, 12, 15)
    private fun at(date: LocalDate, h: Int, m: Int = 0) = date.atTime(h, m)
    private fun weekly(id: String, days: Set<Int>, start: Int, end: Int, skip: LocalDate? = null) =
        StudySession(id, days = days, start = start, end = end, skip = skip)

    @Test fun nextStartAcrossDays() {
        val s = listOf(weekly("a", setOf(5), 18 * 60, 20 * 60)) // Fridays 18-20
        val n = Schedule.next(s, at(tue, 9))!!
        assertEquals(at(tue.plusDays(3), 18), n.start)
        assertEquals(at(tue.plusDays(3), 20), n.end)
    }

    @Test fun nextSkipsTheWindowNowIsIn() {
        val s = listOf(weekly("a", setOf(2, 3), 18 * 60, 20 * 60))
        assertEquals(at(tue.plusDays(1), 18), Schedule.next(s, at(tue, 19))!!.start)
    }

    @Test fun crossesMidnight() {
        val s = listOf(weekly("a", setOf(2), 22 * 60, 60)) // Tue 22:00 to Wed 01:00
        val w = Schedule.current(s, at(tue.plusDays(1), 0, 30))!!
        assertEquals(at(tue, 22), w.start)
        assertEquals(at(tue.plusDays(1), 1), w.end)
        assertNull(Schedule.current(s, at(tue.plusDays(1), 1)))
    }

    @Test fun insideAndEdges() {
        val s = listOf(weekly("a", setOf(2), 18 * 60, 20 * 60))
        assertNull(Schedule.current(s, at(tue, 17, 59)))
        assertNotNull(Schedule.current(s, at(tue, 18)))
        assertNull(Schedule.current(s, at(tue, 20))) // end is exclusive
    }

    @Test fun mergesOverlappingAndTouching() {
        val s = listOf(
            weekly("a", setOf(2), 18 * 60, 20 * 60),
            weekly("b", setOf(2), 20 * 60, 21 * 60), // touching
            weekly("c", setOf(2), 20 * 60 + 30, 22 * 60), // overlapping
        )
        val w = Schedule.current(s, at(tue, 19))!!
        assertEquals(at(tue, 18), w.start)
        assertEquals(at(tue, 22), w.end)
        assertEquals(1, Schedule.windows(s, tue, tue).size)
    }

    @Test fun capsAtEightHours() {
        val s = listOf(weekly("a", setOf(2), 8 * 60, 23 * 60))
        assertEquals(at(tue, 16), Schedule.current(s, at(tue, 9))!!.end)
        assertNull(Schedule.current(s, at(tue, 17)))
    }

    @Test fun skipNextOccurrence() {
        val s = listOf(weekly("a", setOf(2, 4), 18 * 60, 20 * 60, skip = tue))
        assertNull(Schedule.current(s, at(tue, 19)))
        assertEquals(at(tue.plusDays(2), 18), Schedule.next(s, at(tue, 9))!!.start)
    }

    @Test fun oneOffAndDisabled() {
        val once = StudySession("o", weekly = false, date = tue, start = 10 * 60, end = 11 * 60)
        assertNotNull(Schedule.current(listOf(once), at(tue, 10, 30)))
        assertNull(Schedule.current(listOf(once.copy(enabled = false)), at(tue, 10, 30)))
        assertNull(Schedule.next(listOf(once), at(tue, 12)))
    }

    @Test fun startOnBootInsideWindow() {
        // Phone was off at 18:00 and boots at 18:40: the boot path asks current() and starts at once.
        val s = listOf(weekly("a", setOf(2), 18 * 60, 20 * 60))
        assertEquals(at(tue, 20), Schedule.current(s, at(tue, 18, 40))!!.end)
    }

    @Test fun validation() {
        assertNotNull(Schedule.validate(weekly("a", setOf(2), 600, 600)))
        assertNotNull(Schedule.validate(weekly("a", emptySet(), 600, 660)))
        assertNotNull(Schedule.validate(StudySession("o", weekly = false, start = 600, end = 660)))
        assertNull(Schedule.validate(weekly("a", setOf(1), 600, 660)))
    }

    @Test fun runningSessionCanGrowButNotShrink() {
        val now = at(tue, 19)
        val end = at(tue, 20)
        val longer = listOf(weekly("a", setOf(2), 18 * 60, 21 * 60))
        val shorter = listOf(weekly("a", setOf(2), 18 * 60, 19 * 60 + 30))
        assertNull(Schedule.checkEdit(longer, now, end))
        assertEquals(Schedule.RUNNING_EDIT_ERROR, Schedule.checkEdit(shorter, now, end))
        assertEquals(Schedule.RUNNING_EDIT_ERROR, Schedule.checkEdit(emptyList(), now, end))
        assertEquals(Schedule.RUNNING_EDIT_ERROR, Schedule.checkEdit(listOf(longer[0].copy(enabled = false)), now, end))
        assertEquals(Schedule.RUNNING_EDIT_ERROR, Schedule.checkEdit(listOf(longer[0].copy(skip = tue)), now, end))
        assertNull(Schedule.checkEdit(emptyList(), now, null)) // nothing running: anything goes
    }
}
