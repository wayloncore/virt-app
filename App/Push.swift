import UIKit
import UserNotifications
import VirtCore

/// The shell, as push sees it.
@MainActor protocol PushDoor: AnyObject {
    var door: Door? { get }
    var isGuest: Bool { get }
    /// The session the page was handed on the friends' door (nil for a guest, the studio door or nobody).
    var pushSession: FriendSession? { get }
    /// Training's address now (nil when another page is up): Friends' delivered notifications go while it's on Friends.
    var pageURL: URL? { get }
    /// A tapped Friends push's path, for the page through the held-link path (`kinetic:link`).
    func openFromPush(_ path: String)
}

/// Push notifications for Friends (Tyler, Dec 18, 2026; docs/push-2026-12.md; VirtCore's Push.swift): a friend invite
/// arrives with Virt closed. The server sends it through APNs; this is the phone's side.
///
/// - Asking: only on the page's `pushAsk` (`ask`), and iOS asks only if it never has (alert and sound, no badge). Never
///   on its own. Already allowed (the reminders or fasting asked earlier): Virt registers at launch, each time it comes
///   forward and at a sign-in, with no question (VirtCore's `PushPlan.registers`).
/// - The token: `POST https://app.virtstrength.com/live/train/push-token` with the page's session as a Bearer token,
///   `{ token, env, build }`, again only when the token, the session or the build changed (`PushPlan.sends`; the phone
///   keeps a salted mark, never the session, and the token, so leaving can delete it). No redirect is followed
///   (`FriendAPI.send`), that host only, nothing logged.
/// - Leaving (a sign-out, a deleted account, a session that ran out) never waits (`leave`): a POST on its way is
///   cancelled, the phone forgets what was sent at once, and `DELETE` the same path with `{ token }` (the one on its way
///   and the one kept, VirtCore's `PushPlan.tokensToDelete`) goes with the leaving session in the background (3 s each,
///   under a background task). A sign-out ends the sessions on the server after it; Delete account goes on at once.
/// - With Virt open, iOS shows no banner for a Friends push (the page has its own live banner; `ForegroundShow`); in
///   the background iOS shows it. A tap hands its `p` to the page (`tapped`), and Friends' delivered notifications go
///   while the page is on Friends with Virt in front (`pageMoved`, `cameForward`).
///
/// No silent pushes, no remote-notification background mode, no analytics, no AI. The test build never touches the
/// network here: `-uitest` counts what it would send on the status line, and `-uitest-push` stands in for iOS too (its
/// permission from `VIRT_PUSH_PERMISSION`, its question's answer from `VIRT_PUSH_ANSWER`, and a made-up token).
@MainActor final class PushHub {
    static let shared = PushHub()

    /// The shell (who's signed in, the page's address).
    weak var doors: PushDoor?
    /// iOS's notification setting, read this launch (nil until then).
    private(set) var permission: NotificationPermission?
    /// The device token iOS gave this launch, in hex.
    private(set) var token: String?
    /// Marks the server answered with something other than a 2xx this launch (a 404: Friends isn't open to that account):
    /// not sent again until the next launch (VirtCore's `PushPlan.triesAgainThisLaunch`).
    private var gaveUp: Set<String> = []
    /// One step at a time, in order (`after`); each waits for the last leaving DELETE, so a token sent again (a delete
    /// that didn't go through) never lands before it. Leaving itself never waits on a step: it cancels the POST.
    private var work: Task<Void, Never>?
    /// The POST on its way, if any: its token, kept before it goes out, so leaving can cancel it and still delete that
    /// token on the server (it may have taken it already). `id` tells one POST from the next.
    private var posting: (id: Int, token: String, task: Task<(Int, Data), Never>)?
    private var postCount = 0
    /// The last leaving DELETE (at most `PushPlan.leaveTimeout` a token, in the background).
    private var deleting: Task<Void, Never>?

    /// This build's APNs environment ("production" or "sandbox"; nil: nothing is sent) and number.
    private let env = PushPlan.env(aps: Bundle.main.object(forInfoDictionaryKey: PushPlan.environmentKey) as? String)
    private var build: Int { BundleStore.shared.build }

    /// The test build: nothing goes to the network (counted on the status line instead).
    private let testing: Bool
    /// `-uitest-push`: a made-up iOS (permission, question and token).
    private let fake: Bool
    private var fakePermission: NotificationPermission = .notAsked
    private var fakeAnswer = true

    /// For the test build's status line.
    private(set) var posts = 0
    private(set) var deletes = 0
    private(set) var cleared = 0
    private var lastPost = ""
    private(set) var tapNote = "none"
    /// For the test build's status line: iOS couldn't register (the unsigned simulator build has no aps-environment).
    private(set) var registerFailed = false

