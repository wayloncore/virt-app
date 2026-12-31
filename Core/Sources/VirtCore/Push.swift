import Foundation

// Push notifications for Friends (Tyler, Dec 18, 2026: "Will it come in live? ... will they get a thing in their
// notification bell"; docs/push-2026-12.md). A friend invite arrives with Virt closed. The website's server sends it
// through APNs; Virt's part is everything on the phone:
//
// - Asking: never on its own. The page posts `{ type: 'pushAsk' }` (`AppRequest.pushAsk`) when the person turns
//   invites on; iOS asks only if it never has (alert and sound, no badge). Already allowed (the reminders or fasting
//   asked earlier): Virt registers at launch and each time it comes forward, without asking (`PushPlan.registers`).
// - The token: sent to `POST https://app.virtstrength.com/live/train/push-token` with the page's session as a Bearer
//   token, `{ token, env, build }`, and sent again only when the token, the session or the build changed
//   (`PushPlan.sends`, a salted mark of what was sent: never the session). Leaving never waits: a POST on its way is
//   cancelled, the phone forgets what was sent, and the token (`PushPlan.tokensToDelete`: the one on its way and the
//   one kept) is deleted there with the leaving session in the background (`PushPlan.deletesToken`).
// - Showing: with Virt open, iOS shows no banner for it (the page has its own live banner); in the background iOS shows
//   it (`ForegroundShow`). Fasting's and the reminders' local notifications are shown exactly as before.
// - Tapping: the push's `p` (`/friends`, or a friend's link path that passes `FriendLink`'s check) goes to the page
//   through the held-link path, `kinetic:link` (`PageLink`), with all of its rules.
// - Clearing: Friends' delivered notifications (thread `virt.friends`) go when the page is on Friends with Virt in
//   front (`PushPlan.clearsDelivered`).
//
// No silent pushes, no remote-notification background mode, no analytics, no AI.

/// A path the page may be handed as `kinetic:link`: a friend's link (`FriendLink`, "/f/Ab12-cd?s=x"), or Friends' own
/// screen ("/friends", from a tapped push). Nothing else, ever.
public enum PageLink {
    /// Friends' own screen. A tapped push may say to open it; it's handed to the page like a friend's link.
    public static let friends = "/friends"

    /// True for "/friends" exactly, or a path as `FriendLink.path(from:)` makes it.
    public static func isPath(_ path: String) -> Bool { path == friends || FriendLink.isPath(path) }

    /// The `kinetic:link` event for a path that passes `isPath`; nil for anything else (it can never be written into the
    /// script). The characters are letters, digits, "/", "?", "=", "_" and "-" only.
    public static func eventScript(path: String) -> String? {
        guard isPath(path) else { return nil }
        return "window.dispatchEvent(new CustomEvent('kinetic:link', { detail: { path: '\(path)' } }));"
    }

    /// Whether the first screen says "Sign in to add your friend." for a held path: only for a friend's link (a held
    /// "/friends" is the person's own, and says nothing).
    public static func asksToSignIn(_ path: String) -> Bool { FriendLink.isPath(path) }
}

/// Every decision about push the app makes, as plain functions, so they're tested on Linux.
public enum PushPlan {
    /// The thread every Friends push carries (`aps.thread-id`), so they group together, apart from fasting's
    /// (`virt.fasting`) and the reminders' (`virt.reminder`).
    public static let thread = "virt.friends"
    /// The push's own key beside `aps`: the page's path to open when it's tapped.
    public static let pathKey = "p"
    /// Where the token goes (Virt's own address, the session as a Bearer token; never a redirect).
    public static let tokenURL = URL(string: "https://\(Navigation.friendHost)/live/train/push-token")!
    /// UserDefaults: what was sent last (`PushSent`, JSON). A new key; the build before never reads it.
    public static let sentKey = "virt.push.sent"
    /// How long each leaving DELETE may take (best effort, in the background under a background task; nobody waits on
    /// it: a sign-out and Delete account carry on at once).
    public static let leaveTimeout: TimeInterval = 3
    /// The Info.plist key that carries the build's `aps-environment` (project.yml: development in Debug, production in
    /// Release, the TestFlight and App Store build).
    public static let environmentKey = "VirtPushEnvironment"

    // MARK: - Who

    /// The page is told `kineticApp.push = true`: the friends' door (a friend, or Tyler's owner session there), never a
    /// guest (no account to send invites to), never the test build's studio door.
    public static func tellsPage(door: Door?, guest: Bool) -> Bool { door == .friend && !guest }

    /// Someone is signed in for push: the friends' door with a session, never a guest.
    public static func signedIn(door: Door?, hasSession: Bool, guest: Bool) -> Bool {
        tellsPage(door: door, guest: guest) && hasSession
    }

    // MARK: - Asking and registering

