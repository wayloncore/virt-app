import Foundation

// Sign in or sign up with email (Tyler, Dec 31, 2026; docs/email-signin-2026-12.md). No password: the server emails a
// 6-digit code, good for 10 minutes and used once. One button on the first screen does both; the server's answer says
// whether the address already has a Virt account.
//
// - `POST account/email/start` `{ email }`: 200 `{ ok: true }` for any well-formed address (it never says whether an
//   account exists), 400 `{ error: "email" }`, 429 `{ error: "slow", retryAfter }`.
// - `POST account/email/verify` `{ email, code, name?, age13? }`: an account that's there answers as `apple` does (a
//   `Vacct` session) with `new: false`; no account yet and no name: 200 `{ needs: "profile" }`, the code not used up;
//   with `name` and `age13: true`: the new account's session, `new: true`. 400 `{ error: "name" }` (the code still
//   stands), 401 `{ error: "code" }` wrong or expired, 429 `{ error: "tries" }` (the fifth wrong try: that code is
//   dead) or `{ error: "slow", retryAfter }`, 503 `{ error: "retry" }` (nothing changed).
// The server's side is the website's docs/virt/email-signin.md (branch virt-email-signin when this was written).
// - A 404 from either: this server doesn't offer email. Virt then looks exactly as it did before (`EmailOffer`).
// The session is a Virt session like any other (`FriendKeeper.virt`, the same hand-over), so sign out, Delete account,
// the unsent-work guard, push and the widgets don't know the difference. The one thing kept about how it was made is
// `FriendSession.via`, so Delete account doesn't put Apple's sheet in front of someone who never used Apple.
// Plain values only, tested on Linux (`EmailSignInTests`); App/EmailSignIn.swift has the screens and the network.

/// The email paths on Virt's own accounts: the requests' bodies and what the answers mean.
public enum EmailSignIn {
    public static let startURL = VirtAccount.url("email/start")
    public static let verifyURL = VirtAccount.url("email/verify")

    /// What `FriendSession.via` says for a session made here.
    public static let via = "email"

