import AuthenticationServices
import Security
import SwiftUI
import UIKit
import VirtCore
import WebKit

/// Training for friends (#578, part 2) and one sign-in for everyone (#730, #732): Sign in with Apple, and the server
/// decides whose Training it is (Tyler's linked Apple ID: his own studio Training, as an owner session; anyone else:
/// their own Virt account).
///
/// - The studio's Cloudflare Access sign-in (the `tyler` door) left Virt on Nov 23; only the test build opens that
///   door, for its stand-in pages. A phone that used it (CookieKeeper's old copy) is still recognized as Tyler's.
/// - Signing in with Apple is checked by Virt's own accounts on app.virtstrength.com (build 120 on; VirtCore's
///   `VirtAccount`), then Training there (or the bundle's copy of it) with the session handed to the page before it
///   runs (VirtCore's `FriendSignIn.handoverScript`). Builds up to 119 signed in on the shared accounts path
///   (tyleralocke.com/live/players/); a session from there is swapped once for a Virt one at launch (`AccountPlan`),
///   and that path is still used while the server doesn't have Virt's accounts.
///
/// Saved data (new keys only): the door in UserDefaults (`virt.door`), sessions in this phone's Keychain: the old item
/// (`com.tyleralocke.virt.friend`, an old-path or owner session, as builds up to 119 wrote it) and the new one
/// (`com.tyleralocke.virt.account`, a Virt session; VirtCore's `SessionItems`), and the server's last answer about
/// its accounts (`virt.accounts.server`). Nothing about workouts is kept here. No AI, no analytics.

/// The door this phone uses.
@MainActor enum DoorStore {
    static var saved: String? { UserDefaults.standard.string(forKey: Door.key) }

    static func choose(_ d: Door) { UserDefaults.standard.set(d.rawValue, forKey: Door.key) }

    /// Signed out of a door: the first screen asks again on the next launch.
    static func leave() { UserDefaults.standard.set(Door.none, forKey: Door.key) }

    /// This phone has been shown Sign in with Apple in place of the studio's sign-in (Door.atLaunch).
    static var appleAsked: Bool {
        get { UserDefaults.standard.bool(forKey: Door.appleAskedKey) }
        set { UserDefaults.standard.set(newValue, forKey: Door.appleAskedKey) }
    }

    /// Tyler's own Apple ID has opened his Training on this phone (Door.ownerOpenedKey).
    static var ownerOpened: Bool {
        get { UserDefaults.standard.bool(forKey: Door.ownerOpenedKey) }
        set { UserDefaults.standard.set(newValue, forKey: Door.ownerOpenedKey) }
    }

    /// For the test build's reset only.
    static func forget() {
        UserDefaults.standard.removeObject(forKey: Door.ownerOpenedKey)
        UserDefaults.standard.removeObject(forKey: Door.appleAskedKey)
        UserDefaults.standard.removeObject(forKey: Door.key)
        UserDefaults.standard.removeObject(forKey: studioKey)
    }

    /// This phone has opened the studio's sign-in (#732): the first screen offers it, small, as a fallback. A new
    /// key; a friend's phone never sets it.
    static let studioKey = "virt.studio-used"
    static var studioUsed: Bool {
        get { UserDefaults.standard.bool(forKey: studioKey) || CookieKeeper.hasCopy }
        set { UserDefaults.standard.set(newValue, forKey: studioKey) }
    }

    /// True if this phone used Virt before doors existed (Tyler's own): a studio sign-in in the web view or its
    /// Keychain copy, a saved `today`, or his reminder or sound settings. Asked only while nothing is saved.
    static func usedBefore(cookies: WKHTTPCookieStore, then done: @escaping (Bool) -> Void) {
        let keys = [Reminders.Key.enabled, SoundBoard.Key.enabled, SoundBoard.Key.style, SharedStore.localKey]
        if CookieKeeper.hasCopy || SharedStore.loadToday() != nil || keys.contains(where: { UserDefaults.standard.object(forKey: $0) != nil }) {
            return done(true)
        }
        cookies.getAllCookies { all in
            let studio = all.contains { c in ["tyleralocke.com", "cloudflareaccess.com"].contains { c.domain == $0 || c.domain.hasSuffix("." + $0) } }
            DispatchQueue.main.async { done(studio) }
        }
    }
}

