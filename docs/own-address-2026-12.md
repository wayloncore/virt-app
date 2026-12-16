# Build 120: Virt's own address and accounts (Dec 15, 2026)

The first separated build. Before it (builds up to 119) Virt's Training lived at train.time2play.live and its accounts
were the shared accounts server at tyleralocke.com/live/players/. From build 120 both are Virt's own, on
**app.virtstrength.com**. The plan is the website's `docs/virt-separation-plan.md` (Stages 1 and 2, and their dated
Dec 15 notes, which describe what the server does now); the server code is the website's
`src/lib/server/training-friends/accounts.js` and `api.js`. The rules here are VirtCore's `VirtAccount.swift`, tested
on Linux in `VirtAccountTests`.

## What must be true before this build is made
- The website release with Stages 1 and 2 is live, and app.virtstrength.com answers (`/app/manifest.json`,
  `/live/train/app` with `accounts: true`). The build's shipped bundle is fetched from the new address
  (`scripts/fetch_bundle.py`). The TestFlight build runs it with `--require`, so a 404 fails it too; the Mac test run
  doesn't, so it still works before the website deploy.
- The old address keeps serving Training (builds up to 119, and this build's one hidden flush).

## The address
- `Navigation.friendHost` is app.virtstrength.com: the page, `/try`, the bundle's manifest and updates, the owner paths,
  the hand-over and sign-out watch scripts, the bridge origin, and the bundled page's API.
- The page is handed `window.VIRT_SESSION` and `window.T2P_SESSION` (the same session), and in bundled mode
  `window.VIRT_API_BASE` and `window.T2P_API_BASE` (both https://app.virtstrength.com). The page reads Virt's names
  first; a page from before the website's Stage 1 reads only the old names (it ignores the new address as an API base
  and calls the old address, which still serves Training with either kind of session).
- `WKAppBoundDomains`: six of ten. app.virtstrength.com added; train.time2play.live kept for the flush only (the main
  web view sends it to Safari). tyleralocke.com and the studio stay in Release too: one Info.plist serves both builds,
  and splitting it needs a second plist or a Release-only build step, which needs a Mac run to prove.
- A friend's sign-out or delete removes every website data record but the studio's (both addresses, and the bundle's
  own origin whether or not this launch was bundled; `AccountPlan.removesRecord`).

## The one-time flush (`HostMove`, `App/BundleMove.swift`)
A page that ran from train.time2play.live may have a saved workout or walk in that address's storage
(`studio.gym.queue`, `studio.training.walks-waiting`), which neither the bundle nor app.virtstrength.com can see.
First Virt asks WebKit whether it keeps anything for that address on this phone; nothing means done, with no load.
Otherwise, once, on the friends' door with a session, a signal and no workout or walk going, the old page loads hidden
with the session handed to it alone, for up to 10 seconds, before Training opens. Three tries with something still
waiting, or three loads that never finished because the address is blocked or gone (its name didn't resolve, the
connection was refused, or it timed out, with the phone online), and it's done. A bad or missing connection never
counts, so it can't strand an unsent workout there. Its keys are new
(`virt.host-moved`, `virt.host-move-tries`, `virt.host-move-misses`); build 119's `virt.bundle-moved` is left alone.
Never for a guest (no session to send with). A sign-out stops a running flush before anything is wiped.

## Accounts
- Keychain: the old item `com.tyleralocke.virt.friend` (an old-path session or Tyler's owner session; never renamed,
  so build 119 still reads it) and the new item `com.tyleralocke.virt.account` (a `Vacct` session only). Both are
  "after first unlock, this device only" and listed in `LockedRead`, so lock-screen buttons keep working. A swapped
  Virt session keeps `from`, a salted SHA-256 of the old session it came from (never the token). At launch, if the old
  item holds any other session (or any session at all, for a Virt session from a fresh sign-in), an older build wrote it
  later (say 120 swapped A, 119 signed A out and B in, 120 came back): the Virt item goes, is ended on the server, and
  the old session is used and swapped again (`AccountPlan.dropsVirt`).
- Which session the page gets: the page keeps its offline copy for one session (the website's bundled.js `keptMe`), so
  a launch with no signal (or one that can't tell yet), or with a workout or walk going, hands it the same session as
  last time (`virt.account.handed`, "virt" or "old", never a token). Otherwise Virt's own when there is one.
- Every account call refuses redirects, so a session can never follow one.
- At launch with no door saved (signed out, on 120 or on an older build, whose sign-out clears only the old item and
  the door; or a reinstall), both Keychain items go and a Virt session found there is ended on the server
  (`AccountPlan.clearsLeftoversAtLaunch`). Never with a door saved, and never before the phone's first unlock, when
  neither can be read.
- When the page moves to another session it reloads where it is once it has shown something, and starts over while its
  first load is still going (a reload then would load an empty page with no session; `AccountPlan.pageLoad`). A move to
  a Virt session checks again for a workout at that moment (`AccountPlan.movesPageNow`); a move back to the old one
  doesn't wait.
- New sign-ins: `POST /live/train/account/apple`, no face, headers `x-virt-app` and `x-t2p-app`. The old path is used
  only when the server is known not to have Virt's accounts. A sign-in keeps its session in its own item and empties the
  other.
- At launch, after Training opens: `GET /live/train/app`. The answer is kept in `virt.accounts.server`.

| Session in use | `accounts` | Workout or walk going | What Virt does |
| --- | --- | --- | --- |
| Old, no Virt session kept | true | no | `exchange` (one at a time): 200 keeps the Virt session in the new item, old item untouched, and moves the page to it now, while online, if the person is still signed in (signed out or deleted meanwhile: never kept, and ended on the server); 401 (the server's own "sign in again") asks for Sign in with Apple once, keeping the page's unsent data; 503, 429, no answer, anything else: the old session, again next launch |
| Old, a Virt session kept | true | no | the page moves to the Virt session now |
| Old | true | yes | `me` on the old path, as before; no swap, no move |
| Old | missing, or no answer | any | `me` on the old path, as before |
| Virt | true | any | `me` on Virt's path; a 401 tries the old session on the old path first (it works, or can't tell: the Virt item goes and the page moves to the old one; a 401 there too: sign in again) |
| Virt | missing (rolled back) | any | back to the old session now, mid-workout too (the workout is in the page's storage and survives the reload); the next launch starts with it |
| Virt | missing, no old session | any | nothing; nobody is signed out (below) |
| Virt | no answer | any | nothing (Virt's path isn't asked) |
| Tyler's owner session | any | any | `me` on the owner path; never swapped |

- Sign out: each held session is ended on its own path (best-effort), both items go, the page's data goes.
- Delete account (`AccountPlan.deletePlan`), after Apple's sheet and a fresh answer from the server: with a Virt
  session, Virt's own path. With only an old session and a server that has Virt's accounts, the old session is swapped
  first (one exchange at a time) and the delete goes on Virt's path, so deleting in Virt deletes only Virt: the old
  path, sent from Virt, deletes the whole shared account, so it's used only when the server says it has no Virt
  accounts. A swap that doesn't go through: "Your account wasn't deleted" and Try again. A swap the server refuses
  (401): nothing is deleted, and Virt goes to its first screen saying "Nothing was deleted. Sign in with Apple again,
  then you can delete your account in Settings." (the page's unsent data stays). No answer from the server: nothing is
  sent, "Your account wasn't deleted", Try again. Only the server's `deleted: true` is a delete; then both items go,
  any other session held is ended, and every website data record but the studio's is removed. A 503 or 429 says "Your
  account wasn't deleted" and offers Try again (the Settings sheet and the page's own Delete). Not "nothing was
  deleted": the server can wipe the Training before a later store fails, and still answers 503 with the account there.
- The confirmation reads "This deletes your Virt account and all of your training, for good. Apple asks you to confirm
  it's you."

## A phone holding only a Virt session while the server is rolled back
The server's accounts went back (no `accounts` field) and this phone signed in fresh on build 120, so it has no old
session to fall back to. Virt changes nothing and signs nobody out. The page's calls answer 401, so the page shows its
own signed-out view inside Virt ("Virt lives in the app. Sign in with the Virt app on your iPhone."; its button opens
virtstrength.com in Safari). With no signal, the bundled page still opens on its own copy. A workout logged meanwhile
stays queued on the phone and goes once the server is back. Virt's own Settings still says signed in. Signing out
there would remove the queue with everything else, so the right thing is to wait for the server, or reinstall build 119
and sign in there.

## Rollback
- The website's Stage 2 rolled back (`accounts` missing): this build keeps or goes back to the old session on the old
  path; a phone that only ever had a Virt session keeps it (the page shows its own signed-out state) and is never signed
  out by Virt.
- Stage 1 rolled back (app.virtstrength.com gone): this build can't reach Training. Testers reinstall build 119.
- This build rolled back to 119: the old item is as 119 left it (unless the person signed out or deleted, or was asked
  to sign in again), and 119 ignores the new item and the new keys.

## Known, left as they are (Dec 15 review)
- L1 and L8 from the governor's review of PR #38 are left as they are, by decision. Their text isn't in this repo.
- A launch before the phone's first unlock can't read the Keychain and asks for a sign-in, as on 119.
- Data saved at app.virtstrength.com while Training ran from the website (no bundle, or "Load Virt from the website")
  isn't carried into the bundle later.
- A guest's workout saved at the old address isn't carried over (a guest has no session to send it with).

## Left for later (the website plan's Stage 3)
Drop train.time2play.live from the bound domains, the flush, the old-session fallback, `x-t2p-app`, the `T2P_*` names
and, one release after nothing reads it, the old Keychain item.