    /// An address as typed, trimmed, when it's worth sending: the server's own rule (the website's
    /// docs/virt/email-signin.md, "The address": 254 characters at most, one "@", no spaces or control characters, a
    /// dot in the part after the "@"), and no more than that rule plainly implies (something before the "@", and no
    /// empty piece between the domain's dots), so Virt never turns away an address the server would take. The server
    /// lowercases it and has the last word; this only keeps a typo from costing a round trip.
    public static func cleanEmail(_ typed: String) -> String? {
        let e = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard e.count >= 5, e.count <= 254 else { return nil }
        guard !e.unicodeScalars.contains(where: { $0.properties.isWhitespace || $0.value < 0x20 || (0x7F...0x9F).contains($0.value) }) else { return nil }
        let parts = e.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return nil }
        let labels = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, !labels.contains(where: { $0.isEmpty }) else { return nil }
        return e
    }

    /// A 6-digit code as the server sends it.
    public static func codeOk(_ c: String) -> Bool {
        c.count == EmailCode.length && c.allSatisfy { $0.isASCII && $0.isNumber }
    }

    public static func startBody(email: String) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["email": email], options: [.sortedKeys])) ?? Data()
    }

    /// `name` and `age13` go only together, and only once the server has asked for them (`needsProfile`): `age13` is
    /// the person's own "I'm 13 or older", never sent as false.
    public static func verifyBody(email: String, code: String, profile: Profile? = nil) -> Data {
        var o: [String: Any] = ["email": email, "code": code]
        if let p = profile {
            o["name"] = p.name
            o["age13"] = true
        }
        return (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data()
    }

    /// What a new account needs: a first name (`FriendSignIn.cleanName`: 2 to 24 characters as typed; the server
    /// keeps its first 12 and answers with the name it kept) and the person's own "I'm 13 or older". nil until both
    /// are there.
    public struct Profile: Equatable, Sendable {
        public let name: String

        public init?(name typed: String, age13: Bool) {
            guard age13, let n = FriendSignIn.cleanName(typed) else { return nil }
            name = n
        }
    }

    public enum StartAnswer: Equatable, Sendable {
        /// The code is on its way (if the address can get mail).
        case sent
        /// The server won't take the address (400).
        case badEmail
        /// Too many codes asked for (429): again in this many seconds (at least 1; 60 when it didn't say).
        case slow(seconds: Int)
        /// A 404: this server doesn't offer email.
        case notOffered
        /// No answer at all.
        case noConnection
        /// Anything else.
        case failed
    }

    public static func startAnswer(status: Int, body: Data) -> StartAnswer {
        let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        switch status {
        case 200..<300: return (j["ok"] as? Bool) == true ? .sent : .failed
        case 400: return .badEmail
        case 404: return .notOffered
        case 429: return .slow(seconds: retryAfter(j) ?? 60)
        case 0: return .noConnection
        default: return .failed
        }
    }

    public enum VerifyAnswer: Equatable, Sendable {
        /// Signed in: a Virt session (marked `via` email), and whether the account was made just now.
        case signedIn(FriendSession, new: Bool)
        /// No account for this address yet: ask for a first name and the 13-and-up confirmation, then verify again with
        /// the same code (it wasn't used up).
        case needsProfile
        /// The name wasn't one the server takes: ask again (the code still stands).
        case badName
        /// Accounts are for 13 and up: nothing was made.
        case tooYoung
        /// A 401: the code is wrong, or it ran out.
        case wrongCode
        /// A 429: too many tries. Seconds to wait, when the server said.
        case tooMany(seconds: Int?)
        /// The server won't take the address (400 `email`).
        case badEmail
        /// A 404: this server doesn't offer email.
        case notOffered
        case noConnection
        case failed
    }

    /// `email`: the address the code went to, for the mark Virt keeps this account's things on the phone under when
    /// the server didn't name the account (`RouteOwner.emailMark`).
    public static func verifyAnswer(status: Int, body: Data, email: String) -> VerifyAnswer {
        let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        // the server's word for what's wrong: `error` on these paths; `apple` puts its word in `code`, read the same way
        let whys = [j["error"], j["code"]].compactMap { $0 as? String }
        switch status {
        case 200..<300:
            if (j["needs"] as? String) == "profile" { return .needsProfile }
            // the same success shape as `apple`, and only ever a Virt session (`VirtAccount.outcome`)
            guard case .signedIn(var s) = VirtAccount.outcome(status: status, body: body) else { return .failed }
            s.via = via
            s.emailMasked = EmailLink.masked(email)
            if s.accountMark == nil { s.accountMark = RouteOwner.emailMark(email) }
            return .signedIn(s, new: (j["new"] as? Bool) == true)
        case 401: return .wrongCode
        case 404: return .notOffered
        // `tries`: the fifth wrong try killed this code, so only a new one will do; `slow`: wait, then try again
        case 429: return .tooMany(seconds: whys.contains("tries") ? nil : retryAfter(j))
        case 0: return .noConnection
        default:
            if whys.contains("email") { return .badEmail }
            if whys.contains("name") { return .badName }
            if whys.contains("age") || whys.contains("age13") { return .tooYoung }
            if whys.contains("code") { return .wrongCode }
            return .failed
        }
    }

    /// `retryAfter` in seconds, kept between 1 second and an hour.
    static func retryAfter(_ j: [String: Any]) -> Int? {
        let v = j["retryAfter"]
        // a number however JSON gave it; clamped before it's made a whole number, so nothing huge is ever converted
        if let d = v as? Double, d.isFinite { return Int(min(max(d, 1), 3_600).rounded(.up)) }
        if let n = v as? Int { return min(max(n, 1), 3_600) }
        return nil
    }

    /// A wait as a person reads it: "40 seconds", "1 minute", "5 minutes".
    public static func waitWords(_ seconds: Int) -> String {
        if seconds < 60 { return seconds == 1 ? "1 second" : "\(seconds) seconds" }
        let m = Int((Double(seconds) / 60).rounded(.up))
        return m == 1 ? "1 minute" : "\(m) minutes"
    }

    /// What the email screen says under its field; nil when there's nothing to say (`sent`, `notOffered`).
    public static func says(_ a: StartAnswer) -> String? {
        switch a {
        case .sent, .notOffered: return nil
        case .badEmail: return "That doesn't look like an email address. Check it and try again."
        case .slow(let s): return "Too many codes asked for. Try again in \(waitWords(s))."
        case .noConnection: return "No connection. Check your signal and try again."
        case .failed: return "Couldn't send the code just now. Try again in a moment."
        }
    }

    /// What the first screen says when the server turns out not to offer email after all.
    public static let notOfferedNote = "Email sign-in isn't available right now. Sign in with Apple instead."
    /// The profile step's quiet line: the server found no account for this address, which is also what happens to someone
    /// who already has one with Apple (Jan 1, 2027). Creating a new account stays one tap away.
    public static let alreadyWithApple = "Already use Virt with Apple? Go back and sign in with Apple, then add your email in Settings."
    public static let backToOptions = "Back to sign-in options"
    public static let tooYoungNote = "Virt is for 13 and up. Nothing was saved."
}

