# virt-app

Virt: Tyler's private iPhone app for his own workout Training, and (#578, Training for friends) his friends' too. A native shell around studio Training
(studio.tyleralocke.com/training: the same screens and data, so the website stays the backup), plus the native
pieces the web can't do well: the zero sound at the exact moment with the phone locked, the timer on the lock screen and in the
Dynamic Island (a Live Activity), and the screen kept awake during a workout. iPhone only (no iPad, no Watch yet).
How to work with Tyler is in the website repo's `CLAUDE.md` (wayloncore/tyleralocke); it applies here too.

## What's here
- `Core/`: the `VirtCore` Swift package, with no UI: the bridge messages (`BridgeMessage.swift`), the timer math, alert
  plan, Live Activity content and screen-awake rule (`TimerBoard.swift`, `TimerDisplay.swift`), which pages open
  inside the app (`Navigation.swift`, per door), and the doors and the friend's sign-in (`Door.swift`). Foundation
  only, so it tests on Linux.
- `App/`: the app. `ShellController.swift` is the web view (the `kinetic` bridge, sign-in kept inside, pull to
  refresh, the offline screen with Retry, the status bar matched to the page, the page's confirm() as native alerts,
  downloads to the share sheet). `Engine.swift` turns the timer state into the sound keeper's zeros, the Live Activity, the
  screen kept awake, and the chime and buzz while the app is open. `AppMain.swift` has the app and scene delegates and
  `CookieKeeper` (keeps Access's session cookies in the Keychain across launches).
- `Widget/`: the timer extension (`com.tyleralocke.virt.timer`): the Live Activity and Dynamic Island, with −15,
  pause/resume, +15 and skip buttons. `Shared/`: compiled into both (the activity's attributes, the buttons' intent,
  the colors).
- `Widget/TodayWidgets.swift`: the Today widget (Home Screen small and medium; Lock Screen circular, rectangular and
  inline) and the Week widget (Lock Screen circular and rectangular). Their views are in `Shared/TodayViews.swift`, the
  Live Activity's in `Shared/TimerViews.swift`, so the test build's widget gallery (`App/WidgetGallery.swift`,
  `-uitest-widgets`) draws them at real size for screenshots.
- `Widget/FastingWidget.swift`: the Fasting widget (Dec 15, 2026; Home Screen small; Lock Screen circular, rectangular
  and inline), its views in `Shared/FastingViews.swift` (the gallery's Fasting page). Never a Live Activity for fasting
  (iOS ends those after 8 hours). `App/Fasting.swift` (`FastingHub`): fasting's notifications. See "Fasting" in the
  bridge section.
- `Shared/SharedStore.swift`: the last `today` from the page (and, since Dec 15, the last `fasting` message, in its own
  item `fasting`), shared with the widgets through the keychain group
  `6WK983RXJT.com.tyleralocke.virt.shared` (not an App Group: App Store Connect's API can't create those). In an unsigned
  simulator build it falls back to the app's own copy.
- `App/Intents.swift`: Siri, Shortcuts and the Action button (Start my workout; Start a rest timer). `App/Reminders.swift`:
  training-day reminders. `App/Sound.swift` and `App/Sounds/`: the sounds (`App/BackgroundSound.swift`: the zero sound while locked) (`LICENSES.md` says where each came from;
  `.github/workflows/sounds.yml` and `scripts/sounds.py` make them). `App/SettingsView.swift`: Virt's own settings and
  tips sheet. `App/Intro.swift`: the intro, a still since the Dec 2026 rebrand (VirtCore's `IntroFlow` is its order
  of events, stages `launch`, `unlock`, `done`; `App/Cover.swift` drives it): on a fresh launch the flat cream VIRT wordmark (`VirtWord`; the word since Dec 5, Tyler: "I want to show the word"; the V alone before; also the app switcher's cover)
  fades in on pure black and holds (`launch`, about 1.1 s), fades to black (`unlock`, 0.4 s), then Training fades in.
  A tap skips to the V. No sound; with Reduce Motion, nothing. The old video clips (they ended on the old nested V),
  `VirtLock.png` and `scripts/intro_video.py` are gone. The launch screen, the intro and the app switcher's cover are
  pure black (#000, the black the artwork sits on); the rest of the app is the page black `#09090A`. **Virt has no
  lock of its own** (below).
- Adding a friend (Tyler, Dec 17, 2026; `docs/friends-2026-12.md`; VirtCore's `FriendLink.swift`, `FriendLinkTests`):
  `App/FriendLinks.swift` (`LinkInbox`: a friend's link held on the phone) and `App/Scanner.swift` (`ScanSupport`,
  `ScannerController`: Virt's own QR scanner, `ViewfinderView`). The universal links are project.yml's Associated
  Domains, on the app target only (`applinks:app.virtstrength.com`, `applinks:virtstrength.com`); `asc.py ready` turns
  the App ID's capability on, and only a signed build carries it. See "Friends" in the bridge section.
- Walk or run (Tyler, Dec 18, 2026; `docs/walk-bridge.md`, "Walk or run"; VirtCore's `WalkSplits.swift` and
  `KeptRoutes.swift`, `WalkOrRunTests`): `App/WalkMap.swift` (`WalkLive`, the live map `WalkMapScreen` over Training,
  and `RouteMapScreen`, the read-only full-screen map), `App/RouteStyle.swift` (how a route is drawn: one line, each pass
  over the same place drawn over the last with a thin edge (Jan 1, 2027; `RouteLine.passes`), a small
  plain dot at each end, the position dot; Tyler, Dec 18, 12:40 PM: "just simple"; the one place to change it) and
  `App/Routes.swift` (`RouteStore`: kept routes per account; `RoutePictures`: the route's picture).
- Friends' push (Tyler, Dec 18, 2026; `docs/push-2026-12.md`; VirtCore's `Push.swift`, `PushTests`): `App/Push.swift`
  (`PushHub`: the ask, registering, the token sent and deleted, a tapped push, clearing; `SentMemory`). project.yml's
  `aps-environment: $(VIRT_APS_ENVIRONMENT)` on the app target only (development in Debug, production in Release), the
  same value in the Info.plist as `VirtPushEnvironment`; `asc.py ready` turns the App ID's Push Notifications on. No
  remote-notification background mode, no silent pushes. See "Friends' push" in the bridge section.
- `Privacy/App/PrivacyInfo.xcprivacy` and `Privacy/Widget/PrivacyInfo.xcprivacy`: the privacy manifests, resources
  in project.yml. No tracking, no tracking domains; UserDefaults CA92.1 only (no file timestamp API is used). The
  app's collected data types are the App Privacy answers as published (the website's docs/virt/app-store/listing.md):
  Name, Email Address, Health, Fitness, Precise Location, Customer Support, Other User Content, User ID, Other Diagnostic Data, each
  linked, App Functionality, not tracking. Change both together. The widget declares none (it sends nothing).
  Precise Location (Jan 1, 2027) is declared, linked, App Functionality, not tracking: a walk's route leaves the phone
  when the person sends the walk to a friend with its map (`docs/walk-send-map.md`). Nothing else about location is
  collected. Tyler adds the same answer in App Store Connect before a build with it goes out. The map's tiles come from Apple through MapKit: to draw a map, the phone asks Apple's map service
  for the area on screen, as every app with an Apple map does; Virt sends Apple nothing else.
  Friends' push token (Dec 18, 2026) is declared as Identifiers → Device ID in the app's manifest (Tyler, Dec 20, 2026:
  linked, App Functionality, not tracking). The App Privacy answer in App Store Connect is Tyler's to add, when a build
  with Friends' push goes to the App Store; until then the manifest is ahead of the published answers on purpose
  (`docs/push-2026-12.md`, "For Tyler to review").
- The web view is bound to Training's domains (Info.plist `WKAppBoundDomains`, the same list as
  `Navigation.appBoundDomains`; six of iOS's ten since build 120: app.virtstrength.com, and train.time2play.live for the
  one hidden flush only, below), which is what lets Training's service worker run in the app. tyleralocke.com and the
  studio stay in Release too (one Info.plist serves both builds; Release never opens that door). A main-frame page
  outside them opens in Safari; only http(s), mailto and tel ever leave the app (`Navigation.opensOutside`), from
  links and `window.open` alike.
- What the page may send (Dec 2026, `Core/.../Limits.swift`, `SafetyTests`): a number out of range or not finite
  makes the message invalid and it's ignored; strings are cut to 120 characters, `upcoming` to 64, `then` to 12; an
  end more than 3 h away is ignored by the board; a saved board with an unusable time is dropped at launch. Bridge
  messages count only from the main frame on the door's Training origin (`Navigation.isTrainingOrigin`).
- `App/Bundle/`: Training's screens for the build to embed (filled by `scripts/fetch_bundle.py`; see the bundle below).
- `App/EmailSignIn.swift` (Dec 31, 2026): sign in or sign up with email, the first screen's second pill (`EmailAPI`,
  `EmailOfferMemory`, `EmailFlow`, `EmailFlowView`; the test build's `EmailStandIn`). `App/SignInGallery.swift`: the
  test build's still pictures of the sign-in screens. See "The email door" under the two doors.
- `UITests/`: run in the iPhone simulator. `project.yml`: the XcodeGen spec (the project file isn't kept).
- `.github/workflows/mac.yml`: the batched Mac run (VirtCore tests, build, UI tests, screenshots printed into the log).
  `core.yml`: VirtCore's tests on Linux on every push that changes `Core/` (free, about a minute).
- `.github/workflows/testflight.yml`: a Linux readiness check (secrets set, both App IDs registered, Sign in with Apple,
  Associated Domains and Push Notifications on for the app's App ID, the App Store Connect app there), then the signed
  build uploaded to TestFlight and the internal testing group (the archive fails unless the app is signed with
  `aps-environment` production and the timer extension without it). Its build number is
  the run number. `scripts/asc.py` talks to App Store Connect with the key in secrets (ASC_ISSUER_ID, ASC_KEY_ID,
  ASC_KEY_P8, the same key as time2play-app, so the two apps share one distribution certificate).
- `docs/app-store/`: the App Store listing as `scripts/asc.py listing` sets it: `listing.json` (the words, from the
  website's docs/virt/app-store/listing.md; change both) and `screenshots/6.9` and `6.3` (captioned; `-plain` the same
  screens without captions), made by the website's `scripts/app-store-shots.mjs`. `.github/workflows/listing.yml`: the
  offline tests (`scripts/test_asc_listing.py`) on push; a dry run by hand or with `[listing]` in a pushed commit's
  message; `apply: true` (by hand only) sets it. It never submits, and never touches App Privacy, the EU trader
  setting, the seller name or App Review's contact.
- The brand (Dec 2026; flat since Dec 4): the official art is the **flat** cream V and VIRT wordmark, one solid
  `#F4EEE2`, no gradient, no glow (Tyler, Dec 4), in `docs/brand/`: `virt-v-flat.svg` and `virt-wordmark-flat.svg`
  (the source, one path each) with their exports (`virt-v-flat.png`, `virt-wordmark-flat.png`, transparent;
  `virt-wordmark-flat-black.png`; `virt-v-flat-black-1024.png`, the V on pure black, RGB, no alpha). Used only as
  supplied: scaled or cropped, never redrawn, recolored or re-lettered. The app icon (`AppIcon.appiconset`) is
  `virt-v-flat-black-1024.png` as is (1024 × 1024, RGB, no alpha; the V sits where the old icon's did). `VirtMark`
  is `virt-v-flat.svg` and `VirtWord` is `virt-wordmark-flat.svg` cropped by its viewBox alone (`171 129 1819 437`,
  the box the old VirtWord was cut from), both vector assets ("Preserve Vector Data"), so the screens keep their
  sizes and framing. The flat art is transparent, so it sits on any page black as it is (the old `.blendMode(.lighten)`
  is gone). The retired gradient art stays in `docs/brand/` for the record (`retired-gradient-*.png`); never use it.
  Colors: one definition, `Brand` in `Shared/Shared.swift`
  (`Color.virt…` and `UIColor.virt…` from the same hex), matching the website's `src/lib/training/gold/tokens.css`:
  page `#09090A`, surfaces `#111112` and `#18181A`, text `#F4EEE2`, muted `#A4A4A4`, gold `#F2BD6B` (the mark, the
  thing to tap, "now"), on-gold `#1A1206` (a label on a filled gold button), done-green `#5FC38A`, red `#FF5A4A` only
  for what can't be taken back (Delete account) and the "Personal record" tag (the website's rule, Dec 4; Virt's own
  screens show no Personal record tag today). Gold is lines, words and the next tap: no gold-tinted fills (the
  Live Activity's −15/pause/+15/skip are white on a neutral fill; Log set is the gold button). `AccentColor` is gold;
  Settings' toggles are gold when on (approved Dec 4). The Live Activity, Dynamic Island and widgets cap Dynamic Type
  (`xLarge` on the lock screen card and the island, `xxLarge` on widgets) and let single lines scale down.

## The two doors (#578 part 2, #580)
The first screen on a new phone (`App/Account.swift`, `DoorsView`) asks which way in; the choice is saved
(`virt.door` in UserDefaults) and Settings' "Sign out" goes back to it.
- **No "Time2Play" anywhere a person reads in Virt** (Tyler, Dec 5; VirtCore's `VirtAccountTests` reads the sources
  for it): the account is "your Virt account" (Virt's own accounts since build 120), the screens are "Virt" ("Load
  Virt from the website", "Can't reach Virt right now"). Identifiers (`kinetic`, `T2P_SESSION`, `x-t2p-app`, keychain
  services, UserDefaults keys) keep their names.
- **Tyler's studio (the test build's door only):** Release never opens it (`Door.atLaunch`); the UI tests' stand-in
  pages run there. Virt no longer saves or restores the studio's cookies (Dec 2026); `CookieKeeper` only reads the old
  copy, which marks Tyler's phone (`DoorStore.studioUsed`, `usedBefore`).
- **Training for friends (build 120: Virt's own address and accounts; `docs/own-address-2026-12.md`):** Sign in with
  Apple (`com.apple.developer.applesignin`; `asc.py ready` turns the capability on), `POST
  app.virtstrength.com/live/train/account/apple` (Virt's own accounts, VirtCore's `VirtAccount`; headers `x-virt-app`
  and `x-t2p-app`), the `Vacct` session in this phone's Keychain (`FriendKeeper.virt`, service
  `com.tyleralocke.virt.account`), then app.virtstrength.com (or the bundle) with the session handed over as
  `window.VIRT_SESSION` and `window.T2P_SESSION` before the page runs (`FriendSignIn.handoverScript`, that host only).
  The page's "Sign out here" posts to Virt's own `virtAccount` handler, and Virt signs out too.
- **Sessions from builds up to 119** (VirtCore's `AccountPlan`): they signed in on `tyleralocke.com/live/players/`
  and kept the session in `com.tyleralocke.virt.friend` (`FriendKeeper.old`, which still holds Tyler's owner session
  and is never renamed). At launch, after Training opens, Virt asks `GET app.virtstrength.com/live/train/app`:
  `accounts: true` and no workout or walk going means `exchange` (one at a time), the Virt session into the new item
  with `from`, its salted SHA-256 mark of the old session, the old item untouched (the build before still reads it), and
  the page moved to it now while online, if the person is still signed in (otherwise never kept, and ended on the
  server). Exchange 401 (the server's own "sign in again") is Sign in with Apple once, with the page's unsent data kept
  (`Leave.signInAgain`); a 503, no answer or anything else keeps the old session and tries next launch. `accounts`
  missing (a rolled-back server) keeps the old session and path, moves a Virt session's page back to the old one (mid-
  workout too), and never signs anyone out; the answer is kept in `virt.accounts.server`. A launch with no signal or a
  workout going hands the page the session it had last (`virt.account.handed`: which item, never a token), since the
  page's offline copy is tied to it. A Virt 401 on `me` tries the old session before signing out. A Virt item whose
  `from` doesn't match the old item (an older build wrote it since) is dropped (`AccountPlan.dropsVirt`). New sign-ins
  use Virt's path unless the server is known not to have it. Sign out uses each session's own path and drops both items
  (`Leave.forgets`); a launch with no door saved (an older build's sign-out leaves the Virt item) drops both too and ends
  a Virt session found there, never before the first unlock (`AccountPlan.clearsLeftoversAtLaunch`). Delete account goes by `AccountPlan.deletePlan` with a fresh answer from the server: an old session
  is swapped first and deleted on Virt's path, so a delete in Virt deletes only Virt; the old path only on a server with
  no Virt accounts. Only the server's `deleted: true` is a delete (`DeleteAnswer`); a 503 says the account wasn't
  deleted and offers Try again. Account calls never follow a redirect (`NoRedirects`).
- The first screen (Tyler, Nov 23; rebranded Dec 2026): pure black, the flat cream VIRT wordmark (`VirtWord`, cropped
  from `docs/brand/virt-wordmark-flat.svg`; never re-letter it), "Strength is a virtue. Earn it.", Sign in with
  Apple at the bottom, and "For ages 13 and up. Terms · Privacy" (virtstrength.com/terms and /privacy since Dec 5;
  SwiftUI links, so they open in Safari). With a friend's link waiting for the sign-in and nothing else to say, it says
  "Sign in to add your friend." (Dec 17, 2026). **The studio's Cloudflare sign-in is gone from Virt
  (Tyler, Nov 23): one sign-in screen for everyone.** Only the test build still opens that door, for its stand-in
  pages (`Door.atLaunch`, `studioAllowed`). On Tyler's phone a sign-in that can't reach his Training says so, and an
  unlinked Apple ID is asked to link in the studio on the web, never made a friend's account (`Door.ownerStep`).
- **The email door (Tyler, Dec 31, 2026; `docs/email-signin-2026-12.md`; VirtCore's `EmailSignIn.swift`,
  `EmailSignInTests`; the app's `App/EmailSignIn.swift`):** under Sign in with Apple, a second pill of the same size,
  "Continue with email" (dark surface, cream words; Apple's white button stays first), for signing in and signing up
  with an emailed 6-digit code, no password. `POST app.virtstrength.com/live/train/account/email/start` `{ email }`,
  then `email/verify` `{ email, code, name?, age13? }`; an address with no account gets one more step (first name,
  "I'm 13 or older", Terms and Privacy, Create account). The code screen's rules are `EmailCode` (six digits, sent on
  the sixth, a new code after 30 s, good for 10 minutes). The answer is a Virt session kept by `FriendKeeper.signedIn`
  like Apple's, with one added optional field, `via: "email"`: Delete account shows Apple's sheet only for a session
  made with Apple (`AccountPlan.deleteAsksApple`), and Settings says "Signed in with email". **The pill shows only on
  the server's word** (`EmailOffer`: an empty-address `start` asked once a launch from the first screen, 400 `email` is
  yes, 404 is no, kept a day in `virt.email.offer`; no answer and nothing kept: no pill), so until the server's switch
  is on the first screen is exactly as before. With the pill up, "Try a workout" is plain words under the two pills.
  The test build never asks the real server: `-uitest-email` is a stand-in (code 123456; `VIRT_EMAIL_OFFER` `off` or
  `none`), and `-uitest-signin` with `VIRT_SIGNIN_PAGE` draws one still state of the sign-in screens per launch
  (`App/SignInGallery.swift`). Tyler's owner session is never made here.
- **Adding an email to the account you have (Jan 1, 2027; `docs/email-signin-2026-12.md`; VirtCore's `EmailLink.swift`,
  `EmailLinkTests`):** so someone with an Apple account doesn't make a second one by email. The settings sheet's "Sign-in
  methods" (only when email is offered, only for a Virt session, never the owner's) shows Apple and/or the masked email, and
  "Add an email": the email door's own screens with a `link`, `POST account/email/link/start` and `link/verify` with the
  session as a Bearer token. `has` and `taken` get their own screens (nothing was changed; accounts with training are never
  merged); `401 session` is checked with the server first, then leaves through `signInRanOut`. What an
  account has is the server's word when it gives one (`me`'s optional `methods`, read at launch and as the sheet opens:
  `EmailLink.methods`, `FriendSession.withMethods`; absent is "not known", never "none"), else what the session and this phone
  know; kept in optional session fields (`appleLinked`, `emailLinked`, `emailMasked`, never the address). One dismissible card at the top of that sheet only (`EmailNudge`,
  `virt.email.nudge.done`), never with a workout or walk going. The profile step points Apple users back. The test build:
  `-uitest-email-link`.
- **The website's "Open app" (Jan 1, 2027; VirtCore's `OpenLink`):** `/open` and `/open/*` on both hosts only bring Virt
  forward (Training, or the first screen). Nothing of the link is read, held or handed to the page. A page on
  virtstrength.com must link to app.virtstrength.com/open: iOS keeps a same-domain link in Safari.
- "Try a workout" (website #806, switch `training-guest`): the first screen's second button opens
  app.virtstrength.com/try (or the bundle's /try) on the friends' door with no session (`guest`, never saved). The
  page's own Sign in with Apple sends `{ type: 'signIn' }` on the bridge, and Virt shows its first screen over the
  workout, with "Back to the workout". Signing in opens their Training, where the page keeps the workout they just did.
- Virt's settings from the page: Virt sets `kineticApp.settings: true`, and the page's "Account and app settings" row on
  You sends `{ type: 'settings' }` on the bridge; Virt opens its settings sheet (sign out, Delete account), so account
  deletion is one tap from inside the app. Never for a guest.
- The streak's morning nudge: `today` may carry `streak`, `streakAtRisk` and `streakAtRiskTomorrow` (website #804);
  with reminders on, Virt sets one plain notification at 9:00 on such a day (`ReminderPlan.streakPlan`). "Remind me"
  asks iOS for alerts, and if iOS has them off for Virt, offers the way to Settings.
- A friend's web view opens only app.virtstrength.com inside (not the old address); the studio and everything else go
  to Safari. Signing out of either door clears the widgets' `today`, the reminders, any timer, and that door's sign-in
  on the phone (both Keychain items, and every website data record but the studio's).
- **The one-time flush off the old address (build 120, VirtCore's `HostMove`, `App/BundleMove.swift`):** a page that
  ran from train.time2play.live may have saved a workout or walk in that address's own storage. Only when WebKit keeps a
  record for that address on the phone (none: done, no load), once, on the friends' door with a session, a signal and
  no workout or walk going, Virt loads https://train.time2play.live/ hidden with the session handed to that page only,
  for up to 10 seconds, before Training opens; three tries with something still waiting, or three loads that never
  finished because the address is blocked or gone with the phone online (never for a bad connection), and it's done (`virt.host-moved`, `virt.host-move-tries`, `virt.host-move-misses`; the earlier
  `virt.bundle-moved` is left for the build before). Never for a guest; a sign-out stops it first. A later build drops
  it with the old address (the website's plan, Stage 3).
- Virt's own `apple` accepts only `com.tyleralocke.virt` as the Apple token's audience; the friend's page is a 404
  until Tyler approves the `training-friends` switch.

## Training's screens inside the app (the bundle, tyleralocke#822)
The plan and the contract with the website are wayloncore/tyleralocke#822. The rules are VirtCore's
`TrainBundle.swift` (tested on Linux); the app's side is `App/BundleStore.swift`, `BundleScheme.swift` and
`BundleMove.swift`.
- **Where it comes from:** the website's build lists every file its four pages need in
  `https://app.virtstrength.com/app/manifest.json` (sizes and SHA-256s; builds up to 119 read the same bytes at
  train.time2play.live). The website's release that adds app.virtstrength.com must be live before a build is made.
  `scripts/fetch_bundle.py` runs in testflight.yml and mac.yml before the project is generated, checks every file, and
  fills `App/Bundle/` (`manifest.json` and `files/<path>`; only its `.gitkeep` is in git), which the app embeds as a
  folder. A 404 for the manifest means no bundle, except in testflight.yml, which runs it with `--require`: there a
  404, no answer or a wrong hash fails the build. The Mac run only warns and builds without one.
- **When it's used:** only when the build shipped with a bundle. Then the friends' door, the owner's session and a
  guest load `virt-app://train/` (a `WKURLSchemeHandler`; `"virt-app:"` in `WKAppBoundDomains` makes the scheme
  app-bound, the list's last entry) instead of the website, the page is told `kineticApp.bundled` and
  `window.VIRT_API_BASE` (and `T2P_API_BASE`, the same value), and its API calls go to https://app.virtstrength.com
  with the session as a Bearer token.
  **With no shipped bundle, Virt loads the website exactly as before and never downloads one.**
- **Updates:** on launch and when the app comes forward (at most every 30 minutes, never during a workout)
  `BundleStore` asks for the manifest, fetches only the files it doesn't have (https, that host only, no cookies),
  checks every hash, and keeps the version in Application Support/Bundles/<version>/. It's used from the next
  launch, never swapped under a running page. The newest, the one before and the shipped copy are kept.
- **The fallback:** a version that has never posted a `kinetic` message gets 8 seconds from the start of its first
  load; if it stays silent it's marked failed (never tried again by this build) and Training reloads from the one
  before, then the shipped copy, then the website. A new app build starts from its own shipped copy.
- **Moving from the old way:** builds up to 119 loaded the old page once, hidden, for up to 10 seconds so it could
  send a workout it had saved (`virt.bundle-moved`). Build 120 runs the same load as its flush off the old address
  (above, `HostMove`, its own keys), bundled or not.
- **Testing:** `cd Core && swift test` covers the rules. The UI tests never read the embedded bundle or the network:
  `-uitest-bundle` makes a three-file bundle in the test build (`BundleFixture`), and without it there is no bundle,
  so every older test runs the website path. The status line shows `page <address>` and `bundle <version>`.

## The bridge (the website owns it)
Lock-screen buttons go to the page as `{ command, at }` (Dec 2026, audit M2; `PageCommand.button`; today's page reads
the command as before), and the board keeps a lock-screen Pause's time left when the page answers late. An activity he
swiped away isn't started again for that countdown (`ActivityDismissal`, M7). A bundle version is proven only by a
real message (`BundleCheck.healthy`, M5); one that spoke but showed nothing in 20 s on two launches is failed
(`BundleState.strikes`, added, optional), and Settings has "Load Virt from the website" while bundled.
Between steps (Dec 2026, audit H2): a natural `timer.end` of a countdown whose `upcoming` the page already sent rolls
straight on to that step (`TimerBoard`), and with nothing on the board mid-workout the Live Activity is kept for 120 s
showing what's next in words (VirtCore's `ActivityPlan`, `TimerDisplay.between`), only ever updated, so the page's
next `timer.start` updates the same activity even with Virt in the background. Activity updates go out one at a time,
newest wins. A same-id `timer.start` replaces `upcoming` (none means none). Lock-screen Skip moves only an interval on
to its next phase; on a hold or rest it ends it, as the page does. Live Activity push is planned in
`docs/next-native.md` (not built); push itself is built for Friends (below).
Walks (Dec 2026, built; the page's contract is `docs/walk-bridge.md`): the page posts `walk.start/pause/resume/stop`
and `openLocationSettings`, Virt answers `kinetic:walk` (meters, seconds, steps, never a place) and sets
`kineticApp.walks = true`. The rules are VirtCore's `WalkBoard` and `WalkFilter` (five plain rules, docs/walk-bridge.md "Measuring": drop fixes
worse than 30 m, drop jumps, one Kalman smoother with iOS's Doppler speed, moving or not by iOS's speed when it
gives one, else by steps in the last 5 s, count only past the smoothed position's own noise; moving time from the clock, pace over the last 200 m,
the 30-minute quiet rule, restore; `WalkTests`, `WalkAccuracyTests` with noise at the stated accuracy, whose numbers
core.yml prints; the walk file is written at least every 5 s with Virt in front, 15 s away; GPS turned down
while paused, and nothing redrawn off the screen, for the battery, Dec 29; the drawn line is smoothed by `RouteLine`, and cut into passes by `RouteLine.passes`, so the same street twice looks like twice (never moved apart), drawing only: the kept points and
the distance never change; `-uitest-routes` is the gallery of made-up routes); the sensors are `App/Walks.swift` (`CLLocationManager` When In
Use, `allowsBackgroundLocationUpdates`, `CLBackgroundActivitySession`, `CMPedometer`), the route and board are kept in
`Application Support/Walks/current.json` (`completeUntilFirstUserAuthentication`), deleted on save or discard, never
logged or sent. However it ends (the map's, the page's or the Lock Screen's Finish, the quiet rule, Location off), a walk or run
waits there up to 24 hours for the page's Save or Discard, through a relaunch (Dec 31, 2026; `WalkBoard.waitsForAnswer`,
`stopIsTheAnswer`); hearing the event isn't an answer; a `walk.start` meanwhile brings its summary back; the Lock Screen
shows only one that ended with Virt away, 30 minutes at most, never over a timer (`WalkRule.display`). A walk and a workout timer never run at once (`WalkRule`: `busy` while a countdown runs or is paused, and timer
starts, resumes, buttons and Siri's rests ignored during a walk; since Dec 18 a walk may start with a workout open, as a part of it).
The Live Activity shows a walk through an added optional `TimerDisplay.walk` (no new `kind`, so the build before reads
it as a stopwatch labeled "Walk"), with Pause/Resume and Finish (`WalkCommandIntent`, the same lock-screen rules as
`TimerCommandIntent`). Its Lock Screen card says the name once (Tyler, Dec 19: the caption with the figure, "WALK OR
RUN"; a "Paused" line only when paused), and the compact Dynamic Island shows the figure and the walk's time on the left
(`WalkCompactTime`, counted by the system) and the distance on the right; no saved field changed. A walk's first start (Dec 19, 2026, after build 123 ended Tyler's first walk at 2 seconds; VirtCore's `WalkAsk`,
`WalkStartTests`): with location never asked, Virt asks iOS and starts nothing until it answers (no board, clock, map,
pedometer or Live Activity); Allow starts the walk then, Don't Allow is the page's 0-second `denied`; what iOS says is
read fresh at every start (never a refusal remembered), and a Core Location error ends a walk only when iOS says
location is off right then. As Virt comes forward: a start still waiting reads iOS again, and once more 2 s on; still
unanswered with Virt in front (he left during the question, or iOS showed none), the page hears the 0-second `denied`,
never asked again by itself (Virt not in front then, as when iOS puts its question up again: it waits on); a walk going
with location unanswered (an Allow Once that ran out) is asked then (or as it is restored, if Virt is already in
front: whichever comes second), once for that walk each launch. Besides the page's
own `walk.stop` for it (or a newer start taking it over), only a sign-out (`startFresh`) drops a waiting start, never
`endWalk`. The test build's `-uitest-walk` feeds made-up fixes (1.4 m/s north, or `VIRT_WALK_SPEED`) with
no permission ask, unless `VIRT_WALK_PERMISSION` stands in for iOS (`ask`, answered after `VIRT_WALK_PERMISSION_AFTER`
seconds, 3, with Allow, `VIRT_WALK_ANSWER=deny`, or `none` for a question that goes away unanswered; `deny`: off already); the status line says `walk asking`,
`walk-asks <n>` and `walk-time <s>`.
Walk or run (Tyler, Dec 18, 2026; one activity, no run mode, no auto-pause; the contract is `docs/walk-bridge.md`,
"Walk or run"): Virt sets `kineticApp.walkMap = true`. A `walk.start` with `unit` ('mi' or 'km'; added optional
`weekLine`, `weekFraction`, `part`, checked by `Limits`) is a walk or run: the board keeps the moving time at each full
unit (`WalkBoard.marks`), the page hears `splits`, `paceSecPerUnit` and, once it's over, `finished` with `last`,
`fastest` and `route`; Virt's own map comes up over the page (`WalkMapScreen`, Tyler, Dec 18, 12:40 PM: "a simple map
no extr bubbles ... incredibly intuitive": Apple's own map following you with one route line, a small dot where you
started and your position dot, nothing else; a small "Paused"; the way back to you only after you've moved the map;
the card is Time and Distance, big, side by side, the average mile under them, Pause or Resume and Finish, which asks
once, in a plain alert with Finish and Keep going (Dec 19: the confirmation dialog drew as a stray "Finish" pill over the back arrow on iOS 26), and every button takes a tap anywhere on its shape (`.contentShape`); Light or Dark as the phone is, this screen only; the chevron minimizes, `walk.show` brings it back). `WalkRule`: a walk may start with a workout open, never while a countdown runs. The route is kept for
the page's answer (`walk.keep`, `walk.discard`, `walk.delete`; 24 hours unanswered; Delete account) under the account's
mark (`RouteOwner`: a salted hash of the server's own account id from sign-in, exchange or `me`, kept on the session as
`FriendSession.accountMark`, a fixed mark for the owner; until the id is known the Apple ID's mark or the session's
own line, and earlier marks' routes move under it, `marksBefore`, `RouteStore.adopt`; never a token), and served as
`virt-app://route/<id>.png?theme=&w=` (the same plain map, one line, a small dot at each end; it holds up at w=320 for
History's rows) by the bundle's scheme handler (its `train` host untouched); `walk.map` shows it full screen. An older page's walk (no `unit`) is exactly as before. The test build's `VIRT_WALK_THEME` (light or dark)
stands in for the phone's setting; the status line says `units <n>`, `routes kept <n> finished <n>`, `pictures
<served>/<refused>` and `walkmap up|down`, and goes see-through over the map (still readable by the UI tests).
Walking together (Tyler, Jan 1, 2027: "Just time and distance"; `docs/walk-bridge.md`, "Walking together"; VirtCore's
`WalkTogether.swift`, `WalkTogetherTests`; the app's `App/WalkTogether.swift`, `TogetherCourier`): Virt sets
`kineticApp.walkTogether = true` on the friends' door, never a guest. The page posts `walk.together { id, room, name,
joined, ready }`; the live walk then shows the friend's one line under the numbers (`FriendLine`; `FriendNumbers` with the
sheet open, and Stop sharing), and `kinetic:walk` carries `friend`. Asked every 15 s in front and about once a minute
locked, carried by the walk's own location updates; at once for a pause, a resume and the finish. Kept as `together` in
the walk's file (added, optional). **Pending Tyler's approval with the website's switch**: this sending, and the sheet's
Small at about 20 percent of the screen (`friendShare`) instead of 15 on a walk with a friend, still exactly two
positions. The walk never waits for it or changes because of it.
Fasting (Tyler, Dec 15, 2026; `docs/fasting-2026-12.md`; VirtCore's `Fasting.swift`, `FastingTests`; the app's
`App/Fasting.swift`): Virt sets `kineticApp.fasting = true` before every load, and the page posts `{ type: 'fasting',
now: { start, end } | null, next: { start, end } | null, later?: [{ start, end }], alerts: [{ id, at, title, body }] }`
(epoch ms) on load and whenever fasting changes (`later`, Dec 16: the scheduled fasts after `next`, the first 14, a bad
entry dropped on its own). Virt keeps it for the widget (SharedStore's `fasting`) and replaces every pending fasting
notification with `alerts` (an empty list clears them): `virt.fasting.<id>`, category and thread `virt.fasting`, a plain
alert with iOS's default sound and only the page's words; the reminders' are never touched. A number out of range, a
fast whose end isn't after its start or that's over 73 hours, or no `alerts` list makes the whole message invalid; the
first 40 alerts are read; a bad id (1 to 40 of `A-Za-z0-9:_-`), no time, a repeated id or no words drops that alert;
titles are cut to 60 and bodies to 120; one past or more than 8 days ahead is dropped (`Limits`, `SafetyTests`). 40 and
the reminders' 8 fit iOS's 64 pending. Nothing is scheduled while iOS has notifications off or has never asked; iOS is
asked only on the page's `{ type: 'fastingAlertsAsk' }` (an `AppRequest`), only if it never has, and once its question
has closed the page hears `kinetic:prefs` (its answer); `kineticApp.prefs` and every event carry `notificationsAsked`
(Dec 16: false while iOS has never asked; left out until iOS has been read once this launch); the way to Settings is
`openNotificationSettings`. A replacement takes out the fasting ones not on the list (never one due within 2 s), then
adds the list (never one due within 1 s; `FastingPlan.replacement`, `wait`). The kept list is put back when Virt comes
forward only for someone signed in on a door that can have fasting, and only a list their page sent since this launch
(`FastingPlan.reapplies`). A guest's fasting messages and asks are ignored; a sign-out, a delete, a session that ran
out (`AccountPlan.Leave.clearsFasting`), opening a guest and a launch with no one signed in
(`AccountPlan.clearsLeftoversAtLaunch`) clear the pending and delivered fasting notifications and the widget's copy (a
sign-in-again keeps them until such a launch). The widget walks `now`, `next` and `later`: a fast going (or a
scheduled one whose start has come: it starts by itself) shows "Fasting", the time left with its units (Tyler's rule:
a time that reads like a clock carries its units; the system's relative text, "6 hr, 29 min", "1 day, 17 hr", which
counts by itself; in the small circle, words its timeline changes, "6 hr", "29 min") and "ends 8:30 AM" (the day's
name when it isn't today); between fasts, "Next fast" and its start (the day as its own line in the small widget);
after the last known one, "No fast running"; before the first unlock, when the keychain can't be read, the caption and
the hourglass only. Its timeline has an entry at each start and end, at midnight, and where the circle's words change,
and always asks again by the next local midnight (in 15 minutes when the copy can't be read; never "no more"); the app
reloads it at launch, coming forward, a clock or time-zone change, and new fasts. The test build's status line says
`fasting <n> alerts · widget <state> · notify <permission>`, then `loaded <n>` (pages the web view finished loading) and
`restarts <n>` (times WebKit's content process ended; the test build then gives its stand-in page again, since
reloading would fetch the stand-in's made-up address).
Friends (Tyler, Dec 17, 2026: "I scan the QR Code and it takes me to the website not the app ... if able all through
the app"; `docs/friends-2026-12.md`; VirtCore's `FriendLink.swift`, `FriendLinkTests`; the app's `App/FriendLinks.swift`
and `App/Scanner.swift`). The contract with the website's builder, fixed both ways:
- **Universal links.** Associated Domains on the app only (project.yml); the website serves apple-app-site-association
  on app.virtstrength.com and virtstrength.com for appID `6WK983RXJT.com.tyleralocke.virt`, paths `/f/*`. iOS hands
  Virt the link (SceneDelegate: `options.userActivities` on a cold launch, `scene(_:continue:)` on a warm one). Virt
  keeps only the path and its `s`, checked (`FriendLink.path(from:)`): https, one of those two hosts, no port or
  name and password, `/f/` plus a code of 4 to 16 of `A-Za-z0-9-` (one trailing "/" allowed), and the first `s` if it's
  1 to 64 of `A-Za-z0-9_-` (a bad `s` is dropped; the code still counts). Every other query item and the fragment are
  dropped; anything else isn't a friend's link and is ignored. The path is rebuilt from the checked parts only.
- **Handed to the page** as `window` CustomEvent `kinetic:link`, `detail: { path }` ("/f/Ab12-cd?s=x_Y-9"), only on the
  friends' door with a session (a friend's, or Tyler's owner session there), never a guest, never the test build's
  studio door, never under the first screen (`LinkPlan.handsOver`), and only once the page has posted a `kinetic`
  message since it was loaded for whoever is signed in now (any message counts; VirtCore's `PageListens`: a change of
  door or session, in openDoor, openGuest and leaveDoor, or a load starting, stops the page showing from counting until
  the next page commits, so a link never goes to a page being replaced, such as a guest's workout while its person
  signs in; a load that fails before its commit leaves that page counting again unless the door changed). Until then it's held on
  the phone (`PendingLink`, `virt.pending.link` in UserDefaults, a new key; the newest only; dropped after 24 hours)
  and handed over after the page's next message, then removed once the event's script ran. A sign-out, a delete or a
  session that ran out drops it (`LinkPlan.forgetsHeld`, Dec 18; a sign-in-again keeps it, as it keeps fasting), so the
  next person never gets it. A guest or a signed-out phone keeps it for after sign-in: the first screen says "Sign in to add your friend." when it has nothing else to
  say, and a link that arrives while a guest is trying a workout brings the first screen up over it ("Back to the
  workout" stays). A friend's link on the page that would leave Virt (bundled mode, or the website's address) is
  taken the same way instead of opening Safari. `window.kineticApp.links = true` before every load.
- **The page's first word.** With `links`, the page posts `{ type: 'ready' }` first, even on the website (tyleralocke
  #1060), so a held link always has a message to wait for. It counts as the page having spoken (after the next commit)
  and nothing more (`BridgeMessage.isReady`; the bridge handler returns on it before the board): never a sign of the
  workout (the board's `lastMessageAt` is untouched, so no screen kept awake, no live workout, no Live Activity between
  sets) and never a bundle's proof (`BundleCheck.healthy`); it calls the bundle's 8-second start watch off and hands
  held commands to the page, as any message does.
- **Scanning inside Virt.** `window.kineticApp.scan = true` when this phone can scan (VisionKit's
  `DataScannerViewController` where supported, otherwise any camera with AVFoundation's QR reader; left out otherwise,
  and never on a guest's page: `ScanPlan.tellsPage`).
  The page posts `{ type: 'scanCode' }` (`AppRequest.scanCode`); only for someone signed in (`ScanPlan`; a guest's or a
  signed-out page's is ignored, and so is a second one while the scanner is up). iOS asks for the camera the first
  time. The scanner is full screen, black with a gold frame, "Point at a friend's Virt code" and Cancel; QR codes
  only; a code that isn't a friend's says "That's not a Virt friend code." under the frame and scanning goes on. The
  page hears `kinetic:scan` with `detail` `{ path }` (the same check: `FriendLink.path(fromScan:)`), `{ cancelled:
  true }` (Cancel; another sheet up; a phone that can't scan; the scanner taken away without an answer) or `{ error:
  'camera-off' }` (access denied or restricted); then the page may post `{ type: 'openAppSettings' }`
  (`AppRequest.openAppSettings`), Virt's own page in Settings. Nothing from the camera is kept or sent anywhere:
  only the checked path goes to the page (`FriendLinkTests` reads the scanner's source for it).
  `NSCameraUsageDescription` says so plainly ("to scan a friend's Virt code, or to take a photo").
- The test build: `VIRT_TEST_LINK` stands in for iOS opening Virt with that link at launch (the unsigned simulator
  build has no Associated Domains); `-uitest-scan` is the scanner's screen with no camera, reading one fixed code
  (`https://app.virtstrength.com/f/TEST-1234?s=uitest_1&utm_source=qr`, with spaces around it) on a launch's first
  scan after `VIRT_SCAN_AFTER` seconds (2), through the same check; a later scan waits for Cancel;
  `VIRT_SCAN_CAMERA=off` stands in for camera access off. The status line says `link held|none · links sent <n> · scan
  <last answer>`.
A sent walk's map (Tyler, Jan 1, 2027; `docs/walk-send-map.md` is the contract; VirtCore's `RouteShare.swift`,
`RouteShareTests`; the app's `App/RouteShare.swift`): `kineticApp.walkSendMap = true` on the friends' door, never a guest.
The page posts `walk.route.send` or `walk.route.get` with `{ id, item }` and hears `kinetic:walk-route` `{ op, id, item,
state }` (`sent`, `none`, `stored`, `gone`, `failed`). The app posts, fetches and then deletes the line (an encoded
polyline, 5 decimals, 2,000 points at most) at `/live/train/friends/walk-map`. A received route is a `KeptRoute` with
`received: true`, in the friend's own `kept/`. The test build keeps a stand-in server in memory; the status line says
`map sent <n> got <n> done <n> (<last>)`.
Friends' push (Tyler, Dec 18, 2026: an invite arrives with Virt closed; `docs/push-2026-12.md`; VirtCore's `Push.swift`,
`PushTests`; the app's `App/Push.swift`). The contract with the website's server, fixed both ways:
- **Asking.** `window.kineticApp.push = true` before every load on the friends' door (a friend, or Tyler's owner session
  there), never a guest, never the test build's studio door (`PushPlan.tellsPage`). The page posts `{ type: 'pushAsk' }`
  (`AppRequest.pushAsk`): iOS asks only if it never has (alert and sound, no badge), then Virt registers if allowed;
  already allowed, it registers with no question; off in Settings, nothing (`PushPlan.askStep`). Once iOS's question
  has closed, `kinetic:prefs` as today (`notificationsAsked: true`, `pushAllowed`); the token follows by itself. Already
  allowed (the reminders or fasting asked): registered at launch, coming forward, a sign-in and a session swap, never
  asked (`PushPlan.registers`). Virt never asks on its own. `kineticApp.prefs` and every `kinetic:prefs` may carry
  `pushAllowed` (optional, last): whether iOS lets Virt show notifications (the website's reading, tyleralocke #1061;
  `notificationsAsked` tells never asked from off); left out on a page not told `push` and before iOS has been read
  (`PushPlan.pageAllowed`).
- **The token.** `POST https://app.virtstrength.com/live/train/push-token`, the page's session as a Bearer token (a Virt,
  old-path or Tyler's owner session: wider than the contract's "a Virt session" on purpose, since Tyler is `owner` in
  Friends), `{ build, env, token }` (`env` from the Info.plist's `VirtPushEnvironment`: production, or sandbox for
  development; anything else sends nothing). Again only when the token, the session, the build or the environment
  changed: `virt.push.sent` (a new key, `PushSent`: a salted SHA-256 mark and the token, never the session), kept only
  on a 2xx. No answer (no signal): again when Virt comes forward; any other answer (a 404: Friends isn't open to that
  account) waits quietly for the next launch (`PushPlan.triesAgainThisLaunch`; the server takes 20 an hour). A sign-out, Delete account or a session that ran out (`PushPlan.deletesToken`) never waits
  on push: a POST on its way is cancelled, what was sent is forgotten at once, and `DELETE` the same path with `{ token }`
  for each token the server may hold (`PushPlan.tokensToDelete`: the one a POST on its way was sending, and the one the
  server took last) goes with the leaving session in the background (3 s each, under a background task). A sign-out ends
  the sessions on the server after that DELETE; Delete account goes on at once (the server drops a deleted account's
  tokens; a delete that doesn't go through sends the token again). A POST is remembered only by `PushPlan.remembers`
  (kept, not cancelled, the same session). `FriendAPI.send`: no redirect, that host only, nothing logged. One step at a
  time (`PushHub.after`), each after the last leaving DELETE.
- **Showing.** With Virt open a Friends push shows nothing (a remote notification or thread `virt.friends`; the page has
  its own live banner; VirtCore's `ForegroundShow`); in the background iOS shows it. Fasting's (banner and sound) and
  the reminders' and old timer alerts' (nothing) exactly as before.
- **Tapping.** Only the default action. The push's `p`, `/friends` or a friend's link path that passes `FriendLink`'s
  check (`PushPlan.path(fromPush:)`, `PageLink.isPath`), goes through the held link (`LinkInbox`, `kinetic:link`, every
  rule above) only for someone signed in when it's tapped (with no shell yet: the saved door is the friends' one;
  `PushPlan.tapStep`). A held `/friends` never makes the first screen ask to sign in (`PageLink.asksToSignIn`); build
  122 drops one as not usable.
- **Clearing.** Thread `virt.friends`: its delivered notifications go when the page's address ends in `#friends` or
  `#friends/...` with Virt in front, as Virt comes forward and as the page moves there (`PushPlan.clearsDelivered`).
- The test build never sends anything here (`-uitest`: the status line counts `posts` and `deletes`). `-uitest-push`
  stands in for iOS: `VIRT_PUSH_PERMISSION` (`allowed`, `denied`, else not asked), `VIRT_PUSH_ANSWER` (`no`, else yes)
  and a made-up token (32 bytes of `ab`). `VIRT_TEST_PUSH_TAP` (a push's payload, JSON) stands in for a tap, through
  `AlertPresenter.tapped`, at launch or after `VIRT_TEST_PUSH_AFTER` seconds. The status line says `push <permission> ·
  token <first 8> · posts <n> <env> build <n> · deletes <n> · cleared <n> · tap <path|ignored|none>`.
The contract is the website's `docs/kinetic/bridge.md` (`src/lib/training/kinetic.js`). The page posts to the
`window.webkit.messageHandlers.kinetic` handler (keep that name: "Kinetic" was the app's working name) and takes
lock-screen buttons back as `kinetic:command` events. Don't change the website from here: if Virt needs more, open a
small `queue` issue in wayloncore/tyleralocke describing an additive change. Virt also reads `today` and
`set.logged`, sends `startToday` and `rest { seconds }`, and sets `window.kineticApp` before the page loads (#533, #550).
Log set (#573): Virt reads `set.next` (and `nextSet` on `timer.start`), the open exercise's next set, and sends
`{ command: 'log', at }`. The Live Activity shows the next set under the rest, and between sets the next set with a big
Log set; Log set starts the set's rest at once and shows the following set, since the page may be asleep
(`TimerBoard.logSet`). The same intent is a Control Center control (`LogSetControl`, iOS 18, in the widget extension).
In a superset or circuit (Nov 27) the page says what follows each set: `nextSet.then` (the sets Log set would log after
this one, in order: the next exercise of the round, never the same exercise again; empty when a timed exercise or the
end comes next), `nextSet.after` (what the rest it starts leads to, "Plank") and `rest` (the 15 s switch, or the
round's rest). Virt shows those instead of guessing (`NextSet.following`); an older page sends neither and Virt
guesses as before. A rest that reaches zero with no set to log shows what's next in words ("Plank · Rest over · up
next", `TimerDisplay.restOver`), never a clock left at 0:00: from the activity's own saved content when the page is
asleep, and from the board (`TimerBoard.restOver`) when the page ends its rest and says nothing more.
Virt already reads an optional
`upcoming` list on `timer.start` (the steps after this one, each `{ id, kind, label, endsAt }`) and the sound keeper
plays each of their zeros (the keeper is off since Dec 12, below; it keeps reading `upcoming` for when it comes back).
One press is one set (Nov 24, VirtCore's `LogPress`): presses within 0.6 s count once, nothing is sent when Virt's
board has no next set, and each `log` carries its own `id` (`{ command: 'log', at, id }`, additive) so the page can drop
a repeat. The board is kept on the phone (`virt.board` in UserDefaults) so a press that wakes Virt after iOS ended it
still knows the set. `today` may carry `live: true/false` (a workout is open on the page); Virt reads it
(`LiveWorkout`: no launch clip during a live workout, the sound keeper, no new bundle mid-workout), and falls back to
the 45-minute rule without it.
The week and the day list (Dec 4, the website's rules audit; all additive or the same shape, VirtCore's `Today.swift`,
`TodayTests`):
- `trainingDays: []` means **any days** (a number of workouts a week, on whichever days suit), never "no training
  days" (`TodayInfo.anyDays`, worked out, not saved). No day is a rest day by the calendar: a fresh `today` shows what
  the page says; a day-old one shows "Training" and the week's count ("2 of 4 this week"), a new week "0 of 4" with
  the last `weekPlanned` kept, never "Rest day" or "0 of 0" (`TodayStatus.countLine`, `footLine` ("Any days" on the
  medium widget when the line above it shows the count), `weekDetail`). A list with no usable day in it is skipped,
  not read as any days; a copy with no `trainingDays` reads as before. The widget gallery's "Any days" page shows it.
- **A day-old `today` never says what today is by the calendar, set days too** (Dec 6, final pass C8; the ordered
  week: the next workout in order is simply next, and a missed day doesn't make today a rest day). The page sends no
  field saying whether the ordered week is on, so this holds for every copy from another day. A fresh copy shows
  exactly what the page says (a rest day it reports included; with no `kind`, an older page's, the set days fill it in
  as before). A day-old one with set days shows what any days shows: "Training", the week's count ("1 of 3 this
  week"; a new week "0 of 3", the last `weekPlanned` kept, the count of days only when the page never sent one), the
  streak, and no next day or workout name (`next` is nil: the old name may be done or skipped by now). The medium
  widget's last line is then the set days ("Mon, Wed and Fri", `TodayStatus.days`), the plan's days, not a claim
  about today. Each family, Thursday after Wednesday's copy: small "Training / 1 of 3 this week" over the ring row;
  medium the same with the streak and "Mon, Wed and Fri"; Lock Screen circular the figure icon, rectangular "THIS
  WEEK / 1 of 3 done / 3-week streak", inline "Training · 1 of 3"; Week circular "1/3", rectangular "1 of 3 done /
  3-week streak" (or "Training"). The reminders still go by the set days (`ReminderPlan.plan` reads the calendar
  for a day-old copy, as before). The widget gallery's "Day old" page shows it.
- Reminders with any days (`ReminderLine`): no day reminders (`ReminderPlan.plan` needs days), only the streak's
  morning nudge. The page's `reminderLine` is "Any days · 9:00 AM nudge when your streak needs it"; Settings' switch is
  "Streak reminder" over "Any days, so no day reminders. With this on, one nudge at 9:00 AM on a day your streak needs
  a workout."; the first-time ask ("A nudge to keep your streak?") comes once the page sends `streak`
  (`ReminderLine.readyToAsk`). Set days read as before ("Training-day reminders", "A nudge on training days?").
- `weekDone`/`weekPlanned` are the week's count toward its number (the page caps `weekDone` at `weekPlanned`).
  `streakWeeks`, with the ordered week on, is weeks in a row the number was hit; "1-week streak", "3-week streak",
  nothing at 0, either way.
- Two exercises are a "Superset" and three or more a "Circuit" in the page's words. Nothing in Virt keys on either
  word; a round's rest stays "Rest" with either (or the older "Pair") in front of "round 2 of 3"
  (`RestWords.isRound`), and a group named next is "Next exercise".
Settings through the bridge (the You tab; VirtCore's `Prefs.swift`, the app's `App/Prefs.swift`; the website documents
the same contract in its docs/kinetic/bridge.md). All additive:
- Before the page's scripts, every load: `kineticApp.prefs = { sounds: bool, soundStyle: <any id in soundStyles>,
  reminders: bool, reminderLine: '6:00 PM on Mon, Tue and Thu' (the any-days line with any days; '' when off or not known), notifications:
  'on'|'off', soundStyles: [{ id, name, group }], notificationsAsked?: bool }` ('off' only when iOS has them off; never
  asked, or a state a later iOS adds, reads 'on'; `notificationsAsked`, Dec 16, is false only while iOS has never
  asked on this phone, and is left out until iOS has been read once this launch, so the page says nothing then). No
  `lockAfter` since Nov 28 (Virt has no lock): the website reads it as optional, and absent means no Lock and privacy
  row on You (builds up to 100 still send it). `soundStyles` (Nov 27) is every style in display order, from VirtCore's `SoundStyle` (tested), so the page
  never keeps its own copy. Since the tone styles went (Nov 27), every `group` is "" (one plain list, no title; the
  field stays for the page).
  The page decides what to show by whether `kineticApp.prefs` exists.
- `kinetic:prefs` on `window` (CustomEvent, `detail` = the same object, and `kineticApp.prefs` updated in place)
  whenever one changes, from the page or Virt's sheet, and each time Virt comes forward.
- The page posts `{ type: 'pref', key: 'sounds'|'soundStyle'|'reminders', value }` (an older page's `lockAfter` is
  ignored quietly, like any key Virt doesn't know),
  `{ type: 'openNotificationSettings' }`, `{ type: 'deleteAccount' }` (a friend's door only, never a guest) and
  `{ type: 'signOut' }` (waits during a workout). **Ask once** (Tyler, Dec 5; VirtCore's `AccountAsk`): the page
  confirms both before it posts (the gold You's "Sign out of Virt?" and "Delete your account?" dialogs, the older
  Account's Keep it / Delete account box), so Virt shows no second alert: sign out happens at once, and Delete
  account goes straight to Apple's sheet (which can still cancel it) and the server. The settings sheet's own Sign
  out and Delete account keep their one native confirmation ("Sign out of Virt?", "Delete your account?"). Since
  Dec 30 there's an exception, for work that isn't saved yet (next bullet). The
  website's docs/kinetic/bridge.md still says the app's alert confirms after the page's; that line is out of date.
  Unknown keys and values are ignored; only from Training's own main frame. Virt's sheet stays, on the same values.
- **Nothing unsent is erased without asking** (Dec 30, 2026; `docs/unsent-2026-12.md`; VirtCore's `Unsent.swift`,
  `UnsentTests`): before a sign-out or Delete account Virt asks the page what isn't in the account yet (window event
  `kinetic:unsent`, `{ id, send }`; the page answers `{ type: 'unsent', id, workouts, refused, walks, walksRefused?,
  drafts, plan, notes }`), and warns with "Not saved yet": Try again, Sign out anyway, Cancel (`ShellController.mayLeave`,
  `LeaveWarning`). No answer is "Virt can't check", never "nothing waiting". Delete account is warned the same way and
  never held up. The page's `signOut` and `deleteAccount` with `checked: true` (it looked and asked) go straight on. A
  sign-in that ran out goes through `signInRanOut`, never straight to `leaveDoor`: the page's data, a walk going and
  held Log set presses stay for the same person's next sign-in (`Leave.ranOutKeeping`; `KeptWork`, `virt.kept.work`,
  marks only) unless the page says nothing is waiting; someone else signing in is asked first, and the first screen's
  second button is then "Sign out anyway", not "Try a workout". The test build's `dbg-ranout` stands in for the server's
  401, and `dbg-walkstop` is the Lock Screen's Finish for a walk.
- Sounds off is quiet everywhere Virt controls: no sound in the app and no sound keeper (so nothing on the Lock
  Screen either). The reminders keep iOS's sound.
- The screen stays awake only in the workout (`TimerBoard.keepAwake`): `today` may carry `screen: 'workout'|'other'`;
  with it, awake only on the workout screen (a countdown, or a sign of the workout within 45 minutes); without it,
  only while a countdown is running.

## Lock-screen buttons, alerts, the intro and the cover (Nov 24; no app lock since Nov 28)
- The Live Activity's buttons and Control Center's Log set are `TimerCommandIntent`, a `LiveActivityIntent` and an
  `AudioPlaybackIntent` (the kind music apps' lock-screen buttons use; Nov 25) that says outright it runs while locked
  (`authenticationPolicy = .alwaysAllowed`), never opens the app (`openAppWhenRun = false`; iOS 26 `supportedModes =
  .background`), and touches only what a locked phone allows after its first unlock (keychain copies "after first
  unlock, this phone only", moved at launch if not: `App/LockedRead.swift`, VirtCore's `LockedAccess`). It never asks
  iOS for alert permission. Nothing in a workout does (the timer has no notifications); only turning on the reminders
  (`Reminders.turnOn`) or fasting's notifications (the page's `fastingAlertsAsk`) asks, with Virt open. Every reason iOS could ask
  for an unlock, with Apple's words, is in `docs/lock-screen-buttons.md`; VirtCore's `LockScreenButtonsTests` reads
  every button's intent from the source and fails if any of this goes.
- A Log set press with no page to hand it to (iOS started Virt just for the press, or Training was loading) is held on
  the phone (`PendingLogs`, `virt.pending.logs`) and handed over when the page is up, with its moment and id.
- **The sound keeper is off (Tyler, Dec 12, commit b8bbb1e):** switching to another app mid-workout quieted, then
  stopped, his music ("take it out of the lock screen and figure out and build that later"). With the phone locked or
  Virt away there's no sound and Virt never touches the audio session; the Live Activity still shows the timer, and the
  app plays its own sounds while open, as before (`Engine.updateKeeper`: `run` needs `-uitest-keeper-away`). Only the
  test build's `-uitest-keeper-away` still runs the keeper, so `testSoundKeeperFollowsTheTimer` keeps checking it for
  when it comes back; `testSoundKeeperStaysOffWhenVirtLeavesTheScreen` checks it stays off. The bullets below on the
  zero sound with the phone locked, the keeper not playing, and the trade-offs describe the keeper as built, for when
  it's rebuilt; none of it runs in Release now.
- The zero sound with the phone locked, and no notifications (Tyler, Nov 27: "I don't want all those
  notifications"; `App/BackgroundSound.swift`, VirtCore's `SoundKeeper`). A workout-timer zero never schedules a
  notification, in any case (build 90's sound-only one was silent: iOS plays a notification's sound only with words to
  show). Virt plays the zero itself, the way interval-timer apps do. While a workout is going (a zero ahead within 45
  minutes, or a live workout between sets or paused with a sign of it within the 45-minute rule:
  `TimerBoard.recentlyActive`, where a zero still ahead doesn't count as a sign; and 15 s after the last zero,
  `SoundKeeper.margin`), Virt is off the screen and Sounds is on, the
  **sound keeper** holds the audio session in `.playback` with `.mixWithOthers` (his music keeps playing, untouched;
  no ducking while locked), keeps Virt running with a silent loop (the `audio` background mode, `UIBackgroundModes` in
  project.yml), and schedules every zero ahead (the running step and each `upcoming` one) with
  `AVAudioPlayer.play(atTime:)`, each zero's sound starting with its three-second count-in (below). Every timer change (pause, resume, ±15, skip, a
  lock-screen Log set, which runs in the app as an `AudioPlaybackIntent`) schedules them again. It starts as Virt
  leaves the screen (`sceneWillResignActive`, while iOS still lets audio start) and stops, with the session back to
  `.ambient`, when Virt comes forward, the workout ends or goes quiet, or Sounds is turned off. Never outside a workout.
- If the keeper can't play (a call, Siri or an alarm took the audio, the session wouldn't start, or iOS ended Virt),
  those zeros are simply silent; the keeper starts again when the interruption ends (or at the next timer change,
  10 s on, if iOS never says it ended), and a route change (headphones in or out) schedules the zeros again. The Live
  Activity still shows the timer. While Virt is open there's no keeper: the app plays its own sound (and ducks his
  music for it), and a zero the keeper already played never plays again.
- Timer notifications from earlier builds are only cleaned up (`TimerAlerts`, category and thread `virt.timer`): any
  still pending go at launch, delivered ones every time Virt runs. Reminders are never touched.
- Trade-offs (while the keeper ran, before Dec 12): `.playback` ignores the silent switch, so the zero sounds with the
  switch on (Sounds off in Virt still mutes it); the 3-2-1 count-in plays while locked too (Nov 27); a silent loop runs
  during a workout (small battery cost); a zero during a phone call is silent. For App Review, if it ever asks why Virt uses background
  audio: "Virt is a workout timer. During a workout only, it plays a short sound at the exact end of each rest or work
  interval while the phone is locked, mixed with the user's own music, so they can train without looking at the
  phone. Audio stops when the workout ends." The test build's status line shows
  `sound keeper on|off|interrupted|failed`, `cue <epoch>` (the next zero's sound) and `keeper-seen` (its states this
  launch); `-uitest-keeper-away` counts the app as away so the UI tests can watch it.
- **The count-in** (Tyler, Nov 27, build 95: "I need it to start around 3 seconds not 1 second"; VirtCore's `LeadIn`,
  `SoundStyle.lead` 3.0 for every zero): every timed zero (a rest's end, a timed work or hold's end, each interval
  change, each `upcoming` step) in every style, open or locked, has beats at -3, -2 and -1 s and the zero sound
  exactly on the zero. Chime and Digital's rest-ends is the green light (`virt-start-go-3s.caf`), whose three short
  tones a second apart are its count-in; every other zero is the style's tick three times (Digital's own, Chime's for
  Chime and Classic) at the style's `SoundStyle.tickVolume`, a gain baked into the samples (Chime and Classic 1.76,
  Digital 3.55: in both, the beats at -12.5 dBFS, 11 dB under the work-ends zero; Classic's chime is -2.9, so 9.6 dB),
  then its zero sound. Both the app and the keeper play it as **one sound per
  zero** (`CountInSound` in App/Sound.swift builds it in memory from the bundled tick and zero, `LeadIn.compose`), so
  one `play(atTime:)` covers the beats and the zero, exactly a second apart. The timing rule: it keeps its rhythm and
  always ends on the zero; with less room (a countdown under ~3 s, a -15 or a resume inside the last 3 s, a zero less
  than 3 s after the one before) it starts on the next whole beat that fits, or is just the zero sound (`LeadIn.beats`:
  a beat needs 0.02 s ahead of now and 0.25 s after the step's start). A pause, ±15 or skip inside the count-in stops
  it (`SoundKeeper.keeps`); a zero sound already ringing plays out. With Virt open the music ducks from the first beat
  to the end of the zero sound; never while locked. The settings sample stays the work-ends zero sound alone. A 15 s
  switch rest is 3 s of count-in; accepted. The first green light (`virt-start-go.caf`, 1.2 s) stays in the app,
  untouched, for a rollback; no style plays it.
- **Levels** (Nov 27: "The sound could be louder"): one gain per style, never per file, so the balance inside a style
  stays exactly as Tyler approved: Chime and Digital each +5.5 dB on every file (their loudest zero at -1.5 dBFS; Chime's tick -17.4, set click -24.4; Digital's tick -23.5, click -29.8), by gain alone
  (`scripts/sounds.py`'s `style_gain`; `louder` for the Kenney picks). The green light, shared by both, is leveled to
  -1.5 on its own. Never normalize a tick or click by itself. How loud each cue plays against the others is
  `SoundBoard.volume` (a lone tick 0.55, click 0.6, finish 0.8, zeros 1). Classic's
  `virt-chime.wav` is as it was (-2.9 dBFS). Nothing louder is done on purpose: no limiting or compression, and no
  ducking while locked (the one lever left, off: Tyler, Nov 27, "the music didn't quiet down but that's fine").
- **Three styles** (Tyler, Nov 27, after build 95's previews: "these are over kill ... i honestly just want the 3 we
  had"): Chime, Digital and Classic, one plain list in Settings; tapping one chooses it and plays its work-ends sound.
  The 14 tone styles of #27 (Digital up to Quest jingle) and their files are gone. A phone that saved one reads it back
  as Digital (`digital-up`) or Chime (`SoundStyle(stored:)`, `SoundStyle.removed`); the page is only ever told a kept
  id, and its own check falls back to Chime for an id it doesn't know. The zeros play at full player volume.
- **A rest's name** (Tyler, Nov 27: "instead of the word rest between workouts I want next exercise starts in: ...
  but in between reps/sets it's still rest"; VirtCore's `RestWords`, tested): the Live Activity calls a rest "Next
  exercise" when it leads to a different exercise from the one just logged, and "Rest" between sets of the same
  exercise and between a pair's or circuit's rounds, the same as the website's workout. The page still sends
  `label: 'Rest'`; Virt picks the words from what it already says (`set.logged`'s `exercise`, now read; `nextSet`; the
  rest's `next`) or, for its own rest after a locked Log set, from `then` and `after` (the exercise's last set with
  nothing named after it counts as a different exercise next). Nothing logged yet, or nothing known: "Rest". A rest the
  page named some other way keeps its name. In the expanded Dynamic Island's corner beside the camera it shortens to
  "Next" where "Next exercise" doesn't fit (`TimerName`); the compact views show only the clock. The saved content
  gains no field (the words ride in `label`, which the build before already shows); the board's copy adds two
  optional ones (`loggedExercise`, `loggedLastSet`). The test build's status line shows `label <name>`.
- **No app lock** (Tyler, Nov 28: "Do we even need the Face ID unlock? Do we even need an app lock? ... Remove that
  rewire everything properly"; "the phone might need the Face ID to log in with Apple, but not to log into the app
  ever"). Virt never asks for Face ID or the passcode to open, on any phone: no LocalAuthentication, no
  `NSFaceIDUsageDescription`, no "Lock after" (VirtCore's `NoAppLockTests` checks the sources). Sign in with Apple's own
  sheet is Apple's and may use Face ID; that's untouched. Why: the lock made Virt impossible to open on a phone with no
  passcode, it was an App Review risk (the website's docs/virt/app-store/listing.md, blocker 3), and it was behind the
  flaky intro test. Build 100's stored setting (`lock.after` in UserDefaults) stays on the phone, never read and never
  cleared, so a rollback to build 100 still finds it.
- `App/Cover.swift` (`AppCover`): one window above Training's for the intro and the cover. A fresh launch fades the
  V in and holds it, fades it to black, then Training fades in, with Training loading underneath (VirtCore's
  `IntroFlow`). Straight into Training, no intro: while a workout is live (remembered across a launch,
  `virt.workout.live`, VirtCore's `LiveWorkout`), with Reduce Motion, and for a scene iOS builds again. A signed-out
  phone gets the same intro before its first screen, as before (decided Nov 28: one path for everyone, and it ends on
  black, where the first screen starts). The cover (the V on black) shows only in the background, so the app
  switcher's picture never shows Training (not for Control Center or Notification Center), and lifts on return with
  nothing to answer.

## Testing
- **Linux:** `core.yml` runs on push. Locally, if Swift is installed: `cd Core && swift test`.
- **Mac (GitHub runner):** one run per finished piece, never per change. Start it with the REST dispatch
  (`gh api -X POST repos/wayloncore/virt-app/actions/workflows/mac.yml/dispatches -f ref=<branch>`) or `[mac]` in a
  pushed commit's message. Screenshots come back as base64 between `BEGIN-SHOT name` and `END-SHOT` in the job log.
  Report how many runs and minutes each session used.
- The UI tests can't sign in to the studio (Access sends a one-time PIN by email), so they check that the sign-in
  opens inside the app, and test the bridge with a stand-in page that talks exactly like Training. The test build
  (Debug, `-uitest`) shows a status line and command buttons; Release builds have neither. Each test's launch waits
  for the intro to play into the app by itself (`intro` is the intro window's identifier; the status line's
  `intro launch>unlock>done` is its order); `testAFreshLaunchGoesStraightIntoTraining` checks there's nothing to
  answer on the way.

## Rules
- **Health data never reaches any AI.** No AI anywhere in Virt. Nothing about workouts leaves the phone except to the
  studio itself (or, for a friend, app.virtstrength.com; once, hidden, train.time2play.live), through the web view.
  No analytics, no third-party SDKs.
  - **One exception, built and pending Tyler's approval with the website's switch `training-walk-together`** (Jan 1, 2027):
    on a walk or run with a friend, while both said yes, the app itself sends that walk's time, distance and walking,
    paused or finished to app.virtstrength.com and reads the friend's (App/WalkTogether.swift). Never a place, steps or a
    route. With the switch off the page never says who a walk is with, and nothing is sent.
- **Nothing from the camera is kept or sent** (Dec 17, 2026): the scanner hands on only a friend's code's checked path,
  to the page that asked.
- **No silent pushes** (Dec 18, 2026): no remote-notification background mode, no `didReceiveRemoteNotification`. The
  push token goes only to app.virtstrength.com with the session, and push asks iOS only on the page's `pushAsk`.
- **The route leaves the phone only when you send a walk to a friend, and it reaches their phone only when they confirm
  they were with you** (Tyler, Jan 1, 2027; before, never; `docs/walk-send-map.md`). Live walking together is time and
  distance only. A walk's fixes go only to its file on the phone; a walk-or-run route is kept there after the walk (Tyler,
  Dec 18, 2026: "I want the route kept"), per account (`Walks/finished/`, then `kept/` after Save walk), and deleted on
  Discard, after 24 hours unanswered, on History's delete or with the account. `App/RouteShare.swift` is the one file that
  sends or takes in a route: app.virtstrength.com only, with the session, never logged, never sent on by the friend who
  got it. The page never holds a point: it gets numbers, a picture it can show in an <img> but not read, and one word
  about a send. Never in the Live Activity.
- **Keys only in GitHub secrets**, never in the repo, an issue, a comment or a log.
- **Saved data stays readable by the previous version:** add fields (optional ones), never rename or remove them in
  the same release. That includes the Live Activity's content (`TimerDisplay`) and the Keychain sign-in copy.
- Never submit to App Review (builds are TestFlight internal only). Never change this repo's visibility.
- iPhone only: `TARGETED_DEVICE_FAMILY: "1"` sits on each target in project.yml, because XcodeGen's iOS preset sets
  "1,2" per target and that wins over the project's own "1" (builds up to 106 said iPad, and App Store Connect asked
  for 13-inch iPad screenshots, Nov 28). testflight.yml fails a build whose `UIDeviceFamily` isn't just 1.
- Apple: Team ID `6WK983RXJT`, bundle ids `com.tyleralocke.virt` and `com.tyleralocke.virt.timer`, home screen name
  "Virt". None of these is secret.
- External TestFlight and Beta App Review for friends are #578 part 3 (#581): Tyler's call, never from a session.
- American spelling. Plain-language comments and PR text.
