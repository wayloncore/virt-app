import Foundation

// Virt's own address and accounts, build 120 (the website's docs/virt-separation-plan.md, Stages 1 and 2; its
// src/lib/server/training-friends/accounts.js and api.js are the other side of everything here).
//
// - Training is at app.virtstrength.com (`Navigation.friendHost`). The old address, train.time2play.live, serves the
//   same Training for builds up to 119; build 120 opens it once, hidden, to send a workout a page there saved on the
//   phone (`HostMove`).
// - Accounts are Virt's own, at app.virtstrength.com/live/train/account/ (`VirtAccount`). A Virt session is `Vacct`
//   and 64 hex. A phone signed in on an older build has a session from the old path (tyleralocke.com/live/players/,
//   `FriendSignIn`); at launch, with no workout or walk going, Virt swaps it once for a Virt session (`exchange`) and
//   keeps that in a new Keychain item, leaving the old item exactly as it was (`SessionItems`, `AccountPlan`).
// - The server says it has Virt's accounts with `accounts: true` on `GET /live/train/app` (`AccountsServer`). A server
//   without it (rolled back) answers Virt's paths with a 401 that only looks like "signed out", so without the field
//   Virt keeps the old session and the old path, and never signs anyone out for it. A store outage is a 503 (try
//   again), never a 401: only a real 401 means "sign in again".
// Plain values only, so all of it tests on Linux; App/Account.swift does the Keychain and the network.

/// Virt's own accounts paths on app.virtstrength.com: the requests' bodies and what the answers mean.
public enum VirtAccount {
    /// `apple`, `me`, `signout`, `delete`, `exchange` (and `review`, App Review's, which the app never calls).
    public static let base = URL(string: "https://\(Navigation.friendHost)/live/train/account/")!
    public static func url(_ path: String) -> URL { base.appendingPathComponent(path) }
    /// `GET /live/train/app` on the same host: no session, and `accounts: true` when the paths above are there.
    public static let serverInfo = URL(string: "https://\(Navigation.friendHost)/live/train/app")!

    /// What every Virt session starts with (the website's accounts-store.js `VIRT_TOKEN_PREFIX`).
    public static let tokenPrefix = "Vacct"

    /// A Virt session: `Vacct` and exactly 64 lowercase hex (the website's `isVirtToken`). Letters and digits only, so
    /// it also passes `FriendSession.tokenOk`, and the hand-over script takes it as it takes any other.
    public static func isVirtToken(_ t: String) -> Bool {
        guard t.hasPrefix(tokenPrefix), t.count == tokenPrefix.count + 64 else { return false }
        return t.dropFirst(tokenPrefix.count).allSatisfy { "0123456789abcdef".contains($0) }
    }

    /// `POST apple`: Apple's identity token (made for Virt), the name, and the 13-or-older answer. An account that's
    /// there ignores the name and the answer. No face: Virt's accounts have none.
    public static func appleBody(identityToken: String, name: String, over13: Bool, app: String) -> Data {
        let o: [String: Any] = ["identityToken": identityToken, "name": name, "over13": over13, "app": app]
        return (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data()
    }

    /// `POST exchange`: the old session goes in the Authorization header; the body says nothing more (the app header
    /// says which app).
    public static let exchangeBody = Data("{}".utf8)

    /// What `apple` answers: the old path's shapes and codes (`FriendSignIn.outcome`), but a session is taken only when
    /// it's a Virt session, so a session from anywhere else is never kept as one.
    public static func outcome(status: Int, body: Data) -> FriendSignIn.Outcome {
        let o = FriendSignIn.outcome(status: status, body: body)
        if case .signedIn(let s) = o, !s.isVirt { return .failed("Couldn't sign in. Try again.") }
        return o
    }
}

/// Which accounts the server has, as `GET /live/train/app` on app.virtstrength.com says.
public enum AccountsServer: String, Codable, Equatable, Sendable {
    /// `accounts: true`: Virt's own accounts are there.
    case virt
    /// It answered without the field: a server from before Virt's accounts (rolled back). The old session and the old
    /// path, and nobody is signed out for it.
    case old

    /// UserDefaults: the last answer, so the next launch starts with the session that works (a new key).
    public static let key = "virt.accounts.server"

