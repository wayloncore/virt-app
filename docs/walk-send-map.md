# A sent walk's map: the contract (Virt app ↔ Training's page ↔ app.virtstrength.com)

Tyler, January 1, 2027, told the cost: when you send a finished walk or run to a friend who was with you, **and they
say they were**, its map goes too, so they have it in their History. The website's half, with the same contract, is its
`docs/virt/walk-send-map.md`. Everything here is additive.

**The rule** (it replaces "the route never leaves the phone"): the route leaves the phone only when you send a walk to a
friend with its map, and it reaches their phone only when they confirm they were with you. Live walking together stays
time and distance only.

## Who does what
The route lives in the app, so the app sends it. **The page never holds a route**, sending or receiving: it asks the
app over the bridge, names a walk and the item it was sent as, and hears one word back. (The other way, handing the
points to the page to send, would put places in the page's memory and its error reports; it was turned down for that.)

1. The page sends the walk's numbers (`POST /live/train/share`, with `map: true` when the person left "Send the map too"
   on) and gets the item's id.
2. The page asks the app to send that walk's route for that item. The app reads its own kept route, makes the smallest
   line that draws the same, and posts it straight to the server with the signed-in session.
3. The server takes it only for an item this person sent, still waiting, that asked for a map. It waits there.
4. The friend says yes: the walk is logged as theirs, and the route is theirs to fetch. Says no: it's deleted.
5. The friend's page asks their app to fetch it. The app stores it in its own RouteStore, under their account's mark,
   named by their walk's id, then tells the server, which deletes its copy.

## Does this Virt do it?
`window.kineticApp.walkSendMap === true` before the page's scripts, on the friends' door for someone signed in, never a
guest. Left out by every build before this one (up to 126), by the website in a browser, and for a guest.

## Page → app
Main frame of Training's own page only, like every message.

| Message | What Virt does |
|---|---|
| `{ type: 'walk.route.send', id, item }` | Sends the kept route of walk `id` for the item `item` |
| `{ type: 'walk.route.get', id, item }` | Fetches the route that came with `item` and keeps it as walk `id`'s (`walk-from-<item>`, the friend's own walk) |

`id`: a route id (8 to 40 of `A-Za-z0-9_-`). `item`: 8 to 24 of `a-z0-9`. Anything else is ignored. An older Virt ignores
both messages.

## App → page: `kinetic:walk-route`
`{ detail: { op: 'send' | 'get', id, item, state } }`, once for each message. Never a point.

| `state` | Means |
|---|---|
| `sent` | (send) the server has it |
| `none` | (send) there's no route of this person's own to send: none on this phone, or one a friend sent them |
| `stored` | (get) it's on this phone; the picture's address answers from now on |
| `gone` | the server won't take it or doesn't have it: answered, taken back, run out, blocked. Asking again is no use |
| `failed` | no signal, or the server was busy. The page may ask again |

## App ↔ server
`https://app.virtstrength.com/live/train/friends/walk-map`, the session as a Bearer token, that host only, no redirect
followed (`FriendAPI.send`), nothing logged.

- `POST { v: 1, item, line }` → 200 `{ ok: true }`. Again for the same item: replaces it.
- `GET ?item=<item>` → 200 `{ ok: true, v: 1, line }`, only to the friend, only after their yes.
- `DELETE { item }` → 200: the friend's phone has it, so the server's copy goes.
- Any 4xx but 401, 408 and 429 is `gone`; anything else is `failed`.

## What's sent
`line`: Google's encoded polyline, 5 decimals. Made from the line Virt draws (the kept points smoothed, `RouteLine`), so
the GPS wobble and where you stood still never go; then thinned to within 1 m (looser only past the cap), at most
**2,000 points** and **24,000 characters**. A 5 km walk is a kilobyte or two. 5 decimals is about a meter: less would
bend the line on the full-screen map, more would only add wobble.

**Not sent:** times along the way, speeds, steps, how good the GPS was, place names, the sender's walk id, the picture.
The line does show where the walk started and finished; the page says so before it's sent.

## On the friend's phone
`kept/<their mark>/<walk-from-item>.json`, a `KeptRoute` with one added, optional field, `received: true`: its points
are already the drawn line (so it isn't smoothed twice), and it's never sent on to anyone else. Its picture, full-screen
map, History's delete and Delete account work as for any route. A build before this one reads the file and draws it
(smoothed once more). A route already there under that id is never written over; asked again, Virt only tells the server.

A phone that changed hands while the answer was coming keeps nothing: the session and the mark are checked again first.
What the server sends is checked as if it were hostile: length, points, real coordinates, something to draw.

## When the other side is older
- **The friend has an older Virt, or answers in a browser:** their yes doesn't ask for the map, so the server deletes it
  then. They get the numbers. No broken picture: a picture that isn't there is a 404 and the page shows none.
- **The sender has an older Virt or a browser:** no map choice; numbers only.
- **An older server:** 404, `gone`; numbers only.

## What's kept where, and for how long
The phone: as long as the walk. The server: until the friend's answer, 14 days at most; after a yes, until their phone
has it, 24 hours at most. Everything that deletes it, and the host's own recovery copies, are in the website's doc.

## For App Review
Precise location is now collected, linked to the person, for App Functionality only (`Privacy/App/PrivacyInfo.xcprivacy`;
App Store Connect's App Privacy answer has to match, and is Tyler's to change). The location permission's words say "Your
route stays on this phone." They have to change before a build with this goes out. Proposed: "Virt uses your location
only during a walk or run you start, to measure its distance and pace and draw your route on a map. Your route stays on
this phone unless you send a walk to a friend with its map."