/// The code screen's state: what's typed, when the code was sent, and what the last try said. Every rule of that
/// screen is here (six digits, send on the sixth, a new code after 30 seconds, a code good for 10 minutes), so it's
/// tested on Linux; the view only draws it.
public struct EmailCode: Equatable, Sendable {
    public static let length = 6
    /// "Send a new code" waits this long after each code sent.
    public static let resendAfter: TimeInterval = 30
    /// A code is good for this long (the server's rule; here only to say "ran out" instead of "wrong").
    public static let goodFor: TimeInterval = 600

    public enum Problem: Equatable, Sendable {
        case wrong
        /// The code is older than `goodFor`: only a new one will do.
        case ranOut
        /// The server's 429: no more tries until `waitUntil`, or until a new code when it named no wait.
        case tooMany
        case noConnection
        case failed
    }

    /// The digits typed so far (0 to 6).
    public private(set) var digits = ""
    /// When the code being typed was sent.
    public private(set) var sentAt: Date
    /// A try is with the server: nothing more is sent, and typing waits.
    public private(set) var checking = false
    public private(set) var problem: Problem?
    /// Wrong tries with this code (the server counts its own; this is only for the words).
    public private(set) var wrongTries = 0
    /// After a 429: nothing is sent before this.
    public private(set) var waitUntil: Date?
    /// A 429 that named no wait: this code is done; only a new one is tried.
    public private(set) var spent = false

    public init(sentAt: Date) { self.sentAt = sentAt }

    public var complete: Bool { digits.count == Self.length }

    /// Only the digits of what was typed or pasted ("123 456", "Your code is 123456"), the first six. Full-width and
    /// other scripts' digits don't count: the server sends ASCII.
    public static func digits(in raw: String) -> String {
        String(raw.filter { $0.isASCII && $0.isNumber }.prefix(length))
    }

    /// Whether a try may go now: all six digits, none on its way, the code not spent or run out, and any wait over.
    public func canTry(now: Date) -> Bool {
        complete && !checking && !spent && !ranOut(now: now) && !waiting(now: now)
    }

    public func ranOut(now: Date) -> Bool { now.timeIntervalSince(sentAt) >= Self.goodFor }

    public func waiting(now: Date) -> Bool { waitUntil.map { now < $0 } ?? false }

    /// The field changed. True when the sixth digit just arrived and the code should be sent by itself (`canTry`); a
    /// change while a try is with the server is ignored. Typing again clears the last problem, except a code that can't
    /// be tried anymore.
    public mutating func typed(_ raw: String, now: Date) -> Bool {
        guard !checking else { return false }
        let next = Self.digits(in: raw)
        guard next != digits else { return false }
        digits = next
        if ranOut(now: now) {
            problem = .ranOut
            return false
        }
        if !spent && !waiting(now: now) { problem = nil }
        guard canTry(now: now) else { return false }
        checking = true
        return true
    }

    /// The same six digits sent again by hand (after "No connection", or once a wait is over). True when it goes.
    public mutating func tryAgain(now: Date) -> Bool {
        if complete && ranOut(now: now) { problem = .ranOut }
        guard canTry(now: now) else { return false }
        problem = nil
        checking = true
        return true
    }

    /// The server answered a try. Signed in, a profile needed, and the answers that leave this screen change nothing
    /// here but `checking`; a wrong code clears the boxes for the next try.
    public mutating func answered(_ a: EmailSignIn.VerifyAnswer, now: Date) {
        checking = false
        switch a {
        case .signedIn, .needsProfile, .badName, .tooYoung, .badEmail, .notOffered:
            problem = nil
        case .wrongCode:
            wrongTries += 1
            digits = ""
            problem = ranOut(now: now) ? .ranOut : .wrong
        case .tooMany(let s):
            digits = ""
            problem = .tooMany
            if let s { waitUntil = now.addingTimeInterval(TimeInterval(s)) } else { spent = true }
        case .noConnection:
            problem = .noConnection
        case .failed:
            problem = .failed
        }
    }

    /// Seconds until "Send a new code" can be tapped (0: now).
    public func resendIn(now: Date) -> Int {
        // never more than the 30 seconds, whatever the clock did meanwhile
        min(Int(Self.resendAfter), max(0, Int((Self.resendAfter - now.timeIntervalSince(sentAt)).rounded(.up))))
    }

    public func canResend(now: Date) -> Bool { !checking && resendIn(now: now) == 0 }

