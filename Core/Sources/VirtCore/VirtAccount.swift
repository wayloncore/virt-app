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

    /// The mark a swapped Virt session keeps of the old session it came from (`FriendSession.from`): SHA-256 of the
    /// token with Virt's own salt, in hex. Never the token, and never the hash the server keeps.
    public static func swapMark(of token: String) -> String { SHA256Hex.of("virt-swap:" + token) }

    /// UserDefaults: which item's session the page was handed last ("virt" or "old"; `AccountPlan.Use`), never a token.
    /// A new key.
    public static let handedKey = "virt.account.handed"
}

/// Which saved session Virt uses, and what it does about the other, at launch, after the server answers, on delete and
/// when someone leaves. Every decision the app makes about accounts is here, so it's tested on Linux.
public enum AccountPlan {
    /// Which item's session: Virt's, the old one (an old-path session or Tyler's owner session), or neither (sign in).
    public enum Use: String, Equatable, Sendable { case virt, old, neither }

    /// The session account actions use, and the page when nothing says otherwise. Tyler's owner session is never
    /// swapped, so it wins. A server known not to have Virt's accounts (`old`) gets the old session while there is one;
    /// otherwise a Virt session wins. `virt` and `old`: a usable session in that item.
    public static func pick(virt: Bool, old: Bool, oldIsOwner: Bool, server: AccountsServer?) -> Use {
        if old && oldIsOwner { return .old }
        if server == .old { return old ? .old : virt ? .virt : .neither }
        return virt ? .virt : old ? .old : .neither
    }

    /// The session the page is handed at launch. The page keeps its offline copy for one session (the website's
    /// bundled.js `keptMe`), so a launch with no signal, or with a workout or walk going, hands it the same session as
    /// last time (`lastHanded`, while that one is still usable): it opens on its copy, and the workout stays reachable.
    /// Otherwise `pick`; the server's answer later moves the page to a Virt session if it isn't on one (`useVirt`).
    public static func launchPick(virt: Bool, old: Bool, oldIsOwner: Bool, server: AccountsServer?, lastHanded: Use?,
                                  online: Bool, busy: Bool) -> Use {
        if old && oldIsOwner { return .old }
        if !online || busy {
            if lastHanded == .virt && virt { return .virt }
            if lastHanded == .old && old { return .old }
        }
        return pick(virt: virt, old: old, oldIsOwner: oldIsOwner, server: server)
    }

    /// Whether the Virt item is someone else's now: the old item holds a session that isn't the one this Virt session
    /// was swapped from (or any session at all, for one from a fresh sign-in). Only an older build writes the old item
    /// after build 120 has (120 empties it on a fresh sign-in and leaves it alone on a swap), for example: 120 swapped
    /// A's session, 119 was installed, A signed out there (119 clears only the old item), B signed in there, and 120
    /// came back. Then the Virt item goes (ended on the server too) and the old session is used, and swapped again.
    public static func dropsVirt(virt: FriendSession?, old: FriendSession?) -> Bool {
        guard let virt, let old else { return false }
        guard let from = virt.from else { return true }
        return from != SessionItems.swapMark(of: old.token)
    }

    /// Which path a new sign-in uses: Virt's own, unless the server is known not to have it.
    public static func signInPath(server: AccountsServer?) -> Use { server == .old ? .old : .virt }

    /// What to do once `GET /live/train/app` has answered (or not), this launch.
    public enum Step: Equatable, Sendable {
        /// Ask `me` on the session's own path (`afterCheck` says what its answer means).
        case check
        /// Swap the old session for a Virt one (`exchange`), once.
        case exchange
        /// The server doesn't have Virt's accounts: the page goes back to the old session now.
        case useOld
        /// A Virt session is kept and the server has Virt's accounts: the page moves to it now.
        case useVirt
        /// Nothing to ask this launch (nothing that can be trusted to sign anyone out).
        case nothing
    }

