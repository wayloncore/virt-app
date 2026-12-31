import Foundation

// Signing out never erases unsent work without asking (Dec 30, 2026; docs/unsent-2026-12.md). A sign-out clears what
// Training keeps on this phone, and some of it may not be in the account yet: workouts and walks waiting for a signal,
// a workout in progress, a plan change, notes. The page owns those lists (its src/lib/training/leave-guard.js), so
// Virt asks it:
//
//   app → page:  window event `kinetic:unsent`, detail { id, send }     (send: true = send what's waiting first)
//   page → app:  { type: 'unsent', id, workouts, refused, walks, walksRefused?, drafts, plan, notes }
//
// A page that doesn't answer (older, not loaded, stuck) is "can't tell", never "nothing waiting". Counts only: nothing
// about a workout itself comes over. The page's own `signOut` and `deleteAccount` may say `checked: true`: the page has
// looked and asked already, so Virt doesn't ask again. No AI, no analytics.

/// What's on this phone and not in the account.
public struct Unsent: Equatable, Sendable {
    /// Finished workouts waiting to be sent.
    public var workouts: Int
    /// Workouts the server said no to, kept only on this phone.
    public var refused: Int
    /// Saved walks not in the account, the refused ones included.
    public var walks: Int
    /// How many of `walks` the server said no to, so trying again can't send them (tyleralocke #1127). An older page
    /// doesn't say: 0.
    public var walksRefused: Int
    /// Workouts in progress.
    public var drafts: Int
    /// A plan change waiting to be sent.
    public var plan: Bool
    /// Feedback notes waiting to be sent.
    public var notes: Int
    /// Virt's own: a walk going. Never from the page.
    public var openWalks: Int
    /// Virt's own: a finished walk still waiting for Save or Discard. Never from the page.
    public var heldWalks: Int

    public init(workouts: Int = 0, refused: Int = 0, walks: Int = 0, walksRefused: Int = 0, drafts: Int = 0,
                plan: Bool = false, notes: Int = 0, openWalks: Int = 0, heldWalks: Int = 0) {
        self.workouts = workouts; self.refused = refused; self.walks = walks; self.drafts = drafts
        self.plan = plan; self.notes = notes; self.openWalks = openWalks; self.heldWalks = heldWalks
        self.walksRefused = min(walks, max(0, walksRefused))
    }

    public var count: Int { workouts + refused + walks + drafts + (plan ? 1 : 0) + notes + openWalks + heldWalks }
    public var any: Bool { count > 0 }
    /// Trying again could send some of it (what's in progress, waiting for Save, or refused can't be sent).
    public var canSend: Bool { workouts > 0 || walks > walksRefused || plan || notes > 0 }

    /// "2 workouts", "1 workout and 1 walk", "2 workouts, 1 walk and 1 note": the page's words, in its order.
    public var words: String {
        func n(_ n: Int, _ one: String) -> [String] { n > 0 ? ["\(n) \(one)\(n == 1 ? "" : "s")"] : [] }
        let parts = n(workouts + refused, "workout") + n(drafts, "unfinished workout") + n(walks + heldWalks, "walk")
            + n(openWalks, "unfinished walk") + n(plan ? 1 : 0, "plan change") + n(notes, "note")
        guard let last = parts.last, parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " and " + last
    }
}

/// The question to the page, and its answer.
public enum UnsentAsk {
    /// How long Virt waits: the page only counts what it keeps, or sends it first (its own limit is 20 seconds).
    public static let lookSeconds: TimeInterval = 3
    public static let sendSeconds: TimeInterval = 25

    /// The `kinetic:unsent` event. nil for an id that isn't short letters, digits and "-" (never put in a script).
    public static func script(id: String, send: Bool) -> String? {
        guard isID(id) else { return nil }
        return "window.dispatchEvent(new CustomEvent('kinetic:unsent', { detail: { id: '\(id)', send: \(send) } }));"
    }