/// One session in one item of this phone's Keychain (never synced, never in a backup to another phone), "after first
/// unlock, this phone only", so a lock-screen press can still read it with the phone locked (App/LockedRead.swift).
struct KeychainSession {
    let service: String
    /// The unsigned simulator build can't use the Keychain (no entitlements); its tests keep a copy in UserDefaults
    /// under this key instead. Debug only: a Release build keeps sessions in the Keychain and nowhere else.
    let testKey: String
    private var account: String { SessionItems.account }

    func load() -> FriendSession? {
        #if DEBUG
        if let d = UserDefaults.standard.data(forKey: testKey) { return FriendSession.decode(d) }
        #endif
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return FriendSession.decode(d)
    }

    /// Updates the copy in place, and adds it only when there's none: a failed add can never lose the session that
    /// was there (Dec 2026; it used to delete first). True when it's kept.
    @discardableResult
    func save(_ s: FriendSession) -> Bool {
        guard let data = s.encoded() else { return false }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        let changes: [String: Any] = [kSecValueData as String: data,
                                      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, nil)
        }
        #if DEBUG
        if status != errSecSuccess { UserDefaults.standard.set(data, forKey: testKey) } else { UserDefaults.standard.removeObject(forKey: testKey) }
        return true
        #else
        return status == errSecSuccess
        #endif
    }

    func clear() {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        #if DEBUG
        UserDefaults.standard.removeObject(forKey: testKey)
        #endif
    }
}

/// The sessions on this phone (VirtCore's `SessionItems`): the old item, as builds up to 119 wrote it (an old-path
/// session or Tyler's owner session), and build 120's new item (a Virt account session only).
enum FriendKeeper {
    static let old = KeychainSession(service: SessionItems.oldService, testKey: "virt.friend.test-session")
    static let virt = KeychainSession(service: SessionItems.virtService, testKey: "virt.account.test-session")

    /// Both, as they are now. A Virt item holding anything but a Virt session counts as empty.
    static func load() -> (old: FriendSession?, virt: FriendSession?) {
        (old.load(), virt.load().flatMap { $0.isVirt ? $0 : nil })
    }

    /// A new sign-in: kept in its own item (a Virt session in the new one; an old-path or owner session in the old
    /// one), and then the other item is emptied, so the phone holds that one session. The other is emptied only once
    /// the new one is kept.
    static func signedIn(_ s: FriendSession) {
        if s.isVirt {
            if virt.save(s) { old.clear() }
        } else {
            if old.save(s) { virt.clear() }
        }
    }

    /// The Virt session an `exchange` gave, with its mark of the old session it came from (VirtCore's
    /// `SessionItems.swapMark`, never the token): the new item only. The old item stays exactly as it was, so the build
    /// before still reads it. True when it's kept.
    @discardableResult
    static func keepSwapped(_ s: FriendSession, from old: FriendSession) -> Bool {
        guard s.isVirt else { return false }
        var kept = s
        kept.from = SessionItems.swapMark(of: old.token)
        // the same account: what Virt keeps on this phone for it (walk or run's routes) stays under its mark
        kept.accountMark = kept.accountMark ?? old.accountMark
        // and the old session's marks, so its routes move under the new one's whenever it opens (RouteOwner.marks)
        kept.marksBefore = RouteOwner.before(kept, adding: RouteOwner.marks(of: old))
        return virt.save(kept)
    }

    /// The items a leave forgets (VirtCore's `AccountPlan.Leave.forgets`: always both).
    static func forget(_ services: [String]) {
        for k in [old, virt] where services.contains(k.service) { k.clear() }
    }

    /// Everything (the test build's reset).
    static func clearAll() { forget([SessionItems.oldService, SessionItems.virtService]) }
}

/// Which item's session the page was handed last (VirtCore's `AccountPlan.launchPick`): only "virt" or "old", never a
/// token (`SessionItems.handedKey`, a new key).
enum HandedMemory {
    static var last: AccountPlan.Use? {
        get { UserDefaults.standard.string(forKey: SessionItems.handedKey).flatMap(AccountPlan.Use.init(rawValue:)) }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: SessionItems.handedKey) }
    }
}

