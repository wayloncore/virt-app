import Foundation

// Adding an email to the account someone already has (Tyler, Jan 1, 2027: "Build all"; docs/email-signin-2026-12.md,
// "Adding an email"). Someone who signed in with Apple and later taps "Continue with email" would get a second, empty
// account: Apple may have given Virt a private relay address, and the server never merges accounts with training. So a
// signed-in person adds their email first, in Virt's settings.
//
// The server's side is the website's docs/virt/email-signin.md, "Linking, from the app", with the Virt session as a
// Bearer token:
// - `POST account/email/link/start` `{ email }`: 200 `{ ok: true }` for any well-formed address, 400 `email`, 429
//   `slow`, 503 `retry`, 401 `session`, 409 `has` (this account already has an email).
// - `POST account/email/link/verify` `{ email, code }`: 200 `{ ok: true, email }`, 401 `code`, 401 `session`, 429 `tries`
//   or `slow`, 409 `has`, 409 `taken` (the address signs in to a different Virt account that has training).
// - A 404 from either: this server doesn't offer email.
// The code screen's rules are the sign-in's own (`EmailCode`). Plain values only, tested on Linux (`EmailLinkTests`).

/// The link paths: what's sent, and what the answers mean.
public enum EmailLink {
    public static let startURL = VirtAccount.url("email/link/start")
    public static let verifyURL = VirtAccount.url("email/link/verify")

    /// The session these calls go with: a Virt account session only. Never an old-path session (it's swapped at a
    /// launch first) and never Tyler's owner session (the server has no email for it).
    public static func canLink(_ s: FriendSession?) -> Bool { s.map { $0.isVirt && !$0.isOwner } ?? false }

    public enum StartAnswer: Equatable, Sendable {
        case sent
        case badEmail
        case slow(seconds: Int)
        /// A 409 `has`: this account already has an email.
        case has
        /// A 401 `session`: the server no longer takes this sign-in.
        case signInAgain
        /// A 404: this server doesn't offer email.
        case notOffered
        case noConnection
        case failed
    }

    public static func startAnswer(status: Int, body: Data) -> StartAnswer {
        let whys = words(body)
        switch status {
        case 401: return whys.contains("session") ? .signInAgain : .failed
        case 409: return whys.contains("has") ? .has : .failed
        default: break
        }
        switch EmailSignIn.startAnswer(status: status, body: body) {
        case .sent: return .sent
        case .badEmail: return .badEmail
        case .slow(let s): return .slow(seconds: s)
        case .notOffered: return .notOffered
        case .noConnection: return .noConnection
        case .failed: return .failed
        }
    }

    public enum VerifyAnswer: Equatable, Sendable {
        /// The email is on this account now: how Virt shows it (`masked`), never the address itself.
        case added(masked: String)
        case wrongCode
        /// 429: seconds to wait, or nil when the code is dead (`tries`).
        case tooMany(seconds: Int?)
        case badEmail
        case has
        /// A 409 `taken`: the address signs in to a different Virt account that has training. Nothing was changed.
        case taken
        case signInAgain
        case notOffered
        case noConnection
        case failed
    }

    /// `email`: the address the code went to, for the words when the server didn't say which one it kept.
    public static func verifyAnswer(status: Int, body: Data, email: String) -> VerifyAnswer {
        let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let whys = words(body)
        switch status {
        case 200..<300:
            guard (j["ok"] as? Bool) == true else { return .failed }
            return .added(masked: masked(j["email"] as? String ?? "") ?? masked(email) ?? "")
        case 401:
            // only the contract's own word signs anyone out; a 401 that says neither decides nothing
            if whys.contains("session") { return .signInAgain }
            return whys.contains("code") ? .wrongCode : .failed
        case 404: return .notOffered
        case 409:
            if whys.contains("taken") { return .taken }
            return whys.contains("has") ? .has : .failed
        case 429: return .tooMany(seconds: whys.contains("tries") ? nil : EmailSignIn.retryAfter(j))
        case 0: return .noConnection
        default: return whys.contains("email") ? .badEmail : .failed
        }
    }