    /// The server's answer; nil when there's nothing to read (no signal, an error, not the page's JSON), which decides
    /// nothing.
    public static func read(status: Int, body: Data) -> AccountsServer? {
        guard status == 200, let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              (j["ok"] as? Bool) == true else { return nil }
        return (j["accounts"] as? Bool) == true ? .virt : .old
    }
}

/// Where the app keeps sessions in this phone's Keychain (App/Account.swift), each "after first unlock, this phone
/// only" (`LockedAccess.keychainClass`, so a lock-screen press never meets one it can't read) and listed in
/// App/LockedRead.swift so an item kept another way is moved to that class.
public enum SessionItems {
    /// The item builds up to 119 wrote: a session from the old path, or Tyler's owner session. Build 120 still writes
    /// owner sessions and old-path sign-ins here, never a Virt session, and leaves a swapped session here untouched,
    /// so the build before reads it exactly as before.
    public static let oldService = "com.tyleralocke.virt.friend"
    /// Build 120's new item: a Virt account session, and nothing else.
    public static let virtService = "com.tyleralocke.virt.account"
    /// The account name inside each item.
    public static let account = "session"
}

/// Which saved session Virt uses, and what it does about the other, at launch and when someone leaves.
public enum AccountPlan {
    /// Which item's session: Virt's, the old one (an old-path session or Tyler's owner session), or neither (sign in).
    public enum Use: String, Equatable, Sendable { case virt, old, neither }

    /// The session the page is handed at launch, and the one account actions (sign out, delete) use. Tyler's owner
    /// session is never swapped, so it wins. A server known not to have Virt's accounts (`old`) gets the old session
    /// while there is one; otherwise a Virt session wins. `virt` and `old`: a usable session in that item.
    public static func pick(virt: Bool, old: Bool, oldIsOwner: Bool, server: AccountsServer?) -> Use {
        if old && oldIsOwner { return .old }
        if server == .old { return old ? .old : virt ? .virt : .neither }
        return virt ? .virt : old ? .old : .neither
    }

    /// Which path a new sign-in uses: Virt's own, unless the server is known not to have it.
    public static func signInPath(server: AccountsServer?) -> Use { server == .old ? .old : .virt }

    /// What to do once `GET /live/train/app` has answered (or not), this launch.
    public enum Step: Equatable, Sendable {
        /// Ask `me` on the session's own path; only a 401 there signs out.
        case check
        /// Swap the old session for a Virt one (`exchange`), once.
        case exchange
        /// The server doesn't have Virt's accounts: go back to the old session now.
        case useOld
        /// Nothing to ask this launch (nothing that can be trusted to sign anyone out).
        case nothing
    }

    /// - `using`: the session the page was handed. `oldIsOwner`: it's Tyler's owner session.
    /// - `hasVirt`, `hasOld`: a usable session in each item now.
    /// - `server`: this launch's answer (nil: none to read).
    /// - `busy`: a workout or a walk is going (or was, when Virt last ran): nothing is swapped or switched then.
    public static func afterProbe(using: Use, oldIsOwner: Bool, hasVirt: Bool, hasOld: Bool, server: AccountsServer?,
                                  busy: Bool) -> Step {
        switch using {
        case .neither:
            return .nothing
        case .virt:
            switch server {
            case .virt?: return .check
            // a rolled-back server: back to the old session, which works there, unless a workout or walk is going
            // (then from the next launch, which remembers the answer); with no old session, nobody is signed out
            case .old?: return hasOld && !busy ? .useOld : .nothing
            // no answer: Virt's path can't be trusted to mean what it says, so it isn't asked
            case nil: return .nothing
            }
        case .old:
            if oldIsOwner { return .check }
            if server == .virt, !hasVirt, !busy { return .exchange }
            // the old path, as every build before (a server without Virt's accounts, no answer, a workout going, or a
            // Virt session already kept for the next launch)
            return .check
        }
    }

    /// What `exchange` answered.
    public enum ExchangeStep: Equatable, Sendable {
        /// Keep this Virt session in the new item (the old item stays as it is; the page keeps the session it has until
        /// the next launch).
        case keep(FriendSession)
        /// The server won't swap it (its own 401, "sign in again"): Sign in with Apple, once.
        case signInAgain
        /// No answer, a retry (503), too many (429), anything else: the old session and path, and again next launch.
        case later
    }

    /// `busy`: a workout or walk is going now. A 401 then waits for a later launch, so nobody is taken out of one.
    public static func afterExchange(status: Int, body: Data, busy: Bool) -> ExchangeStep {
        if (200..<300).contains(status) {
            if case .signedIn(let s) = VirtAccount.outcome(status: status, body: body) { return .keep(s) }
            return .later
        }
        let code = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["code"] as? String
        if status == 401, code == nil || code == "session" { return busy ? .later : .signInAgain }
        return .later
    }

    /// Why Virt is leaving the friends' door: what's forgotten on the phone and told to the server.
    public enum Leave: Equatable, Sendable {
        /// The person signed out (Virt's settings, or the page's own Sign out).
        case signOut
        /// The account was deleted (the server said `deleted: true`).
        case deleted
        /// The server said the session in use is gone (`me` answered 401).
        case ranOut
        /// The server wouldn't swap the old session (`exchange` answered 401): Sign in with Apple once more.
        case signInAgain

        /// The Keychain items that go: always both, so no session (the old one included, which the server keeps valid)
        /// is left on the phone after the person has left.
        public var forgets: [String] { [SessionItems.virtService, SessionItems.oldService] }

