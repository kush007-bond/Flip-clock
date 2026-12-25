package dev.flipclock.flipclock

/**
 * What the focus guard does during an SOS pause. The pause is for the phone app only: the clock
 * stays out of the way while the dialer (or contacts, to pick who to call) is in front, and a call
 * that starts is already left alone by the call check. Leaving the phone app for anything else
 * (home screen, recents, another app) ends the pause, so SOS can't be used to get out of a session.
 */
object Sos {
    enum class Step {
        /** Phone app in front: stay paused, and keep the pause going while it is used. */
        EXTEND,
        /** The clock itself, or the app in front can't be told: stay paused, don't extend. */
        KEEP,
        /** Another app: the pause is over and the clock comes back. */
        END,
    }

    fun step(top: String?, own: String, phoneApps: Set<String>): Step = when {
        top == null || top == own -> Step.KEEP
        top in phoneApps -> Step.EXTEND
        else -> Step.END
    }
}