    private static func words(_ body: Data) -> [String] {
        let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        return [j["error"], j["code"]].compactMap { $0 as? String }
    }

    /// An address as Virt shows it on a settings row: its first character, four dots (never how long it is) and the part
    /// after the "@": "t••••@example.com". A one-character name shows only the dots. nil for what isn't an address.
    public static func masked(_ email: String) -> String? {
        guard let e = EmailSignIn.cleanEmail(email)?.lowercased(), let at = e.firstIndex(of: "@") else { return nil }
        let name = e[..<at]
        return (name.count > 1 ? String(name.prefix(1)) : "") + "••••" + String(e[at...])
    }

    /// What an account can be signed in with, as the server says it.
    public struct Methods: Equatable, Sendable {
        public var apple: Bool
        public var hasEmail: Bool
        /// How the email is shown ("t••••@example.com"); nil with none, or when it couldn't be read.
        public var email: String?

        public init(apple: Bool, hasEmail: Bool, email: String?) {
            self.apple = apple
            self.hasEmail = hasEmail
            self.email = email
        }
    }

    /// `account/me`'s optional `methods: { apple: Bool, email: "t••••@example.com" | null }` (the website's
    /// docs/virt/email-signin.md, "What an account signs in with"). Absent, or in any other shape, is nil: not known,
    /// never "none". The server masks the email; an address that ever came whole is masked here, so it's never kept.
    public static func methods(in body: Data) -> Methods? {
        let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        guard let m = j?["methods"] as? [String: Any], let apple = m["apple"] as? Bool, let email = m["email"] else { return nil }
        if email is NSNull { return Methods(apple: apple, hasEmail: false, email: nil) }
        guard let e = email as? String, !e.isEmpty else { return nil }
        let already = e.contains("••••@") && e.count <= 260
        return Methods(apple: apple, hasEmail: true, email: already ? e : masked(e))
    }

    /// A refusal that ends the flow: its own screen, in plain words. Nothing was changed by any of them.
    public enum Refusal: Equatable, Sendable {
        case has, taken, notOffered

        public var title: String {
            switch self {
            case .has: return "This account already has an email"
            case .taken: return "That email is in use"
            case .notOffered: return "Email isn't available right now"
            }
        }

        public var words: String {
            switch self {
            case .has: return "A Virt account has one email, and yours was added before. Nothing was changed. You can sign in with that email or the way you do now."
            case .taken: return "It belongs to another Virt account that has training. Nothing was changed, and Virt never merges two accounts that both have training. You can add a different email to this one."
            case .notOffered: return "Nothing was changed. Try again another day."
            }
        }

        /// The way to Support, for the ones a person can't sort out here.
        public var pointsToSupport: Bool { self != .notOffered }
    }

    public static func refusal(_ a: StartAnswer) -> Refusal? {
        switch a {
        case .has: return .has
        case .notOffered: return .notOffered
        default: return nil
        }
    }

    public static func refusal(_ a: VerifyAnswer) -> Refusal? {
        switch a {
        case .has: return .has
        case .taken: return .taken
        case .notOffered: return .notOffered
        default: return nil
        }
    }

    /// What the email screen says under its field; nil for the answers that leave it.
    public static func says(_ a: StartAnswer) -> String? {
        switch a {
        case .sent, .has, .notOffered: return nil
        case .badEmail: return EmailSignIn.says(.badEmail)
        case .slow(let s): return EmailSignIn.says(.slow(seconds: s))
        case .signInAgain: return signInAgainNote
        case .noConnection: return EmailSignIn.says(.noConnection)
        case .failed: return EmailSignIn.says(.failed)
        }
    }