    /// - `using`: the session the page was handed. `oldIsOwner`: it's Tyler's owner session.
    /// - `hasVirt`, `hasOld`: a usable session in each item now.
    /// - `server`: this launch's answer (nil: none to read).
    /// - `busy`: a workout or a walk is going (or was, when Virt last ran): nothing is swapped then, and the page isn't
    ///   moved to a session it doesn't need. Going back to the old session on a rolled-back server doesn't wait: the
    ///   page can't work with a Virt session there, and the workout is in the page's own storage, so it survives the
    ///   reload.
    public static func afterProbe(using: Use, oldIsOwner: Bool, hasVirt: Bool, hasOld: Bool, server: AccountsServer?,
                                  busy: Bool) -> Step {
        switch using {
        case .neither:
            return .nothing
        case .virt:
            switch server {
            case .virt?: return .check
            // a rolled-back server: back to the old session, which works there; with none, nobody is signed out
            case .old?: return hasOld ? .useOld : .nothing
            // no answer: Virt's path can't be trusted to mean what it says, so it isn't asked
            case nil: return .nothing
            }
        case .old:
            if oldIsOwner { return .check }
            if server == .virt, !busy { return hasVirt ? .useVirt : .exchange }
            // the old path, as every build before (a server without Virt's accounts, no answer, or a workout going)
            return .check
        }
    }

    /// What `exchange` answered.
    public enum ExchangeAnswer: Equatable, Sendable {
        /// A Virt session for the same account.
        case swapped(FriendSession)
        /// The server won't swap it (its own 401, "sign in again").
        case signInAgain
        /// No answer, a retry (503), too many (429), anything else: nothing changed.
        case later
    }

    public static func readExchange(status: Int, body: Data) -> ExchangeAnswer {
        if (200..<300).contains(status) {
            if case .signedIn(let s) = VirtAccount.outcome(status: status, body: body) { return .swapped(s) }
            return .later
        }
        let code = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["code"] as? String
        if status == 401, code == nil || code == "session" { return .signInAgain }
        return .later
    }

    /// Whether the person who started a swap is still here when it answers: the friends' door is open and the old
    /// item still holds the session that was swapped (a sign-out or a delete meanwhile empties it).
    public static func stillTheirs(doorIsFriend: Bool, oldNow: FriendSession?, swappedFrom: FriendSession) -> Bool {
        doorIsFriend && oldNow?.token == swappedFrom.token
    }

    /// What the launch does with an exchange's answer.
    public enum AfterSwap: Equatable, Sendable {
        /// Keep it (its mark of the old session set) and move the page to it now, while online, so the page keeps its
        /// offline copy for this session from here on.
        case useNow(FriendSession)
        /// Keep it; the page stays on the old session for now (a workout or walk is going).
        case keepForNext(FriendSession)
        /// The person left while it was asked (signed out, deleted): never kept, and ended on the server.
        case discard(FriendSession)
        /// Sign in with Apple, once (the page's unsent data stays).
        case signInAgain
        /// Nothing (no answer, a retry; or a 401 with a workout going or the person gone).
        case nothing
    }

    public static func afterLaunchSwap(_ a: ExchangeAnswer, stillTheirs: Bool, busy: Bool) -> AfterSwap {
        switch a {
        case .swapped(let v):
            if !stillTheirs { return .discard(v) }
            return busy ? .keepForNext(v) : .useNow(v)
        case .signInAgain:
            return stillTheirs && !busy ? .signInAgain : .nothing
        case .later:
            return .nothing
        }
    }

    /// What a `me` check's answer means (`FriendSignIn.stillSignedIn`: true, false for a 401, nil for no answer).
    public enum CheckStep: Equatable, Sendable {
        /// Still signed in, or can't tell: nothing changes.
        case fine
        /// Gone: sign in again.
        case ranOut
        /// The Virt session is gone but an old one is held: ask the old one on the old path before signing anyone out.
        case tryOld
        /// The old one works (or can't tell, while the Virt one is gone for sure): the Virt item goes and the page moves
        /// to the old session; it's swapped again on a later launch.
        case dropVirtUseOld
    }