/// Unsent work kept on this phone after a sign-in ran out (VirtCore's `KeptWork`): marks only, in UserDefaults (a new
/// key), until the same person signs in again, someone chooses to erase it, or a sign-out or a delete.
enum KeptMemory {
    static var current: KeptWork? { KeptWork.decode(UserDefaults.standard.data(forKey: KeptWork.key)) }
    static func keep(_ sessions: [FriendSession]) { UserDefaults.standard.set(KeptWork(sessions: sessions).encoded(), forKey: KeptWork.key) }
    static func forget() { UserDefaults.standard.removeObject(forKey: KeptWork.key) }
}

/// Every account call refuses a redirect, so a session in the Authorization header can never follow one somewhere
/// else: the redirect's own answer (a 3xx) is what the call gets.
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    static let shared = NoRedirects()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// The server's last word on its accounts (VirtCore's `AccountsServer`), kept so the next launch starts with the
/// session that works there.
enum AccountsMemory {
    static var last: AccountsServer? {
        get { UserDefaults.standard.string(forKey: AccountsServer.key).flatMap(AccountsServer.init(rawValue:)) }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: AccountsServer.key) }
    }

    /// This answer, kept for later; with none, the last one Virt had.
    @discardableResult
    static func remember(_ fresh: AccountsServer?) -> AccountsServer? {
        if let fresh { last = fresh }
        return fresh ?? last
    }
}

/// The calls to the accounts paths: Virt's own (VirtCore's `VirtAccount`, app.virtstrength.com), the old shared path
/// (`FriendSignIn`, tyleralocke.com) for a session made there, and Tyler's owner path (`OwnerSignIn`). Each carries
/// only what it needs; the session goes in a header, never in an address.
enum FriendAPI {
    static var appVersion: String {
        "virt \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")"
    }

    /// The status (0: no answer) and body. Both app headers: Virt's paths read `x-virt-app`, the old path
    /// `x-t2p-app` (Virt's own accounts take either). Never a cached answer, and never a redirect (`NoRedirects`).
    /// `timeout`: 15 s, or shorter for a best-effort call nobody waits on (a sign-out's push token DELETE, 5 s).
    static func send(_ url: URL, method: String = "POST", body: Data? = nil, token: String? = nil,
                     timeout: TimeInterval = 15) async -> (Int, Data) {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/json", forHTTPHeaderField: "accept")
        req.setValue(appVersion, forHTTPHeaderField: "x-virt-app")
        req.setValue(appVersion, forHTTPHeaderField: "x-t2p-app")
        if let b = body { req.httpBody = b; req.setValue("application/json", forHTTPHeaderField: "content-type") }
        if let t = token, FriendSession.tokenOk(t) { req.setValue("Bearer \(t)", forHTTPHeaderField: "authorization") }
        do {
            let (d, r) = try await URLSession.shared.data(for: req, delegate: NoRedirects.shared)
            return ((r as? HTTPURLResponse)?.statusCode ?? 0, d)
        } catch {
            return (0, Data())
        }
    }

    /// Whether the server has Virt's own accounts (`accounts: true` on `GET /live/train/app`); nil with no answer.
    static func server() async -> AccountsServer? {
        let (status, data) = await send(VirtAccount.serverInfo, method: "GET")
        return AccountsServer.read(status: status, body: data)
    }

    /// `over13` is the person's own answer; false until they've been asked. An account that exists ignores it, and a
    /// new one without it comes back as `.tooYoung`, which is when the first screen asks. `path`: Virt's own
    /// (`.virt`) or the old one (`.old`, only for a server without Virt's accounts).
    static func signIn(identityToken: String, name: String, over13: Bool, path: AccountPlan.Use) async -> FriendSignIn.Outcome {
        if path == .old {
            let (status, data) = await send(FriendSignIn.url("apple"), body: FriendSignIn.appleBody(identityToken: identityToken, name: name, over13: over13, app: appVersion))
            return FriendSignIn.outcome(status: status, body: data)
        }
        let (status, data) = await send(VirtAccount.url("apple"), body: VirtAccount.appleBody(identityToken: identityToken, name: name, over13: over13, app: appVersion))
        return VirtAccount.outcome(status: status, body: data)
    }

    /// Still signed in? false only when the server says the session is gone; nil when it can't tell (no signal, a
    /// 503). Each session is checked where it lives: Tyler's owner session on the train host (#732), a Virt session on
    /// Virt's accounts path (asked only once the server has said it has them: VirtCore's `AccountPlan`), an old one on
    /// the old path.
    static func check(_ s: FriendSession) async -> Bool? {
        await me(s).signedIn
    }

    /// `me`, with the account's id when the server names it (for the mark Virt keeps routes under).
    static func me(_ s: FriendSession) async -> (signedIn: Bool?, answer: Data) {
        let url = s.isOwner ? OwnerSignIn.url("me") : s.isVirt ? VirtAccount.url("me") : FriendSignIn.url("me")
        let (status, data) = await send(url, method: "GET", token: s.token)
        return (FriendSignIn.stillSignedIn(status: status, body: data), (200..<300).contains(status) ? data : Data())
    }

    /// Ends a session on the server, on its own path. Best-effort: nothing waits on it.
    static func signOut(_ s: FriendSession) async {
        let url = s.isOwner ? OwnerSignIn.url("signout") : s.isVirt ? VirtAccount.url("signout") : FriendSignIn.url("signout")
        _ = await send(url, body: Data("{}".utf8), token: s.token)
    }

    /// Tyler's own Training first (#732): his linked Apple ID gets an owner session; anyone else, "not linked".
    static func ownerSignIn(identityToken: String) async -> OwnerSignIn.Outcome {
        let (status, data) = await send(OwnerSignIn.url("owner/apple"), body: OwnerSignIn.appleBody(identityToken: identityToken))
        return OwnerSignIn.outcome(status: status, body: data)
    }

    /// An old-path session swapped for a Virt one, for the same account (`POST exchange`, the old session as Bearer).
    static func exchange(_ s: FriendSession) async -> (Int, Data) {
        await send(VirtAccount.url("exchange"), body: VirtAccount.exchangeBody, token: s.token)
    }

    /// Deletes the account and all of its Training: a Virt session on Virt's own path (Virt's account only; an account
    /// the same Apple ID has in the other app is left as it is), an old one on the old path (as builds up to 119).
    /// Only the server's `deleted: true` is a delete (VirtCore's `DeleteAnswer`).
    static func delete(_ s: FriendSession, authorizationCode: String?) async -> DeleteAnswer {
        let url = s.isVirt ? VirtAccount.url("delete") : FriendSignIn.url("delete")
        let (status, data) = await send(url, body: FriendSignIn.deleteBody(authorizationCode: authorizationCode), token: s.token)
        return DeleteAnswer.read(status: status, body: data)
    }
}