    /// What the page's `pushAsk` does.
    public enum AskStep: Equatable, Sendable {
        /// iOS has never asked: it asks now (alert and sound, no badge), then registers if allowed.
        case ask
        /// Already allowed (the reminders or fasting asked earlier): register, no question.
        case register
        /// Off in Settings (or a state a later iOS adds): nothing to ask; the page hears the prefs and offers the way to
        /// Settings itself (`openNotificationSettings`).
        case answer
        /// Not for this page (a guest, no one signed in, the studio door): ignored.
        case ignore
    }

    public static func askStep(permission: NotificationPermission, door: Door?, guest: Bool) -> AskStep {
        guard tellsPage(door: door, guest: guest) else { return .ignore }
        switch permission {
        case .notAsked: return .ask
        case .allowed: return .register
        case .denied, .other: return .answer
        }
    }

    /// Register with APNs now (at launch, coming forward, a sign-in, after the ask): only while iOS allows
    /// notifications, and only for someone signed in on the friends' door. Never asks: registering shows nothing.
    public static func registers(permission: NotificationPermission?, door: Door?, hasSession: Bool, guest: Bool) -> Bool {
        permission == .allowed && signedIn(door: door, hasSession: hasSession, guest: guest)
    }

    /// `pushAllowed` for `kineticApp.prefs` and `kinetic:prefs`: whether iOS lets Virt show notifications (the website's
    /// reading, tyleralocke #1061; `notificationsAsked` tells never asked from turned off). The token follows by itself
    /// once iOS hands it over (no signal: the next time Virt comes forward), so the page never waits on it. Left out
    /// (nil) on a page that isn't told `push`, and before iOS has been read this launch.
    public static func pageAllowed(door: Door?, guest: Bool, permission: NotificationPermission?) -> Bool? {
        guard tellsPage(door: door, guest: guest), let permission else { return nil }
        return permission == .allowed
    }

    // MARK: - The token