    public static func afterCheck(using: Use, answer: Bool?, hasOld: Bool, oldIsOwner: Bool) -> CheckStep {
        guard answer == false else { return .fine }
        return using == .virt && hasOld && !oldIsOwner ? .tryOld : .ranOut
    }

    public static func afterOldCheck(_ answer: Bool?) -> CheckStep { answer == false ? .ranOut : .dropVirtUseOld }

    /// How Delete account goes, from the sessions held and a fresh answer from the server. "Deleting in Virt deletes
    /// only Virt": the old path's delete, sent from Virt, deletes the whole shared account, so it's used only when the
    /// server says it has no Virt accounts.
    public enum DeletePlan: Equatable, Sendable {
        /// Virt's own path, with the Virt session.
        case virt
        /// Swap the old session first, then Virt's own path.
        case swapThenVirt
        /// The old path, with the old session (a server without Virt's accounts).
        case old
        /// The server didn't answer: nothing is sent; try again.
        case cannotTell
        /// No friend's session to delete with (Tyler's owner session, or none).
        case notHere
    }

    public static func deletePlan(hasVirt: Bool, hasOld: Bool, oldIsOwner: Bool, server: AccountsServer?) -> DeletePlan {
        if hasOld && oldIsOwner { return .notHere }
        switch server {
        case .old?: return hasOld ? .old : hasVirt ? .virt : .notHere
        case .virt?: return hasVirt ? .virt : hasOld ? .swapThenVirt : .notHere
        case nil: return hasVirt ? .virt : hasOld ? .cannotTell : .notHere
        }
    }

    /// Whether Delete account shows Apple's sheet first (a fresh authorization code, so the server can revoke Sign in
    /// with Apple): for every session made with Apple, and never for one made with the emailed code, whose person may
    /// have no Apple ID in Virt at all. `page`: the session the page has (a swap first changes nothing: only sessions
    /// made with Apple are ever swapped).
    public static func deleteAsksApple(page: FriendSession) -> Bool { !page.isEmail }

    /// What a delete does with the swap it asked for first.
    public enum DeleteSwapStep: Equatable, Sendable {
        /// Keep it (if the person is still here) and delete with it on Virt's own path.
        case deleteWith(FriendSession)
        /// The server won't swap it: nothing is deleted; Sign in with Apple, then delete (`Leave.signInToDelete`).
        case signInFirst
        /// No swap (no answer, a retry): nothing is deleted; try again.
        case notDeleted
    }

    public static func afterDeleteSwap(_ a: ExchangeAnswer) -> DeleteSwapStep {
        switch a {
        case .swapped(let v): return .deleteWith(v)
        case .signInAgain: return .signInFirst
        case .later: return .notDeleted
        }
    }

    /// Why Virt is leaving the friends' door: what's forgotten on the phone and told to the server.
    public enum Leave: Equatable, Sendable {
        /// The person signed out (Virt's settings, or the page's own Sign out).
        case signOut
        /// The account was deleted (the server said `deleted: true`).
        case deleted
        /// The server said the session in use is gone (`me` answered 401, and no old session works).
        case ranOut
        /// The same, with work on this phone that isn't in the account yet (or the page couldn't say): it stays here for
        /// the next sign-in (Dec 30, 2026; `KeptWork`). Everything else goes as it does for `ranOut`.
        case ranOutKeeping
        /// The server wouldn't swap the old session (`exchange` answered 401): Sign in with Apple once more.
        case signInAgain
        /// Delete account found an old session the server won't swap: nothing was deleted; sign in, then delete.
        case signInToDelete

        /// The Keychain items that go: always both, so no session (the old one included, which the server keeps valid)
        /// is left on the phone after the person has left.
        public var forgets: [String] { [SessionItems.virtService, SessionItems.oldService] }

        /// Every session the phone held is ended on the server too (best-effort, never waited on): on a sign-out, and
        /// after a delete (the old session of an account the delete kept, the other app's, would otherwise stay valid).
        public var signsOutOnServer: Bool { self == .signOut || self == .deleted }