        /// Every session the phone held is ended on the server too (best-effort, never waited on): on a sign-out, and
        /// after a delete (the old session of an account the delete kept, the other app's, would otherwise stay valid).
        public var signsOutOnServer: Bool { self == .signOut || self == .deleted }

        /// The page's own data on the phone (a workout it hasn't sent yet) stays: only when the same person is asked to
        /// sign in again, never on a sign-out or a delete.
        public var keepsPageData: Bool { self == .signInAgain }

        /// What the first screen says.
        public var note: String? {
            switch self {
            case .signOut: return nil
            case .deleted: return DeleteAnswer.deleted.message
            case .ranOut: return "Your sign-in ran out. Sign in again."
            case .signInAgain: return "Sign in with Apple again to keep going."
            }
        }
    }
}

/// What a Delete account answered (Virt's own `delete`, or the old path's: the same shapes). Only the server's
/// `deleted: true` is a delete; nothing else is ever reported as one.
public enum DeleteAnswer: Equatable, Sendable {
    case deleted
    /// A 503 (a store didn't answer) or a 429: the server keeps every failure retryable with the account still there.
    case notDeleted
    /// Any other answer, a 2xx without `deleted: true` included.
    case notFinished
    /// No answer at all: it may or may not have gone through.
    case noAnswer
    /// A 401: this session can't delete anything (it ran out, or an earlier try already deleted the account).
    case signInInvalid
    /// Apple's sheet was cancelled: nothing was sent.
    case cancelled
    /// Not a friend's own account (Tyler's owner session, a guest, no one signed in): nothing was sent.
    case notHere

    public static func read(status: Int, body: Data) -> DeleteAnswer {
        if (200..<300).contains(status) {
            let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            return (j?["deleted"] as? Bool) == true ? .deleted : .notFinished
        }
        switch status {
        case 0: return .noAnswer
        case 401: return .signInInvalid
        case 429, 503: return .notDeleted
        default: return .notFinished
        }
    }

    /// Worth offering "Try again".
    public var canRetry: Bool { self == .notDeleted || self == .notFinished || self == .noAnswer }

    /// What Virt says. Never "deleted" for anything but `deleted`.
    public var message: String {
        switch self {
        case .deleted: return "Your Virt account and everything in it are deleted."
        case .notDeleted: return "Your account wasn't deleted: Virt couldn't finish just now. Try again in a moment."
        case .notFinished: return "Couldn't delete your account just now. Try again in a moment."
        case .noAnswer: return "Couldn't reach Virt, so the delete may not have gone through. Check the connection and try again."
        case .signInInvalid:
            return "This sign-in isn't valid anymore, so nothing was deleted with it. If an earlier try went through, your account is gone; if not, sign in again and delete it from Settings."
        case .cancelled: return "Not deleted."
        case .notHere: return "Only a friend's account can be deleted here."
        }
    }
}

/// Build 120's move to Virt's own address. Training's page used to run from https://train.time2play.live (every build
/// before bundles, and any build when its bundle couldn't load). A workout that page saved on the phone and hadn't sent
/// is in that address's own storage, which neither the bundle's page nor app.virtstrength.com can see. So once, with a
/// session, a signal and no workout or walk going, Virt loads the old page where nobody sees it, hands it the session,
/// and gives it up to `BundleCheck.moveSeconds` to send what's waiting, by `BundleMove`'s rules (`after`,
/// `waitingScript`) with keys of its own. A guest has no session to send with, so a guest's page is never loaded.
public enum HostMove {
    public static let oldHome = URL(string: "https://\(Navigation.oldFriendHost)/")!
    /// UserDefaults: the move is done (a new key; the earlier move's `BundleMove.doneKey` is left as it was).
    public static let doneKey = "virt.host-moved"
    /// UserDefaults: how many times the old page had its time and still had something waiting (a new key).
    public static let triesKey = "virt.host-move-tries"

    public enum Step: Equatable, Sendable {
        /// Nothing to do: open Training.
        case go
        /// Load the old page, hidden, first.
        case run
        /// Not now (no signal, or a workout or walk going): open Training, and try on a later launch.
        case later
    }

    /// Never marked done without the load: a phone with no session now may sign in later, and then it runs.
    public static func step(done: Bool, hasSession: Bool, guest: Bool, online: Bool, busy: Bool) -> Step {
        if done || guest || !hasSession { return .go }
        if busy || !online { return .later }
        return .run
    }

    /// The only pages the hidden view may load in its main frame: the old address over https.
    public static func allows(_ url: URL?) -> Bool {
        url?.scheme?.lowercased() == "https" && url?.host?.lowercased() == Navigation.oldFriendHost
    }

    /// The session, handed to the old address's page only.
    public static func handoverScript(token: String) -> String? {
        FriendSignIn.handoverScript(token: token, host: Navigation.oldFriendHost)
    }
}
