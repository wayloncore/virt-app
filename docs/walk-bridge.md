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
- **The route leaves the phone only when the person sends a walk to a friend with its map**
  (Jan 1, 2027; `docs/walk-send-map.md`: the app sends it, never the page). No coordinates are ever sent to the page, in any message, ever. The page gets
  numbers only. The route is kept in one file on the phone while the walk runs; since walk or run (Dec 18, 2026, below)
  a walk-or-run page's route is then kept on the phone for its map, after Save walk, and the page gets a picture it can
  show but not read.
- **The map's tiles come from Apple.** To draw a map (the live map, the full-screen map, the route's picture), MapKit
  asks Apple's map service for the area on screen, as every app with an Apple map does. Virt sends Apple nothing else,
  and the route itself never goes to Apple.
- No HealthKit: Virt doesn't read or write Apple Health.

## Does this Virt do walks?
Before the page's scripts run, every load: `window.kineticApp.walks === true`. Absent (older builds, the website in
Safari): no walk button.

## Page → app (post to `window.webkit.messageHandlers.kinetic`, like every other message)
Only Training's own page is heard: the main frame, on the door's origin (app.virtstrength.com over https since build
120, train.time2play.live before it, or the bundle's `virt-app://train`). Anything from an embedded frame or another site is dropped.

| Message | Fields | What Virt does |
|---|---|---|
| `{ type: 'walk.start', id, title? }` | `id`: a string, 1 to 200 characters, unique per walk (the page makes it, e.g. `'walk:' + Date.now()`). `title`: optional, cut to 120 characters ("Evening walk"; default "Walk") | Starts measuring. Answers with `kinetic:walk` at once (`running`, `busy` or `denied`; see below), except the first time, when iOS asks for location (While Using the App): then nothing starts and nothing is sent until iOS answers (Dec 19, 2026; the page's "starting" state just waits, with no timeout), and the answer is `running` with the walk's time counting from the answer (Allow, or Allow Once) or the 0-second `denied` (Don't Allow, or the question gone with no answer once Virt is back in front for 2 seconds). No new message or field. A start while a walk is already going is ignored, and Virt answers with that walk's own event (its `id`, which may differ from the one sent) |
| `{ type: 'walk.pause', id }` | the walk's `id` | Pauses: no time and no distance count until resume. Ignored for another id |
| `{ type: 'walk.resume', id }` | the walk's `id` | Resumes. The first fix after a resume starts the distance again: nothing is counted across the pause |
| `{ type: 'walk.stop', id, keep }` | `keep`: `true` (save) or `false` (discard). Left out: `true` | Stops, sends the last `kinetic:walk` (`state: 'stopped'`, the summary to save), then stops the sensors and deletes the route from the phone. Virt keeps nothing after this; the page saves the summary to the account if `keep`. (A walk or run, started with `unit`: a `keep: true` for a walk still going is only its Finish, and the walk then waits for `walk.keep` or `walk.discard`; see "Finishing") |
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
  precise: false,             // optional (Dec 18): only while Precise Location is off for Virt; distance can't count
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
  numbers are the final summary. **After a lock-screen Finish, or an end of its own (`quiet`, `denied`), Virt keeps the
  stopped walk until the page sends `walk.stop` for it** (up to 24 hours since Dec 31, 2026, through a relaunch too; then it's dropped. Builds up to 125:
  30 minutes, and gone at a relaunch), so a page that was asleep still gets the summary when it loads or Virt comes
  forward. The page saves it (or discards it) and sends `walk.stop` with `keep`. **A `walk.start` while one is waiting
  starts nothing:** Virt answers with the waiting walk (its own `id`, `stopped` or `finished`), so the page shows its
  summary to save or discard first.
- `denied`: location is off for Virt (refused at the first ask, or turned off in Settings during the walk). With
  `reason: 'location'`. If it happened mid-walk, the numbers are what was measured, and the walk is over (the page
  may save that; it waits for the answer as a finished walk does, and says `denied` each time). Offer "Turn on Location" → `{ type: 'openLocationSettings' }`. Nothing is measured until the person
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
One clock at a time (VirtCore's `WalkRule`), so there's one Live Activity and one screen-awake rule.
- `walk.start` while a countdown runs **or is paused**: `busy` (`reason: 'workout'`). With a workout open and no
  countdown, the walk starts as a part of it (Dec 18).
- During a walk: the page's `workout.start`, `timer.start` and `timer.resume`, Siri's or a quick action's rest, and
  every timer button (the Live Activity's, Control Center's Log set) are ignored. The walk's own Pause, Resume and
  Finish are the only buttons.

## Measuring (for the page's copy)
Accuracy first (Tyler, Dec 18). Location: best accuracy, fitness activity, **no distance filter** (every fix, with
iOS's Doppler speed and course), GPS turned down while paused (Dec 29, for the battery), While Using the App with the blue indicator while locked. Five plain rules
(VirtCore's `WalkBoard.add`, `WalkFilter`):
1. A fix worse than 30 m is dropped.
2. A fix that would mean moving faster than 7 m/s beyond both fixes' accuracy is dropped as a jump; after 2 minutes
   with no fix, or 5 jumps in a row, the path starts again from the next good fix, adding at most the straight line.
3. One smoother (a Kalman filter per axis) weighs each fix by its accuracy and iOS's speed by its own accuracy.
4. Moving or not: when iOS gives a speed, the speed alone decides (stopped once it reads under 0.35 m/s three times
   in a row); when it gives none (often indoors), you're moving only with new steps in the last 5 seconds, and a
   stop keeps its place while the last steps are 15 s old or less, so a late pedometer update loses nothing.
5. The distance moves on only once the smoothed position is farther from the last counted point than its own noise
   (at least 2 m), so corners and curves stay corners and curves.
**The line drawn** (Dec 29; VirtCore's `RouteLine`: the live map, the picture and the full-screen map) is the kept route
smoothed as it's drawn, about 8 m either way along it, so GPS wobble doesn't show as a zigzag. Drawing only: the kept points and the distance
never change, older walks draw smooth too, the ends stay put, and a corner is rounded by about 5 m.
**The same place more than once** (Tyler, Jan 1, 2027; `RouteLine.passes`): the line is cut where it comes back over
itself, and each pass is drawn over the ones before it, its thin edge (black on dark, white on light) under its line, so
two times round look like two and a crossing looks like a crossing. Nothing is moved apart: two passes on exactly the
same spot look like one. Simplifying never drops a turn-back (`RouteGeometry.simplified`).
Time is the clock's (start to now, less pauses), never a count of fixes. Steps: the phone's pedometer from the
walk's start.

Made-up walks with noise as large as iOS's stated accuracy, fed as phones give it (speed only while moving outdoors,
the pedometer silent with no new steps, updating every 1.5 to 3.5 s and now and then 10 to 13 s late); VirtCore's
`WalkAccuracyTests`, the lowest and highest of 40 seeds, percent (negative is short), at 5 / 10 / 20 m accuracy:
400 m laps walked -0.7..+3.3 / -1.1..+5.4 / -3.0..+8.6; run -1.6..+1.4 / -3.5..+1.8 / -5.0..+1.9; a four-corner block
-2.9..+2.6 / -5.1..+4.7 / -5.8..+8.5; a 60 m pond -3.9..+4.9 / -6.2..+10.4 / -8.2..+20.8; out and back +0.4..+2.0 /
+0.4..+3.2 / 0..+4.1; stop and go -2.0..+5.3 / -5.6..+7.2 / -8.4..+10.9; a slow 15 m yard -17.7..+2.0 / -22.6..+4.8 /
-30.1..+5.5; a stroller (a step every 8 s) +0.7..+2.4 / +1.1..+3.8 / +0.9..+6.0; laps with a fifth of fixes missing
speed -0.4..+3.4 / -0.9..+5.8 / -2.4..+9.6; walking indoors with no speed -0.3..+7.0 / +0.4..+15.7 / +1.5..+34.6;
standing 5 minutes and a phone on a table indoors for 20 minutes 0 m; a 30 s gap adds at most the straight line plus
the fixes' noise. core.yml prints these with medians. A real walk is still the proof that counts.

- Caps: 200 km, 12 hours, 300,000 steps.
- **Precise Location off** (iOS gives only a rough area): the walk goes on and the time counts, the map says
  "Precise Location is off, so distance can't be measured." with Settings, the distance reads "--", and every
  `kinetic:walk` carries `precise: false` (added, optional; left out otherwise). Turned back on, distance counts from
  there.

## When something goes wrong (nothing loses the walk)
- **GPS lost** (a tunnel, 30 s to 10 min): the time runs on, the distance waits, then adds at most the straight line;
  the line on the map joins the two ends with one straight piece. Over 30 minutes with no fix and no button (2 hours while paused): the quiet
  rule ends it with what it had.
- **Virt killed or the phone restarted** (iOS, a swipe, a dead battery): the walk file is written at least every 5
  seconds (15 with Virt off the screen) while fixes come in (and at each pause, resume, unit and finish). Opened again, the walk carries on from it,
  its time counted from the start (the time Virt was gone included), the map back over Training; only up to the last
  5 to 15 seconds of distance can be lost, and the gap adds at most the straight line. A file that can't be read is deleted,
  never a crash. A dead phone records nothing while it's dead: with no power there's no GPS or clock to read; the
  walk picks up when it's back on (or offers Finish), and nothing measured before is lost.
- **Locked, or another app in front:** tracking goes on (background location with the blue indicator, a background
  activity session). iOS can still end Virt for memory; the next fix or launch brings it back from the file.
- **Permission off mid-walk:** the walk ends with what it had (`denied`). Only when iOS itself says location is off for Virt at that moment: a passing Core Location error while still allowed is a GPS gap, never an end. **Low Power Mode, airplane mode, no map
  tiles:** the walk goes on; GPS works offline and in airplane mode; only the map's picture may be blank.
- **The page reloading, or WebKit's process restarting:** the walk is native; it carries on, and the page hears it
  when it's back up.

## Saved on the phone
`Application Support/Walks/current.json` (the board and the route, file protection "until first unlock"), while the
walk runs, and while a finished one waits for the page's answer (24 hours at most). A file that can't be a walk any more
(finished over 24 hours ago, going for over 12 hours, damaged) is deleted at launch. The app itself never sends a
waiting walk anywhere: only the page can save it. Signing out or Delete account counts it as work that isn't saved
(`docs/unsent-2026-12.md`) and then deletes it.


## Walk or run (Tyler, Dec 18, 2026; the native map and kept routes)

One activity, "Walk or run": no walk or run mode, no auto-pause. Built in virt-app on `walk-or-run`; the rules are
VirtCore's `WalkSplits.swift` and `KeptRoutes.swift` (tested on Linux: `WalkOrRunTests`), the app's side
`App/WalkMap.swift` (the live map and the full-screen map), `App/Routes.swift` (kept routes and the picture),
`App/RouteStyle.swift` (how a route is drawn, in one place) and the Engine's "Walks" section. Everything is additive:
a page that doesn't send `unit` gets exactly what's above, and nothing here changes for it.

### Does this Virt have the map?
`window.kineticApp.walkMap === true` (with `walks`), every load. Without it the page behaves as before (numbers only).

### Starting
`{ type: 'walk.start', id, title?, unit: 'mi' | 'km', weekLine?, weekFraction?, part?: { title, index, of } }`
- `unit` is what makes it a walk or run (the page's contract). A unit Virt doesn't know is the phone's own.
- `weekLine` is cut to 60 characters, `part.title` to 40. `weekFraction` outside 0 to 1, or `part` with an `index` or
  `of` outside 1 to 30 or an `index` past `of`, makes the whole message invalid (ignored, like any message with a
  number out of range).
- `id`: a route is kept only under an id of 8 to 40 of `A-Za-z0-9_-` (it names the file). Any other id still walks,
  with `route: false`.
- With `unit`, Virt's own map screen comes up over the page at once. Its chevron minimizes it (the walk goes on; the
  page shows its own strip from `kinetic:walk`); `{ type: 'walk.show' }` brings it back.
- A walk may start while a workout is open on the page, never while a countdown is running: `busy` (reason
  `workout`, as before) only for a running countdown. A start while a walk goes answers with that walk's event (and
  shows its map). During a walk, `workout.start` and `timer.start` are still ignored.

### While it runs
`kinetic:walk` as above, plus (only for a walk started with `unit`): `unit`, `seconds` (the same number as
`movingSeconds`), `paceSecPerUnit` (average, from 200 m on) and `splits: [{ n, seconds }]` (each full unit's moving
time). No `markers` (Tyler, Dec 18, 12:40 PM: a simple map). Never a coordinate, a heading or anything a place could be
worked out from.
The map's Pause, Resume and Finish do exactly what the page's `walk.pause/resume/stop` do; the page hears the same
`kinetic:walk` events (no `kinetic:command`: the page didn't press anything).

### Finishing
On Finish (the map's, the page's `walk.stop`, the lock screen's), or when a walk ends on its own (`quiet`, `denied`),
the map closes and the page hears `state: 'finished'` (`denied` stays `denied`) with the final numbers: `endedAt`
(epoch ms), `last: { meters, seconds, paceSecPerUnit }` (the part after the last full unit, from a hundredth of one),
`fastest` (the fastest full unit's `n`, with two or more; the first wins a tie) and `route: true | false` (false when
there's nothing to draw, a guest, or the id can't name a file). The splits and the last part add up to `seconds`.
- **However it ends, it waits for its answer** (Dec 31, 2026): the map's Finish, the page's `walk.stop`, the lock
  screen's, the quiet rule, or Location turned off. The numbers and the route stay on the phone until the page sends
  `walk.keep`, `walk.discard` or `walk.delete` (a `walk.stop` for the finished walk ends the wait too), up to 24 hours,
  through a relaunch. The page hears it again until then, with the same numbers (about once a second while Virt is open,
  every 5 seconds while the map covers it), so hearing the event isn't an answer. Before (builds up to 125), Virt
  dropped it as soon as the page had taken the event.
- A walk finished on the screen leaves the Lock Screen at once; one that ended with Virt away stays there 30 minutes at
  most.
- The page's `walk.stop` with `keep: false` discards the route at once.

### The route on the phone
- Written at the finish to `Application Support/Walks/finished/<account mark>/<id>.json` ("until first unlock").
  `{ type: 'walk.keep', id }` (Save walk) moves it to `kept/<account mark>/`. `{ type: 'walk.discard', id }` deletes
  it. Neither within 24 hours: deleted (at launch, and when Virt comes forward, at most hourly).
  `{ type: 'walk.delete', id }` (deleted in History) deletes a kept one. Delete account deletes every route kept for
  the account. A sign-out keeps them under the account's mark; another account on the phone never sees them.
- `walk.keep`, `walk.discard` and `walk.delete` also end a finished walk still waiting on the board.
- The account mark is a salted SHA-256 of the server's own account id (`account.id`, which sign-in, the exchange and
  `me` all return; the website's `publicVirtAccount`), kept on the session (`FriendSession.accountMark`), never the id
  or a token. Tyler's owner session has one fixed mark. Until the id is known (a session from before this build,
  before its first `me`), the Apple ID's mark or the session's own line stands in; the marks a person had before are
  kept on the session (`marksBefore`, added) and their routes move under the mark now whenever it opens
  (`RouteStore.adopt`), so signing out and in again never loses a map. Delete account deletes the routes under every
  one of them.
- Pictures are a cache beside their route: past 48 MB in all, the oldest routes' pictures go down to 24 MB (drawn again
  if asked for). Kept routes themselves are never capped.
- The file: `{ v: 1, id, finishedAt, points: [[lat, lon]], unit?, startedAt?, endedAt?, meters?, seconds? }`,
  fields only ever added (`received?`, Jan 1, 2027: a friend sent it). Never logged, never in UserDefaults or the page's
  storage; sent only as `docs/walk-send-map.md` says.

### The picture
`<img src="virt-app://route/<id>.png?theme=dark|light&w=<px>">`, `w` 320 to 1290 (780 when left out), and an
optional `h` (160 to 1290, at most twice `w`; two thirds of `w` when left out). Apple's own map with the route's one
line and a small plain dot at each end, nothing else (Tyler, Dec 18, 12:40 PM: "just simple"); the line thins for a
small picture, so History's rows can ask for `w=320` (and `h=320` for a square) and crop it with CSS. Made on the
phone (offline: the line on the theme's plain background), cached beside the route and deleted with it. Only for the signed-in account's routes (kept, or finished
and waiting), only to Training's own page; anything else is a 404. `Cache-Control: no-store` and no CORS headers: an
<img> shows it; a script can't read its pixels (a canvas it's drawn on is tainted).
- **Bundled** (virt-app://train/): it loads (the UI tests check it, and that a canvas can't read it).
- **The website** (https://app.virtstrength.com in the app): it's another scheme on an https page, which WebKit may
  refuse as mixed content. The Mac run's `website-picture-*` screenshot says which. If it's refused, the page shows its
  "No map on this phone" card, and every number still shows.

### The full-screen map
`{ type: 'walk.map', id }`: the route on Apple's map (one line, a small dot at each end), read-only, with Done.
Nothing if the route isn't there.

### The live map (Tyler, Dec 18: 12:40 PM "a simple map"; 1:40 to 1:52 PM, the sheet)
Apple's own standard map, about 550 m across around you, following you: one route line, a small plain dot where you
started, and your position dot; nothing else on it. A small "Paused" while paused; the way back to you only after
you've moved the map. At the top, always: back to the rest of Virt (top left; the walk keeps going and the page shows
its strip) and Finish (top right; it asks once). The numbers are a sheet with exactly two states: Small, about the
bottom 15 percent (time, distance, Pause), and Open, 80 percent (Time and Distance, the average mile, Pause, the latest
six splits, this mile's pace, steps, when it started). One toggle at its top right says "Open" or "Close"; a drag
settles to one of the two. It opens Small (the map is the screen) and remembers the last state for the walk. Time
reads as a clock under "TIME" (24:18, 1:04:18 past an hour; no "min" or "sec" under it, Tyler, Dec 18: "that is common knowledge"); digits are tabular in fixed-width slots, so nothing moves
as it ticks. On Finish the walk ends at once, the map zooms out to the whole route (just shows it with Reduce Motion)
and holds it about a second, then the page's summary shows through.

### Walking together (Jan 1, 2027; the website's switch `training-walk-together`, off until Tyler approves it)

Tyler: "Just time and distance." Two friends who both said yes each see the other's time and distance on their own live
walk. **Never a place**: no route, map or dot of the friend, ever. Nothing here does anything until the page says who a walk
is with. The rules are VirtCore's `WalkTogether.swift` (`WalkTogetherTests`), the app's side `App/WalkTogether.swift` (the
one place that sends) and the Engine's "Walking together"; the website's half is its docs/virt/friends.md.

- **`window.kineticApp.walkTogether === true`** on the friends' door for someone signed in, never a guest.
- **Page → app**: `{ type: 'walk.together', id, room, name, joined, ready }` after `walk.start`, and again when something in it
  changes or the page reloads. `id`: the walk's. `room`: 8 to 24 of `a-z0-9`; `''` ends it. `name`: a first name, cut to 20.
  `joined`: they said yes already. `ready`: the server has the invite (or this phone's yes); until then the line shows
  ("Inviting", "Joining") and nothing is asked. Anything else is ignored. One that comes while iOS still asks about
  location is held until the walk starts.
- **App → server**: `POST https://app.virtstrength.com/live/train/walk-together/live` with the session, that host only, no
  redirect, nothing logged: `{ id: room }` while invited; `{ id, state, seconds, meters }` once they said yes, `state`
  `walking`, `paused` or `finished`. The answer is the friend's same three, with `ago` (seconds since their phone spoke, by
  the server's clock) and `startedAt`. **This is new, and pending Tyler's approval with the switch**: until now nothing about
  a walk left except through the page (or a map he sends).
- **How often**: about every 15 seconds with Virt in front, about once a minute locked or away (carried by the location
  updates that already keep Virt running: no timer, no push, no background mode of its own), and at once for a pause, a
  resume and the finish. One at a time. It stops when either one finishes (this walk's own end is still told, once), at
  Stop sharing, and when the server says it's over. A failed ask changes nothing and is asked again when next due.
- **The friend's line** under the numbers on Small, and their time, distance and average with the numbers Open: Invited, the
  distance, Paused, "3 min ago" (dimmed: a walking friend not heard from for two and a half minutes), Finished, "Can't this
  time" (ten seconds, then it goes). An older Virt on the other side says nothing of its numbers: "Walking". Never ahead or
  behind. "Stop sharing with Sam" is at the foot of Open; the walk goes on. Someone who stopped, unfriended or blocked
  looks the same: the line goes, and nothing says why.
- **Small is about 20 percent of the screen instead of 15**, only while there's a friend's line, still one of exactly two
  positions (pending Tyler's approval with the switch).
- **App → page**: `kinetic:walk` carries `friend: { state, seconds?, meters? }`, `state` `invited`, `walking`, `paused`,
  `finished` or `over`.
- **Kept**: in the walk's own file (`together`, added, optional), for a relaunch, and gone with it. Not on the Lock Screen.
- **The walk never waits for any of this**, and nothing about it can end, pause or change the walk.
- **Privacy manifest**: unchanged. Time and distance sent for a friend are Fitness, already declared (linked, App
  Functionality, not tracking).
- The test build never asks the network: `VIRT_TOGETHER` is the stand-in friend (`invited`, `declined`, `walking`, `paused`,
  `quiet`, `finished`, `older`), `VIRT_TOGETHER_AFTER` how many seconds they stay invited, `VIRT_WALK_AT` where the made-up
  walk starts. The status line says `together asks <n> last <what was sent> line <the line's word>`.

### What follows the phone's Light or Dark setting
The live map and the full-screen map (native), and the picture by its `theme`. Nothing else in Virt changes theme.
