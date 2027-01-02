# Walks and push: the native plan (not built yet)

Status: section 1 (walks) is **built** on `virt-next` (Dec 2026), as planned here, and walk or run (the native map,
splits and kept routes, Dec 18, 2026) on `walk-or-run`; the page's contract for both is
`docs/walk-bridge.md` (where they differ, that file wins: `busy` and `stopped`/`quiet` were added there). Section 2
(Live Activity push) is still a plan. Push itself came first for Friends instead (Dec 18, 2026, `docs/push-2026-12.md`:
the entitlement, asc.py's capability step, the token sent to `push-token` with `{ token, env, build }`); a Live
Activity push would add to that, with its own token kinds. The APNs key is still Tyler's to make, for the server. Written Dec 2026 on `virt-next`, after the audit
(`docs/audit-2026-12.md`, section 7). Every addition below is additive: build 111 and the website's current pages keep
working, and saved data stays readable by the build before.

## 1. Walks (GPS distance, time, pace and steps, with the phone locked)

### What the user sees
A walk starts only from a tap on Training's page (never by itself, never from a notification). While it runs: the
Live Activity and Dynamic Island show time, distance and pace (the timer's own activity type, a new `kind`), the page
shows the same, and the lock screen buttons are Pause/Resume and Finish. The route leaves the phone only as
`docs/walk-send-map.md` says.

### Info.plist (project.yml, `Virt` target `info.properties`)
- `NSLocationWhenInUseUsageDescription` (as it is now, project.yml): "Virt uses your location only during a walk or run
  you start, to measure its distance and pace and draw your route on a map. Your route stays on this phone unless you
  send a walk to a friend with its map."
- `NSMotionUsageDescription`: "Virt counts your steps during a walk you start."
- No `NSLocationAlwaysAndWhenInUseUsageDescription`: a walk always starts in the foreground with When In Use, and
  keeps going locked through the background mode below (Apple's documented path for a user-started workout).
- `UIBackgroundModes`: `[audio, location]`.

### Entitlements
None for location or motion. (HealthKit is not part of this plan: adding it is a separate decision, with its own
entitlement, privacy strings and App Review questions.)

### The native side
- `CLLocationManager` with `activityType = .fitness`, `desiredAccuracy = kCLLocationAccuracyBest`,
  `distanceFilter = 5`, `allowsBackgroundLocationUpdates = true`, `showsBackgroundLocationIndicator = true`,
  `pausesLocationUpdatesAutomatically = false`; on iOS 17+ a `CLBackgroundActivitySession` held for the walk.
  Asked for When In Use at the first walk's start only.
- `CMPedometer.startUpdates(from: walkStart)` for steps (no background mode needed; it catches up on resume).
- VirtCore gets a `WalkBoard` (pure, Linux-tested like `TimerBoard`): fixes in, filtered (horizontal accuracy
  under 30 m, speed under 7 m/s, no jump faster than that), distance by Haversine, moving time with pauses taken out,
  pace over the last 200 m, and a 45-minute-style quiet rule (no fix and no button for 30 minutes ends it).
- The route: points kept in memory and in one file in Application Support, protection
  `completeUntilFirstUserAuthentication` (so it records while locked), deleted when the walk is saved or discarded
  (as planned here; since walk or run, Dec 18, 2026, a saved one's route is kept on the phone for its map).
  Never on the bridge, never in `today`, never in the Live Activity, never in a log.
- While `location` runs, the silent audio loop isn't needed for a walk (the keeper stays off unless a timer zero is
  coming).

### The bridge (website `docs/kinetic/bridge.md` would add these; all additive)
Page to app:
- `{ type: 'walk.start', id, title? }`: start measuring (asks for location the first time).
- `{ type: 'walk.pause', id }`, `{ type: 'walk.resume', id }`.
- `{ type: 'walk.stop', id, keep: true | false }`: stop; `keep: false` discards.

App to page (a `kinetic:walk` CustomEvent on `window`, `detail` below), about once a second while the page is
awake, and once on every pause, resume, stop and each time the page loads mid-walk:
- `{ id, state: 'running' | 'paused' | 'stopped' | 'denied', startedAt, movingSeconds, meters, paceSecPerKm?,
  steps?, accuracy: 'good' | 'weak' | 'none' }`. Numbers only. `denied` when location is off for Virt (the page
  offers the way to Settings: `{ type: 'openLocationSettings' }`, a new AppRequest).
- On stop with `keep: true`: the same object with `state: 'stopped'` is the summary the page saves. No coordinates.

`window.kineticApp.walks = true` tells the page this build can measure walks (an older build never sets it, so the
page hides the button there).

Lock screen: `TimerCommand` gains nothing; the walk's own `WalkCommandIntent` (`LiveActivityIntent`,
`AudioPlaybackIntent` is not needed) with `pause`, `resume`, `stop`, handed to the page as
`kinetic:command` `{ command: 'walk.pause' }` etc., and applied to the `WalkBoard` at once.

### App Privacy and review
- If only distance, time, pace and steps leave the phone (with the workout, as today), Location stays "not
  collected". Fitness is already declared for workouts. Any route upload changes that to Precise Location: not part
  of this plan. **It has changed since (Jan 1, 2027):** a walk sent to a friend with its map sends its route
  (`docs/walk-send-map.md`), so Precise Location is declared in the app's privacy manifest, and App Store Connect's answer
  has to match before a build with it goes out (Tyler's to add).
- `PrivacyInfo.xcprivacy`: no new required-reason API.
- Review notes: "Walks start only from the user's tap and show the blue location indicator while running; the route
  stays on the device unless the user sends a walk to a friend with its map."
- `WKAppBoundDomains` has room now (five of ten since Dec 2026), if virtstrength.com needs adding.

## 2. Push (Live Activity push and, later, reminders)

### Why
Starts and updates a Live Activity with Virt in the background (iOS 17.2 push-to-start), which closes the last of
audit H2, and lets the server end an activity a page left behind.

### Entitlements and setup
- `aps-environment: production` in `App/Virt.entitlements` (project.yml `entitlements.properties`).
- `scripts/asc.py ready`: turn on Push Notifications for `com.tyleralocke.virt`; the App Store profiles regenerate.
- An APNs auth key (.p8) for the server, in the website's secrets only (never in this repo, an issue or a log).
- No `remote-notification` background mode unless silent pushes are wanted (not in this plan).

### The native side
- `Activity.request(..., pushType: .token)` (today `nil`, `Engine.swift`), watch `pushTokenUpdates`, and on iOS 17.2+
  `Activity<VirtTimerAttributes>.pushToStartTokenUpdates`. Tokens go to the server with the session (Bearer), at
  `POST https://app.virtstrength.com/live/train/push-token` `{ kind: 'activity' | 'start', token, build }` (Virt's own
  address since build 120; this note first named train.time2play.live).
- The `ContentState` stays `TimerDisplay` (its JSON is what the server sends); the saved-data rule applies to it.

### The bridge
None new: the page keeps posting `timer.*`; the server learns of a workout through its own API.

### App Privacy and review
- A push token tied to the account: not one of Apple's data types; say so in the privacy policy.
- Never required to use the app; no marketing pushes (4.5.4).

## Decisions for the lead
1. Walks: When In Use plus the `location` background mode (this plan) rather than Always.
2. HealthKit stays out of this batch.
3. Push: Live Activity push only first; reminder pushes stay local notifications.
