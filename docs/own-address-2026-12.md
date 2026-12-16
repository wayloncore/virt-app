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
  (`scripts/fetch_bundle.py`); no answer fails the build, but a 404 still means "no bundle" and the build would load
  the website directly.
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
- Sign-out clears the page's data on both addresses (records named `*virtstrength.com` and `*time2play.live`).

## The one-time flush (`HostMove`, `App/BundleMove.swift`)
A page that ran from train.time2play.live may have a saved workout in that address's storage, which neither the bundle
nor app.virtstrength.com can see. Once, on the friends' door with a session, a signal and no workout or walk going, the
old page loads hidden with the session handed to it alone, for up to 10 seconds, before Training opens; three tries at
most when something stays waiting. Its keys are new (`virt.host-moved`, `virt.host-move-tries`); build 119's
`virt.bundle-moved` is left alone. Never for a guest (no session to send with).

## Accounts
- Keychain: the old item `com.tyleralocke.virt.friend` (an old-path session or Tyler's owner session; never renamed,
  so build 119 still reads it) and the new item `com.tyleralocke.virt.account` (a `Vacct` session only). Both are
  "after first unlock, this device only" and listed in `LockedRead`, so lock-screen buttons keep working.
- New sign-ins: `POST /live/train/account/apple`, no face, headers `x-virt-app` and `x-t2p-app`. The old path is used
  only when the server is known not to have Virt's accounts. A sign-in keeps its session in its own item and empties the
  other.
- At launch, after Training opens: `GET /live/train/app`. The answer is kept in `virt.accounts.server`.

| Session in use | `accounts` | Workout or walk going | What Virt does |
| --- | --- | --- | --- |
| Old (not swapped) | true | no | `exchange` once: 200 keeps the Virt session in the new item (old item untouched; used from the next launch); 401 (the server's own "sign in again") asks for Sign in with Apple once, keeping the page's unsent data; 503, 429, no answer, anything else: the old session, again next launch |
| Old | true | yes | `me` on the old path, as before; swap on a later launch |
| Old | missing, or no answer | any | `me` on the old path, as before |
| Virt | true | any | `me` on Virt's path; only a 401 signs out |
| Virt | missing (rolled back) | no | back to the old session now (Training reloads); the next launch starts with it |
| Virt | missing | yes, or no old session | nothing; nobody is signed out |
| Virt | no answer | any | nothing (Virt's path isn't asked) |
| Tyler's owner session | any | any | `me` on the owner path; never swapped |

- Sign out: each held session is ended on its own path (best-effort), both items go, the page's data goes.
- Delete account: the session's own path (Virt's own for a Virt session). Only the server's `deleted: true` is a
  delete; then both items go and any other session held is ended. A 503 or 429 says "Your account wasn't deleted" and
  offers Try again (the Settings sheet and the page's own Delete). Not "nothing was deleted": the server can wipe the
  Training before a later store fails, and still answers 503 with the account there.
- The confirmation reads "This deletes your Virt account and all of your training, for good. Apple asks you to confirm
  it's you."

## Rollback
- The website's Stage 2 rolled back (`accounts` missing): this build keeps or goes back to the old session on the old
  path; a phone that only ever had a Virt session keeps it (the page shows its own signed-out state) and is never signed
  out by Virt.
- Stage 1 rolled back (app.virtstrength.com gone): this build can't reach Training. Testers reinstall build 119.
- This build rolled back to 119: the old item is as 119 left it (unless the person signed out or deleted, or was asked
  to sign in again), and 119 ignores the new item and the new keys.

## Left for later (the website plan's Stage 3)
Drop train.time2play.live from the bound domains, the flush, the old-session fallback, `x-t2p-app`, the `T2P_*` names
and, one release after nothing reads it, the old Keychain item.
