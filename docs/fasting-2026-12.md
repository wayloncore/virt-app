# Fasting: notifications and a widget (Dec 15, 2026)

Tyler's call (Dec 15): fasting gets notifications and a widget. Notifications stay off until the person turns them on
in the page. Intermittent fasting: one when a fast starts, one when it ends. A single fast: one at the end, plus
check-ins at 24, 36, 48 and 72 hours on a long one. The widget shows the time left counting down and the end time while
fasting, and the next fast's start between fasts. No Live Activity for fasting: iOS ends a Live Activity after 8
hours. No change to the rest timer.

The page decides which notifications there are and writes every word in them; Virt only schedules what the page lists.
The rules are VirtCore's `Fasting.swift` (tested on Linux in `FastingTests`, the limits in `SafetyTests`); the app's side
is `App/Fasting.swift` (`FastingHub`), the widget `Widget/FastingWidget.swift` with its views in
`Shared/FastingViews.swift`.

## The contract (additive)
1. **Capability.** Before the page's scripts, every load, every door: `window.kineticApp.fasting = true`. Absent (older
   builds, Safari): the page shows no notification switch.
2. **The page posts** on the `kinetic` handler, from Training's own main frame on the door's origin (the rule every
   message follows), on load and whenever fasting changes:
   `{ type: 'fasting', now: { start, end } | null, next: { start, end } | null, alerts: [ { id, at, title, body } ] }`,
   moments in epoch milliseconds.
   - `alerts` is every notification the phone should have pending. Virt replaces all of its pending fasting
     notifications with it each time; an empty list clears them. The same id sent again is the same notification.
   - Limits (`Limits.swift`): a number that isn't finite or is out of range anywhere, a fast whose end isn't after its
     start or that's longer than 73 hours, or no `alerts` list makes the whole message invalid, and it's ignored (the
     last good one stays). Only the first 40 alerts are read. An alert with a bad id (1 to 40 of `A-Za-z0-9:_-`), no
     time, an id already listed, or neither a title nor a body is dropped. Titles are cut to 60 characters and bodies to
     120. An alert in the past, or more than 8 days ahead, is dropped.
3. **Turning notifications on:** the page posts `{ type: 'fastingAlertsAsk' }`. iOS asks for permission only if it
   never has (the same options as the reminders' "Remind me": alert and sound), then the page hears `kinetic:prefs` with
   `notifications: 'on' | 'off'`, as it always has. The way to Settings stays `openNotificationSettings`. Virt never
   asks anywhere else for fasting.

## What Virt does
- **Notifications:** `virt.fasting.<id>`, category and thread `virt.fasting` (no buttons), a plain alert with iOS's
  default sound and the page's words only, at the exact moment (a time-interval trigger, so a time zone change on the
  way doesn't move it). Nothing is scheduled while iOS has notifications off or has never asked. The reminders'
  notifications (`virt.reminder.`) are never touched, and the reminders' clean-up never touches fasting's. Changes run
  one at a time, so two messages close together never leave the first one's notifications behind. While Virt is open a
  fasting alert still shows as a banner (only the timer's and the reminders' are held back then).
- **iOS's limit:** iOS keeps 64 pending notifications per app. Fasting's 40 and the reminders' 8 at most fit (the workout
  timer schedules none since Nov 27).
- **The kept copy:** the last message, in the shared keychain (`fasting`, its own item beside `today`, "after first
  unlock, this phone only", moved to that class at launch if not: `LockedRead`). The build before never reads it.
- **Cleared:** a sign-out, a delete, or a session that ran out (`AccountPlan.Leave.clearsFasting`), and opening a guest:
  pending and delivered fasting notifications and the widget's copy go. When the same person is asked to sign in again
  they stay (the fast is still going and the page still has it). A guest's own `fasting` and `fastingAlertsAsk` are
  ignored.
- **The widget** (Home Screen small; Lock Screen circular, rectangular, inline): while a fast is going, "Fasting", the
  time left counted down by the system's own timer text, a gold bar, and "ends 8:30 AM" ("ends Tue 8:30 AM" when it
  isn't today, "ends Dec 22, 8:30 AM" past six days); between fasts, "Next fast" and its start; nothing known, a quiet
  "No fast running". Its timeline has an entry at each start and end still ahead and at each midnight before the last
  one (where "Tue" becomes today), at most 8 days out, so it flips with Virt closed; the app asks it to draw again when a
  message changes the fasts. A tap opens Virt to Today (a workout going is never left).
- **Privacy:** the widget and notifications show only times and the page's fixed words. Nothing leaves the phone. No
  new required-reason API is used (the keychain, UserNotifications and WidgetKit aren't on Apple's list; UserDefaults was
  already declared, CA92.1), so the privacy manifests are unchanged, and so are the App Privacy answers.

## How the contract was read (decisions to confirm)
- **`next` once its start has come counts as fasting** until its end: a scheduled fast starts by itself (Tyler, Dec 14),
  so at `next.start` the widget flips to "Fasting" with `next`'s end, not to "No fast running". After that end, with no
  new message, it shows "No fast running" until the page sends the following fast.
- **"end must be after start, a fast no longer than 73 hours"** makes the whole message invalid (like a number out of
  range), rather than dropping that fast: a buggy fast never clears the widget or the notifications.
- **`alerts` missing or not a list** makes the whole message invalid (an empty list is the way to clear); `now` or
  `next` missing reads as null.
- **An alert with no words at all** is dropped (Virt writes none of its own). An alert whose `at` isn't a number, or is
  missing, drops that alert; one that's a number out of range makes the whole message invalid (the contract's rule 1).
- **Two alerts with the same id** in one message: the first is kept.
- **The 40** are the first 40 as listed (the page sends them soonest first); the 41st never takes a dropped one's place.

## Checked and not checked
- Checked: VirtCore's tests on Linux (core.yml), the message, the limits, the plan, the widget's words and timeline,
  and the app's wiring read from its sources.
- Not checked: nothing here was compiled for iOS or run (no Mac run was started: Tyler's call, one per finished piece).
  A Mac run proves it builds (the app and the widget extension), the UI tests (`testFastingAlertsFollowThePagesList`,
  `testSigningOutClearsFasting`, the widget gallery's Fasting page) and the screenshots. A phone proves the
  notifications arrive on time with Virt closed, the widget flips at a fast's start and end and at midnight, and the
  timer text and bar keep counting on the Lock Screen. The UI tests can't put the simulator in "notifications denied";
  that state is covered by VirtCore's rule (`pending` is empty unless allowed).

## Rollback
Everything is additive. The build before reads `fasting` and `fastingAlertsAsk` as unknown messages and never reads the
`fasting` item; fasting notifications it finds pending still arrive (their words are the page's), and its sign-out
leaves them. One thing for the page: builds up to 120 count any unknown message as a sign of an open workout (it keeps
the 45-minute rule going), so the page should post `fasting` and `fastingAlertsAsk` only when `kineticApp.fasting` is
true, and hide the switch otherwise.