    /// The build's APNs environment as the server takes it: "production" (TestFlight and the App Store) or "sandbox"
    /// (a development-signed build). nil for anything else: then nothing is sent (never a guess).
    public static func env(aps: String?) -> String? {
        switch aps?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "production": return "production"
        case "development": return "sandbox"
        default: return nil
        }
    }

    /// The token as hex, lowercase.
    public static func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789abcdef")
        var out = ""
        for b in bytes {
            out.append(digits[Int(b >> 4)])
            out.append(digits[Int(b & 0x0f)])
        }
        return out
    }

    /// A token as APNs gives it, in hex: 16 to 100 bytes (32 today; Apple says not to count on a size), lowercase hex,
    /// whole bytes. Anything else is never sent.
    public static func isToken(_ t: String) -> Bool {
        (32...200).contains(t.count) && t.count % 2 == 0 && t.allSatisfy { "0123456789abcdef".contains($0) }
    }

    /// `POST push-token`: `{ "build": 123, "env": "production", "token": "<hex>" }`.
    public static func body(token: String, env: String, build: Int) -> Data {
        let o: [String: Any] = ["token": token, "env": env, "build": build]
        return (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data()
    }

    /// `DELETE push-token`: `{ "token": "<hex>" }`.
    public static func deleteBody(token: String) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["token": token], options: [.sortedKeys])) ?? Data()
    }

    /// The mark of what was sent: SHA-256 of the token, the session, the environment and the build with Virt's own
    /// salt, in hex. Never the session itself, and never anything the server keeps. A new session (a sign-in, an
    /// exchange) or a new build makes a new mark, so the token is sent again.
    public static func mark(token: String, session: String, env: String, build: Int) -> String {
        SHA256Hex.of("virt-push:\(token)\n\(session)\n\(env)\n\(build)")
    }

    /// Send the token now: someone is signed in, a good token, a known environment, the mark isn't the one sent last (the
    /// token, the session or the build changed), and the server hasn't already said no to this mark this launch
    /// (`gaveUp`, `triesAgainThisLaunch`).
    public static func sends(signedIn: Bool, token: String?, env: String?, mark: String?, kept: PushSent?,
                             gaveUp: Bool = false) -> Bool {
        guard signedIn, let token, isToken(token), env != nil, let mark, !gaveUp else { return false }
        return kept?.mark != mark
    }

    /// The server's answer to `POST push-token`: kept (2xx: the mark is remembered) or not.
    public static func kept(status: Int) -> Bool { (200..<300).contains(status) }

    /// After a POST: its mark is remembered only when the server kept it, nobody left while it was on its way (leaving
    /// cancels it), and the page still has the session it went with. Leaving deletes the token it was posting either way
    /// (`tokensToDelete`), so a POST that lands after a sign-out is never left on the server.
    public static func remembers(status: Int, cancelled: Bool, sameSession: Bool) -> Bool {
        kept(status: status) && !cancelled && sameSession
    }

    /// After a send that wasn't kept: only no answer at all (no signal) is tried again this launch, the next time Virt
    /// comes forward or a sign-in happens. Any other answer (a 404: Friends isn't open to that account; a 401, a 429, a
    /// 5xx, a redirect) waits quietly for the next launch, so a phone never asks again and again (the server takes 20 an
    /// hour).
    public static func triesAgainThisLaunch(status: Int) -> Bool { status == 0 }

    // MARK: - Leaving

    /// A sign-out, a deleted account or a session that ran out: the token is deleted on the server with the leaving
    /// session (best effort, in the background, `leaveTimeout`), and the phone forgets what was sent at once. Asked to
    /// sign in again (the same person, the page's data kept): nothing (the next session's mark is new, so the token is
    /// sent again with it).
    public static func deletesToken(after leave: AccountPlan.Leave) -> Bool { !leave.asksSamePerson }

    /// The tokens to delete when leaving, each once: the one a POST on its way was sending (leaving cancels it, but the
    /// server may have taken it already), then the one the server took last (`PushSent`, kept on the phone, so it's
    /// known even before iOS hands it over this launch, or with notifications turned off since). Nothing on its way and
    /// nothing kept: nothing to delete (Delete account deletes it before the sign-out after it, which finds nothing).
    public static func tokensToDelete(kept: PushSent?, posting: String?) -> [String] {
        var out: [String] = []
        for t in [posting, kept?.token] {
            if let t, isToken(t), !out.contains(t) { out.append(t) }
        }
        return out
    }

    // MARK: - A tapped push

    /// The path a tapped Friends push opens: its `p`, if it's "/friends" or a friend's link path that passes
    /// `FriendLink`'s check (`PageLink.isPath`). nil for anything else (no `p`, another type, another path).
    public static func path(fromPush userInfo: [AnyHashable: Any]) -> String? {
        guard let p = userInfo[pathKey] as? String, p.utf8.count <= 128, PageLink.isPath(p) else { return nil }
        return p
    }

    /// A Friends push: its thread, or any remote notification (Friends' are the only ones Virt gets).
    public static func isFriendsPush(thread: String, remote: Bool) -> Bool { remote || thread == Self.thread }

    /// What a tapped Friends push does with its path.
    public enum TapStep: Equatable, Sendable {
        /// Held on the phone and handed to the page as `kinetic:link`, with the held link's rules (`LinkPlan`).
        case hold(String)
        /// Nothing: no good path, or nobody signed in (the push was for someone who left).
        case ignore
    }

    /// `path`: the push's own (`path(fromPush:)`, read where the tap arrives). `signedIn`: someone is signed in on the
    /// friends' door (Virt running: the shell says; a cold launch before the shell is up: the saved door is the friends'
    /// one). Never for a guest or a signed-out phone, so the next person to sign in never gets the last one's push.
    public static func tapStep(path: String?, signedIn: Bool) -> TapStep {
        guard signedIn, let p = path, PageLink.isPath(p) else { return .ignore }
        return .hold(p)
    }

    // MARK: - Clearing

    /// The page is on Friends: its address ends in `#friends` or `#friends/...` (the website's tab bar, GTabBar).
    public static func isFriendsScreen(_ url: URL?) -> Bool {
        guard let f = url?.fragment else { return false }
        return f == "friends" || f.hasPrefix("friends/")
    }

    /// Friends' delivered notifications go: Virt is in front, someone is signed in, and the page is on Friends.
    public static func clearsDelivered(active: Bool, signedIn: Bool, url: URL?) -> Bool {
        active && signedIn && isFriendsScreen(url)
    }

    /// For the test build's status line: "push allowed · token 1a2b3c4d · posts 1 sandbox build 1 · deletes 0 · cleared 0".
    public static func statusLine(permission: NotificationPermission?, token: String?, posts: Int, lastPost: String,
                                  deletes: Int, cleared: Int) -> String {
        let p = permission?.rawValue ?? "unread"
        let t = token.map { String($0.prefix(8)) } ?? "none"
        return "push \(p) · token \(t) · posts \(posts)\(lastPost.isEmpty ? "" : " " + lastPost) · deletes \(deletes) · cleared \(cleared)"
    }
}

/// What was sent last, kept on the phone (`PushPlan.sentKey`): the mark (never the session), and the token itself, so
/// leaving can delete it on the server even before iOS hands it over again this launch. JSON; a new key.
public struct PushSent: Codable, Equatable, Sendable {
    public var mark: String
    public var token: String

    public init(mark: String, token: String) { self.mark = mark; self.token = token }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }
    public static func decode(_ data: Data?) -> PushSent? { data.flatMap { try? JSONDecoder().decode(PushSent.self, from: $0) } }
}

/// With Virt open, whether iOS shows a notification (banner and sound). The workout timer's own and the reminders:
/// never (Virt is open). A Friends push: never (the page has its own live banner). Everything else (fasting): banner
/// and sound, exactly as before.
public enum ForegroundShow {
    public static func shows(identifier: String, thread: String, remote: Bool) -> Bool {
        if TimerAlerts.isTimer(identifier) || identifier.hasPrefix(ReminderPlan.prefix) { return false }
        if PushPlan.isFriendsPush(thread: thread, remote: remote) { return false }
        return true
    }
}
