# Walks: the bridge contract (Virt app ↔ Training's page)

For the website builder: everything the page needs to add walks, from this file alone. Built in virt-app on
`virt-next` (Dec 2026). The app's side: `Core/Sources/VirtCore/WalkBoard.swift` (rules, tested on Linux),
`App/Walks.swift` (sensors, the file on the phone), `App/Engine.swift` (the "Walks" section). Everything here is
additive: an older Virt never sets `kineticApp.walks`, so the page hides walks there; an older page never sends
`walk.*`, and nothing else changes for it.

## Units and privacy
- Distances in **meters**, times in **seconds** (whole numbers), moments in **epoch milliseconds**, pace in **seconds
  per kilometer**. The page formats them (km or miles, as it likes). Virt's own Live Activity formats its own copy
  (miles where the phone uses US units).
- **The route never leaves the phone.** No coordinates are ever sent to the page, in any message, ever. The page gets
  numbers only. The route is kept in one file on the phone while the walk runs and deleted when it's saved or
  discarded.
- No HealthKit: Virt doesn't read or write Apple Health.

## Does this Virt do walks?
Before the page's scripts run, every load: `window.kineticApp.walks === true`. Absent (older builds, the website in
Safari): no walk button.

## Page → app (post to `window.webkit.messageHandlers.kinetic`, like every other message)
Only Training's own page is heard: the main frame, on the door's origin (app.virtstrength.com over https since build
120, train.time2play.live before it, or the bundle's `virt-app://train`). Anything from an embedded frame or another site is dropped.

| Message | Fields | What Virt does |
|---|---|---|
| `{ type: 'walk.start', id, title? }` | `id`: a string, 1 to 200 characters, unique per walk (the page makes it, e.g. `'walk:' + Date.now()`). `title`: optional, cut to 120 characters ("Evening walk"; default "Walk") | Starts measuring. The first time, iOS asks for location (While Using the App). Answers with `kinetic:walk` at once (`running`, `busy` or `denied`; see below). A start while a walk is already going is ignored, and Virt answers with that walk's own event (its `id`, which may differ from the one sent) |
| `{ type: 'walk.pause', id }` | the walk's `id` | Pauses: no time and no distance count until resume. Ignored for another id |
| `{ type: 'walk.resume', id }` | the walk's `id` | Resumes. The first fix after a resume starts the distance again: nothing is counted across the pause |
| `{ type: 'walk.stop', id, keep }` | `keep`: `true` (save) or `false` (discard). Left out: `true` | Stops, sends the last `kinetic:walk` (`state: 'stopped'`, the summary to save), then stops the sensors and deletes the route from the phone. Virt keeps nothing after this; the page saves the summary to the account if `keep` |
| `{ type: 'openLocationSettings' }` | none | Opens iOS Settings at Virt's page (where Location is), for the `denied` state |

A malformed message (no `id`, an `id` over 200 characters, an unknown `walk.*` type) is ignored. While a walk is
going, the page's `workout.start` and `timer.start` are ignored (see "A walk and a workout").

## App → page: `kinetic:walk`
`window.dispatchEvent(new CustomEvent('kinetic:walk', { detail }))`, with `detail`:

```js
{
  id: 'walk:1795021200000',   // the walk's id (for busy and denied: the id the page sent)
  state: 'running',           // 'running' | 'paused' | 'stopped' | 'denied' | 'busy'
  startedAt: 1795021200000,   // epoch ms
  movingSeconds: 1500,        // whole seconds, pauses left out
  meters: 2104,               // whole meters
  paceSecPerKm: 714,          // optional: left out until 200 m are walked, or when it isn't a walking pace (2:00 to 60:00 per km)
  steps: 2840,                // optional: left out where the phone can't count steps, or before the first count
  accuracy: 'good',           // 'good' (a fix in the last 15 s, 20 m or better) | 'weak' | 'none' (no fix for a minute)
  reason: 'quiet'             // optional, see the states
}
```
Keys left out mean "not known". Treat any extra key as unknown and ignore it.

**When it comes:**
- At once after every `walk.*` message and every lock-screen button.
- About once a second while a walk is going **and Virt is on the screen** (in the background the page is asleep; it
  isn't sent anything then).
- Each time Training loads while a walk exists (**a walk found running at page load**): right after the page is up
  (its first message, or about a second after it loads). The page should show the walk screen from that event alone:
  everything it needs is in it. Its `id` may be one the page doesn't remember (a reinstall of the page's storage):
  carry on with that id.
- Not timed otherwise: a page that reloads its UI can wait for the next one.

**States:**
- `running`, `paused`: as named.
- `stopped`: the walk is over. With no `reason`: the page asked (`walk.stop`) or the lock screen's Finish was
  pressed. With `reason: 'quiet'`: no location fix and no button for 30 minutes, so Virt ended it. In both cases the
  numbers are the final summary. **After a lock-screen Finish, Virt keeps the stopped walk until the page sends
  `walk.stop` for it** (up to 30 minutes; then it's dropped), so a page that was asleep still gets the summary when it
  loads. The page saves it (or discards it) and sends `walk.stop` with `keep`.
- `denied`: location is off for Virt (refused at the first ask, or turned off in Settings during the walk). With
  `reason: 'location'`. If it happened mid-walk, the numbers are what was measured, and the walk is over (the page
  may save that). Offer "Turn on Location" → `{ type: 'openLocationSettings' }`. Nothing is measured until the person
  starts a new walk after turning it on.
- `busy`: a walk can't start because a workout is live (`reason: 'workout'`). Nothing started; numbers are zero.

## App → page: lock-screen buttons (`kinetic:command`)
The Live Activity and Dynamic Island have Pause or Resume, and Finish. Virt applies them at once (the board and the
lock screen), then tells the page, with the moment it was pressed:

`{ detail: { command: 'walk.pause' | 'walk.resume' | 'walk.stop', at: <epoch ms> } }`

The page should update its own screen to match; it doesn't need to send `walk.pause` / `walk.resume` back (it may:
they're harmless). For `walk.stop` it saves the summary from the next `kinetic:walk` and sends `walk.stop` with
`keep`. Today's `commandOf` ignores these (they aren't in `COMMANDS`); a `walkCommandOf` alongside it is the addition.

## A walk and a workout
Never at once (VirtCore's `WalkRule`): the simplest rule that keeps one Live Activity, the sound keeper and the
screen-awake rule simple.
- `walk.start` during a live workout (the page's `live: true` on `today`, or Virt's own 45-minute rule): `busy`.
- During a walk: the page's `workout.start` and `timer.start`, and Siri's or a quick action's rest, are ignored. The
  page should hide Start workout while a walk is going (and offer "Finish the walk first").

## Measuring (for the page's copy)
- Location: best accuracy, fitness activity, a 5 m distance filter, While Using the App with the blue indicator
  while locked. Fixes worse than 30 m, out of order, or implying more than 7 m/s are dropped; moves inside the
  fix's own accuracy circle aren't counted until they add up (standing still adds nothing). After a gap (a tunnel),
  the straight line counts if it's a walking speed.
- Steps: the phone's pedometer, counted from the walk's start.
- Caps: 200 km, 12 hours, 300,000 steps.

## Saved on the phone
`Application Support/Walks/current.json` (the board and the route, file protection "until first unlock"), while the
walk runs only. iOS may end Virt mid-walk and launch it again: the walk carries on from the file. A file that can't be
a walk any more (finished, over 12 hours old, damaged) is deleted at launch.
