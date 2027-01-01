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
   Create account. It's sent with the same code, which the server didn't use up.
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
12 characters of the name and answers with the name it kept, which is the one Virt shows. **Not built here:** adding an
email to an account that's signed in (`email/link/start`, `email/link/verify`); it wasn't in this build's scope.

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
only the session is kept (Keychain), with `via` and the account's mark; the address itself isn't kept. No AI, no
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
  accounts with training). The step's words say "You're new here", and Back is there.
- The server isn't asked to confirm an email account's Delete account with a fresh code; the in-app confirmation is the
  only one. If that should be stronger, the server needs a path for it.
