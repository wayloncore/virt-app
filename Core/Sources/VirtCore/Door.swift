import Foundation

/// Which way into Training this phone uses (#578, part 2). Chosen once on the first screen and remembered; Virt's
/// settings can switch it.
///
/// - `tyler`: Tyler's own. Cloudflare Access's sign-in, then studio Training. Exactly as before friends existed.
/// - `friend`: Training for friends. Sign in with Apple (a Virt account since build 120; the shared accounts server
///   before), then app.virtstrength.com (or the bundle's copy of it), the same Training screens on the friend's own
///   data with Tyler's private parts left out.
///
/// Saved-data rule: the saved value is the raw string under `Door.key` (a new key; nothing older is renamed).
public enum Door: String, Codable, Sendable, CaseIterable {
    case tyler, friend

    /// Where the choice is kept (UserDefaults).
    public static let key = "virt.door"

    /// What's saved after someone signs out of a door: the first screen asks again on the next launch.
    public static let none = "none"

    /// The door to open at launch. A saved choice wins, and a saved `none` (signed out of a door) asks again. With
    /// nothing saved, a phone that already used Virt before doors existed (Tyler's: a studio sign-in, a saved `today`,
    /// his reminder or sound settings) keeps going straight to the studio, as it always has. A new phone has no door
    /// yet: the first screen asks.
    public static func resolve(saved: String?, usedBefore: Bool) -> Door? {
        if let s = saved { return Door(rawValue: s) }
        return usedBefore ? .tyler : nil
    }

    /// Whether this phone has been shown Sign in with Apple in place of the studio's sign-in (UserDefaults; a new key).
    public static let appleAskedKey = "virt.apple-asked"
    /// Set once Tyler's own Apple ID has opened his Training on this phone (an owner session). From then on the
    /// first screen never offers the studio's sign-in, and a sign-in that can't reach his Training says so
    /// instead of opening a friend's account. A new key.
    public static let ownerOpenedKey = "virt.owner-apple"

    /// What a first-screen sign-in does with the owner path's answer.
    public enum OwnerStep: Equatable, Sendable { case open, link, sayUnreachable, goOnAsFriend }

    /// Tyler's phone (it used the studio, or his Apple ID opened his Training before) never falls through to a
    /// friend's account by accident: not linked asks him to link, and no answer says so. Anyone else goes on to
    /// their own account.
    public static func ownerStep(owner: Bool, notLinked: Bool, studioUsed: Bool, ownerOpened: Bool) -> OwnerStep {
        if owner { return .open }
        if notLinked { return studioUsed || ownerOpened ? .link : .goOnAsFriend }
        return ownerOpened ? .sayUnreachable : .goOnAsFriend
    }

    /// The door at launch. Everyone signs in with Apple, Tyler included (Nov 23: the studio's Cloudflare sign-in is
    /// gone from Virt altogether). A phone still set to it gets the first screen, every time, until Apple has signed
    /// it in. Only the test build still opens the studio's door (`studioAllowed`: its stand-in pages run there, and
    /// there it is offered Apple once, as before).
    public static func atLaunch(saved: String?, usedBefore: Bool, appleAsked: Bool, studioAllowed: Bool = false) -> Door? {
        let d = resolve(saved: saved, usedBefore: usedBefore)
        return d == .tyler && (!studioAllowed || !appleAsked) ? nil : d
    }

    /// Where Training starts for this door.
    public var home: URL {
        switch self {
        case .tyler: return Navigation.home
        case .friend: return Navigation.friendHome
        }
    }
}