    static func isID(_ s: String) -> Bool {
        (1...40).contains(s.utf8.count) && s.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 }
    }

    /// True for the page's `unsent` message, usable or not (so it never goes on to the Engine).
    public static func isAnswer(object: Any) -> Bool { (object as? [String: Any])?["type"] as? String == "unsent" }

    /// The page's answer. nil when it can't be used: no id, or a count that isn't a sensible number (Virt then can't
    /// tell, which is never "nothing waiting"). A count left out is 0, but at least one of them has to be there.
    public static func answer(object: Any) -> (id: String, unsent: Unsent)? {
        guard isAnswer(object: object), JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let r = try? JSONDecoder().decode(Raw.self, from: data), let id = r.id, isID(id) else { return nil }
        let counts = [r.workouts, r.refused, r.walks, r.drafts, r.notes]
        guard r.plan != nil || counts.contains(where: { $0 != nil }) else { return nil }
        do {
            let n = try counts.map { try Limits.whole($0) ?? 0 }
            let no = try Limits.whole(r.walksRefused) ?? 0
            return (id, Unsent(workouts: n[0], refused: n[1], walks: n[2], walksRefused: no, drafts: n[3], plan: r.plan ?? false, notes: n[4]))
        } catch { return nil }
    }

    private struct Raw: Decodable {
        var id: String?
        var workouts, refused, walks, walksRefused, drafts, notes: Double?
        var plan: Bool?
    }

    /// The page's `signOut` or `deleteAccount` says it has looked at what's waiting, and asked if there was anything.
    /// Only a real `true`; an older page says nothing.
    public static func checked(object: Any) -> Bool { (object as? [String: Any])?["checked"] as? Bool == true }
}

/// What Virt asks before a sign-out or Delete account clears this phone.
public struct LeaveWarning: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case signOut, delete }

    /// What a Try again came to.
    public enum Tried: Equatable, Sendable {
        /// This many of them went; what's left is asked about again.
        case sent(Int)
        /// The page didn't say in time.
        case noAnswer
    }

    public var title: String
    public var message: String
    /// The button that goes ahead: "Sign out", "Sign out anyway", "Delete".
    public var leave: String
    /// The button that changes nothing: "Cancel", "Stay signed in".
    public var stay: String
    /// "Try again" is offered.
    public var again: Bool

    public init(title: String, message: String, leave: String, stay: String, again: Bool) {
        self.title = title; self.message = message; self.leave = leave; self.stay = stay; self.again = again
    }

    /// What to ask, or nil to go ahead with no question.
    /// - `left`: what isn't in the account yet; nil when the page couldn't say.
    /// - `asked`: the person has confirmed already (on the page). With nothing waiting there's then no second question
    ///   (ask once, Dec 5).
    /// - `tried`: what the last Try again came to.
    /// - `plain`: the ordinary confirmation's words, for when nothing is waiting.
    public static func ask(_ kind: Kind, left: Unsent?, asked: Bool, tried: Tried? = nil, plain: String) -> LeaveWarning? {
        if kind == .delete {
            // Delete account is never held up: the same one confirmation, which also says what isn't in the account
            if asked, left?.any == false { return nil }
            let more: String
            if let left {
                let it = left.count == 1
                more = left.any ? " \(left.words) \(it ? "hasn't" : "haven't") been saved to your account yet, and deleting it erases \(it ? "that" : "those") from this phone too." : ""
            } else {
                more = " Virt can't check whether everything on this phone was saved to your account; deleting it erases that too."
            }
            return LeaveWarning(title: "Delete your account?", message: plain + more, leave: "Delete", stay: "Cancel", again: false)
        }
        guard let left else {
            return LeaveWarning(title: "Sign out of Virt?",
                                message: "Virt can't check whether everything on this phone is saved to your account. Signing out erases anything that isn't.",
                                leave: "Sign out anyway", stay: "Stay signed in", again: false)
        }
        if left.any {
            var said = ""
            switch tried {
            case .sent(let n)? where n > 0: said = "\(n) saved. "
            case .sent?: said = "That didn't go through. "
            case .noAnswer?: said = "Virt didn't hear back in time. "
            case nil: break
            }
            let it = left.count == 1
            return LeaveWarning(title: "Not saved yet",
                                message: "\(said)\(left.words) \(it ? "hasn't" : "haven't") been saved to your account yet, and signing out erases \(it ? "it" : "them") from this phone.",
                                leave: "Sign out anyway", stay: left.canSend ? "Cancel" : "Stay signed in", again: left.canSend)
        }
        // nothing waiting: after a Try again that sent it all, that's said; otherwise the ordinary confirmation, unless
        // the page has asked
        if tried != nil {
            return LeaveWarning(title: "Sign out of Virt?", message: "Everything is saved to your account now. " + plain,
                                leave: "Sign out", stay: "Cancel", again: false)
        }
        return asked ? nil : LeaveWarning(title: "Sign out of Virt?", message: plain, leave: "Sign out", stay: "Cancel", again: false)
    }

    /// What a Try again came to, and what's left to ask about. No answer keeps what was known before, so it's never
    /// read as "all sent".
    public static func after(before: Unsent, answer: Unsent?) -> (left: Unsent, tried: Tried) {
        guard let answer else { return (before, .noAnswer) }
        return (answer, .sent(max(0, before.count - answer.count)))
    }
}