    /// When the server refused this sign-in and Virt couldn't confirm it's gone (so nobody was signed out).
    public static let signInAgainNote = "Virt couldn't confirm your sign-in. Nothing was changed. Try again in a moment."
    public static let addedTitle = "Email added."
    public static let addedWords = "You can now sign in with either."
    public static let supportURL = URL(string: "https://virtstrength.com/support")!
}

extension EmailCode {
    /// The server answered a link's try: the same rules as a sign-in's (a wrong code clears the boxes, a dead one waits
    /// for a new one, no connection keeps the digits). The answers that leave the screen change nothing but `checking`.
    public mutating func linkAnswered(_ a: EmailLink.VerifyAnswer, now: Date) {
        switch a {
        case .wrongCode: answered(.wrongCode, now: now)
        case .tooMany(let s): answered(.tooMany(seconds: s), now: now)
        case .noConnection: answered(.noConnection, now: now)
        case .failed: answered(.failed, now: now)
        case .added, .badEmail, .has, .taken, .signInAgain, .notOffered: answered(.badEmail, now: now)
        }
    }
}

/// Settings' "Sign-in methods": how the account can be signed in to. The server's word when it has given one
/// (`account/me`'s `methods`, read at launch and as the sheet opens, kept on the session: `FriendSession.withMethods`), so
/// an email added on the website shows here. Until then, what the session says (`FriendSession.via`) and what was learned
/// here (`emailLinked`, `emailMasked`).
public struct SignInMethods: Equatable, Sendable {
    /// Sign in with Apple is on the account: the server said so, or this session was made with it. (Signed in to by email
    /// and the server hasn't said: not known, so not claimed.)
    public var apple: Bool
    /// An email is known to be on the account: how it's shown ("t••••@example.com"), or "Added" when only that it's there
    /// is known.
    public var email: String?
    /// "Add an email" shows.
    public var canAdd: Bool

    public init(apple: Bool, email: String?, canAdd: Bool) {
        self.apple = apple
        self.email = email
        self.canAdd = canAdd
    }

    /// nil: the section doesn't show (email isn't offered, or this isn't a Virt account session: the studio's door, a
    /// guest, Tyler's owner session, a session from before Virt's accounts that hasn't been swapped yet).
    public static func of(_ s: FriendSession?, emailOffered: Bool) -> SignInMethods? {
        guard emailOffered, let s, EmailLink.canLink(s) else { return nil }
        let has = s.hasEmail
        return SignInMethods(apple: s.hasApple, email: has ? (s.emailMasked ?? "Added") : nil, canAdd: !has)
    }
}

/// The one quiet reminder: a card at the top of the settings sheet, for someone signed in with Apple whose account has no
/// email as far as Virt can tell, once email is offered. Never over Training, never with a workout or a walk going, and
/// never again on this phone once it's dismissed or an email is added (`key`, a new UserDefaults key: only that it's done).
public enum EmailNudge {
    public static let key = "virt.email.nudge.done"
    public static let words = "Add an email so you can sign in on any device."

    public static func shows(methods: SignInMethods?, done: Bool, busy: Bool) -> Bool {
        guard let m = methods else { return false }
        return m.apple && m.canAdd && !done && !busy
    }
}

/// The website's "Open app" (Jan 1, 2027): https on Virt's two addresses, the path /open (or anything under /open/). It
/// only brings Virt forward: to Training, or to the first screen when nobody is signed in. It carries nothing: no part of
/// it is read, kept or handed to the page. The same strict check as `FriendLink`: no other host or scheme, no port, no
/// name and password. project.yml's Associated Domains cover both hosts; the website's apple-app-site-association names
/// the paths.
public enum OpenLink {
    public static let path = "/open"

    public static func matches(_ url: URL?) -> Bool {
        guard let url, let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme?.lowercased() == "https", let host = c.host?.lowercased(), FriendLink.hosts.contains(host),
              c.port == nil, c.user == nil, c.password == nil else { return false }
        let p = c.percentEncodedPath
        return p == path || p.hasPrefix(path + "/")
    }
}
