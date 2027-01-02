import Security
import SwiftUI
import UIKit
import VirtCore
import UserNotifications
import WebKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = AlertPresenter.shared
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest-reset") {
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
            for k in [Reminders.Key.enabled, Reminders.Key.movedTo, SoundBoard.Key.enabled, SoundBoard.Key.style, SharedStore.localKey,
                      SharedStore.localFastingKey, TimerBoard.Snapshot.key, LiveWorkout.Memory.key, PendingLogs.key, PendingLink.key,
                      PushPlan.sentKey, KeptWork.key, EmailOffer.key, EmailNudge.key] {
                UserDefaults.standard.removeObject(forKey: k)
            }
            DoorStore.forget()
            FriendKeeper.clearAll()
            UserDefaults.standard.removeObject(forKey: AccountsServer.key)
            for k in [HostMove.doneKey, HostMove.triesKey, HostMove.missesKey, SessionItems.handedKey] { UserDefaults.standard.removeObject(forKey: k) }
            CookieKeeper.forget()
            // walk or run: the walk going and every route kept on this simulator
            WalkStore.delete()
            RouteStore.shared.forgetAll()
        }
        // the test build's doors: `-uitest-door-none` (the first screen), `-uitest-door-friend` (a friend signed in with
        // VIRT_FRIEND_TOKEN, a made-up old-path session in the old item, or VIRT_ACCOUNT_TOKEN, a made-up Virt session
        // in the new item), or Tyler's (every other test, as before doors)
        if ProcessInfo.processInfo.arguments.contains("-uitest") {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-uitest-door-none") {
                DoorStore.leave()  // asks, even if the simulator still has a studio cookie from another test
                // #732: the studio fallback shows only on a phone that used the studio; `-uitest-studio-used` is that phone
                DoorStore.studioUsed = args.contains("-uitest-studio-used")
                // his Apple ID has opened his Training here before: the studio's sign-in is never offered again
                DoorStore.ownerOpened = args.contains("-uitest-owner-opened")
            } else if args.contains("-uitest-door-friend") {
                DoorStore.choose(.friend)
                let env = ProcessInfo.processInfo.environment
                if let t = env["VIRT_FRIEND_TOKEN"] { FriendKeeper.old.save(FriendSession(token: t, name: "Sam")) }
                if let t = env["VIRT_ACCOUNT_TOKEN"] { FriendKeeper.signedIn(FriendSession(token: t, name: "Sam")) }
            } else {
                DoorStore.choose(.tyler)
                // every other test is Tyler's studio door as before; `-uitest-apple-not-asked` is his phone from
                // before Apple sign-in, which gets the first screen once
                DoorStore.appleAsked = !args.contains("-uitest-apple-not-asked")
            }
        }
        #endif
        // what a lock-screen press reads stays readable with the phone locked (moved now if an older copy wasn't)
        LockedRead.moveIfNeeded()
        Engine.shared.launched()
        #if DEBUG
        // the test build: VIRT_TEST_PUSH_TAP (a push's payload, JSON) stands in for a tapped Friends push, through the
        // same code as a real tap: at once (a cold launch, before the shell is up), or after VIRT_TEST_PUSH_AFTER seconds
        // (Virt running, the page up). The simulator's unsigned build gets no real push.
        let env = ProcessInfo.processInfo.environment
        if ProcessInfo.processInfo.arguments.contains("-uitest"), let json = env["VIRT_TEST_PUSH_TAP"],
           let info = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] {
            let aps = info["aps"] as? [String: Any]
            let tap = { AlertPresenter.shared.tapped(userInfo: info, thread: aps?["thread-id"] as? String ?? "", remote: true) }
            if let s = env["VIRT_TEST_PUSH_AFTER"].flatMap(Double.init), s > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + s) { tap() }
            } else {
                tap()
            }
        }
        #endif
        return true
    }

    /// Friends' push (docs/push-2026-12.md): iOS gave the device token; PushHub sends it with the page's session.
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushHub.shared.tokenArrived(deviceToken)
    }

    /// iOS couldn't register (an unsigned build has no aps-environment, say): the page hears `pushAllowed: false`.
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushHub.shared.registrationFailed()
    }

    /// The phone was unlocked: anything Virt couldn't read while it was locked (iOS started Virt for a press before
    /// the first unlock, say) is read now, and moved so it can be read locked next time.
    func applicationProtectedDataDidBecomeAvailable(_ application: UIApplication) {
        LockedRead.moveIfNeeded()
        Engine.shared.protectedDataAvailable()
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: "Default", sessionRole: session.role)
        c.delegateClass = SceneDelegate.self
        return c
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var shell: ShellController?
    /// The intro and the app switcher's cover (Cover.swift): its window covers this one from the first frame, until
    /// the intro has played into Training. Virt has no lock: nothing here asks for Face ID or the passcode.
    private let cover = AppCover()

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        // a friend's link that opened Virt (a cold launch): held before Training starts, so the page gets it after its
        // first message, and a signed-out phone's first screen says what it's for
        // the website's Open app (VirtCore's OpenLink) needs nothing here: Virt is opening to where it always does
        for a in options.userActivities { if let path = Self.friendPath(a) { LinkInbox.hold(path) } }
        var openedByLink = options.userActivities.contains { Self.isOpenLink($0) }
        #if DEBUG
        // the test build: VIRT_TEST_LINK stands in for iOS opening Virt with that link (the simulator's unsigned build
        // has no Associated Domains): at once, or after VIRT_TEST_LINK_AFTER seconds with Virt running (a warm launch),
        // through the same calls as the real thing
        let env = ProcessInfo.processInfo.environment
        if ProcessInfo.processInfo.arguments.contains("-uitest"), let s = env["VIRT_TEST_LINK"], let u = URL(string: s) {
            let a = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
            a.webpageURL = u
            if let after = env["VIRT_TEST_LINK_AFTER"].flatMap(Double.init), after > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in self?.scene(scene, continue: a) }
            } else {
                if let path = Self.friendPath(a) { LinkInbox.hold(path) }
                openedByLink = openedByLink || Self.isOpenLink(a)
            }
        }
        #endif
        let w = UIWindow(windowScene: ws)
        let s = ShellController()
        w.rootViewController = s
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest-widgets") {
            w.rootViewController = UIHostingController(rootView: WidgetGallery())
        }
        // made-up routes on the maps and the pictures, for the Mac run's screenshots
        if ProcessInfo.processInfo.arguments.contains("-uitest-routes") {
            w.rootViewController = UIHostingController(rootView: RouteGallery())
        }
        // the sign-in screens, one still state per launch (VIRT_SIGNIN_PAGE), for the Mac run's screenshots
        if ProcessInfo.processInfo.arguments.contains("-uitest-signin") {
            w.rootViewController = UIHostingController(rootView: SignInGallery(page: ProcessInfo.processInfo.environment["VIRT_SIGNIN_PAGE"] ?? "first"))
        }
        #endif
        w.tintColor = .virtGold
        w.makeKeyAndVisible()
        window = w
        shell = s
        cover.attach(to: ws, over: w)
        if openedByLink { DispatchQueue.main.async { s.openedFromWebsite() } }
        // opened from a widget, a link or a quick action
        if let url = options.urlContexts.first?.url { open(url) }
        if let item = options.shortcutItem, let link = AppLink.quickAction(item.type) { DispatchQueue.main.async { self.go(link) } }
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        if let url = contexts.first?.url { open(url) }
    }

    /// A friend's link while Virt is running (a warm launch): held, and handed to the page now if it can take it.
    /// The website's Open app only brings Virt forward: to Training, or the first screen.
    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        if Self.isOpenLink(userActivity) {
            shell?.openedFromWebsite()
            return
        }
        guard let path = Self.friendPath(userActivity) else { return }
        if let shell { shell.linkArrived(path) } else { LinkInbox.hold(path) }
    }

    /// A universal link's path, if it's a friend's (VirtCore's FriendLink: https on app.virtstrength.com or
    /// virtstrength.com, /f/ and a code, and an optional s). Anything else is ignored.
    private static func friendPath(_ a: NSUserActivity) -> String? {
        guard a.activityType == NSUserActivityTypeBrowsingWeb, let url = a.webpageURL else { return nil }
        return FriendLink.path(from: url)
    }

    /// The website's Open app link (VirtCore's OpenLink: https on the same two hosts, /open). Nothing in it is read.
    private static func isOpenLink(_ a: NSUserActivity) -> Bool {
        a.activityType == NSUserActivityTypeBrowsingWeb && OpenLink.matches(a.webpageURL)
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        guard let link = AppLink.quickAction(shortcutItem.type) else { return completionHandler(false) }
        go(link)
        completionHandler(true)
    }

    private func open(_ url: URL) {
        guard let link = AppLink.parse(url) else { return }
        DispatchQueue.main.async { self.go(link) }
    }

    /// Virt's own links: the widgets (today), Start my workout, a rest, and the settings sheet.
    private func go(_ link: AppLink) {
        switch link {
        case .today: Engine.shared.openToday()
        case .start: Engine.shared.startToday()
        case .rest(let s): Engine.shared.startRest(seconds: s)
        case .settings: shell?.showSettings()
        }
    }

    func sceneWillEnterForeground(_ scene: UIScene) { cover.willEnterForeground() }

    func sceneDidBecomeActive(_ scene: UIScene) {
        cover.didBecomeActive()
        Engine.shared.becameActive()
        // a newer set of Training's screens, if there is one (at most every 30 minutes, never during a workout);
        // it's used from the next launch
        BundleStore.shared.checkForUpdate(midWorkout: Engine.shared.liveWorkout(now: Date()))
    }

    func sceneWillResignActive(_ scene: UIScene) {
        cover.willResignActive()
        Engine.shared.willResignActive()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        cover.didEnterBackground()
        Engine.shared.didEnterBackground()
        shell?.cancelStartWatch()
    }
}

