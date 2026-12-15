package dev.flipclock.flipclock

import org.junit.Assert.assertEquals
import org.junit.Test

class SosTest {
    private val own = "dev.flipclock.flipclock"
    private val phone = setOf("com.google.android.dialer", "com.google.android.contacts", "com.android.server.telecom", own)

    @Test fun dialerKeepsThePauseGoing() =
        assertEquals(Sos.Step.EXTEND, Sos.step("com.google.android.dialer", own, phone))

    @Test fun contactsToPickWhoToCall() =
        assertEquals(Sos.Step.EXTEND, Sos.step("com.google.android.contacts", own, phone))

    @Test fun leavingTheDialerForAnotherAppEndsThePause() {
        assertEquals(Sos.Step.END, Sos.step("com.instagram.android", own, phone))
        assertEquals(Sos.Step.END, Sos.step("com.motorola.launcher3", own, phone)) // home screen
    }

    @Test fun backOnTheClockOrUnknownStaysPausedWithoutExtending() {
        assertEquals(Sos.Step.KEEP, Sos.step(own, own, phone))
        assertEquals(Sos.Step.KEEP, Sos.step(null, own, phone))
    }
}