/// A signed-in session, as the accounts paths answer it: a Virt account session (`POST /live/train/account/apple` or
/// `exchange` on app.virtstrength.com, build 120 on: `VirtAccount`), an older one from the shared accounts path
/// (`POST /live/players/apple`, builds up to 119: `FriendSignIn`), or Tyler's owner session (`OwnerSignIn`). The token
/// says which (`isVirt`, `isOwner`). Kept in this phone's Keychain by the app, each kind in its own item
/// (`SessionItems`). Saved-data rule: fields are only ever added (new ones optional).
public struct FriendSession: Codable, Equatable, Sendable {
    public var token: String
    /// The account's name, for Virt's settings ("Signed in as Sam").
    public var name: String
    /// When the server's session ends, in epoch milliseconds (the server's own clock), if it said.
    public var expires: Double?
    /// Tyler's own Training (#732): an owner session from `POST /live/train/owner/apple`, for the studio's Training on
    /// the friends' host (app.virtstrength.com since build 120; the server takes it on either address). Checked and
    /// signed out on that host, never deleted from the phone. Added field (optional).
    public var owner: Bool?
    /// A Virt session made by swapping an old one (`exchange`): the old session's mark (`SessionItems.swapMark`, a
    /// salted SHA-256, never the token), so a later launch can tell whether the old item still holds that session or an
    /// older build has written another person's there since (`AccountPlan.dropsVirt`). nil for a Virt session from a
    /// fresh sign-in, and never set on the old item's sessions. Added field (optional).
    public var from: String?
    /// The account's mark for what Virt keeps on this phone per account (walk or run's kept routes, Dec 18, 2026):
    /// a salted SHA-256 of the Apple ID's user identifier from the Sign in with Apple that made this session
    /// (`RouteOwner.appleMark`), never a token. nil for a session signed in before this build (`RouteOwner.mark` then
    /// works one out from the session). Added field (optional).
    public var accountMark: String?
    /// Marks this account's routes were kept under before (an Apple mark, an old session's), so they move under
    /// `accountMark` when it opens (`RouteOwner.marks`). At most 8. Added field (optional).
    public var marksBefore: [String]?
    /// How this session was made, when it wasn't Sign in with Apple: "email" for one from the emailed code (Dec 31,
    /// 2026; `EmailSignIn.via`). nil for every Apple sign-in and every session from before. Only Delete account reads it
    /// (`AccountPlan.deleteAsksApple`). Added field (optional).
    public var via: String?
    /// The account's email as Settings shows it ("t••••@example.com"; `EmailLink.masked`), never the address itself: from
    /// an emailed-code sign-in, or an email added here (Jan 1, 2027). Added field (optional).
    public var emailMasked: String?
    /// An email is on this account: added here, or the server said so (409 `has`, or `me`'s `methods`, which also says
    /// when there's none: false). nil: not known. Added field (optional).
    public var emailLinked: Bool?
    /// Sign in with Apple is on this account, as the server's `me` said (`methods.apple`; Jan 2, 2027). nil: not known
    /// (a server that doesn't say, or not asked yet). Added field (optional).
    public var appleLinked: Bool?

    public init(token: String, name: String, expires: Double? = nil, owner: Bool? = nil, from: String? = nil, accountMark: String? = nil) {
        self.token = token
        self.name = name
        self.expires = expires
        self.owner = owner
        self.from = from
        self.accountMark = accountMark
    }

    /// Signed in with the emailed code, not with Apple.
    public var isEmail: Bool { via == EmailSignIn.via }

    /// This account has an email, as far as this phone knows: the last word on it, else how this session was made.
    public var hasEmail: Bool { emailLinked ?? isEmail }

    /// Sign in with Apple is on this account, as far as this phone knows: the server's word, else how this session was
    /// made.
    public var hasApple: Bool { appleLinked ?? !isEmail }

    /// The same session, now that its account has an email. `masked`: nil when only that there is one is known (then an
    /// earlier one, if any, stays).
    public func withEmail(masked: String?) -> FriendSession {
        var s = self
        s.emailLinked = true
        if let masked, !masked.isEmpty { s.emailMasked = masked }
        return s
    }

    /// The same session with what the server's `me` says the account can be signed in with (`EmailLink.methods`). It's the
    /// account's own word, so it replaces everything learned here. nil (not known) changes nothing, and neither does any
    /// session but a Virt one.
    public func withMethods(_ m: EmailLink.Methods?) -> FriendSession {
        guard let m, EmailLink.canLink(self) else { return self }
        var s = self
        s.appleLinked = m.apple
        s.emailLinked = m.hasEmail
        s.emailMasked = m.hasEmail ? (m.email ?? s.emailMasked) : nil
        return s
    }

    /// An owner session (Tyler's own Training).
    public var isOwner: Bool { owner == true }

    /// A Virt account session (`Vacct` and 64 hex): it's checked, signed out and deleted on Virt's own accounts paths.
    /// Worked out from the token, never saved, so the build before reads the same JSON as always.
    public var isVirt: Bool { VirtAccount.isVirtToken(token) }