        /// The page's own data on the phone (a workout it hasn't sent yet) stays: only when the same person is asked to
        /// sign in again, never on a sign-out or a delete.
        /// A session that ran out keeps it only with something unsent (`ranOutKeeping`).
        public var keepsPageData: Bool { asksSamePerson || self == .ranOutKeeping }

        /// The same person is asked to sign in again right away, so nothing of theirs on the phone goes.
        public var asksSamePerson: Bool { self == .signInAgain || self == .signInToDelete }

        /// Fasting's pending and delivered notifications and the Fasting widget's copy go (Dec 15, 2026): on a sign-out, a
        /// delete or a session that ran out, so the next person sees nothing of the last one's fast. Kept only when the
        /// same person is asked to sign in again (their fast is still going, and the page still has it).
        public var clearsFasting: Bool { !asksSamePerson }

        /// What the first screen says.
        public var note: String? {
            switch self {
            case .signOut: return nil
            case .deleted: return DeleteAnswer.deleted.message
            case .ranOut: return "Your sign-in ran out. Sign in again."
            case .ranOutKeeping: return KeptWork.note
            case .signInAgain: return "Sign in with Apple again to keep going."
            case .signInToDelete: return "Nothing was deleted. Sign in with Apple again, then you can delete your account in Settings."
            }
        }
    }

    /// Whether the page moves to another session now (`useOld`, `useVirt`, or the old one after a Virt 401), checked
    /// again at the moment of the move. To the old session: always, mid-workout too (the page can't work with the
    /// session it has, and the workout is in its own storage). To a Virt session: only with no workout or walk going
    /// now, so one started while the server was answering isn't reloaded (the next launch moves it).
    public static func movesPageNow(to: Use, busyNow: Bool) -> Bool {
        switch to {
        case .old: return true
        case .virt: return !busyNow
        case .neither: return false
        }
    }

    /// How the page loads again with its new session: where it is, when it has shown something; from the start when
    /// nothing is committed yet (its first load still going: the address is set but its history is empty, so a reload
    /// would load the empty starting document) or it's on about:blank.
    public enum PageLoad: Equatable, Sendable { case reload, startOver }

    public static func pageLoad(hasCommittedPage: Bool, scheme: String?) -> PageLoad {
        !hasCommittedPage || scheme?.lowercased() == "about" ? .startOver : .reload
    }

    /// At launch with no door saved (nil: a phone that never chose one, or a reinstall; "none": signed out, on this
    /// build or an older one, which clears only the old item and the door), both Keychain items go and a Virt session
    /// found there is ended on the server, so a session an older build's sign-out left behind can't be used again.
    /// Never for a signed-in person (any other saved value), and never before the phone's first unlock, when neither
    /// the saved door nor the Keychain can be read (`protectedDataAvailable`).
    public static func clearsLeftoversAtLaunch(savedDoor: String?, protectedDataAvailable: Bool) -> Bool {
        protectedDataAvailable && (savedDoor == nil || savedDoor == Door.none)
    }

    /// Which website data records a friend's sign-out or delete removes: every one but the studio's (Tyler's test
    /// door), whatever WebKit calls the bundle's own origin, and whether or not this launch was bundled.
    public static func removesRecord(displayName: String) -> Bool {
        let n = displayName.lowercased()
        return !["tyleralocke.com", "cloudflareaccess.com"].contains { n == $0 || n.hasSuffix("." + $0) }
    }
}

/// What a Delete account answered (Virt's own `delete`, or the old path's: the same shapes). Only the server's
/// `deleted: true` is a delete; nothing else is ever reported as one.
public enum DeleteAnswer: Equatable, Sendable {
    case deleted
    /// A 503 (a store didn't answer) or a 429, or a swap first that didn't go through: the account is still there.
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
    /// The old session couldn't be swapped (`Leave.signInToDelete`): nothing was deleted, and Virt is on its first
    /// screen, which says so.
    case signInFirst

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