/// Unsent work kept on this phone after a sign-in ran out: whose it is, so it's there when the same person signs in
/// again and is never erased under someone else without asking. Marks only (VirtCore's `RouteOwner`: salted hashes),
/// never a session, a name or a workout. A new UserDefaults key; the build before doesn't read it.
public struct KeptWork: Codable, Equatable, Sendable {
    public static let key = "virt.kept.work"

    public var marks: [String]
    /// Tyler's owner session; nil when no session could be read.
    public var owner: Bool?
    /// The mark of the Virt account it belongs to, when the phone knew it: only then can Virt be sure a different
    /// Virt account is someone else.
    public var virtMark: String?

    public init(sessions: [FriendSession]) {
        var all: [String] = []
        for m in sessions.flatMap({ RouteOwner.marks(of: $0) }) where !all.contains(m) { all.append(m) }
        marks = all
        owner = sessions.isEmpty ? nil : sessions.contains { $0.isOwner }
        // a swapped session may still carry the old account's mark, which doesn't compare with a Virt account's
        let old = Set(sessions.filter { !$0.isVirt }.compactMap(\.accountMark))
        virtMark = sessions.first { $0.isVirt }?.accountMark.flatMap { RouteOwner.isMark($0) && !old.contains($0) ? $0 : nil }
    }

    /// Whether the person signing in is surely someone else, so Virt asks before their Training opens. When it can't be
    /// sure, no: the page compares the server's own account ids before it shows or sends anything, and drops another
    /// account's work itself (its phone-keys.js `phoneIsFor`).
    public func isSomeoneElse(_ s: FriendSession) -> Bool {
        guard let owner else { return false }
        if owner != s.isOwner { return true }
        if owner { return false }
        if !Set(marks).isDisjoint(with: RouteOwner.marks(of: s)) { return false }
        return virtMark != nil && s.isVirt && s.accountMark.map(RouteOwner.isMark) == true
    }

    /// How a sign-in that ran out leaves, from what the page said: it keeps this phone's Training unless the page is
    /// sure nothing is waiting. The other ways of leaving are as they were.
    public static func leaving(_ why: AccountPlan.Leave, left: Unsent?) -> AccountPlan.Leave {
        why == .ranOut && left?.any != false ? .ranOutKeeping : why
    }

    /// Whether a leave notes whose work it keeps: any that keeps the page's data, unless nothing is waiting.
    public static func notes(_ why: AccountPlan.Leave, left: Unsent?) -> Bool { why.keepsPageData && left?.any != false }

    public static let note = "Your sign-in ran out. Sign in again to save what's still on this phone."

    /// The first screen's own way out, for someone who won't be signing in again.
    public static let eraseTitle = "Erase what's on this phone?"
    public static let eraseMessage = "Workouts or walks from the last sign-in may not be saved to that account yet. Signing out anyway erases them from this phone."
    /// Someone else has signed in over it.
    public static let otherTitle = "Not saved yet"
    public static let otherMessage = "This phone still has workouts or walks from another account that may not be saved yet. Going on with this account erases them from this phone. To keep them, go back and sign in to that account first."

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }
    public static func decode(_ d: Data?) -> KeptWork? { d.flatMap { try? JSONDecoder().decode(KeptWork.self, from: $0) } }
}