/// The studio's sign-in copy that builds before Dec 2026 kept in the Keychain (Cloudflare Access's session cookies).
/// Virt no longer saves or restores it (the studio's sign-in left Virt on Nov 23; only the test build opens that
/// door). It's still read: a copy on the phone marks Tyler's phone, so an unlinked Apple ID there is asked to link,
/// never made a friend's account (DoorStore.studioUsed, usedBefore). Signing out of the test door forgets it.
enum CookieKeeper {
    private static let service = "com.tyleralocke.virt.signin"
    private static let account = "session-cookies"
    private static let domains = ["tyleralocke.com", "cloudflareaccess.com"]

    /// A saved copy of the studio's sign-in is on this phone (DoorStore.usedBefore).
    static var hasCopy: Bool { !(read() ?? Data()).isEmpty }

    /// Signs the web view out of the studio and forgets the saved copy (the test door's sign out). Only the sign-in
    /// cookies: Training's own copy on this phone (workouts not sent yet) stays.
    static func signOut(of store: WKHTTPCookieStore, then done: @escaping () -> Void) {
        forget()
        store.getAllCookies { cookies in
            let group = DispatchGroup()
            for c in cookies where domains.contains(where: { c.domain == $0 || c.domain.hasSuffix("." + $0) }) {
                group.enter()
                store.delete(c) { group.leave() }
            }
            group.notify(queue: .main) { done() }
        }
    }

    /// The saved copy goes (the test build's reset, and the test door's sign out).
    static func forget() {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }

    private static func read() -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true]
        var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
}
