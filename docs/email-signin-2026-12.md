# Sign in or sign up with email (Dec 31, 2026)

Tyler, Dec 31, 2026: Virt adds sign-up and sign-in with email next to Sign in with Apple. "Just like the pill that says
Sign in with Apple add one to sign in or sign up with email whatever is best. Whatever looks the best and works the
best." No password: the server emails a 6-digit code.

The rules are VirtCore's `EmailSignIn.swift` (`EmailSignIn`, `EmailCode`, `EmailOffer`), tested on Linux in
`EmailSignInTests`. The app's side is `App/EmailSignIn.swift` (the calls, the flow, the three screens, the test build's
stand-in) and `DoorsView` in `App/Account.swift` (the pill). The website's side is its `docs/virt/email-signin.md`.

## What a person sees

1. **The first screen.** Under Sign in with Apple, a second pill of the same height, width and corners: an envelope
   and "Continue with email". Apple's button is first and is the white one; the email pill is the brand's dark surface
   (`#18181A`) with cream words and a hairline edge, so Apple's stays the brightest thing on the screen (Apple's rule:
   its button is never less prominent than another way to sign in). One button for signing in and signing up: the
   server's answer says which. With the two pills up, "Try a workout" is plain words under them (two buttons and a
   link, not three boxes); the small print stays. **With email not offered, the screen is exactly as it was**: Apple's
   button, the outlined "Try a workout", the small print.
2. **"What's your email?"** The address (email keyboard, the keyboard's own email suggestion, no capitals, no
   autocorrect) and Continue, which lights up once it looks like an address.