    /// Virt has left the door (deleted, or asking for a sign-in first): the first screen says what happened, so no
    /// alert goes over it.
    public var leftTheDoor: Bool { self == .deleted || self == .signInFirst }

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
        case .signInFirst: return AccountPlan.Leave.signInToDelete.note ?? ""
        }
    }
}

/// Build 120's move to Virt's own address. Training's page used to run from https://train.time2play.live (every build
/// before bundles, and any build when its bundle couldn't load). A workout or walk that page saved on the phone and
/// hadn't sent is in that address's own storage, which neither the bundle's page nor app.virtstrength.com can see. So
/// once, with a session, a signal, no workout or walk going, and some data of that address on the phone, Virt loads the
/// old page where nobody sees it, hands it the session, and gives it up to `BundleCheck.moveSeconds` to send what's
/// waiting, by `BundleMove`'s tries rule with keys of its own. A guest has no session to send with, so a guest's page is
/// never loaded. Bounded: three tries with something still waiting, or three loads that never finished, then done.
public enum HostMove {
    public static let oldHome = URL(string: "https://\(Navigation.oldFriendHost)/")!
    /// UserDefaults: the move is done (a new key; the earlier move's `BundleMove.doneKey` is left as it was).
    public static let doneKey = "virt.host-moved"
    /// UserDefaults: how many times the old page had its time and still had something waiting (a new key).
    public static let triesKey = "virt.host-move-tries"
    /// UserDefaults: how many times the old page never finished loading (blocked, gone, too slow) (a new key).
    public static let missesKey = "virt.host-move-misses"
    /// After this many loads that never finished, the move is done (it would only slow every launch).
    public static let maxMisses = 3

    public enum Step: Equatable, Sendable {
        /// Nothing to do: open Training.
        case go
        /// Nothing of the old address is on this phone: mark the move done, and open Training.
        case doneAndGo
        /// Load the old page, hidden, first.
        case run
        /// Not now (no signal, or a workout or walk going): open Training, and try on a later launch.
        case later
    }

    /// `hasOldData`: WebKit keeps a record for the old address on this phone (`isOldRecord`). Never marked done without
    /// that answer: a phone with no session now may sign in later, and then it runs.
    public static func step(done: Bool, hasSession: Bool, guest: Bool, online: Bool, busy: Bool, hasOldData: Bool) -> Step {
        if done || guest || !hasSession { return .go }
        if !hasOldData { return .doneAndGo }
        if busy || !online { return .later }
        return .run
    }

    /// A website data record for the old address (WebKit names records by their site, "time2play.live").
    public static func isOldRecord(displayName: String) -> Bool {
        let n = displayName.lowercased()
        return n == "time2play.live" || n.hasSuffix(".time2play.live")
    }

    /// After the hidden load: whether the move is done, and the counts so far. One that loaded with nothing waiting is
    /// done; one still waiting gets `BundleMove.maxTries` in all; one that never finished counts toward `maxMisses` only
    /// when `missCounts` (`countsAsMiss`), so a few bad connections never leave an unsent workout there for good.
    public static func after(loaded: Bool, waiting: Bool, tries: Int, misses: Int, missCounts: Bool) -> (done: Bool, tries: Int, misses: Int) {
        guard loaded else {
            guard missCounts else { return (false, tries, misses) }
            return (misses + 1 >= maxMisses, tries, misses + 1)
        }
        let r = BundleMove.after(loaded: true, waiting: waiting, tries: tries)
        return (r.done, r.tries, misses)
    }

    /// Whether a load that never finished says the old address is blocked or gone, with the phone online: its name
    /// didn't resolve, the connection was refused, or it timed out (the 10-second limit, or the request's own). "Not
    /// connected to the internet", a dropped connection, a certificate problem or anything else never counts.
    /// `urlErrorCode`: the NSURLErrorDomain code, nil for another domain or none.
    public static func countsAsMiss(urlErrorCode: Int?, timedOut: Bool, online: Bool) -> Bool {
        guard online, urlErrorCode != notConnected else { return false }
        if timedOut { return true }
        guard let c = urlErrorCode else { return false }
        return missCodes.contains(c)
    }

