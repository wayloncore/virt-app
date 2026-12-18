# Adding a friend inside Virt (Dec 17, 2026)

Tyler, Dec 17: "The process of adding a friend is terrible. I scan the QR Code and it takes me to the website not the
app. We may build out the website to add profiles but if able all through the app." And: "Build it properly."

Two ways in, one check, all inside Virt. The website builds its half to the same contract (wayloncore/tyleralocke).

## 1. A friend's link opens Virt (universal links)

- project.yml: `com.apple.developer.associated-domains` on the app target only: `applinks:app.virtstrength.com` and
  `applinks:virtstrength.com`. `scripts/asc.py ready` turns on `ASSOCIATED_DOMAINS` for the App ID (as it does Sign in
  with Apple), and `NEEDS` makes the App Store profile again if it doesn't carry the entitlement. Only a signed build
  (TestFlight) has it; the simulator's unsigned build doesn't.
- The website serves `/.well-known/apple-app-site-association` on both hosts for appID
  `6WK983RXJT.com.tyleralocke.virt`, paths `/f/*`.
- iOS hands the link to Virt: `options.userActivities` on a cold launch, `scene(_:continue:)` on a warm one
  (App/AppMain.swift). Virt keeps only the path and its `s` (VirtCore's `FriendLink.path(from:)`):
  - https, `app.virtstrength.com` or `virtstrength.com` (any case), no port, no name and password;
  - the path `/f/` and a code of 4 to 16 of `A-Za-z0-9-`, one trailing "/" allowed, nothing after it;
  - the first `s` in the query, if it's 1 to 64 of `A-Za-z0-9_-`; a bad `s` is dropped and the code still counts;
  - every other query item and the fragment are dropped. Anything else is not a friend's link, and is ignored.
  - The result is rebuilt from the checked parts only: `/f/Ab12-cd` or `/f/Ab12-cd?s=x_Y-9`.

## 2. Handing the link to the page

- `window.kineticApp.links = true` before every load.
- With `links`, the page posts `{ type: 'ready' }` first, even on the website (tyleralocke #1060), so a held link always
  has a message to wait for. It counts as the page having spoken (after the next commit) and nothing more
  (`BridgeMessage.isReady`): it never reaches the board, so it's never a sign of the workout (no screen kept awake, no
  live workout, no Live Activity between sets), and it's never proof a bundle works (`BundleCheck.healthy`). Like any
  message, it calls the bundle's start watch off and hands held commands to the page.
- `window.dispatchEvent(new CustomEvent('kinetic:link', { detail: { path } }))`, only when someone is signed in on the
  friends' door (a friend, or Tyler's owner session there; never a guest), the first screen isn't up, and the page has
  posted a `kinetic` message since it was loaded for whoever is signed in now (VirtCore's `LinkPlan.handsOver`,
  `PageListens`). A change of door or session (openDoor, openGuest, leaveDoor) or a load starting stops the page showing
  from counting until the next page commits, so a link never goes to a page that's being replaced (a guest's workout
  while its person signs in, say). A load that fails before its commit leaves that page counting again, unless the door
  changed.
- Until then the link is held on the phone (`PendingLink`: `virt.pending.link` in UserDefaults, the newest only, for 24
  hours) and handed over after the page's next message. It's removed once the event's script ran.
- A sign-out, a delete or a session that ran out drops a held link (`LinkPlan.forgetsHeld`, Dec 18), so the next person
  to sign in never gets it and the first screen doesn't ask them to sign in for it. A sign-in-again (the same person,
  with the page's data kept) keeps it, as it keeps fasting.
- A guest or a signed-out phone keeps it for after sign-in. The first screen says "Sign in to add your friend." when it
  has nothing else to say; a link that arrives while a guest is trying a workout brings the first screen up over it,
  with "Back to the workout".
- A friend's link on the page that would leave Virt (bundled mode, or a link to virtstrength.com) is taken the same way
  instead of opening Safari. In the website mode, app.virtstrength.com/f/... loads inside as before.

## 3. Scanning inside Virt

- `window.kineticApp.scan = true` when this phone can scan: VisionKit's `DataScannerViewController` where supported,
  otherwise AVFoundation's QR reader on any camera. Left out when it can't, and never on a guest's page
  (`ScanPlan.tellsPage`; a guest's `scanCode` is ignored, so its page is never told it could ask).
- The page posts `{ type: 'scanCode' }`. For someone signed in only (a guest's is ignored; a second while the scanner is
  up is ignored). iOS asks for the camera the first time (`NSCameraUsageDescription`: "Virt uses the camera only when
  you choose to: to scan a friend's Virt code, or to take a photo.").
- The scanner (App/Scanner.swift): full screen, black, a gold frame, "Point at a friend's Virt code", Cancel. QR codes
  only. A code that isn't a friend's: "That's not a Virt friend code." under the frame, and scanning goes on.
- The answer, a `kinetic:scan` event, `detail`:
  - `{ path }`: a friend's code, through the same check (`FriendLink.path(fromScan:)`);
  - `{ cancelled: true }`: Cancel, another sheet up, a phone that can't scan, or the scanner taken away;
  - `{ error: 'camera-off' }`: camera access denied or restricted. The page may then post `{ type: 'openAppSettings' }`,
    which opens Virt's own page in Settings.
- Nothing from the camera is kept or sent anywhere. Only the checked path goes to the page.

## 4. A tapped Friends push (Dec 18, 2026)

Friends' invites arrive with Virt closed (`docs/push-2026-12.md`). A tapped push's `p` (`/friends`, or a friend's link
path that passes the check above) is held and handed to the page the same way, as `kinetic:link` with `detail: { path }`,
with every rule above, only for someone signed in when it's tapped (`PushPlan.tapStep`). A held `/friends` never makes
the first screen say "Sign in to add your friend." (`PageLink.asksToSignIn`).

## What the website's page must do

- Add its `kinetic:link` and `kinetic:scan` listeners when it starts, before (or in the same turn as) its first
  `kinetic` message: Virt hands a held link over right after that message.
- Treat the event's path as untrusted input from the link, as it would the same URL on the web (Virt checked its shape,
  not the invite).
- Since Dec 18, 2026, `kinetic:link` may also carry `/friends` (a tapped push): open Friends.
- Virt hands a link over mid-workout too; the page decides when to show it.

## Testing

- VirtCore (`FriendLinkTests`, Linux): the check, the held copy, who gets it and when, the scan answers, the bridge
  words, and the app's side read from the source (entitlement on the app only, asc.py's step, the camera's words, the
  scanner keeping and sending nothing).
- UI tests (the friends stand-in page, `friendsPage`, whose first message is `ready`):
  `testAFriendLinkHeldAtLaunchReachesThePage` (`VIRT_TEST_LINK`), `testASignedOutPhoneKeepsAFriendsLinkForAfterSignIn`
  (its guest page isn't told it could scan), `testSigningOutForgetsAHeldFriendsLink` (a page that never speaks keeps the
  link held; the settings sheet's Sign out drops it), and `testScanningAFriendsCodeInsideVirt` (`-uitest-scan`, a fixed
  code with no camera; Cancel; `VIRT_SCAN_CAMERA=off`).
- Not testable in the simulator: a real universal link (needs the signed build and the live apple-app-site-association)
  and a real camera. Both are for TestFlight on a phone.