3. **"Enter your code"**, naming the address. Six boxes over one real field, so the keyboard's code suggestion from
   Mail or Messages fills them (`.oneTimeCode`) and a paste works ("Your code is 123 456" keeps the digits). The sixth
   digit sends it. "Send a new code" counts down from 0:30. "Use a different email" goes back with the address still
   there to fix. What it can say: the code isn't right (the boxes clear); it ran out (10 minutes; only a new code will
   do, and an old one is never sent); too many tries (with the wait, when the server names one; otherwise "Send a new
   code"); no connection, or couldn't check (the six digits stay, with Try again).
4. **"Create your account"**, only for an address with no Virt account: a first name (2 characters or more; the
   server keeps 12), "I'm 13 or older" (a box the person checks; never sent unless checked), the Terms and Privacy links, and
   Create account. Since Jan 1, 2027 a quiet line above the button: "Already use Virt with Apple? Go back and sign in with
   Apple, then add your email in Settings.", with "Back to sign-in options" (the first screen). It's sent with the same code, which the server didn't use up.
5. **Training**, exactly as after Sign in with Apple.

Every screen is pure black with cream words and one gold button (the next tap). Nothing is cut at 375 × 667 points
(iPhone SE, the smallest iPhone on iOS 17) or with very large text: each screen scrolls when it can't fit, the first
screen included (it is laid out as before, as tall as the screen, and scrolls only then).

## The contract with the server

On `https://app.virtstrength.com/live/train/account/`, with the headers and rules of every account call
(`FriendAPI.send`: `x-virt-app` and `x-t2p-app`, never a redirect, that host only, nothing logged):

- `POST email/start` `{ "email" }` → `200 { "ok": true }` for any well-formed address (it never says whether an
  account exists); `400 { "error": "email" }`; `429 { "error": "slow", "retryAfter": seconds }`. The code is 6 digits,
  good for 10 minutes, used once.
- `POST email/verify` `{ "email", "code", "name"?, "age13"? }` → an account that's there: the success shape `apple`
  gives (a `Vacct` session, `account`, `expires`) plus `"new": false`; no account and no `name`/`age13`:
  `200 { "needs": "profile" }`, the code not used up; created: the same shape with `"new": true`;
  `400 { "error": "name" }` (the code still stands); `401 { "error": "code" }` wrong, expired or used;
  `429 { "error": "tries" }` on the fifth wrong try and after (that code is dead: "Send a new code") or
  `429 { "error": "slow", "retryAfter" }` (wait, then try again); `503 { "error": "retry" }` (nothing changed).
- A `404` from either: this server doesn't offer email.

How Virt reads it (`EmailSignIn.startAnswer`, `verifyAnswer`): only a Virt session is ever kept (`VirtAccount.outcome`,
as for Apple). `age13` is sent only as `true`, with `name`, and only after `needs: "profile"`. `retryAfter` is kept
between 1 second and an hour (60 s when `start` names none). A refusal that names `name` goes back to the name step;
one that names `age` (not in the contract; read in case) says "Virt is for 13 and up". Virt says its own words, not the
server's `message`.

Checked against the website's `docs/virt/email-signin.md` (branch `virt-email-signin`, Dec 31, 2026). What that page
added to the first brief, and what Virt does: `tries` and `retry` (above); the address rule (`EmailSignIn.cleanEmail`
is the server's rule and no stricter, so Virt never turns away an address the server takes); the server keeps the first
12 characters of the name and answers with the name it kept, which is the one Virt shows. Adding an
email to an account that's signed in (`email/link/start`, `email/link/verify`) came the next day: "Adding an email", below.

## When the pill shows (`EmailOffer`)

Only on the server's own word, so a build with email in it looks exactly like the build before until the server's
switch goes on.

- **The question:** `POST email/start` with an empty address (`{ "email": "" }`), once per launch, when the first
  screen comes up and without holding it up. A server that offers email refuses it as not an address (`400` with
  `error: "email"`), so the question never sends mail; a `404` is "not offered". Only the email path's own words count
  as yes (that 400, a 429 `slow`, a 200 `ok`); anything else (no answer, a 5xx, a 400 in another shape) decides nothing.
- **Kept for a day** in UserDefaults (`virt.email.offer`, a new key: the answer and its time). A fresh yes shows the
  pill at once on the next launch and is asked again quietly, so a switch turned off is seen; a fresh no isn't asked
  again until it's a day old. Nothing kept and no answer (offline): no pill.
- **A 404 in the middle** (`start` or `verify`): back to the first screen, the pill gone, "Email sign-in isn't
  available right now. Sign in with Apple instead."

## The session, and everything after it

`verify`'s session is a Virt session like any other: `FriendKeeper.signedIn` keeps it in the same Keychain item
(`com.tyleralocke.virt.account`) and empties the old one, and `FriendSignIn.handoverScript` hands it to the page. So
sign out, the unsent-work guard, Friends' push token, the widgets, fasting, the launch's `me` check and a session that
ran out all work unchanged, and none of them knows how the session was made.

One field is added to the saved session, optional: `via: "email"` (`FriendSession.via`, `isEmail`). An Apple session's
saved JSON is exactly as before, and the build before ignores the field. Two things read it:

- **Delete account** (`AccountPlan.deleteAsksApple`): an Apple account still gets Apple's sheet first, for the code
  that lets the server revoke Sign in with Apple. An email account gets no Apple sheet (its person may have no Apple ID
  in Virt at all); the delete is sent with an empty body. "Ask once" holds: the page's own confirmation, or the
  settings sheet's one native question, whose words for an email account are "This deletes your Virt account and all of
  your training, for good. It can't be undone." (no "Apple asks you to confirm it's you").
- **Settings' Sign-in section:** "Signed in with email to your Virt account. ..." (and "With email" when the account
  has no name).

**The account's mark** (`RouteOwner`, what kept routes and kept unsent work go by): the server's own `account.id` when
the answer names it, as for Apple. When it doesn't, a salted hash of the address the code went to
(`RouteOwner.emailMark`, lowercased; never the address), so the same address is the same person across sign-ins and a
different address with unsent work on the phone is asked first (`KeptWork.isSomeoneElse`).

Never on this path: Tyler's owner session (that stays Sign in with Apple with his linked Apple ID), a session swap
(`exchange` is only for sessions from builds up to 119, all made with Apple), or the old accounts path.

## Privacy

Nothing changes in either privacy manifest or in the App Privacy answers: Email Address and Name are already declared
for the app (linked, App Functionality, not tracking). The address goes only to app.virtstrength.com. On the phone
only the session is kept (Keychain), with `via`, the account's mark and, since Jan 1, 2027, the email as Settings shows it
("t••••@example.com": its first letter and its domain); the address itself isn't kept. No AI, no
analytics, no third-party SDK.

## Testing

- **Linux:** `EmailSignInTests` (the bodies, what counts as an address, every answer, the code screen's rules, the
  offer rule, the saved session's shape, delete's rule, and the app's source read for the same Keychain item, the
  one-time-code field and no network of its own).
- **The test build never asks the real server.** With `-uitest-email` a stand-in answers (`EmailStandIn`): any
  well-formed address is sent a code, the code is always 123456, an address starting "new" has no account, "slow" is
  asked to wait, "offline" gets no answer, 000000 is too many tries; `VIRT_EMAIL_OFFER=off` answers 404 and `none` never
  answers. Without `-uitest-email` the answer is a 404, so every older test sees the first screen as it always was.
- **UI tests:** `testWithEmailNotOfferedTheFirstScreenIsAsBefore`, `testSigningInWithEmail` (an account that's there,
  a wrong code, settings, Delete account's words, the next launch), `testSigningUpWithEmail` (asked to wait, Use a
  different email, the profile step, sign out) and `testSignInGallery` (`-uitest-signin`, one still state per launch,
  `VIRT_SIGNIN_PAGE`: the first screen on this iPhone, at 375 × 667 and there with very large text, and every state
  of the email, code and profile screens).

## Not checked, and for Tyler

- No real server yet and no real device: the real emails, the keyboard's code suggestion from Mail, and the email
  path's real answers are checked only against the contract and the stand-in.
- The question that asks whether email is offered is a `start` with an empty address. If the server counts that
  against its "codes asked from one network" limit before it checks the address, it should check first (or offer a
  plain GET); a `429 slow` still reads as "offered", so nothing breaks either way.
- One person, one account: someone with an Apple account who taps "Continue with email" with an address that isn't
  linked gets the "Create your account" step, and going on makes a second, separate account (the server never merges
  accounts with training). Since Jan 1, 2027 that step says what to do instead, and Settings adds an email to the account
  they have (next section).
- The server isn't asked to confirm an email account's Delete account with a fresh code; the in-app confirmation is the
  only one. If that should be stronger, the server needs a path for it.

## Adding an email to the account you have (Jan 1, 2027)

Why: Apple may have given Virt a private relay address, so the server can't know that someone's real address is theirs.
Someone who signed in with Apple and later taps "Continue with email" would get a second, empty account. So a signed-in
person adds their email first, in the app. The rules are VirtCore's `EmailLink.swift` (`EmailLink`, `SignInMethods`,
`EmailNudge`, `OpenLink`; `EmailLinkTests`); the screens are the email door's own (`EmailFlow` with a `link`).