    private init() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        testing = args.contains("-uitest")
        fake = testing && args.contains("-uitest-push")
        let e = ProcessInfo.processInfo.environment
        switch e["VIRT_PUSH_PERMISSION"] {
        case "allowed": fakePermission = .allowed
        case "denied": fakePermission = .denied
        default: fakePermission = .notAsked
        }
        fakeAnswer = e["VIRT_PUSH_ANSWER"] != "no"
        #else
        testing = false
        fake = false
        #endif
    }

    /// `pushAllowed` for the page (`kineticApp.prefs`, `kinetic:prefs`): VirtCore's `PushPlan.pageAllowed`.
    var pageAllowed: Bool? {
        PushPlan.pageAllowed(door: doors?.door, guest: doors?.isGuest ?? true, permission: permission)
    }

    /// For the test build's status line: "push allowed · token abababab · posts 1 sandbox build 1 · deletes 0 · cleared 0 · tap /friends".
    var status: String {
        PushPlan.statusLine(permission: permission, token: token, posts: posts, lastPost: lastPost, deletes: deletes, cleared: cleared)
            + " · tap \(tapNote)" + (registerFailed ? " · register failed" : "")
    }

    private var signedIn: Bool {
        guard let d = doors else { return false }
        return PushPlan.signedIn(door: d.door, hasSession: d.pushSession != nil, guest: d.isGuest)
    }

    // MARK: - Launch, coming forward, a sign-in

    /// Virt came forward (at launch too): iOS's setting is read again (it may have changed in Settings), Virt registers
    /// if it allows notifications and someone is signed in (no question), and Friends' delivered notifications go if
    /// the page is on Friends.
    func cameForward() {
        after {
            await self.readPhone()
            self.registerIfAllowed()
            self.clearIfOnFriends()
        }
    }

    /// The door or the session changed (a sign-in, the guest page, a session swapped, a delete that didn't go through):
    /// Virt registers if allowed, the token goes with the new session if it's known, and the page's `pushAllowed`
    /// follows.
    func doorChanged() {
        after {
            if self.permission == nil { await self.readPhone() }
            self.registerIfAllowed()
            await self.sendIfNeeded()
            PrefsHub.shared.update()
        }
    }

    // MARK: - The page's ask

    /// The page's `pushAsk` (the person turned invites on): iOS asks only if it never has (alert and sound, no badge),
    /// then Virt registers if allowed (the token goes to the server by itself when iOS hands it over). Once iOS's
    /// question has closed the page hears `kinetic:prefs` with `notificationsAsked: true`, `notifications` and
    /// `pushAllowed`: that's its answer. Off in Settings: no question, the page hears the same and offers the way to
    /// Settings itself.
    func ask() {
        after {
            await self.readPhone()
            let d = self.doors
            switch PushPlan.askStep(permission: self.permission ?? .notAsked, door: d?.door, guest: d?.isGuest ?? true) {
            case .ignore:
                return
            case .ask:
                if self.fake {
                    self.fakePermission = self.fakeAnswer ? .allowed : .denied
                } else {
                    _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                }
                await self.readPhone()
                self.registerIfAllowed()
            case .register:
                self.registerIfAllowed()
            case .answer:
                break
            }
            await PrefsHub.shared.answerPushAsk()
        }
    }

    // MARK: - Registering and the token

    /// Registers with APNs when VirtCore's `PushPlan.registers` says so. True when it did.
    @discardableResult
    private func registerIfAllowed() -> Bool {
        guard let d = doors,
              PushPlan.registers(permission: permission, door: d.door, hasSession: d.pushSession != nil, guest: d.isGuest)
        else { return false }
        if fake {
            // a made-up token, a moment later, the way iOS hands one over
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { PushHub.shared.tokenArrived(Data(repeating: 0xab, count: 32)) }
        } else {
            UIApplication.shared.registerForRemoteNotifications()
        }
        return true
    }

    /// iOS gave the token (AppDelegate): kept for this launch, and it goes to the server if it hasn't with this session
    /// and build.
    func tokenArrived(_ data: Data) {
        let hex = PushPlan.hex([UInt8](data))
        guard PushPlan.isToken(hex) else { return registrationFailed() }
        token = hex
        registerFailed = false
        Engine.shared.onChange?()
        after { await self.sendIfNeeded() }
    }

    /// iOS couldn't register (no aps-environment in an unsigned build, say): nothing is sent; Virt tries again the next
    /// time it comes forward.
    func registrationFailed() {
        registerFailed = true
        Engine.shared.onChange?()
    }

    /// Sends the token with the page's session when VirtCore's `PushPlan.sends` says so, and remembers the mark only
    /// when the server kept it, nobody left while it was on its way, and the same person is still signed in
    /// (`PushPlan.remembers`).
    private func sendIfNeeded() async {
        guard let d = doors, let s = d.pushSession, let token, let env else { return }
        let mark = PushPlan.mark(token: token, session: s.token, env: env, build: build)
        guard PushPlan.sends(signedIn: signedIn, token: token, env: env, mark: mark, kept: SentMemory.last,
                             gaveUp: gaveUp.contains(mark)) else { return }
        let status: Int
        var cancelled = false
        if testing {
            status = 200
            posts += 1
            lastPost = "\(env) build \(build)"
        } else {
            // its token is kept in `posting` before it goes out: leaving cancels it and still deletes that token
            postCount += 1
            let id = postCount
            let build = self.build
            let task = Task { await FriendAPI.send(PushPlan.tokenURL, body: PushPlan.body(token: token, env: env, build: build), token: s.token) }
            posting = (id, token, task)
            status = await task.value.0
            cancelled = task.isCancelled
            if posting?.id == id { posting = nil }
            // a 404 (Friends isn't open to that account) or any other answer: quiet until the next launch; no answer at
            // all (no signal, or cancelled by someone leaving): again the next time Virt comes forward
            if !PushPlan.kept(status: status), !PushPlan.triesAgainThisLaunch(status: status) { gaveUp.insert(mark) }
        }
        // they may have left while it was on its way: then nothing is remembered (leaving deleted its token already)
        if PushPlan.remembers(status: status, cancelled: cancelled, sameSession: doors?.pushSession?.token == s.token) {
            SentMemory.last = PushSent(mark: mark, token: token)
        }
        Engine.shared.onChange?()
    }

    // MARK: - Leaving

    /// A sign-out, a deleted account or a session that ran out (VirtCore's `PushPlan.deletesToken`). Never waits on
    /// anything: a POST on its way is cancelled, the phone forgets what was sent at once, and every token the server may
    /// hold for this phone (VirtCore's `PushPlan.tokensToDelete`: the one on its way, which the server may have taken
    /// already, and the one it took last) is deleted there with the leaving session in the background, best effort
    /// (`PushPlan.leaveTimeout` each, under a background task so it can finish if Virt is sent away). Returns that
    /// DELETE, for a sign-out to end the sessions on the server after it (it needs the session); nil when there's
    /// nothing to delete. Asked to sign in again: nothing (the next session's mark is new).
    @discardableResult
    func leave(_ session: FriendSession?, why: AccountPlan.Leave) -> Task<Void, Never>? {
        guard PushPlan.deletesToken(after: why) else { return nil }
        let tokens = PushPlan.tokensToDelete(kept: SentMemory.last, posting: posting?.token)
        posting?.task.cancel()
        posting = nil
        SentMemory.last = nil
        Engine.shared.onChange?()
        guard let s = session, !tokens.isEmpty else { return nil }
        if testing {
            deletes += tokens.count
            return nil
        }
        let background = UIApplication.shared.beginBackgroundTask(withName: "virt.push.leave")
        let step = Task { @MainActor in
            for t in tokens {
                _ = await FriendAPI.send(PushPlan.tokenURL, method: "DELETE", body: PushPlan.deleteBody(token: t), token: s.token,
                                         timeout: PushPlan.leaveTimeout)
            }
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        }
        deleting = step
        return step
    }

    // MARK: - A tapped push, and clearing

    /// A tapped Friends push (AlertPresenter), its `p` already read (VirtCore's `PushPlan.path(fromPush:)`): to the page
    /// through the held-link path, only for someone signed in (with no shell yet, a cold launch: the saved door is the
    /// friends' one). Anything else is ignored.
    func tapped(path: String?) {
        let who: Bool
        if let d = doors {
            who = PushPlan.signedIn(door: d.door, hasSession: d.pushSession != nil, guest: d.isGuest)
        } else {
            who = DoorStore.saved == Door.friend.rawValue
        }
        switch PushPlan.tapStep(path: path, signedIn: who) {
        case .ignore:
            tapNote = "ignored"
        case .hold(let p):
            tapNote = p
            if let d = doors { d.openFromPush(p) } else { LinkInbox.hold(p) }
        }
        Engine.shared.onChange?()
    }

    /// The page's address changed (the shell's web view): on Friends, with Virt in front, its delivered notifications go.
    func pageMoved() { clearIfOnFriends() }

    private func clearIfOnFriends() {
        guard let d = doors,
              PushPlan.clearsDelivered(active: UIApplication.shared.applicationState == .active, signedIn: signedIn, url: d.pageURL)
        else { return }
        cleared += 1
        Engine.shared.onChange?()
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            let ids = await center.deliveredNotifications().filter { $0.request.content.threadIdentifier == PushPlan.thread }
                .map(\.request.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    // MARK: - Helpers

    /// iOS's setting now (or the test build's made-up one). The page's `pushAllowed` follows.
    private func readPhone() async {
        if fake {
            permission = fakePermission
        } else {
            permission = FastingHub.readPermission(await UNUserNotificationCenter.current().notificationSettings().authorizationStatus)
        }
        PrefsHub.shared.update()
        Engine.shared.onChange?()
    }

    /// Runs `step` after every step asked for before it, and after the last leaving DELETE (a few seconds at most).
    private func after(_ step: @escaping @MainActor @Sendable () async -> Void) {
        let previous = work
        work = Task { @MainActor in
            await previous?.value
            await self.deleting?.value
            await step()
        }
    }
}

/// What was sent last (VirtCore's `PushSent`, `PushPlan.sentKey`, a new key): the mark and the token, never the session.
enum SentMemory {
    static var last: PushSent? {
        get { PushSent.decode(UserDefaults.standard.data(forKey: PushPlan.sentKey)) }
        set {
            if let d = newValue?.encoded() { UserDefaults.standard.set(d, forKey: PushPlan.sentKey) } else {
                UserDefaults.standard.removeObject(forKey: PushPlan.sentKey)
            }
        }
    }
}