/// A fresh Sign in with Apple outside the button (Delete account asks for one, so the server can revoke it).
@MainActor final class AppleAuth: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var done: CheckedContinuation<ASAuthorizationAppleIDCredential, Error>?
    private var controller: ASAuthorizationController?

    func request() async throws -> ASAuthorizationAppleIDCredential {
        let r = ASAuthorizationAppleIDProvider().createRequest()
        r.requestedScopes = []
        let c = ASAuthorizationController(authorizationRequests: [r])
        c.delegate = self
        c.presentationContextProvider = self
        controller = c
        defer { controller = nil }
        return try await withCheckedThrowingContinuation { k in
            done = k
            c.performRequests()
        }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization a: ASAuthorization) {
        Task { @MainActor in
            if let c = a.credential as? ASAuthorizationAppleIDCredential { done?.resume(returning: c) } else { done?.resume(throwing: ASAuthorizationError(.failed)) }
            done = nil
        }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        Task { @MainActor in
            done?.resume(throwing: error)
            done = nil
        }
    }

    nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        }
    }
}

// MARK: - The first screen: Sign in with Apple (#730, #732)

/// The first screen on a new phone (and after signing out): Sign in with Apple. The server decides whose
/// Training it is: Tyler's linked Apple ID opens his own (an owner session), anyone else their own Virt account.
/// Since Dec 31, 2026, when the server offers it (VirtCore's `EmailOffer`; never otherwise), a second pill under it,
/// "Continue with email": sign in or sign up with an emailed 6-digit code (App/EmailSignIn.swift).
/// The studio's Cloudflare sign-in is gone from Virt (Tyler, Nov 23); only the test build still opens that door.
struct DoorsView: View {
    /// Signed in: `.friend` (an owner or Virt session is in FriendKeeper), or `.tyler` (the studio's sign-in).
    var opened: (Door) -> Void
    /// A note to show on the first step (a sign-in that ran out).
    var note: String?
    /// This phone has used the studio's sign-in (Tyler's): an unlinked Apple ID is asked to link, not made a friend.
    var studioUsed = false
    /// The second way in, under Sign in with Apple: try a workout with no account ("Back to the workout" when a
    /// guest came here from the page's own Sign in). nil hides it.
    var tryLabel = "Try a workout"
    var tryIt: (() -> Void)?
    /// The test build's gallery only: the email pill shown or hidden whatever the server says (nil: the server's word).
    var emailPill: Bool?