**Settings, "Sign-in methods"** (the settings sheet, under Sign-in). Shows only when the server offers email
(`EmailOffer`, the first screen's rule and memory; the same once-a-launch question is asked when the sheet opens) and the
account has a Virt session. Never for a guest, the studio's door, Tyler's owner session (the server has no email for it)
or an old session that hasn't been swapped yet. (Why not the owner's, and the ways it could be: `docs/owner-email-plan.md`.) With email off, the sheet is exactly as before.
- "Apple: Connected" for a session made with Apple; "Email: t••••@example.com" once an email is known.
- "Add an email", until there is one: the address, the six-digit code (the same screen, timers, new code and words), then
  "Email added. You can now sign in with either." It waits while a workout or a walk is going.

**What it knows** (Jan 2, 2027). The server says it: `GET account/me` carries an optional
`methods: { apple: true | false, email: "t••••@example.com" | null }` (the website's `docs/virt/email-signin.md`, "What an
account signs in with"; masked there, and masked here too if it ever came whole). Virt reads it at launch (the same `me`
that checks the sign-in), after a sign-in, and as the settings sheet opens (`EmailLink.methods`,
`FriendSession.withMethods`), and keeps it on the saved session in optional fields the build before skips: `appleLinked`
(new), `emailLinked` and `emailMasked`. So an email added on the website shows here, an account signed in to by email shows
Apple when it's linked, and signing out and in again keeps nothing but asks again.
- **Absent, or in a shape the contract doesn't have, is "not known", never "none":** it changes nothing, and Settings goes by
  what the session says (`via`) and what was learned here (an email added, or a `has`), as before. Then an account signed in
  to by email shows only Email, since Apple isn't known.
