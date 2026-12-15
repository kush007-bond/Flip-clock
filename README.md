# flipclock

A flip clock with a Pomodoro timer, for Android.

## Study sessions

Set study hours under Settings → Study hours. When one starts, the app opens on its own (even from the lock screen),
starts the clock or a running Pomodoro, and comes back to the front within about a second if you leave it.
It ends by itself at the end time.

- Calls: phone and app calls (WhatsApp and the like) still ring and can be answered. The app steps aside for the whole call
  and comes back 2 seconds after it ends. Outgoing calls are blocked during a session, except emergency calls through the
  SOS button (opens the dialer with 112; the guard stays off while the phone app is in use, and leaving it for any other app brings the clock straight back).
- Do Not Disturb turns on for the session (calls from anyone still ring) and goes back to your own setting afterwards.
- Leaving early: hold for 5 seconds, type the sentence shown, then wait 30 seconds. Each early exit is logged.
- Sessions longer than 8 hours are cut at 8 hours. Overlapping sessions merge into one. A running session can be made
  longer but not shorter.
- Alarms are set again after a restart, a time or time zone change, and an app update.

Setup needs a few permissions the app asks for: notifications, display over other apps, usage access (to see when
another app is in front), phone state (to notice calls), full-screen alerts, and leaving battery optimisation off.
On a sideloaded install Android may block usage access and display over other apps at first: open App info, ⋮,
Allow restricted settings, then grant them.

This is a focus guard, not a lock: Android does not let an ordinary app stop someone who really wants to leave
(for example by force-stopping it in Settings).