    /// A token as the website takes it: letters and digits only, 16 to 200 of them (client.js `tokenOk`). That's also
    /// what makes it safe to write into the hand-over script.
    public static func tokenOk(_ t: String) -> Bool {
        (16...200).contains(t.count) && t.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// Still worth handing to the page: a good token that hasn't run out.
    public func usable(now: Date) -> Bool {
        guard Self.tokenOk(token) else { return false }
        guard let e = expires else { return true }
        return e > now.timeIntervalSince1970 * 1000
    }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }
    public static func decode(_ d: Data) -> FriendSession? { try? JSONDecoder().decode(FriendSession.self, from: d) }
}

/// The old accounts path's talk with the website (the shared accounts server, tyleralocke.com/live/players/), as plain
/// values: the requests' bodies and what the answers mean. Every build up to 119 signed in here. Build 120 uses it only
/// for a session made here that hasn't been swapped for a Virt one yet, and for a server that doesn't have Virt's own
/// accounts (`AccountPlan`); Virt's own paths are `VirtAccount`. The app sends them (URLSession); the tests check
/// them here. The handover scripts below are for every session, whichever path made it.
public enum FriendSignIn {
    public static let api = URL(string: "https://tyleralocke.com/live/players/")!
    public static func url(_ path: String) -> URL { api.appendingPathComponent(path) }
    /// The face a new account on this path gets (the shared server's own default). Virt's own accounts have no face.
    public static let face = 9