    /// A new code was sent: a fresh start (the old code's tries and waits went with it).
    public mutating func resent(now: Date) {
        self = EmailCode(sentAt: now)
    }

    /// "Send a new code", or "Send a new code in 0:24" while it waits.
    public func resendLabel(now: Date) -> String {
        let s = resendIn(now: now)
        return s == 0 ? "Send a new code" : "Send a new code in 0:" + (s < 10 ? "0\(s)" : "\(s)")
    }

    /// What the screen says under the boxes; nil with nothing wrong.
    public func says(now: Date) -> String? {
        switch problem {
        case nil: return nil
        case .wrong?: return wrongTries > 1 ? "Still not it. Check the newest email from Virt, or send a new code." : "That code isn't right. Check it and try again."
        case .ranOut?: return "That code ran out. Send a new one."
        case .tooMany?:
            if let w = waitUntil, now < w {
                return "Too many tries. Try again in \(EmailSignIn.waitWords(Int(w.timeIntervalSince(now).rounded(.up))))."
            }
            return spent ? "Too many tries. Send a new code." : "Too many tries. Enter the code again, or send a new one."
        case .noConnection?: return "No connection. Check your signal and try again."
        case .failed?: return "Couldn't check the code just now. Try again in a moment."
        }
    }

    /// Whether "Try again" shows: the six digits are still there and the last try never reached an answer.
    public var offersTryAgain: Bool { complete && !checking && (problem == .noConnection || problem == .failed) }
}

/// Whether the first screen offers email. The pill shows only on the server's own word, so a build with email in it
/// looks exactly like the build before until the server's switch goes on.
///
/// How Virt asks: `POST account/email/start` with an empty address, once per launch, when the first screen comes up.
/// A server that offers email refuses it as not an address (400 `{ error: "email" }`), so no mail is ever sent by the
/// question; one that doesn't is a 404. The answer is kept for a day (`key`, a new UserDefaults key: the answer and its
/// time, nothing else): a fresh "yes" shows the pill at once on the next launch (and is asked again, quietly); a fresh
/// "no" isn't asked again until it's a day old. No answer, and nothing kept: no pill.
public struct EmailOffer: Codable, Equatable, Sendable {
    public static let key = "virt.email.offer"
    /// How long an answer counts.
    public static let keptFor: TimeInterval = 86_400

    public var offered: Bool
    /// When the server said so (seconds since 1970).
    public var at: Double

    public init(offered: Bool, at: Date) {
        self.offered = offered
        self.at = at.timeIntervalSince1970
    }

    /// The body of the question: an empty address, which no server sends a code to.
    public static let askBody = EmailSignIn.startBody(email: "")

    /// What an answer to the question means: true only when the server speaks the email path's own words (the 400 for
    /// a bad address; a 429 `slow`; a 200 `ok`, which a contract-keeping server never gives an empty address), false
    /// for a 404, and nil (decides nothing) for anything else: no answer, a 5xx, a 400 or 401 in some other shape.
    public static func read(status: Int, body: Data) -> Bool? {
        let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let error = j["error"] as? String
        switch status {
        case 404: return false
        case 400: return error == "email" ? true : nil
        case 429: return error == "slow" ? true : nil
        case 200: return (j["ok"] as? Bool) == true ? true : nil
        default: return nil
        }
    }

    func fresh(now: Date) -> Bool {
        let age = now.timeIntervalSince1970 - at
        // one from the future (the clock was set back) doesn't count
        return age >= 0 && age < Self.keptFor
    }

    /// At the first screen, before any answer: whether the pill shows, and whether the server is asked this launch.
    public static func atLaunch(kept: EmailOffer?, now: Date) -> (shows: Bool, asks: Bool) {
        guard let kept, kept.fresh(now: now) else { return (false, true) }
        return (kept.offered, kept.offered)
    }

    /// After the question: whether the pill shows, and what's kept. No answer changes nothing.
    public static func after(answer: Bool?, kept: EmailOffer?, now: Date) -> (shows: Bool, kept: EmailOffer?) {
        guard let answer else { return (atLaunch(kept: kept, now: now).shows, kept) }
        return (answer, EmailOffer(offered: answer, at: now))
    }

    /// A 404 in the middle of the flow (`notOffered`): not offered, as of now.
    public static func turnedOff(now: Date) -> EmailOffer { EmailOffer(offered: false, at: now) }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }
    public static func decode(_ d: Data?) -> EmailOffer? { d.flatMap { try? JSONDecoder().decode(EmailOffer.self, from: $0) } }
}
