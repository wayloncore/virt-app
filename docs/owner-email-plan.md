# An email for Tyler's own account, from his phone: the plan (Jan 2, 2027; not built, one decision needed)

Tyler would like to add an email to his own account from his phone. Virt hides "Add an email" for him, and this page says
why, what it would take, and what it would get him. **Nothing here is built.** The code would be small; what the email would
open is the part that needs his call.

## Why it's hidden today
His phone is signed in with an **owner session** (`TLowner…`), which stands for the studio's Training. There is no Virt
account behind it, so the server has nothing to put an email on (`401 session`). A **member session** (`Vacct…`) is the other
kind, with a Virt account behind it. The two are kept apart on purpose: an email must never lead to the owner.

## What an email would open
An email added with a member session goes on the **member account** tied to his Apple Account, if there is one. Signing in with it
opens that account's own Training, which is **not his**: his workouts and walks are in the studio's Training. Most likely it
would open an empty Virt. On his own phone it would also replace the owner session, so his Training would be gone from Virt
until he signs in with Apple again. It can never open Manage (the server gives that role only to an Apple web sign-in, checked on
each request). The mailbox could open, and delete, that member account, as for anyone.

## The options

**A. Add it on the website, in Safari on his phone. No build.** virtstrength.com, signed in with Apple, Account, Sign-in
methods, Add email. Works today if his Apple Account has a member account; if not, the page has no such row. Same result as B.

**B. The app borrows a member session for a moment.** "Add an email" in his settings shows Apple's sheet, asks
`account/apple` for a member session, adds the email with it, then ends that session. It stays in memory: never in the
Keychain, never given to the page.
- Size: about a day with tests, in `ShellController`, `SettingsView` and one new VirtCore rule. No server change.
- Safe for owner and member: the owner session isn't touched, and no email leads to it.
- The catch: with no member account yet, the server makes one only with a name and the 13-and-up yes, so Virt would be making
  him a second, empty account just to hold an email. Settings would then say "Email: t••••@…" on a screen that says it's
  his account, and that email wouldn't open what's on that screen.

**C. Keep a member session in the Keychain beside the owner's.** Don't. The phone holds one person's session by design: a launch
drops and ends a member session found next to the owner's (`AccountPlan.dropsVirt`), each sign-in empties the other item
(`FriendKeeper.signedIn`), and routes, unsent work and the push token all go by the one session. Changing that touches
every sign-in rule for a screen only one person sees.

**D. Make his Training a member account's, with owner as a role on top.** One account, as virtstrength.com already treats it: his
email would open his real Training on any device, and Manage would still need Apple. This is what "add an email to my
account" means to most people. It's server work first: his history, plan, walks and Friends (where he is `owner`) move from
the studio's store, with a backup and a way back; the app then treats him like anyone. A project of its own, not a build 127 item.

## Recommendation
**Don't build B or C. Use A now if an email on his member account is useful by itself. Choose D if the email should open his own
Training.** B costs a day and makes the confusing result easier to reach. If D is chosen, this page's B is never needed: "Add an
email" shows for him with no change in the app.

**The decision:** should his email open his own Training (D), or is an email on a separate member account enough (A)?