    /// Sign in with Apple is on the first screen, and nothing comes before or after it but a new person's name
    /// (Tyler, Nov 23: no age question). The first screen says Virt is for 13 and up, and signing in confirms it.
    /// (The unreachable age question screens were removed in Dec 2026.)
    private enum Step: Equatable { case welcome, name, notLinked(String), email }
    @State private var step: Step = .welcome
    @State private var busy = false
    @State private var problem: String?
    @State private var pendingToken: String?
    /// The Apple ID's account mark from the last Sign in with Apple here (VirtCore's `RouteOwner.appleMark`).
    @State private var appleMark: String?
    @State private var typedName = ""
    /// The server offers email (VirtCore's `EmailOffer`): the kept answer at first, then this launch's.
    @State private var emailOffered = EmailOfferMemory.showsNow
    private var showsEmail: Bool { emailPill ?? emailOffered }

    var body: some View {
        Group {
            if step == .welcome { first } else if step == .email { EmailFlowView(end: { emailEnded($0) }) } else { steps }
        }
        .task {
            // asked once a launch, while the screen is already up; only the server's own yes shows the pill
            guard emailPill == nil, let shows = await EmailOfferMemory.ask() else { return }
            emailOffered = shows
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("doors")
    }

    /// The first screen (Tyler, Nov 23; Dec 2026 rebrand): the whole screen, pure black like the intro it comes from.
    /// The flat cream VIRT wordmark (docs/brand/virt-wordmark-flat.svg, cropped only, never re-lettered; official since
    /// Dec 4), one line under it, and Sign in with Apple at the bottom with the small print. Nothing else.
    private var first: some View {
        // as tall as the screen, so it lays out exactly as it always has; it scrolls only when very large text on a
        // small iPhone wouldn't fit, so nothing is ever cut
        GeometryReader { geo in
            ScrollView {
                firstContent.frame(minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var firstContent: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 20)
            Image("VirtWord").resizable().scaledToFit()
                .frame(maxWidth: 440)
                .accessibilityLabel("Virt")
                .accessibilityIdentifier("virt-word")
            Text("Strength is a virtue. Earn it.")
                .font(.title3.weight(.medium)).foregroundStyle(.white.opacity(0.82))
                .multilineTextAlignment(.center)
                .padding(.top, 14)
                .accessibilityIdentifier("welcome-line")
            Spacer(minLength: 20)
            Spacer(minLength: 0)
            VStack(spacing: 14) {
                if let p = problem ?? note {
                    Text(p).font(.footnote).foregroundStyle(Color.virtText).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("doors-problem")
                }
                if busy { ProgressView().tint(.virtGold).accessibilityIdentifier("doors-busy") }
                if showsEmail {
                    // the two ways to sign in, one shape: Apple's own button first, untouched but for its corners
                    appleButton.clipShape(RoundedRectangle(cornerRadius: 8))
                    emailButton
                } else {
                    appleButton
                }
                if let tryIt {
                    Button(action: tryIt) {
                        Text(tryLabel).font(.system(size: 19, weight: .medium)).frame(maxWidth: .infinity).frame(height: showsEmail ? 44 : 52)
                            .contentShape(Rectangle())
                    }
                    .foregroundStyle(.white)
                    // with two sign-in pills above it, the way in without an account is plain words, so the screen
                    // has two buttons and a link, not three boxes; with Apple alone it's the outlined button as before
                    .background(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(showsEmail ? 0 : 0.35), lineWidth: 1))
                    .disabled(busy)
                    .accessibilityIdentifier("try-workout")
                }
                Text("For ages 13 and up. [Terms](https://virtstrength.com/terms) · [Privacy](https://virtstrength.com/privacy)")
                    .font(.footnote).foregroundStyle(.white.opacity(0.55)).tint(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
                    // wraps instead of being cut with very large text (the screen scrolls then)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("first-small-print")
            }
            .frame(maxWidth: 420)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity)
    }

    /// The second pill (Dec 31, 2026): the same height, width and corners as Sign in with Apple above it, on the
    /// brand's dark surface with cream words, so Apple's white button stays the first and brightest thing to tap.
    /// One button for signing in and signing up: the flow works out which.
    private var emailButton: some View {
        Button {
            problem = nil
            step = .email
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "envelope.fill").font(.system(size: 16, weight: .medium))
                Text("Continue with email").font(.system(size: 19, weight: .medium))
            }
            .frame(maxWidth: .infinity).frame(height: 52)
            .contentShape(Rectangle())
        }
        .foregroundStyle(Color.virtText)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.virtSurface2))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.18), lineWidth: 1))
        .disabled(busy)
        .accessibilityIdentifier("email-sign-in")
    }

    /// The email flow is over: signed in (the session is kept already), back, or back with something to say.
    private func emailEnded(_ how: EmailFlow.End) {
        switch how {
        case .signedIn:
            opened(.friend)
        case .back:
            step = .welcome
        case .notOffered:
            emailOffered = false
            step = .welcome
            problem = EmailSignIn.notOfferedNote
        case .tooYoung:
            step = .welcome
            problem = EmailSignIn.tooYoungNote
        }
    }

    /// What can follow the first screen: a new person's name, or (Tyler's phone only) linking his studio.
    private var steps: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image("VirtMark").resizable().scaledToFit().frame(width: 76, height: 76)
                    .padding(.top, 36)
                    .accessibilityHidden(true)
                switch step {
                case .welcome, .email: EmptyView()
                case .name: name
                case .notLinked(let code): notLinked(code)
                }
                if let p = problem {
                    Text(p).font(.footnote).foregroundStyle(Color.virtText).multilineTextAlignment(.center)
                        .accessibilityIdentifier("doors-problem")
                }
                if busy { ProgressView().tint(.virtGold).accessibilityIdentifier("doors-busy") }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var appleButton: some View {
        SignInWithAppleButton(.signIn) { r in
            r.requestedScopes = [.fullName]
        } onCompletion: { result in
            switch result {
            case .success(let a):
                guard let c = a.credential as? ASAuthorizationAppleIDCredential,
                      let t = c.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else {
                    problem = "Couldn't sign in with Apple. Try again."
                    return
                }
                typedName = c.fullName?.givenName ?? ""
                // the account's mark for what Virt keeps on this phone for it (VirtCore's RouteOwner.appleMark: a
                // salted hash of Apple's user identifier, never a token), kept on the session it makes
                appleMark = RouteOwner.appleMark(user: c.user)
                send(token: t, name: typedName, askOwner: true)
            case .failure(let e):
                if (e as? ASAuthorizationError)?.code == .canceled { return }
                problem = "Couldn't sign in with Apple. Try again."
            }
        }
        .signInWithAppleButtonStyle(.white)
        .frame(height: 52)
        .disabled(busy)
        .accessibilityIdentifier("apple-sign-in")
    }

    private var name: some View {
        StepCard(title: "What should we call you?", text: "Your first name or a nickname. Friends you add see it; your training stays yours.") {
            TextField("Name", text: $typedName)
                .textContentType(.givenName)
                .submitLabel(.continue)
                .padding(12)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(.white)
                .accessibilityIdentifier("name-field")
                .onSubmit(sendName)
            Button(action: sendName) {
                Text("Continue").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent).tint(.virtGold).foregroundStyle(Color.virtOnGold)
            .disabled(busy || FriendSignIn.cleanName(typedName) == nil)
            .accessibilityIdentifier("name-continue")
            back
        }
    }

    /// Only on Tyler's phone: an Apple ID that isn't linked to his Training yet. It's never turned into a separate
    /// account without asking. He links it once in the studio on the web (the studio's sign-in is no longer in Virt).
    private func notLinked(_ code: String) -> some View {
        StepCard(title: "Link your Apple ID first",
                 text: "This Apple ID isn't linked to your Training yet. In the studio on the web, open Training, You, Settings, Sign in from Virt, and enter the code \(code). Then come back and try again.") {
            Button {
                guard let t = pendingToken else { step = .welcome; return }
                send(token: t, name: typedName, askOwner: true)
            } label: {
                Text("Try again").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent).tint(.virtGold).foregroundStyle(Color.virtOnGold)
            .disabled(busy)
            .accessibilityIdentifier("link-retry")
            Button {
                guard let t = pendingToken else { step = .welcome; return }
                send(token: t, name: typedName, askOwner: false)
            } label: { Text("Use a separate Virt account instead").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6) }
                .buttonStyle(.bordered).tint(.white)
                .disabled(busy)
                .accessibilityIdentifier("as-friend")
            back
        }
    }

    private var back: some View {
        Button("Back") { problem = nil; pendingToken = nil; step = .welcome }
            .foregroundStyle(.white.opacity(0.75))
            .disabled(busy)
            .accessibilityIdentifier("doors-back")
    }

    private func sendName() {
        guard let t = pendingToken, let n = FriendSignIn.cleanName(typedName) else { return }
        send(token: t, name: n, askOwner: false)
    }

    /// The owner path first (`askOwner`), then the person's own Virt account: on Virt's own path, or on the old one
    /// when the server doesn't have Virt's accounts (VirtCore's `AccountPlan.signInPath`; asked fresh here, and with
    /// no answer, the last answer Virt had).
    private func send(token: String, name: String, askOwner: Bool) {
        busy = true
        problem = nil
        Task {
            if askOwner {
                let answer = await FriendAPI.ownerSignIn(identityToken: token)
                var session: FriendSession?
                var code: String?
                if case .owner(var s) = answer { s.accountMark = s.accountMark ?? appleMark; session = s }
                if case .notLinked(let c) = answer { code = c }
                switch Door.ownerStep(owner: session != nil, notLinked: code != nil, studioUsed: studioUsed,
                                      ownerOpened: DoorStore.ownerOpened) {
                case .open:
                    if let session { FriendKeeper.signedIn(session) }
                    DoorStore.ownerOpened = true
                    busy = false
                    pendingToken = nil
                    return opened(.friend)
                case .link:
                    busy = false
                    pendingToken = token
                    step = .notLinked(code ?? "")
                    return
                case .sayUnreachable:
                    // his phone, and his Training didn't answer: say so; never open a friend's account by accident
                    busy = false
                    problem = "Couldn't reach your account just now. Check the connection and try again."
                    return
                case .goOnAsFriend:
                    break
                }
            }
            // the first screen says 13 and up, and signing in confirms it
            let fresh = await FriendAPI.server()
            let path = AccountPlan.signInPath(server: AccountsMemory.remember(fresh))
            let r = await FriendAPI.signIn(identityToken: token, name: name, over13: true, path: path)
            busy = false
            switch r {
            case .signedIn(var s):
                // the server's account id when it named it (RouteOwner.marked), else the Apple ID's
                s.accountMark = s.accountMark ?? appleMark
                FriendKeeper.signedIn(s)
                pendingToken = nil
                opened(.friend)
            case .needsName:
                pendingToken = token
                step = .name
                if FriendSignIn.cleanName(name) != nil { problem = "Pick a name of at least two characters." }
            case .tooYoung:
                pendingToken = nil
                step = .welcome
                problem = "Virt is for 13 and up. Nothing was saved."
            case .signedOut:
                problem = "That sign-in didn't go through. Try again."
                pendingToken = nil
                step = .welcome
            case .failed(let why):
                problem = why
            }
        }
    }
}

private struct StepCard<Content: View>: View {
    let title: String
    let text: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(.title2.weight(.bold)).foregroundStyle(.white).multilineTextAlignment(.center)
            Text(text).font(.subheadline).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 4)
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
    }
}