    /// NSURLErrorNotConnectedToInternet.
    static let notConnected = -1009
    /// NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed (the name), NSURLErrorCannotConnectToHost (refused),
    /// NSURLErrorTimedOut.
    static let missCodes: Set<Int> = [-1003, -1006, -1004, -1001]

    /// Run on the old page: true while a finished workout (Training's offline queue, the website's
    /// src/lib/health/client-local.js) or a saved walk (`studio.training.walks-waiting`, its walk-bridge.js) is still
    /// waiting to be sent. If it can't tell, it says true, so the page gets its full time.
    public static let waitingScript = """
        (() => { try { const n = (k) => { const q = JSON.parse(localStorage.getItem(k) || '[]'); return Array.isArray(q) ? q.length : 1; };
          return n('studio.gym.queue') > 0 || n('studio.training.walks-waiting') > 0; } catch (e) { return true; } })()
        """

    /// The only pages the hidden view may load in its main frame: the old address over https.
    public static func allows(_ url: URL?) -> Bool {
        url?.scheme?.lowercased() == "https" && url?.host?.lowercased() == Navigation.oldFriendHost
    }

    /// The session, handed to the old address's page only.
    public static func handoverScript(token: String) -> String? {
        FriendSignIn.handoverScript(token: token, host: Navigation.oldFriendHost)
    }
}

/// SHA-256 (FIPS 180-4), Foundation only, so VirtCore works it out the same on a phone and on Linux. Used for
/// `SessionItems.swapMark`; tested against the standard's own examples.
enum SHA256Hex {
    static func of(_ s: String) -> String {
        let digits = Array("0123456789abcdef")
        var out = ""
        for b in digest(Array(s.utf8)) {
            out.append(digits[Int(b >> 4)])
            out.append(digits[Int(b & 0x0f)])
        }
        return out
    }

    static func digest(_ message: [UInt8]) -> [UInt8] {
        var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
        var m = message
        let bits = UInt64(message.count) &* 8
        m.append(0x80)
        while m.count % 64 != 56 { m.append(0) }
        for i in (0..<8).reversed() { m.append(UInt8(truncatingIfNeeded: bits >> (UInt64(i) * 8))) }
        var w = [UInt32](repeating: 0, count: 64)
        var chunk = 0
        while chunk < m.count {
            for i in 0..<16 {
                let j = chunk + i * 4
                let b0 = UInt32(m[j]) << 24
                let b1 = UInt32(m[j + 1]) << 16
                let b2 = UInt32(m[j + 2]) << 8
                let b3 = UInt32(m[j + 3])
                w[i] = b0 | b1 | b2 | b3
            }
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7]
            for i in 0..<64 {
                let bigS1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ (~e & g)
                let t1 = hh &+ bigS1 &+ ch &+ k[i] &+ w[i]
                let bigS0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let t2 = bigS0 &+ maj
                hh = g
                g = f
                f = e
                e = d &+ t1
                d = c
                c = b
                b = a
                a = t1 &+ t2
            }
            h[0] = h[0] &+ a
            h[1] = h[1] &+ b
            h[2] = h[2] &+ c
            h[3] = h[3] &+ d
            h[4] = h[4] &+ e
            h[5] = h[5] &+ f
            h[6] = h[6] &+ g
            h[7] = h[7] &+ hh
            chunk += 64
        }
        var out: [UInt8] = []
        for v in h {
            out.append(UInt8(truncatingIfNeeded: v >> 24))
            out.append(UInt8(truncatingIfNeeded: v >> 16))
            out.append(UInt8(truncatingIfNeeded: v >> 8))
            out.append(UInt8(truncatingIfNeeded: v))
        }
        return out
    }

    private static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }

    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]
}