    /// `POST /live/players/apple` (the old path): Apple's identity token, checked by the server. A new account needs
    /// `over13: true` and a name; an existing one ignores both.
    public static func appleBody(identityToken: String, name: String, over13: Bool, app: String) -> Data {
        let o: [String: Any] = ["identityToken": identityToken, "name": name, "face": face, "over13": over13, "app": app]
        return (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data()
    }

    /// `POST /live/players/delete`, and Virt's own `POST /live/train/account/delete` (the same body): a fresh Apple
    /// authorization code lets the server revoke Sign in with Apple.
    public static func deleteBody(authorizationCode: String?) -> Data {
        let o: [String: Any] = authorizationCode.map { ["authorizationCode": $0] } ?? [:]
        return (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data()
    }

    public enum Outcome: Equatable, Sendable {
        case signedIn(FriendSession)
        /// A new account needs a name (code `name`).
        case needsName
        /// Accounts are for 13 and up (code `age`).
        case tooYoung
        /// The session's gone or ran out (code `session`, or a 401).
        case signedOut
        /// Anything else, in the server's own words when it gave some.
        case failed(String)
    }

    /// What an answer from either accounts path means (the same shapes). `status` 0 is no answer at all.
    public static func outcome(status: Int, body: Data) -> Outcome {
        let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let code = j["code"] as? String
        let error = j["error"] as? String
        if (200..<300).contains(status) {
            let account = j["account"] as? [String: Any]
            if let t = j["token"] as? String, tokenOk(t) {
                let e = j["expires"]
                let expires = (e as? Double) ?? (e as? Int).map(Double.init) ?? (e as? NSNumber)?.doubleValue
                // the account's mark for what Virt keeps on this phone (walk or run's routes): from the server's id
                return .signedIn(RouteOwner.marked(FriendSession(token: t, name: account?["name"] as? String ?? "", expires: expires), answer: body))
            }
            return .failed("Couldn't sign in. Try again.")
        }
        switch code {
        case "name": return .needsName
        case "age": return .tooYoung
        case "session": return .signedOut
        default: break
        }
        if status == 401, code == nil { return .signedOut }
        if status == 0 { return .failed("No connection. Check your signal and try again.") }
        return .failed(error ?? "Something went wrong (\(status)). Try again.")
    }

    /// `GET me` at launch (either path): true if the session is good, false if the server says it's gone (a 401), nil
    /// when it can't tell (no signal, a server problem: a 503 is a retry, never "signed out"). Only a false signs the
    /// friend out, and Virt's own path is asked only once the server has said it has Virt's accounts (`AccountPlan`).
    public static func stillSignedIn(status: Int, body: Data) -> Bool? {
        if (200..<300).contains(status) { return true }
        if status == 401 { return false }
        return nil
    }

    private static func tokenOk(_ t: String) -> Bool { FriendSession.tokenOk(t) }

    /// Runs at the start of each app.virtstrength.com page: hands the page the session the way its client.js reads it,
    /// never in the address. Both names: `window.VIRT_SESSION` (Virt's own, which the page reads first) and
    /// `window.T2P_SESSION` (the only one a page from before the website's Stage 1 knew); the page takes the first good
    /// one and deletes both. The page swaps it once for its own cookie. Only on that host, so no other page ever sees
    /// it; nil for a token that isn't letters and digits.
    /// In bundled mode (tyleralocke#822) it's also handed to the bundle's own page, virt-app://train, which keeps it
    /// in memory and sends it as `Authorization: Bearer`; still no other page.
    public static func handoverScript(token: String, bundled: Bool = false) -> String? {
        handover(token: token, host: Navigation.friendHost, bundled: bundled)
    }

    /// The same hand-over for one host's own page, never the bundle's: the hidden load of the old address
    /// (`HostMove`, train.time2play.live) uses it. Only Training's two addresses; nil for any other host.
    public static func handoverScript(token: String, host: String) -> String? {
        handover(token: token, host: host, bundled: false)
    }

    private static func handover(token: String, host: String, bundled: Bool) -> String? {
        guard tokenOk(token), host == Navigation.friendHost || host == Navigation.oldFriendHost else { return nil }
        let site = "location.protocol === 'https:' && location.hostname === '\(host)'"
        let test = bundled ? "(\(site)) || (\(Navigation.bundledCheck))" : site
        return "(() => { try { if (\(test)) { window.VIRT_SESSION = '\(token)'; window.T2P_SESSION = '\(token)'; } } catch (e) {} })();"
    }

    /// Runs on app.virtstrength.com pages: tells Virt when the friend taps the page's own "Sign out here", so Virt
    /// signs out too (and doesn't hand the page its session again on the next load). Posts to Virt's own `virtAccount`
    /// handler, not the page's `kinetic` bridge.
    public static let signOutWatchScript = signOutWatch(bundled: false)

    /// The same watch; in bundled mode it runs on the bundle's own page too.
    public static func signOutWatch(bundled: Bool) -> String {
        let away = bundled
            ? "location.hostname !== '\(Navigation.friendHost)' && !(\(Navigation.bundledCheck))"
            : "location.hostname !== '\(Navigation.friendHost)'"
        return """
        (() => { try { if (\(away)) return;
          document.addEventListener('click', (e) => {
            const t = e.target && e.target.closest ? e.target.closest('[data-sign-out]') : null;
            if (t && window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.virtAccount)
              window.webkit.messageHandlers.virtAccount.postMessage({ type: 'signedOut' });
          }, true); } catch (e) {} })();
        """
    }

    /// What a friend types as their name: trimmed, 2 to 24 characters.
    public static func cleanName(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count >= 2 ? String(t.prefix(24)) : nil
    }
}

/// Tyler's own Training with Sign in with Apple (#730, #732; the website's src/lib/server/training-friends/owner.js).
/// Everyone signs in with Apple. Virt asks the owner path first: Tyler's linked Apple ID gets an owner session for his
/// studio Training; anyone else gets "not linked" and goes on to their own Virt account (`VirtAccount`, or the old path
/// `FriendSignIn` on a server without Virt's accounts). The server decides whose data it is; the page never picks. On
/// the friends' host (app.virtstrength.com since build 120; the owner paths answer on either address).
public enum OwnerSignIn {
    public static let base = URL(string: "https://\(Navigation.friendHost)/live/train/")!
    public static func url(_ path: String) -> URL { base.appendingPathComponent(path) }

    /// `POST /live/train/owner/apple`: the same identity token as the friend's sign-in.
    public static func appleBody(identityToken: String) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["identityToken": identityToken], options: [.sortedKeys])) ?? Data()
    }

    public enum Outcome: Equatable, Sendable {
        /// Tyler's linked Apple ID: his session.
        case owner(FriendSession)
        /// Not linked (a friend, or Tyler before linking): the four-character code the studio links with.
        case notLinked(code: String)
        /// The owner path isn't there (its switch is off) or couldn't answer: go on as a friend.
        case unavailable
    }

    public static func outcome(status: Int, body: Data) -> Outcome {
        let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        if (200..<300).contains(status), let t = j["token"] as? String, FriendSession.tokenOk(t) {
            let e = j["expires"]
            let expires = (e as? Double) ?? (e as? Int).map(Double.init) ?? (e as? NSNumber)?.doubleValue
            return .owner(FriendSession(token: t, name: "Tyler", expires: expires, owner: true))
        }
        if status == 403, j["code"] as? String == "not-linked", let c = j["link"] as? String, codeOk(c) {
            return .notLinked(code: c)
        }
        return .unavailable
    }

    /// A link code as the studio takes it: four capital letters or digits (also what makes it safe in a script).
    public static func codeOk(_ c: String) -> Bool {
        c.count == 4 && c.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) }
    }
}