- The sheet's own `me` is read for the methods only. A 401 there signs nobody out; the launch's check does that.
- How a session was made (`via`) is unchanged by any of it, so Delete account shows Apple's sheet only for a session made with
  Apple, even when the server says Apple is linked too.

**The calls:** `POST email/link/start` `{ email }` and `email/link/verify` `{ email, code }`, with the Virt session as a
Bearer token, through `FriendAPI.send` like every account call. What each refusal does:

| Answer | What the person sees |
| --- | --- |
| `409 has` | "This account already has an email", nothing was changed; Settings remembers it |
| `409 taken` | "That email is in use": it belongs to another Virt account that has training, nothing was changed, Virt never merges two accounts that both have training; Use a different email, or Support |
| `401 session` | Nobody is signed out on that word alone: Virt asks the server for its accounts and `me`, as at launch, and a sign-in that's really gone goes to the first screen through `signInRanOut`, with unsent work kept. Otherwise "couldn't confirm your sign-in" |
| `401 code`, `429 tries`, `429 slow`, `503`, no connection | The email door's own words on the same screens |
| `404` | "Email isn't available right now"; the section goes |

If the answer to a right code is lost on the way, the email may be on the account already: the code then reads as wrong, and
a new one gets `has`, which Settings remembers.

**The card** (`EmailNudge`): "Add an email so you can sign in on any device.", with Add an email and an X, at the top of the
settings sheet and nowhere else. Only for a session made with Apple with no known email, once email is offered, never with a
workout or a walk going. The X, or an email on the account, ends it on this phone for good (`virt.email.nudge.done`, a new
UserDefaults key).

**Delete account** is unchanged: a session made with Apple still gets Apple's sheet, with or without an email added.

**Privacy manifests:** nothing changes. Email Address is declared already, for the same purpose.

**Testing:** `-uitest-email-link` (the email door's stand-in, with the link paths: code 123456; an address starting "taken",
"has" or "gone" gets that refusal): `testAddingAnEmailToAnAppleAccount`,
`testAddingAnEmailWhenThereIsOneOrTheSignInRanOut`, `testSettingsShowsTheServersSignInMethods` (`VIRT_TEST_METHODS` stands in
for `me`), `testTheEmailCardShowsOnceAndNeverDuringAWorkout`,
`testTheNewAccountStepPointsAppleUsersBack`, `testAddEmailGallery`. Not checked: the real server, a real email, a real
iPhone.

## "Open app" on the website (Jan 1, 2027)

A link to `/open` (or anything under `/open/`) on app.virtstrength.com or virtstrength.com opens Virt (`OpenLink`: https,
those two hosts, no port, no name and password). It only brings Virt forward: Training when signed in (never off a workout),
the first screen when not. Nothing of the link is read, kept or handed to the page.

- The website must name `/open` and `/open/*` in its apple-app-site-association (today it names `/f/*` only), and answer
  `/open` with a page of its own for a phone without Virt.
- **The link must be on the other host from the page it's on.** Apple: a universal link tapped in Safari on a page of the same
  domain stays in Safari
  (developer.apple.com/documentation/xcode/allowing-apps-and-websites-to-link-to-your-content). So a page on
  virtstrength.com links to `https://app.virtstrength.com/open`.
- iOS reads the website's file when the app is installed or updated, so the file should be live before the build is.
- The test build: `VIRT_TEST_LINK` takes an /open link too, at launch or, with `VIRT_TEST_LINK_AFTER` seconds, with Virt
  running; the status line says `opens <n>` (`testTheWebsitesOpenAppOnlyBringsVirtForward`). Real universal links need a
  signed build on a real iPhone.
