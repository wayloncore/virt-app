import AVFoundation
import AuthenticationServices
import SwiftUI
import UIKit
import VirtCore
import WebKit

/// The web view around Training: studio Training through Tyler's door, or app.virtstrength.com (or the bundle's copy
/// of it) through a friend's (Account.swift), with the `kinetic` bridge, the sign-in kept inside the app, pull to refresh, a plain offline screen
/// with Retry, and the status bar matched to the page. With no door yet, the first screen (DoorsView) asks.
final class ShellController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, PageCommands, PrefsPage,
                             FastingDoor, PushDoor {
    private var web: WKWebView!
    private let statusBack = UIView()
    private let refresher = UIRefreshControl()
    private var errorHost: UIHostingController<OfflineView>?
    private var splash: UIView?
    private var observers: [NSKeyValueObservation] = []
    private var barStyle: UIStatusBarStyle = .lightContent
    private var downloads: [WKDownload: URL] = [:]
    /// The test build's start page (VIRT_START_URL), instead of the door's.
    private let startOverride: URL?
    private let testHTML: String?
    /// The door in use; nil while the first screen asks.
    private(set) var door: Door? { didSet { routeOwnerChanged() } }
    /// The session the page was handed this launch (the friend's door only): a Virt session, or an old-path or owner
    /// one (VirtCore's `AccountPlan.pick`). An `exchange` later this launch keeps its Virt session for the next launch;
    /// the page keeps this one.
    private var friendSession: FriendSession? { didSet { routeOwnerChanged() } }
    private var doorsHost: UIHostingController<DoorsView>?
    /// The web view is bound to the app's domains (always, but for the test build's made-up offline page).
    private var bound = true
    /// Where Training starts for this door.
    /// Trying a workout with no account (the first screen's second button): the friends' door with no session, on
    /// the website's /try page. Never saved: the next launch shows the first screen again, and the page keeps the
    /// guest's workout on the phone.
    private var guest = false { didSet { routeOwnerChanged() } }
    /// For fasting (FastingDoor): a guest never has it.
    var isGuest: Bool { guest }
    /// For Friends' push (PushDoor, App/Push.swift): the session the page was handed on the friends' door, never a
    /// guest's (a guest has none) or the studio door's.
    var pushSession: FriendSession? { door == .friend && !guest ? friendSession : nil }
    /// Training's address now, for Friends' clearing (its `#friends`); nil while another page is up.
    var pageURL: URL? { onTraining ? web?.url : nil }
    private var startURL: URL {
        if let o = startOverride { return o }
        if bundled { return guest ? Navigation.bundledGuestHome : Navigation.bundledHome }
        return (guest ? Navigation.guestHome : door?.home) ?? Navigation.home
    }
    /// Bundled mode (tyleralocke#822): Training's screens are served from inside the app (BundleStore has a usable
    /// version) at virt-app://train/, for the friends' door, the owner's session and a guest. Otherwise everything
    /// here is exactly as before bundles: the website.
    private var bundled: Bool { bound && startOverride == nil && door == .friend && BundleStore.shared.bundled }
    /// The 8-second watch on a bundle version that has never started before (BundleCheck.startSeconds).
    private var startWatch: DispatchWorkItem?
    /// The 20-second watch for a real message from a version not yet proven (BundleCheck.healthySeconds, audit M5).
    private var healthWatch: DispatchWorkItem?
    /// The one-time hidden load of the old page (BundleMove.swift), while it runs.
    private var mover: OldPageMove?
    private let testing: Bool
    private var statusLine: UILabel?
    /// The saved copy has been tried once for the page that failed (OfflinePolicy).
    private var triedCache = false
    /// The offline screen has been skipped once for this page with a quiet second try (reset when a page shows).
    private var retriedQuietly = false
    /// The error that sent us to the saved copy: the real reason, shown on the offline screen in place of the
    /// saved-copy try's own "cancelled".
    private var firstError: Error?
    private var noSignal: UILabel?
    private var readyWork: DispatchWorkItem?
    /// The last load error, for the test build's status line.
    private var lastError = "none"
    /// For the test build's status line: pages the web view finished loading, and times WebKit's content process ended
    /// and Training was started again (so a stalled first load says where it stalled).
    private var loadsFinished = 0
    private var contentRestarts = 0
    /// Whether the page showing listens (VirtCore's PageListens): it has said something on the bridge since it was
    /// loaded for whoever is signed in now, so a friend's link held on the phone can go to it (VirtCore's LinkPlan). A
    /// change of door or session, or a load starting, stops it counting until the next page commits, so a link never
    /// goes to a page that's being replaced.
    private var listening = PageListens()
    /// The held link whose `kinetic:link` script is running, so a second message doesn't hand it over twice.
    private var linkInFlight: String?
    /// Virt's own scanner, while it's up (App/Scanner.swift).
    private weak var scanner: ScannerController?
    /// For the test build's status line: links handed to the page this launch, and the last scan's answer.
    private var linksSent = 0
    private var scanNote = "none"
    /// For the test build's status line: times the website's Open app brought Virt forward this launch.
    private var opensFromWebsite = 0
    /// Walk or run's live map over Training (App/WalkMap.swift), while it's up, and a kept route's full-screen map.
    private var walkHost: UIHostingController<WalkMapScreen>?
    private weak var routeHost: UIViewController?

    /// The question to the page about what isn't saved yet, while Virt waits for its answer (VirtCore's `UnsentAsk`).
    private var unsentAsk: (id: String, done: (Unsent?) -> Void)?
    /// The question on the screen before a sign-out or Delete account (`mayLeave`), and how its answer goes back.
    private weak var leaveAlert: UIAlertController?
    private var leaveAnswer: ((LeaveChoice) -> Void)?

    init() {
        let env = ProcessInfo.processInfo.environment
        #if DEBUG
        testing = ProcessInfo.processInfo.arguments.contains("-uitest")
        startOverride = env["VIRT_START_URL"].flatMap(URL.init(string:))
        testHTML = env["VIRT_TEST_HTML"]
        #else
        testing = false
        startOverride = nil
        testHTML = nil
        _ = env
        #endif
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var preferredStatusBarStyle: UIStatusBarStyle { barStyle }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .virtPage
        statusBack.backgroundColor = .virtPage

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()  // cookies (the studio's sign-in) persist between launches
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.applicationNameForUserAgent = "Virt/1.0"
        var bound = true
        #if DEBUG
        // the offline check's made-up start page (a .invalid host) isn't one of the studio's domains: that test loads it
        // unbound, with no bridge (WebKit allows the bridge only on bound domains)
        if ProcessInfo.processInfo.environment["VIRT_START_URL"] != nil { bound = false }
        #endif
        self.bound = bound
        if bound {
            let bridge = BridgeHandler()
            bridge.shell = self
            config.userContentController.add(bridge, name: "kinetic")  // the website looks for exactly this name
            // Virt's own: the friend's page says its "Sign out here" was tapped (FriendSignIn.signOutWatchScript)
            let account = AccountHandler()
            account.shell = self
            config.userContentController.add(account, name: "virtAccount")
        }
        // bound to the studio's domains (Info.plist WKAppBoundDomains): that's what lets Training's service worker
        // run in the app, so it keeps working with no signal. Other sites already open in Safari (Navigation).
        // The bundle's own scheme, virt-app: (Info.plist lists it in WKAppBoundDomains as "virt-app:", which is how
        // WebKit takes a scheme as app-bound), so virt-app://train/ loads in this same bound web view, with the
        // bridge and the scripts below, and its fetch() calls go to https://app.virtstrength.com with CORS.
        // The same scheme serves walk or run's route pictures at virt-app://route/ (App/Routes.swift), to Training's page
        // only, the signed-in account's routes only.
        let scheme = BundleSchemeHandler()
        scheme.shell = self
        config.setURLSchemeHandler(scheme, forURLScheme: Navigation.bundleScheme)
        config.limitsNavigationsToAppBoundDomains = bound

        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.isOpaque = false
        web.backgroundColor = .virtPage
        web.scrollView.backgroundColor = .virtPage
        // the page (viewport-fit=cover) pads for the home indicator itself; the web view starts below the status bar
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.accessibilityIdentifier = "studio"

        refresher.tintColor = .virtGold
        refresher.addTarget(self, action: #selector(pulled), for: .valueChanged)
        web.scrollView.refreshControl = refresher

        for v in [statusBack, web!] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        NSLayoutConstraint.activate([
            statusBack.topAnchor.constraint(equalTo: view.topAnchor),
            statusBack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusBack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            statusBack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            web.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        // the status bar takes the page's color (its theme color, or the color behind the page)
        observers.append(web.observe(\.themeColor, options: [.new]) { [weak self] _, _ in self?.matchStatusBar() })
        observers.append(web.observe(\.url, options: [.new]) { [weak self] _, _ in
            self?.updateStatusLine()
            // the page moved to Friends (its #friends) with Virt in front: Friends' delivered notifications go
            PushHub.shared.pageMoved()
        })

        showSplash()
        Engine.shared.page = self
        PrefsHub.shared.page = self
        FastingHub.shared.doors = self
        PushHub.shared.doors = self
        if testing { addTestStatus() }
        pickDoor()
    }

    private func loadStart() {
        guard let door else { return }
        triedCache = false  // a fresh start: nothing left over from the door before
        firstError = nil
        if let html = testHTML, !bundled {
            let base = door == .friend ? Navigation.friendHome : URL(string: "https://studio.tyleralocke.com/virt-bridge-test")!
            web.loadHTMLString(html, baseURL: base)
        } else {
            web.load(URLRequest(url: startURL))
        }
    }

    // MARK: - The doors (Account.swift)

    /// At launch: the saved door, or the first screen. A phone still on the studio's Cloudflare sign-in (Tyler's, from
    /// before Apple sign-in) gets the first screen once, so his Apple ID opens his Training (Door.atLaunch, #732).
    private func pickDoor() {
        clearLeftoversIfSignedOut()
        if let saved = DoorStore.saved { return launchDoor(saved: saved, usedBefore: true) }
        DoorStore.usedBefore(cookies: web.configuration.websiteDataStore.httpCookieStore) { [weak self] used in
            self?.launchDoor(saved: nil, usedBefore: used)
        }
    }

    /// At launch with no door saved (signed out, on this build or an older one, whose sign-out clears only the old item
    /// and the door; or a reinstall), both Keychain items go and a Virt session found there is ended on the server
    /// (best-effort), so nothing usable is left behind (VirtCore's `AccountPlan.clearsLeftoversAtLaunch`). Never with a
    /// door saved (someone is signed in), and never before the phone's first unlock, when neither can be read.
    private func clearLeftoversIfSignedOut() {
        guard AccountPlan.clearsLeftoversAtLaunch(savedDoor: DoorStore.saved,
                                                  protectedDataAvailable: UIApplication.shared.isProtectedDataAvailable) else { return }
        let held = FriendKeeper.load()
        FriendKeeper.clearAll()
        if let v = held.virt { Task { await FriendAPI.signOut(v) } }
        // and fasting's: an older build's sign-out leaves its notifications and the widget's copy, and a reinstall keeps
        // the copy (the keychain outlives the app); nobody is signed in now
        FastingHub.shared.clear()
    }

    private func launchDoor(saved: String?, usedBefore: Bool) {
        let plain = Door.resolve(saved: saved, usedBefore: usedBefore)
        let d = Door.atLaunch(saved: saved, usedBefore: usedBefore, appleAsked: DoorStore.appleAsked, studioAllowed: testing)
        if plain == .tyler && d == nil {
            DoorStore.appleAsked = true
            DoorStore.studioUsed = true  // this is Tyler's phone: an unlinked Apple ID is asked to link, never made a friend
            return openDoor(nil, note: "Sign in with Apple to open Virt.")
        }
        if saved == nil, d == .tyler { DoorStore.choose(.tyler) }
        openDoor(d)
    }

    /// Opens Training through a door, or the first screen (nil).
    private func openDoor(_ d: Door?, note: String? = nil) {
        // the page showing (a guest's workout, say) was loaded for someone else: it no longer takes a held link
        listening.doorChanged()
        guest = false
        friendSession = nil
        if d == .friend {
            // a Virt item an older build has made someone else's goes first (VirtCore's AccountPlan.dropsVirt)
            dropVirtIfNotTheirs()
            // the session the page gets (AccountPlan.launchPick): with no signal or a workout going, the one it had last
            // time, so it opens on its own copy; otherwise Virt's own, or the old one (Tyler's owner session, a server
            // without Virt's accounts, or not swapped yet); none usable in either item: sign in again
            let (old, virt) = Self.usableSessions()
            let use = AccountPlan.launchPick(virt: virt != nil, old: old != nil, oldIsOwner: old?.isOwner == true,
                                             server: AccountsMemory.last, lastHanded: HandedMemory.last,
                                             online: BundleStore.shared.online, busy: trainingBusy(atLaunch: true))
            switch use {
            case .virt: friendSession = virt
            case .old: friendSession = old
            case .neither:
                // the sign-in ran out while Virt was closed: no page to ask, so what it kept stays for the next sign-in
                let held = FriendKeeper.load()
                KeptMemory.keep([held.virt, held.old].compactMap { $0 })
                FriendKeeper.clearAll()
                DoorStore.leave()
                return openDoor(nil, note: AccountPlan.Leave.ranOutKeeping.note)
            }
            HandedMemory.last = use
        }
        door = d
        if d == .tyler { DoorStore.studioUsed = true }
        installScripts()
        // Friends' push: registered if iOS allows it, and the token goes with this session (App/Push.swift)
        PushHub.shared.doorChanged()
        guard d != nil else { return showDoors(note: note) }
        hideDoors()
        startTraining()
        if d == .friend { checkFriend() }
        updateStatusLine()
    }

    /// Both Keychain items' sessions that can still be used (a Virt item holding anything else counts as empty).
    private static func usableSessions() -> (old: FriendSession?, virt: FriendSession?) {
        let now = Date()
        let held = FriendKeeper.load()
        return (held.old.flatMap { $0.usable(now: now) ? $0 : nil }, held.virt.flatMap { $0.usable(now: now) ? $0 : nil })
    }

    /// The Virt item, when an older build has written another session into the old item since it was kept
    /// (VirtCore's `AccountPlan.dropsVirt`): it goes, and is ended on the server (best-effort).
    private func dropVirtIfNotTheirs() {
        let held = FriendKeeper.load()
        guard AccountPlan.dropsVirt(virt: held.virt, old: held.old), let v = held.virt else { return }
        FriendKeeper.virt.clear()
        Task { await FriendAPI.signOut(v) }
    }

    /// A workout or a walk is going (or, at launch, was when Virt last ran): nothing about the account is swapped,
    /// switched or asked again then.
    private func trainingBusy(atLaunch: Bool) -> Bool {
        let now = Date()
        return (atLaunch ? Engine.shared.liveAtLaunch(now: now) : Engine.shared.liveWorkout(now: now)) || Engine.shared.walk?.active == true
    }

    /// Opens Training. On a phone signed in on the friends' door, the old address (train.time2play.live) is first
    /// loaded once where nobody sees it, to send a workout or walk a page there may have saved on the phone (VirtCore's
    /// `HostMove`, build 120: neither the bundle's page nor app.virtstrength.com can see that storage). Only when
    /// WebKit keeps something for that address here (none: done for good). With no signal, or a workout or walk going,
    /// that waits for a later launch, and Training opens now.
    private func startTraining() {
        guard !guest, !testing, let s = friendSession, !OldPageMove.done else { return loadStart() }
        let busy = trainingBusy(atLaunch: true)
        let data = web.configuration.websiteDataStore
        data.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { [weak self] records in
            guard let self else { return }
            // someone left (or the page moved to another session) meanwhile: whatever did that loads what's next
            guard self.door == .friend, self.friendSession == s else { return }
            let hasOld = records.contains { HostMove.isOldRecord(displayName: $0.displayName) }
            switch HostMove.step(done: OldPageMove.done, hasSession: true, guest: self.guest, online: BundleStore.shared.online,
                                 busy: busy, hasOldData: hasOld) {
            case .go, .later:
                self.loadStart()
            case .doneAndGo:
                OldPageMove.done = true
                self.loadStart()
            case .run:
                let move = OldPageMove()
                self.mover = move
                move.run(session: s, behind: self.view) { [weak self] in
                    guard let self else { return }
                    self.mover = nil
                    if self.door == .friend, self.friendSession == s { self.loadStart() }
                }
            }
        }
    }

    /// "Try a workout": the guest page, with no sign-in and nothing handed over.
    private func openGuest() {
        listening.doorChanged()
        friendSession = nil
        guest = true
        // a guest has no account: no fasting notifications or widget (the guest's own page never sets them up)
        FastingHub.shared.clear()
        door = .friend
        installScripts()
        // a guest has no push (PushPlan.tellsPage): the page's pushAllowed is left out
        PushHub.shared.doorChanged()
        hideDoors()
        loadStart()
        updateStatusLine()
    }

    /// The guest page's "Sign in with Apple" (its `signIn` message): Virt's own first screen, over the workout,
    /// with the way back to it. Signing in opens their Training, where the page keeps the workout they just did.
    func guestWantsSignIn() {
        guard guest, doorsHost == nil else { return }
        showDoors(note: "Sign in to keep your workout, your plan and your history.")
    }

    /// The scripts each page gets before its own run: Virt's start hint, and on a friend's door the session handed
    /// to app.virtstrength.com (and the bundle's page) and the watch for its "Sign out here".
    /// The settings the start script carries now, and whether a change is waiting for a load to finish.
    private var installedPrefs: AppPrefs?
    private var prefsStale = false

    private func installScripts() {
        guard bound else { return }
        let ucc = web.configuration.userContentController
        ucc.removeAllUserScripts()
        // with Virt's settings for the You tab (kineticApp.prefs); installed again whenever one changes, so every load
        // starts with the current values
        let prefs = PrefsHub.shared.current
        installedPrefs = prefs
        prefsStale = false
        // with `links` on every load, and `scan` when this phone can scan a friend's code (App/Scanner.swift), never on
        // a guest's page (VirtCore's ScanPlan.tellsPage: a guest's scanCode is ignored)
        // and `push` on the friends' door, never a guest's page or the studio door's (VirtCore's PushPlan.tellsPage)
        ucc.addUserScript(WKUserScript(source: PageStart.script(build: BundleStore.shared.build, prefs: prefs,
                                                                         scan: ScanPlan.tellsPage(canScan: ScanSupport.canScan, guest: guest),
                                                                         push: PushPlan.tellsPage(door: door, guest: guest),
                                                                         sendMap: RouteShare.tellsPage(door: door, guest: guest),
                                                                         together: WalkTogether.tellsPage(door: door, guest: guest)),
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let bundled = self.bundled
        // bundled: the page is told where its API is, and the session goes to the bundle's own page as well
        if bundled { ucc.addUserScript(WKUserScript(source: PageStart.apiBaseScript, injectionTime: .atDocumentStart, forMainFrameOnly: true)) }
        if door == .friend, let s = friendSession, let handover = FriendSignIn.handoverScript(token: s.token, bundled: bundled) {
            ucc.addUserScript(WKUserScript(source: handover, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            ucc.addUserScript(WKUserScript(source: FriendSignIn.signOutWatch(bundled: bundled), injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
    }

    /// After Training has opened on a friend's door (never in the test build, whose session is made up): asks the
    /// server whether it has Virt's own accounts, then does what VirtCore's `AccountPlan` says with the answer: checks
    /// the session where it lives (a Virt 401 tries the old session before anyone is signed out), swaps an old session
    /// for a Virt one once and moves the page to it while online (never with a workout or walk going), moves the page to
    /// a Virt session already kept, or, on a server without Virt's accounts, goes back to the old session. No answer
    /// changes nothing, and nobody is signed out for an outage or a server that was rolled back.
    private func checkFriend() {
        if testing { return }
        guard let s = friendSession else { return }
        let busyAtLaunch = trainingBusy(atLaunch: true)
        Task { @MainActor in
            let server = await FriendAPI.server()
            AccountsMemory.remember(server)
            guard self.door == .friend, self.friendSession == s else { return }
            let (old, virt) = Self.usableSessions()
            let step = AccountPlan.afterProbe(using: s.isVirt ? .virt : .old, oldIsOwner: s.isOwner, hasVirt: virt != nil,
                                              hasOld: old != nil, server: server, busy: busyAtLaunch)
            switch step {
            case .nothing:
                return
            case .check:
                await self.check(s)
            case .useOld:
                if let old, AccountPlan.movesPageNow(to: .old, busyNow: self.trainingBusy(atLaunch: false)) { self.useSession(old, from: s) }
            case .useVirt:
                // a workout started while the server was answering isn't reloaded: the next launch moves it
                if let virt, AccountPlan.movesPageNow(to: .virt, busyNow: self.trainingBusy(atLaunch: false)) { self.useSession(virt, from: s) }
            case .exchange:
                let answer = await self.swapSession(s)
                let theirs = AccountPlan.stillTheirs(doorIsFriend: self.door == .friend, oldNow: FriendKeeper.old.load(), swappedFrom: s)
                switch AccountPlan.afterLaunchSwap(answer, stillTheirs: theirs, busy: self.trainingBusy(atLaunch: false)) {
                case .useNow(let v):
                    // kept with its mark of the old session (the old item stays as it is), and the page moves to it now,
                    // while online, so its own copy on the phone is for this session from here on
                    if FriendKeeper.keepSwapped(v, from: s) { self.useSession(v, from: s) }
                case .keepForNext(let v):
                    FriendKeeper.keepSwapped(v, from: s)
                case .discard(let v):
                    // the person left while it was asked: never kept, and ended on the server
                    await FriendAPI.signOut(v)
                case .signInAgain:
                    await self.signInRanOut(.signInAgain)
                case .nothing:
                    break
                }
            }
        }
    }

    /// `me` on the session's own path. A Virt session the server says is gone tries the old session on the old path
    /// before anyone is signed out (VirtCore's `AccountPlan.afterCheck`, `afterOldCheck`).
    private func check(_ s: FriendSession) async {
        let (answer, body) = await FriendAPI.me(s)
        guard door == .friend, friendSession == s else { return }
        let (old, _) = Self.usableSessions()
        switch AccountPlan.afterCheck(using: s.isVirt ? .virt : .old, answer: answer, hasOld: old != nil, oldIsOwner: old?.isOwner == true) {
        case .fine:
            // the account is known: its mark from the server's id, kept on the session, and its routes moved under it;
            // and how it can be signed in to, when the server says (Settings' Sign-in methods)
            let known = RouteOwner.marked(s, answer: body).withMethods(EmailLink.methods(in: body))
            if known != s, (s.isVirt ? FriendKeeper.virt : FriendKeeper.old).save(known) {
                friendSession = known
            }
            return
        case .ranOut:
            await signInRanOut(.ranOut)
        case .tryOld, .dropVirtUseOld:
            guard let old else { return await signInRanOut(.ranOut) }
            let oldAnswer = await FriendAPI.check(old)
            guard door == .friend, friendSession == s else { return }
            if AccountPlan.afterOldCheck(oldAnswer) == .ranOut { return await signInRanOut(.ranOut) }
            // the Virt session is gone for sure: its item goes, the page moves to the old one, and a later launch swaps
            // it again
            FriendKeeper.virt.clear()
            if AccountPlan.movesPageNow(to: .old, busyNow: trainingBusy(atLaunch: false)) { useSession(old, from: s) }
        }
    }

    /// The exchange in flight, if any: one at a time (a second swap of the same old session would end the first's Virt
    /// session), so a second ask for the same session waits for the first's answer.
    private var swapping: (token: String, task: Task<(Int, Data), Never>)?

    private func swapSession(_ s: FriendSession) async -> AccountPlan.ExchangeAnswer {
        let task: Task<(Int, Data), Never>
        if let f = swapping, f.token == s.token {
            task = f.task
        } else {
            task = Task { await FriendAPI.exchange(s) }
            swapping = (s.token, task)
        }
        let (status, data) = await task.value
        if swapping?.token == s.token { swapping = nil }
        return AccountPlan.readExchange(status: status, body: data)
    }

    /// The page moves to another session now (VirtCore's `AccountPlan`: a swap that just finished, a Virt session the
    /// server now takes, the old session after a Virt 401, or the old one on a server without Virt's accounts): the
    /// scripts carry it from the next load, and the page loads again where it is. Its own storage (a workout going,
    /// what it hasn't sent) is kept across the reload. Only while `was` is still the page's session.
    private func useSession(_ next: FriendSession, from was: FriendSession) {
        guard door == .friend, !guest, friendSession == was else { return }
        friendSession = next
        HandedMemory.last = next.isVirt ? AccountPlan.Use.virt : AccountPlan.Use.old
        installScripts()
        // the push token goes with the new session (its mark is new)
        PushHub.shared.doorChanged()
        web.stopLoading()
        // where it is once it has shown something; from the start while its first load is still going (a reload then
        // would load the empty starting document, with no session) or on about:blank (VirtCore's AccountPlan.pageLoad)
        switch AccountPlan.pageLoad(hasCommittedPage: web.backForwardList.currentItem != nil, scheme: web.url?.scheme) {
        case .startOver: loadStart()
        case .reload: web.reload()
        }
        updateStatusLine()
    }

    /// Leaves the door in use and shows the first screen: a sign-out (Virt's settings, the friend's page signing out),
    /// a session that ran out, a deleted account, or the server asking for Sign in with Apple again (VirtCore's
    /// `AccountPlan.Leave` says what each does). The next person sees nothing of the last one's: the widgets,
    /// reminders and Siri's "today" start fresh, every session on this phone and the page's data here are gone, and
    /// Tyler's studio sign-in is gone (Training's own copy on the phone stays, so nothing he hasn't sent is lost).
    /// Only when the same person is asked to sign in again do the page's data and their day stay (a workout it
    /// hasn't sent yet goes with the next sign-in); a sign-in that ran out with something unsent keeps the page's data
    /// alone (`ranOutKeeping`). Nothing is asked here: `mayLeave` and `signInRanOut` come first.
    func leaveDoor(why: AccountPlan.Leave = .signOut) {
        // a hidden load of the old page stops first, so it can't keep the session or set its cookie again after the wipe
        mover?.cancel()
        mover = nil
        dropLeaveAlert()
        let was = door
        let session = friendSession
        // his Apple ID opened his Training on this phone (builds before this one didn't note it): remember, so the
        // first screen never offers the studio's sign-in again
        if session?.owner == true { DoorStore.ownerOpened = true }
        let wasBundled = bundled
        cancelStartWatch()
        door = nil
        friendSession = nil
        listening.doorChanged()
        // a friend's link held for the person leaving goes too (VirtCore's LinkPlan.forgetsHeld): the next person to
        // sign in never gets it, and the first screen doesn't ask them to sign in for it
        if LinkPlan.forgetsHeld(after: why) { LinkInbox.forget() }
        DoorStore.leave()
        installScripts()
        if !why.asksSamePerson { Engine.shared.startFresh(keepingWork: why.keepsPageData) }
        if !why.keepsPageData { KeptMemory.forget() }
        // fasting's notifications, pending and delivered, and the Fasting widget's copy (VirtCore's AccountPlan.Leave)
        if why.clearsFasting { FastingHub.shared.clear() }
        if presentedViewController != nil { dismiss(animated: true) }
        web.stopLoading()
        let data = web.configuration.websiteDataStore
        switch was {
        case .friend?:
            // both Keychain items go (the old session too: the server keeps it valid, so the phone drops it), and on a
            // sign-out or after a delete each session is ended on the server as well, best-effort
            let held = FriendKeeper.load()
            FriendKeeper.forget(why.forgets)
            HandedMemory.last = nil
            var tokens = Set<String>()
            let each = why.signsOutOnServer ? [held.virt, held.old, session].compactMap { $0 }.filter { tokens.insert($0.token).inserted } : []
            // Friends' push: a POST on its way is cancelled and the token deleted on the server with the leaving session,
            // in the background (VirtCore's PushPlan.deletesToken and tokensToDelete: a sign-out, a delete, a session that
            // ran out; best effort, a few seconds at most), while the sign-out carries on at once. Then, on a sign-out or
            // after a delete, each session is ended on the server as well, best-effort, after that DELETE (it needs the
            // session)
            let deleting = PushHub.shared.leave(session, why: why)
            Task {
                await deleting?.value
                for s in each { await FriendAPI.signOut(s) }
            }
            if why.keepsPageData { break }
            removePageData {}
            // and the page clears its own, in case the record goes by a name we didn't expect
            if wasBundled, Navigation.isBundled(web.url) { web.evaluateJavaScript(Self.forgetScript) { _, _ in } }
        case .tyler?:
            CookieKeeper.signOut(of: data.httpCookieStore) {}
        case nil:
            break
        }
        web.load(URLRequest(url: URL(string: "about:blank")!))
        showDoors(note: why.note)
    }

    /// Everything the page kept on this phone: every record but the studio's (VirtCore's AccountPlan.removesRecord), so
    /// the page's data on either address and the bundle's own origin, whatever WebKit calls it, bundled this launch or not.
    private func removePageData(then done: @escaping () -> Void) {
        let data = web.configuration.websiteDataStore
        let all = WKWebsiteDataStore.allWebsiteDataTypes()
        data.fetchDataRecords(ofTypes: all) { records in
            data.removeData(ofTypes: all, for: records.filter { AccountPlan.removesRecord(displayName: $0.displayName) }) { done() }
        }
    }

    // MARK: - Nothing unsent is erased without asking (Dec 30, 2026; docs/unsent-2026-12.md; VirtCore's Unsent.swift)

    /// What isn't in the account yet, from the page (`send`: it sends what's waiting first), with Virt's own unanswered
    /// walk added. nil when the page can't say: not Training, not loaded, an older page, or no answer in time.
    private func unsentNow(send: Bool) async -> Unsent? {
        unsentAsk?.done(nil)  // one question at a time
        let id = UUID().uuidString
        guard onTraining, errorHost == nil, let script = UnsentAsk.script(id: id, send: send) else { return nil }
        var answer: Unsent? = await withCheckedContinuation { (k: CheckedContinuation<Unsent?, Never>) in
            unsentAsk = (id, { [weak self] u in
                self?.unsentAsk = nil  // before resuming: answered once
                k.resume(returning: u)
            })
            web.evaluateJavaScript(script) { [weak self] _, error in
                if error != nil { self?.answerUnsent(id: id, nil) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + (send ? UnsentAsk.sendSeconds : UnsentAsk.lookSeconds)) { [weak self] in
                self?.answerUnsent(id: id, nil)
            }
        }
        if let w = Engine.shared.walk {
            if w.active { answer?.openWalks = 1 } else if w.waitsForAnswer(now: Date()) { answer?.heldWalks = 1 }
        }
        return answer
    }

    /// The page's `unsent` message, or the time running out. A late answer to an earlier question is ignored.
    func answerUnsent(id: String, _ u: Unsent?) {
        guard let ask = unsentAsk, ask.id == id else { return }
        ask.done(u)
    }

    enum LeaveChoice { case leave, stay, again }

    /// Whether a sign-out or Delete account may go ahead: the page is asked what isn't saved yet, and the person is
    /// asked whatever VirtCore's `LeaveWarning` says, over the settings sheet or the page. `asked`: the person confirmed
    /// on the page already. Delete account is never held up, only asked about.
    func mayLeave(_ kind: LeaveWarning.Kind, asked: Bool) async -> Bool {
        let plain = kind == .delete
            ? (friendSession?.isEmail == true ? AccountCopy.deleteMessageEmail : AccountCopy.deleteMessage)
            : AccountCopy.signOutMessage(door)
        let who = friendSession
        // the test build's studio door: its sign-out keeps the page's copy on the phone, so there's nothing to lose
        var left: Unsent? = Unsent()
        if door == .friend { left = await unsentNow(send: false) }
        var tried: LeaveWarning.Tried?
        while true {
            // someone left, or the page moved to another session, meanwhile
            guard door != nil, friendSession?.token == who?.token else { return false }
            guard let w = LeaveWarning.ask(kind, left: left, asked: asked, tried: tried, plain: plain) else { return true }
            switch await choose(w) {
            case .leave: return door != nil && friendSession?.token == who?.token
            case .stay: return false
            case .again:
                let answer = await unsentNow(send: true)
                let now = LeaveWarning.after(before: left ?? Unsent(), answer: answer)
                left = now.left
                tried = now.tried
            }
        }
    }

    /// Shows the question over whatever is up. Nothing to show it on, or a new question in its place, is "stay".
    private func choose(_ w: LeaveWarning) async -> LeaveChoice {
        dropLeaveAlert()
        var top: UIViewController = self
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        guard view.window != nil, !(top is UIAlertController) else { return .stay }
        return await withCheckedContinuation { k in
            leaveAnswer = { [weak self] c in
                self?.leaveAnswer = nil
                k.resume(returning: c)
            }
            let a = UIAlertController(title: w.title, message: w.message, preferredStyle: .alert)
            if w.again { a.addAction(UIAlertAction(title: "Try again", style: .default) { [weak self] _ in self?.leaveAnswer?(.again) }) }
            a.addAction(UIAlertAction(title: w.leave, style: .destructive) { [weak self] _ in self?.leaveAnswer?(.leave) })
            a.addAction(UIAlertAction(title: w.stay, style: .cancel) { [weak self] _ in self?.leaveAnswer?(.stay) })
            leaveAlert = a
            top.present(a, animated: true)
        }
    }

    /// The question comes down unanswered (another one, the settings sheet opened again, Virt left the door): stay.
    private func dropLeaveAlert() {
        leaveAnswer?(.stay)
        if let a = leaveAlert, !a.isBeingDismissed { a.dismiss(animated: false) }
        leaveAlert = nil
    }

    /// The server no longer takes this sign-in. Nothing unsent goes: unless the page is sure nothing is waiting, what
    /// Training keeps on this phone stays for the same person's next sign-in (VirtCore's `KeptWork`).
    private func signInRanOut(_ why: AccountPlan.Leave) async {
        let was = friendSession
        let left = await unsentNow(send: false)
        // a sign-out, or another session, meanwhile: that decided it
        guard door == .friend, friendSession?.token == was?.token else { return }
        let how = KeptWork.leaving(why, left: left)
        if KeptWork.notes(how, left: left) {
            let held = FriendKeeper.load()
            KeptMemory.keep([held.virt, held.old, was].compactMap { $0 })
        }
        leaveDoor(why: how)
    }

    /// Signed in on the first screen. Over work kept for someone else, Virt asks first: going on erases it, going back
    /// drops this sign-in and keeps it. The same person's, or nobody can tell: Training opens, and the page sends it (or
    /// drops another account's, by the server's own account ids).
    private func signedIn(_ d: Door) {
        let held = FriendKeeper.load()
        guard d == .friend, let kept = KeptMemory.current, let s = held.virt ?? held.old, kept.isSomeoneElse(s) else {
            KeptMemory.forget()
            return open(d)
        }
        Task { @MainActor in
            let w = LeaveWarning(title: KeptWork.otherTitle, message: KeptWork.otherMessage, leave: "Erase and go on", stay: "Go back", again: false)
            if await self.choose(w) == .leave {
                self.eraseKept { self.open(d) }
            } else {
                FriendKeeper.clearAll()
                self.showDoors(note: KeptWork.note)
                await FriendAPI.signOut(s)
            }
        }
    }

    private func open(_ d: Door) {
        DoorStore.choose(d)
        openDoor(d)
    }

    /// The first screen's Sign out anyway, while work is kept for the last sign-in: asks, then erases it.
    private func leaveKeptWork() {
        Task { @MainActor in
            let w = LeaveWarning(title: KeptWork.eraseTitle, message: KeptWork.eraseMessage, leave: "Sign out anyway", stay: "Cancel", again: false)
            guard await self.choose(w) == .leave else { return }
            self.eraseKept { self.showDoors(note: nil) }
        }
    }

    private func eraseKept(then done: @escaping () -> Void) {
        Engine.shared.startFresh()
        removePageData {
            KeptMemory.forget()
            done()
        }
    }

    /// Run on the bundled page as someone signs out: everything the page kept on this phone goes.
    private static let forgetScript = """
        (() => { try { localStorage.clear(); sessionStorage.clear();
          if (indexedDB.databases) indexedDB.databases().then((l) => l.forEach((d) => indexedDB.deleteDatabase(d.name)));
          if (window.caches) caches.keys().then((k) => k.forEach((n) => caches.delete(n))); } catch (e) {} return true; })()
        """

    /// The friend tapped the page's own "Sign out here".
    func pageSignedOut() {
        guard door == .friend else { return }
        leaveDoor()
    }

    /// Delete account (Virt's settings or the page's own, a friend only): a fresh Sign in with Apple so the server can
    /// revoke it (only for an account signed in with Apple: VirtCore's `AccountPlan.deleteAsksApple`), then a fresh word from the server on its accounts, then the delete on the path VirtCore's
    /// `AccountPlan.deletePlan` says: Virt's own with a Virt session; with only an old session, swapped first, so a
    /// delete in Virt deletes only Virt; the old path only on a server without Virt's accounts. Only the server's
    /// `deleted: true` is a delete (`DeleteAnswer`); then every session on this phone goes. Anything else says what
    /// happened, and the account is still there to try again.
    func deleteFriendAccount() async -> DeleteAnswer {
        guard door == .friend, !guest, let page = friendSession, !page.isOwner else { return .notHere }
        var code: String?
        // an account made with the emailed code has no Sign in with Apple to revoke, and its person may have no Apple
        // ID in Virt at all: no Apple sheet, and the one confirmation already given stands (Dec 31, 2026)
        if AccountPlan.deleteAsksApple(page: page) {
            do {
                let c = try await AppleAuth().request()
                code = c.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
            } catch {
                if (error as? ASAuthorizationError)?.code == .canceled { return .cancelled }
                // no fresh code: the server still deletes everything, it just can't revoke Sign in with Apple
            }
        }
        dropVirtIfNotTheirs()
        let held = FriendKeeper.load()
        let server = await FriendAPI.server()
        AccountsMemory.remember(server)
        guard door == .friend else { return .notHere }
        let session: FriendSession
        switch AccountPlan.deletePlan(hasVirt: held.virt != nil, hasOld: held.old != nil, oldIsOwner: held.old?.isOwner == true, server: server) {
        case .notHere:
            return .notHere
        case .cannotTell:
            // nothing was sent: the server didn't say whether the old path would delete more than Virt
            return .notDeleted
        case .virt:
            guard let v = held.virt else { return .notHere }
            session = v
        case .old:
            guard let o = held.old else { return .notHere }
            session = o
        case .swapThenVirt:
            guard let o = held.old else { return .notHere }
            let swapped = await swapSession(o)
            switch AccountPlan.afterDeleteSwap(swapped) {
            case .deleteWith(let v):
                guard AccountPlan.stillTheirs(doorIsFriend: door == .friend, oldNow: FriendKeeper.old.load(), swappedFrom: o) else {
                    await FriendAPI.signOut(v)
                    return .notHere
                }
                FriendKeeper.keepSwapped(v, from: o)
                session = v
            case .signInFirst:
                // the server won't swap it: nothing is deleted; the first screen says to sign in, then delete
                if door == .friend { await signInRanOut(.signInToDelete) }
                return .signInFirst
            case .notDeleted:
                return .notDeleted
            }
        }
        // Friends' push token: deleted on the server with the session the page has, in the background (best effort; the
        // server drops a deleted account's tokens with it anyway), so the delete itself goes at once
        PushHub.shared.leave(page, why: .deleted)
        let answer = await FriendAPI.delete(session, authorizationCode: code)
        // a delete that didn't go through: the push token goes back to the server with the session the page has, after
        // that DELETE (PushHub's steps wait for it)
        if answer != .deleted { PushHub.shared.doorChanged() }
        guard answer == .deleted else { return answer }
        // every route kept on this phone for the account goes with it (walk or run, Dec 18, 2026)
        RouteStore.shared.deleteAccount(marks: RouteOwner.marks(of: page) + RouteOwner.marks(of: session)
                                        + [RouteStore.shared.owner].compactMap { $0 })
        if door == .friend { leaveDoor(why: .deleted) } else { FriendKeeper.forget(AccountPlan.Leave.deleted.forgets) }
        return .deleted
    }

    private func showDoors(note: String?) {
        hideSplash()
        removeError()
        hideDoors()
        // a friend's link waiting for the sign-in: the first screen says what it's for, when it has nothing else to say
        // (a held "/friends" from a push says nothing: PageLink.asksToSignIn)
        // work kept from a sign-in that ran out: the first screen says so (after a relaunch too), and its second button is
        // the way to give it up instead of a guest's workout, whose page would share this phone's copy
        let kept = !guest && KeptMemory.current != nil
        let said = note ?? (kept ? KeptWork.note : nil) ?? (LinkInbox.current().map { PageLink.asksToSignIn($0.path) } == true ? LinkPlan.signInNote : nil)
        let host = UIHostingController(rootView: DoorsView(opened: { [weak self] d in
            self?.signedIn(d)
        }, note: said, studioUsed: DoorStore.studioUsed,
           tryLabel: guest ? "Back to the workout" : kept ? "Sign out anyway" : "Try a workout",
           tryIt: { [weak self] in
               guard let self else { return }
               if kept { return self.leaveKeptWork() }
               if self.guest { self.hideDoors(); self.updateStatusLine() } else { self.openGuest() }
           }))
        // dark whatever the phone's own appearance, so the email screens' keyboard is too (it came up light on black)
        host.overrideUserInterfaceStyle = .dark
        host.view.backgroundColor = .virtPage
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor), host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        host.didMove(toParent: self)
        doorsHost = host
        barStyle = .lightContent
        setNeedsStatusBarAppearanceUpdate()
        updateStatusLine()
    }

    private func hideDoors() {
        guard let h = doorsHost else { return }
        h.willMove(toParent: nil)
        h.view.removeFromSuperview()
        h.removeFromParent()
        doorsHost = nil
    }

    // MARK: - Page commands (lock-screen buttons, Siri, widgets, reminders)

    func send(_ command: TimerCommand) { send(page: .timer(command)) }

    func send(page command: PageCommand) { send(page: command) { _ in } }

    func send(page command: PageCommand, done: @escaping @MainActor (Bool) -> Void) {
        // a little time in the background so the page can take it, if it's awake
        let task = UIApplication.shared.beginBackgroundTask(withName: "virt.command")
        web.evaluateJavaScript(command.script) { _, error in
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
            // an error means the script never ran (the page's process was ended, say); the script itself can't throw
            MainActor.assumeIsolated { done(error == nil) }
        }
    }

    /// True while Training itself is showing (the test build's stand-in page counts).
    private var onTraining: Bool {
        guard let door else { return false }
        if testHTML != nil {
            return door == .friend ? Navigation.isTraining(web.url, door: .friend, bundled: bundled) : (web.url?.path.hasPrefix("/virt-bridge-test") ?? false)
        }
        return Navigation.isTraining(web.url, door: door, bundled: bundled)
    }

    func goToToday(midWorkout: Bool) {
        guard let door else { return }  // the first screen is up: nothing to open yet
        if errorHost != nil { return retry() }
        if testHTML != nil { return }
        if guest { return }  // a guest's page is the whole of it: nothing to go back to
        if Navigation.todayAction(current: web.url, midWorkout: midWorkout, door: door, bundled: bundled) == .loadHome {
            Engine.shared.pageLoading()
            web.load(URLRequest(url: bundled ? Navigation.bundledHome : door.home))
        }
    }

    /// The page posted a message: it's up and listening.
    func pagePosted() {
        bridgeSpoke()
        if onTraining { Engine.shared.pageReady() }
    }

    // MARK: - The bundle's first start (tyleralocke#822)

    /// The page said something on the `kinetic` bridge: from the bundled page, it started (the 8-second watch is
    /// called off). Only a real message proves the version works (`pageHealthy`).
    func bridgeSpoke() {
        guard bundled, Navigation.isBundled(web.url) else { return }
        startWatch?.cancel()
        startWatch = nil
    }

    /// The bundled page sent a real message (BundleCheck.healthy): this version works and isn't watched again.
    func pageHealthy() {
        guard bundled, Navigation.isBundled(web.url) else { return }
        healthWatch?.cancel()
        healthWatch = nil
        BundleStore.shared.proved()
    }

    /// A version of the bundle that has never spoken on the bridge gets 8 seconds from the moment Training starts
    /// to load. (A version that has is trusted: a slow phone never fails a bundle that works.)
    private func watchStart(of url: URL?) {
        cancelStartWatch()
        guard bundled, BundleStore.shared.needsWatch, Navigation.isTraining(url, door: .friend, bundled: true) else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.bundleDidNotStart()
        }
        startWatch = work
        DispatchQueue.main.asyncAfter(deadline: .now() + BundleCheck.startSeconds, execute: work)
        // signed in (a guest's page may have nothing to say): it also has to show it works
        guard !guest else { return }
        let health = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.bundleNotHealthy()
        }
        healthWatch = health
        DispatchQueue.main.asyncAfter(deadline: .now() + BundleCheck.healthySeconds, execute: health)
    }

    /// Spoke, but nothing real in time: a strike against this version; on its second launch like that, the one
    /// before takes over now. Never while Virt is in the background (a paused page proves nothing).
    private func bundleNotHealthy() {
        healthWatch = nil
        guard bundled, !guest, UIApplication.shared.applicationState == .active, Navigation.isBundled(web.url) else { return }
        if BundleStore.shared.strikeActive() { leaveBrokenBundle() }
        updateStatusLine()
    }

    /// Settings' "Load Virt from the website": no bundle for the rest of this launch, held against no version
    /// (the escape hatch if the screens inside the app misbehave; the next launch tries them again).
    func loadFromWebsite() {
        guard bundled else { return }
        if presentedViewController != nil { dismiss(animated: true) }
        bundleWouldNotLoad()
    }

    /// Called off when the app leaves the screen (a page in the background is paused, which proves nothing), and
    /// whenever another load takes over.
    func cancelStartWatch() {
        startWatch?.cancel()
        startWatch = nil
        healthWatch?.cancel()
        healthWatch = nil
    }

    /// No bridge message in time: this version is never tried again, and Training reloads from the one before it,
    /// then the shipped copy, then the website.
    private func bundleDidNotStart() {
        startWatch = nil
        guard bundled, UIApplication.shared.applicationState != .background else { return }
        BundleStore.shared.failActive()
        leaveBrokenBundle()
    }

    /// The web view wouldn't open the bundle's page at all: no bundle for the rest of this launch (the website, as
    /// before), without holding it against any version.
    private func bundleWouldNotLoad() {
        cancelStartWatch()
        BundleStore.shared.giveUp()
        leaveBrokenBundle()
    }

    private func leaveBrokenBundle() {
        installScripts()  // the scripts say whether the page is bundled
        web.stopLoading()
        loadStart()
        updateStatusLine()
    }

    // MARK: - Virt's own sheets

    func askAboutReminders() {
        if let p = presentedViewController {
            Engine.shared.askNote = "skipped: \(type(of: p)) up"
            return
        }
        let today = Engine.shared.today
        let host = UIHostingController(rootView: ReminderAskView(today: today) { [weak self] yes in
            self?.dismiss(animated: true) {
                // after the sheet is gone, so iOS's own question (or the way to Settings) has a clear screen
                if yes { Reminders.shared.turnOn { [weak self] in Reminders.offerSettings(from: self) } } else { Reminders.shared.turnOff() }
            }
        })
        host.view.backgroundColor = .virtPage
        host.overrideUserInterfaceStyle = .dark
        host.sheetPresentationController?.detents = [.medium()]
        host.sheetPresentationController?.prefersGrabberVisible = true
        present(host, animated: true)
    }

    // MARK: - Settings through the bridge (the You tab)

    /// A setting changed (the sheet, the page, or iOS's notification setting): the next load starts with it, and the
    /// page showing now hears `kinetic:prefs`.
    func prefsChanged(_ prefs: AppPrefs) {
        // The start scripts are put back only when a value really changed, and never while a page is loading: taking
        // them out and putting them in again mid-load can leave that page without its session or its sign-out watch.
        // A change during a load waits for the load to finish (didFinish).
        if prefs != installedPrefs {
            if web.isLoading { prefsStale = true } else { installScripts() }
        }
        guard onTraining, doorsHost == nil else { return }
        web.evaluateJavaScript(prefs.eventScript) { _, _ in }
        updateStatusLine()
    }

    /// What the page asked on the bridge (VirtCore's AppRequest; the handler has checked it's Training's own main
    /// frame). Sign out and Delete account follow the settings sheet's rules, with no second confirmation: the page
    /// asked already (Dec 5, ask once).
    /// `checked`: the page has looked for unsent work and asked about it (`UnsentAsk.checked`), so Virt doesn't.
    func pageAsked(_ r: AppRequest, checked: Bool = false) {
        guard door != nil, doorsHost == nil else { return }
        let hub = PrefsHub.shared
        switch r {
        case .setSounds(let on): hub.setSounds(on)
        case .setSoundStyle(let st): hub.setStyle(st, preview: SoundBoard.shared.enabled && st != SoundBoard.shared.style)
        case .setReminders(let on): hub.setRemindersFromPage(on)
        case .openNotificationSettings: hub.openNotificationSettings()
        case .openLocationSettings:
            // Virt's own page in Settings, where Location is (a walk the page was told is `denied`)
            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
        case .signOut, .deleteAccount:
            let ask = AccountAsk.decide(r, door: door, owner: friendSession?.isOwner == true, guest: guest,
                                        midWorkout: Engine.shared.board.midWorkout(now: Date()))
            accountAsk(ask, checked: checked)
        case .fastingAlertsAsk:
            // the person turned fasting notifications on: the one moment fasting may ask iOS (never for a guest)
            if !guest { FastingHub.shared.ask() }
        case .scanCode:
            scanAsked()
        case .openAppSettings:
            // Virt's own page in Settings, where Camera is (the page heard camera-off from a scan)
            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
        case .pushAsk:
            // the person turned Friends' invites on: the one moment push may ask iOS (the friends' door, never a guest)
            if PushPlan.tellsPage(door: door, guest: guest) { PushHub.shared.ask() }
        }
    }

    /// The page's `fasting` message (Dec 15, 2026; VirtCore's FastingInfo): the notifications and the Fasting widget,
    /// for whoever is signed in. A guest's is ignored (a guest has no account), and so is one while the first screen
    /// asks.
    func fastingFromPage(_ f: FastingInfo) {
        guard door != nil, !guest, doorsHost == nil else { return }
        FastingHub.shared.receive(f)
        updateStatusLine()
    }

    private var deletingFromPage = false
    private var askingForPage = false

    /// Ask once (Dec 5): the page confirmed before it posted, so sign out happens now and Delete account goes
    /// straight to Apple's sheet and the server (VirtCore's `AccountAsk`). Only "finish the workout first" is said.
    /// A page that hasn't said it looked for unsent work (`checked`) is asked first (`mayLeave`): with nothing waiting
    /// there's still no second question.
    private func accountAsk(_ ask: AccountAsk, checked: Bool) {
        switch ask {
        case .ignore:
            return
        case .finishFirst:
            let a = UIAlertController(title: nil, message: AccountAsk.finishFirstLine, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "OK", style: .cancel))
            presentOrSkip(a) {}
        case .signOutNow:
            guard !checked else { return leaveDoor() }
            guard !askingForPage else { return }  // a second tap while the page is asked counts once
            askingForPage = true
            Task { @MainActor in
                let go = await self.mayLeave(.signOut, asked: true)
                self.askingForPage = false
                if go { self.leaveDoor() }
            }
        case .deleteNow:
            guard !deletingFromPage else { return }  // a second tap while Apple's sheet is up counts once
            deletingFromPage = true
            Task { @MainActor in
                var go = checked
                if !go { go = await self.mayLeave(.delete, asked: true) }
                guard go else {
                    self.deletingFromPage = false
                    return
                }
                let answer = await self.deleteFriendAccount()
                self.deletingFromPage = false
                // deleted, or asked to sign in first: the first screen says so
                guard !answer.leftTheDoor else { return }
                // never "deleted" for anything but the server's own word; a try that can be made again is offered
                let n = UIAlertController(title: nil, message: answer.message, preferredStyle: .alert)
                if answer.canRetry {
                    n.addAction(UIAlertAction(title: "Not now", style: .cancel))
                    // asked again the page's way (a workout started meanwhile waits)
                    n.addAction(UIAlertAction(title: "Try again", style: .default) { [weak self] _ in self?.pageAsked(.deleteAccount, checked: true) })
                } else {
                    n.addAction(UIAlertAction(title: "OK", style: .cancel))
                }
                self.presentOrSkip(n) {}
            }
        }
    }

    /// The page asked for Virt's settings (its Account row).
    func settingsFromPage() {
        guard door != nil, !guest, doorsHost == nil, presentedViewController == nil else { return }
        showSettings()
    }

    func showSettings() {
        dropLeaveAlert()
        if let p = presentedViewController { p.dismiss(animated: false) }
        let virt = linkSession
        let link = virt.map { s in
            EmailFlow.Link(token: s.token, has: { [weak self] masked in self?.emailIsOn(token: s.token, masked: masked) },
                           signInGone: { [weak self] in await self?.linkSignInGone(token: s.token) ?? true })
        }
        let account = SettingsAccount(door: door, name: friendSession?.name ?? "",
                                      owner: friendSession?.isOwner == true,
                                      email: friendSession?.isEmail == true,
                                      midWorkout: Engine.shared.board.midWorkout(now: Date()),
                                      busy: Engine.shared.board.midWorkout(now: Date()) || trainingBusy(atLaunch: false),
                                      methods: { [weak self] offered in SignInMethods.of(self?.linkSession, emailOffered: offered) },
                                      link: link,
                                      refreshMethods: { [weak self] in await self?.refreshMethods() },
                                      mayLeave: { [weak self] kind in await self?.mayLeave(kind, asked: false) ?? false },
                                      leave: { [weak self] in self?.leaveDoor() },
                                      delete: { [weak self] in await self?.deleteFriendAccount() ?? .notHere },
                                      bundled: bundled,
                                      reload: { [weak self] in self?.loadFromWebsite() })
        let host = UIHostingController(rootView: SettingsView(account: account) { [weak self] in self?.dismiss(animated: true) })
        // the brand is dark: the sheet's rows too, whatever the phone's own appearance (SwiftUI's preferredColorScheme
        // didn't reach a sheet presented from UIKit: its rows drew light on the Dec 4 Mac run)
        host.overrideUserInterfaceStyle = .dark
        present(host, animated: true)
    }

    // MARK: - Adding an email to this account (Jan 1, 2027; VirtCore's EmailLink.swift)

    /// The Virt session an email is added with (VirtCore's `EmailLink.canLink`): the page's own, or the one kept from a
    /// swap while the page still has the old session. Never a guest's, the studio door's or Tyler's owner session.
    private var linkSession: FriendSession? {
        guard door == .friend, !guest, let s = friendSession, !s.isOwner else { return nil }
        let v = s.isVirt ? s : FriendKeeper.load().virt
        return EmailLink.canLink(v) ? v : nil
    }

    /// This account has an email now (added here, or the server said it has one): kept on its session, so Settings says
    /// so and the card never comes back on this phone. Only how it's shown is kept, never the address.
    private func emailIsOn(token: String, masked: String?) {
        EmailNudgeMemory.finish()
        if let v = FriendKeeper.load().virt, v.token == token { FriendKeeper.virt.save(v.withEmail(masked: masked)) }
        if let s = friendSession, s.token == token { friendSession = s.withEmail(masked: masked) }
    }

    /// Settings is open: asks `me` how this account can be signed in to (an email added on the website since the launch
    /// shows). Only that is read: no answer, a 401 or a server that doesn't say changes nothing here (the launch's own
    /// check decides who's signed in), and neither does an answer for a session that has changed meanwhile.
    private func refreshMethods() async {
        guard let s = linkSession else { return }
        let body: Data
        if testing {
            body = Data((ProcessInfo.processInfo.environment["VIRT_TEST_METHODS"] ?? "").utf8)
        } else {
            body = await FriendAPI.me(s).answer
        }
        guard linkSession == s else { return }
        let known = s.withMethods(EmailLink.methods(in: body))
        guard known != s else { return }
        if FriendKeeper.load().virt?.token == s.token { FriendKeeper.virt.save(known) }
        if friendSession?.token == s.token { friendSession = known }
    }

    /// The server refused this session while an email was being added. Nobody is signed out on that word alone: the
    /// server is asked whether it has Virt's accounts and then `me`, as at launch, and a sign-in that's really gone
    /// leaves through `signInRanOut`, with anything unsent kept. True when Virt has moved on (the first screen, or the
    /// old session).
    private func linkSignInGone(token: String) async -> Bool {
        guard door == .friend, let s = friendSession, s.token == token else { return door == nil }
        if testing {
            await signInRanOut(.ranOut)  // the stand-in's word is the server's
            return door == nil
        }
        let server = await FriendAPI.server()
        AccountsMemory.remember(server)
        guard door == .friend, friendSession == s else { return door == nil }
        guard server == .virt else { return false }
        await check(s)
        guard friendSession?.token != token else { return false }
        // the page went back to the old session (the Virt one is gone): the settings sheet was for the one before
        if door != nil, presentedViewController != nil { dismiss(animated: true) }
        return true
    }

    // MARK: - The website's Open app (VirtCore's OpenLink)

    /// A link to /open: Virt is in front now, and that's all it does. Signed in, Training's front page (never off a
    /// workout, and not reloaded when it's there already); signed out, the first screen stays. Nothing of the link is
    /// read, kept or handed to the page.
    func openedFromWebsite() {
        opensFromWebsite += 1
        Engine.shared.openToday()
        updateStatusLine()
    }

    // MARK: - A friend's link and the scanner (Tyler, Dec 17, 2026; VirtCore's FriendLink.swift)

    /// A friend's link (checked: VirtCore's `FriendLink`): iOS opened Virt with it (SceneDelegate), or a link on the
    /// page would have left Virt. It's held on the phone and handed to the page as soon as the page can take it; a
    /// guest trying a workout gets the first screen over the workout, to sign in first ("Back to the workout" stays).
    func linkArrived(_ path: String) {
        LinkInbox.hold(path)
        handOverLink()
        if LinkPlan.asksGuestToSignIn(guest: guest, firstScreenUp: doorsHost != nil) { showDoors(note: LinkPlan.signInNote) }
        updateStatusLine()
    }

    /// The page said something on the bridge (BridgeHandler): it listens, so a held link goes to it now.
    func pageSpokeForLinks() {
        listening.heard()
        handOverLink()
    }

    /// Hands the held link to the page as `kinetic:link`, when VirtCore's `LinkPlan` says the page can take it:
    /// someone signed in on the friends' door (a friend, or Tyler's owner session), the page has spoken since it started
    /// loading, and the first screen isn't over it. It goes from the phone once the page's script ran; if it didn't
    /// run, it stays held for the next message. A guest's page and a signed-out phone never get it: it waits for the
    /// sign-in, and the signed-in page's first message brings it.
    func handOverLink() {
        guard let held = LinkInbox.current(), linkInFlight != held.path,
              LinkPlan.handsOver(door: door, hasSession: friendSession != nil, guest: guest, pageSpoke: listening.spoke,
                                 firstScreenUp: doorsHost != nil),
              let script = PageLink.eventScript(path: held.path) else { return }
        linkInFlight = held.path
        web.evaluateJavaScript(script) { [weak self] _, error in
            guard let self else { return }
            self.linkInFlight = nil
            if error == nil {
                LinkInbox.handedOver(held.path)
                self.linksSent += 1
            }
            self.updateStatusLine()
        }
    }

    /// A tapped Friends push's path ("/friends" or a friend's link; PushHub, VirtCore's `PushPlan.tapStep`): held and
    /// handed to the page as `kinetic:link` with the held link's rules, only for someone signed in on the friends' door
    /// (never a guest's page, and never the first screen's "Sign in to add your friend.").
    func openFromPush(_ path: String) {
        guard LinkPlan.signedIn(door: door, hasSession: friendSession != nil, guest: guest) else { return }
        LinkInbox.hold(path)
        handOverLink()
        updateStatusLine()
    }

    /// The page's `scanCode` (VirtCore's `ScanPlan`): Virt's own scanner, full screen, for someone signed in. iOS asks
    /// for the camera the first time; with camera access off the page hears camera-off (and may post
    /// `openAppSettings`).
    private func scanAsked() {
        let step = ScanPlan.step(door: door, hasSession: friendSession != nil, guest: guest, scannerUp: scanner != nil,
                                 sheetUp: presentedViewController != nil, canScan: ScanSupport.canScan, camera: ScanSupport.camera)
        scanStep(step)
    }

    private func scanStep(_ step: ScanPlan.Step) {
        switch step {
        case .ignore: return
        case .cancelled: answerScan(.cancelled)
        case .cameraOff: answerScan(.cameraOff)
        case .open: openScanner()
        case .ask:
            Task { @MainActor in
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                // still someone signed in, with nothing else up, once iOS's question has closed
                guard LinkPlan.signedIn(door: self.door, hasSession: self.friendSession != nil, guest: self.guest) else { return }
                self.scanStep(ScanPlan.afterAsk(granted: granted))
            }
        }
    }

    private func openScanner() {
        guard scanner == nil, presentedViewController == nil, doorsHost == nil else { return answerScan(.cancelled) }
        let s = ScannerController(standIn: ScanSupport.standIn) { [weak self] answer in self?.answerScan(answer) }
        scanner = s
        present(s, animated: true)
        updateStatusLine()
    }

    /// The scan's answer, to the page that asked: `kinetic:scan` with the checked path, cancelled or camera-off. Only
    /// while someone is still signed in on it.
    private func answerScan(_ answer: ScanAnswer) {
        scanNote = answer.note
        updateStatusLine()
        guard LinkPlan.signedIn(door: door, hasSession: friendSession != nil, guest: guest), doorsHost == nil else { return }
        web.evaluateJavaScript(answer.script) { _, _ in }
    }

    // MARK: - Walk or run's maps (Tyler, Dec 18, 2026; App/WalkMap.swift)

    /// Whose routes are kept and served: the signed-in account's mark (VirtCore's `RouteOwner`), none for a guest.
    private func routeOwnerChanged() {
        RouteStore.shared.owner = RouteOwner.mark(door: door, guest: guest, session: friendSession)
        // routes kept under this person's earlier marks (an Apple mark, the session's line) move under the mark now
        if !guest, door == .friend, let s = friendSession {
            let marks = RouteOwner.marks(of: s)
            RouteStore.shared.adopt(from: Array(marks.dropFirst()), to: marks[0])
        }
    }


    /// The live map over Training, for a walk or run that's going (the page's `walk.start` or `walk.show`). It follows
    /// the phone's Light or Dark setting; nothing else in Virt does.
    func showWalkMap() {
        guard walkHost == nil, door != nil, doorsHost == nil, let w = Engine.shared.walk, w.active, w.walkOrRun else { return }
        WalkLive.shared.shown = true
        WalkLive.shared.update(board: w, route: Engine.shared.walkRoute)
        let screen = WalkMapScreen(live: WalkLive.shared,
                                   minimize: { [weak self] in self?.hideWalkMap() },
                                   pause: { Engine.shared.walkFromMap(.pause) },
                                   resume: { Engine.shared.walkFromMap(.resume) },
                                   finish: { [weak self] in self?.finishFromMap() },
                                   stopSharing: { Engine.shared.togetherStop() })
        let host = UIHostingController(rootView: screen)
        host.overrideUserInterfaceStyle = Self.walkTheme
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor), host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        host.didMove(toParent: self)
        walkHost = host
        // a fade, also with Reduce Motion (nothing moves)
        host.view.alpha = 0
        UIView.animate(withDuration: 0.25) { host.view.alpha = 1 }
        let dark = (Self.walkTheme == .unspecified ? traitCollection.userInterfaceStyle : Self.walkTheme) == .dark
        barStyle = dark ? .lightContent : .darkContent
        setNeedsStatusBarAppearanceUpdate()
        UIAccessibility.post(notification: .screenChanged, argument: host.view)
        updateStatusLine()
    }

    /// The map's Finish (Tyler, 1:46 PM): the walk ends now, the map zooms out to the whole route and holds it about a
    /// second (just shows it with Reduce Motion), then the page's summary, which already has the numbers, shows through.
    private func finishFromMap() {
        WalkLive.shared.whole = true
        Engine.shared.walkFromMap(.stop, holdMap: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + (UIAccessibility.isReduceMotionEnabled ? 1.0 : 1.8)) { [weak self] in
            Engine.shared.mapHeld = false
            self?.hideWalkMap()
            if Engine.shared.walk?.active != true { WalkLive.shared.clear() }
        }
    }

    /// The chevron, a finish, or the walk ending: the page shows through (it keeps its own strip from `kinetic:walk`).
    func hideWalkMap() {
        guard let h = walkHost else { return }
        walkHost = nil
        WalkLive.shared.shown = false
        // under the map the page heard the walk only now and then: the numbers as they are now
        if Engine.shared.walk?.active == true { Engine.shared.sendWalkEvent() }
        h.willMove(toParent: nil)
        UIView.animate(withDuration: 0.2, animations: { h.view.alpha = 0 }, completion: { _ in
            h.view.removeFromSuperview()
            h.removeFromParent()
        })
        matchStatusBar()
        UIAccessibility.post(notification: .screenChanged, argument: web)
        updateStatusLine()
    }

    /// The page's `walk.map`: the signed-in account's route on a full-screen map, read-only, with Done.
    func showRouteMap(id: String) {
        guard door != nil, doorsHost == nil, routeHost == nil, presentedViewController == nil,
              let found = RouteStore.shared.find(id) else { return }
        let host = UIHostingController(rootView: RouteMapScreen(route: found.route, done: { [weak self] in
            self?.routeHost = nil
            self?.dismiss(animated: true) { self?.updateStatusLine() }
        }))
        host.overrideUserInterfaceStyle = Self.walkTheme
        host.modalPresentationStyle = .fullScreen
        host.view.accessibilityIdentifier = "route-map-host"
        routeHost = host
        present(host, animated: !UIAccessibility.isReduceMotionEnabled) { [weak self] in self?.updateStatusLine() }
    }

    /// The page's `walk.route.send` and `walk.route.get` (VirtCore's RouteShare; docs/walk-send-map.md): a sent walk's map,
    /// for someone signed in on the friends' door. The page hears one word, only while the same person is still on it.
    func routeShareAsked(_ m: RouteShareMessage) {
        guard RouteShare.tellsPage(door: door, guest: guest), doorsHost == nil, let s = friendSession else { return }
        RouteCourier.shared.ask(m, session: s, now: { [weak self] in self?.friendSession }) { [weak self] answer in
            guard let self, self.friendSession?.token == s.token, self.doorsHost == nil else { return }
            self.web.evaluateJavaScript(answer.script) { _, _ in }
            self.updateStatusLine()
        }
    }

    /// Walking together (Jan 1, 2027; VirtCore's WalkTogether): who's signed in on the friends' door, or nobody.
    var togetherSession: FriendSession? {
        WalkTogether.tellsPage(door: door, guest: guest) && doorsHost == nil ? friendSession : nil
    }

    /// The phone's own setting; the test build's VIRT_WALK_THEME (light or dark) stands in for it, for screenshots.
    private static var walkTheme: UIUserInterfaceStyle {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["VIRT_WALK_THEME"] {
        case "light": return .light
        case "dark": return .dark
        default: return .unspecified
        }
        #else
        return .unspecified
        #endif
    }

    /// Whether a picture request comes from Training's own page (a route's picture is for it alone). A request that
    /// doesn't say which page it's for is taken as Training's: only Training's pages load in this web view's main frame.
    func acceptsPicture(for page: URL?) -> Bool {
        guard door != nil, doorsHost == nil else { return false }
        guard let page, let scheme = page.scheme, let host = page.host else { return true }
        return acceptsBridge(scheme: scheme, host: host)
    }

    // MARK: - Looks

    private func matchStatusBar() {
        if doorsHost != nil { return }  // the first screen is black, whatever's in the web view behind it
        if walkHost != nil { return }  // the live map sets its own (Light or Dark, as the phone is)
        if let c = web.themeColor { return paintStatusBar(c) }
        // no theme color: the page's own background. A true-black page (#09090a, or #000) gets a band of the same
        // black and light status bar text; a page with a theme-color gets exactly that color
        web.evaluateJavaScript(Self.backgroundScript) { [weak self] v, _ in
            guard let self, self.web.themeColor == nil else { return }
            // a color this can't read: the brand's page black (Training is dark), never a white band
            self.paintStatusBar(UIColor(css: v as? String) ?? .virtPage)
        }
    }

    private static let backgroundScript = """
        (() => { const b = document.body && getComputedStyle(document.body).backgroundColor;
          return !b || b === 'rgba(0, 0, 0, 0)' ? getComputedStyle(document.documentElement).backgroundColor : b; })()
        """

    private func paintStatusBar(_ c: UIColor) {
        statusBack.backgroundColor = c
        barStyle = c.isLight ? .darkContent : .lightContent
        setNeedsStatusBarAppearanceUpdate()
    }

    private func showSplash() {
        let s = UIView()
        // pure black, as the intro before it
        s.backgroundColor = .black
        let mark = UIImageView(image: UIImage(named: "VirtMark"))
        mark.contentMode = .scaleAspectFit
        mark.translatesAutoresizingMaskIntoConstraints = false
        s.addSubview(mark)
        s.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(s)
        NSLayoutConstraint.activate([
            s.topAnchor.constraint(equalTo: view.topAnchor), s.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            s.leadingAnchor.constraint(equalTo: view.leadingAnchor), s.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            mark.centerXAnchor.constraint(equalTo: s.centerXAnchor), mark.centerYAnchor.constraint(equalTo: s.centerYAnchor),
            mark.widthAnchor.constraint(equalToConstant: 120), mark.heightAnchor.constraint(equalToConstant: 120),
        ])
        splash = s
    }

    private func hideSplash() {
        guard let s = splash else { return }
        splash = nil
        UIView.animate(withDuration: 0.25, animations: { s.alpha = 0 }, completion: { _ in s.removeFromSuperview() })
    }

    // MARK: - Offline / error

    private func showError(_ error: Error) {
        refresher.endRefreshing()
        hideSplash()
        errorHost?.view.removeFromSuperview()
        let ns = error as NSError
        let failing = (ns.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.host ?? "no address"
        // the reason in full (what failed, where), so a screenshot of this screen says what to fix
        let detail = "\(ns.localizedDescription) (\(ns.domain) \(ns.code), \(failing))"
        let host = UIHostingController(rootView: OfflineView(detail: detail,
                                                             place: door == .friend ? "Virt right now" : "the studio") { [weak self] in self?.retry() })
        host.view.backgroundColor = .virtPage
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor), host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        host.didMove(toParent: self)
        errorHost = host
        barStyle = .lightContent
        setNeedsStatusBarAppearanceUpdate()
        if let s = statusLine { view.bringSubviewToFront(s) }
        updateStatusLine()
    }

    private func removeError() {
        errorHost?.willMove(toParent: nil)
        errorHost?.view.removeFromSuperview()
        errorHost?.removeFromParent()
        errorHost = nil
    }

    private func retry() {
        triedCache = false
        removeError()
        if web.url == nil || web.url?.scheme == "about" || testHTML != nil { loadStart() } else { web.reload() }
        updateStatusLine()
    }

    @objc private func pulled() {
        if web.url == nil || web.url?.scheme == "about" { loadStart(); refresher.endRefreshing() } else { web.reload() }
    }

    /// A load failed. Training works offline in its service worker, so the offline screen shows only when there's
    /// no page at all, after trying the saved copy once (OfflinePolicy). A page that's already up stays up.
    private func failed(_ error: Error) {
        refresher.endRefreshing()
        let e = error as NSError
        lastError = "\(e.domain) \(e.code)"
        let failing = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL
        if e.domain == WKError.errorDomain, e.code == WKError.Code.navigationAppBoundDomain.rawValue {
            // the bundle's own page was refused as not app-bound (it shouldn't be: "virt-app:" is in the list): the
            // website instead, never a dead end
            if bundled, failing == nil || Navigation.isBundled(failing) { return bundleWouldNotLoad() }
            // a page outside the app's domains: Safari, not a dead end (web pages only; never from the test door)
            if !(testing && door == .tyler), let u = failing, Navigation.opensOutside(u) { UIApplication.shared.open(u) }
            return
        }
        let code = e.domain == NSURLErrorDomain ? e.code : nil
        // a load that was cancelled because another one took its place (the page handing over a sign-in, a redirect)
        // isn't a failure: the new one is already on its way
        if code == NSURLErrorCancelled, web.isLoading { return updateStatusLine() }
        switch OfflinePolicy.choose(urlErrorCode: code, hasPage: web.backForwardList.currentItem != nil, triedCache: triedCache) {
        case .ignore: break
        case .keepPage: showNoSignal()
        case .tryCache:
            triedCache = true
            firstError = error
            web.load(URLRequest(url: failing ?? startURL, cachePolicy: .returnCacheDataDontLoad))
        case .showOffline:
            // right after signing in, the first load can be cut short once; try again quietly before saying so
            if !retriedQuietly {
                retriedQuietly = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.retry() }
            } else {
                showError(firstError ?? error)
            }
        }
        updateStatusLine()
    }

    /// A short note over a page that stays up with no signal.
    private func showNoSignal() {
        noSignal?.removeFromSuperview()
        let l = PaddedLabel()
        l.text = "No signal. Virt keeps working on this phone."
        l.font = .preferredFont(forTextStyle: .footnote)
        l.textColor = .virtText
        l.backgroundColor = .virtSurface2
        l.layer.borderColor = UIColor.virtMuted.withAlphaComponent(0.4).cgColor
        l.layer.borderWidth = 1
        l.layer.cornerRadius = 14
        l.clipsToBounds = true
        l.textAlignment = .center
        l.accessibilityIdentifier = "no-signal"
        l.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(l)
        NSLayoutConstraint.activate([
            l.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            l.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            l.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -32),
        ])
        noSignal = l
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak l] in
            UIView.animate(withDuration: 0.3, animations: { l?.alpha = 0 }, completion: { _ in l?.removeFromSuperview() })
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload { return decisionHandler(.download) }
        let main = action.targetFrame?.isMainFrame ?? true
        // the website's Open app, tapped inside Virt: it's open already
        if main, OpenLink.matches(action.request.url) {
            openedFromWebsite()
            return decisionHandler(.cancel)
        }
        // bundled: a link to one of the site's pages that the bundle has (Privacy, Terms) opens from the bundle
        if bundled, main, let page = bundledPage(for: action.request.url) {
            webView.load(URLRequest(url: page))
            return decisionHandler(.cancel)
        }
        var choice = Navigation.choose(action.request.url, mainFrame: main, door: door ?? .tyler, bundled: bundled)
        #if DEBUG
        if choice == .openOutside, action.request.url?.host == startURL.host { choice = .load }  // the tests' start page
        #endif
        switch choice {
        case .load:
            if action.targetFrame == nil {  // target=_blank inside the studio: open it here
                webView.load(action.request)
                return decisionHandler(.cancel)
            }
            decisionHandler(.allow)
        case .openOutside:
            // the test build's studio door: the studio's sign-in (Cloudflare Access) left Virt, so its redirect is
            // simply not followed, rather than sending the simulator to Safari mid-test
            if testing && door == .tyler { return decisionHandler(.cancel) }
            // a friend's link that would leave Virt (the bundled page, or the website's address): added here instead
            if main, let url = action.request.url, let path = FriendLink.path(from: url) {
                linkArrived(path)
                return decisionHandler(.cancel)
            }
            if let url = action.request.url, Navigation.opensOutside(url) { UIApplication.shared.open(url) }
            decisionHandler(.cancel)
        case .block:
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        // the page showing is being replaced: nothing it says counts for a held link until the next one commits
        listening.loadStarted()
        readyWork?.cancel()
        Engine.shared.pageLoading()
        watchStart(of: webView.url)
    }

    private func bundledPage(for url: URL?) -> URL? {
        guard let manifest = BundleStore.shared.active?.manifest else { return nil }
        return Navigation.bundledPage(for: url, isPage: { manifest.isPage($0) })
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // a new document: it hasn't said anything yet, and what it says counts
        listening.committed()
        triedCache = false
        // a page is showing: an offline screen from a moment ago comes down (about:blank after signing out isn't one)
        if webView.url?.scheme != "about" { retriedQuietly = false; removeError() }
        hideSplash()
        updateStatusLine()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadsFinished += 1
        refresher.endRefreshing()
        hideSplash()
        matchStatusBar()
        // a setting changed while this page was loading: the next load starts with it, and this page hears it now
        if prefsStale {
            installScripts()
            if onTraining, doorsHost == nil { web.evaluateJavaScript(PrefsHub.shared.current.eventScript) { _, _ in } }
        }
        updateStatusLine()
        // Training listens for commands once its scripts have run; a message from the page says so sooner
        readyWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.onTraining else { return }
            Engine.shared.pageReady()
        }
        readyWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // the page that was showing is still there (unless the door changed since it loaded)
        listening.loadFailed()
        failed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        contentRestarts += 1
        // the test build's stand-in page is HTML given straight to the web view, with a made-up address: reloading would
        // fetch that address instead, so it's given again (Release always reloads, as before)
        if testHTML != nil, !bundled { loadStart() } else { webView.reload() }
        updateStatusLine()
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    // MARK: - Downloads (Training's share picture, when sharing isn't offered): saved, then the share sheet

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(suggestedFilename.isEmpty ? "download" : suggestedFilename)
        downloads[download] = url
        completionHandler(url)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = downloads.removeValue(forKey: download) else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = view
        present(sheet, animated: true)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloads[download] = nil
    }

    // MARK: - WKUIDelegate: the page's confirm() and alert() as native alerts, and new windows

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // window.open and target=_blank: Training's own pages open here; outside, only web pages, mail and phone
        // numbers go to iOS (audit M4); anything else is dropped
        if let url = action.request.url {
            if OpenLink.matches(url) {
                openedFromWebsite()
            } else if bundled, let page = bundledPage(for: url) {
                webView.load(URLRequest(url: page))
            } else {
                switch Navigation.choose(url, mainFrame: true, door: door ?? .friend, bundled: bundled) {
                case .load: webView.load(action.request)
                case .openOutside:
                    // a friend's link: added here, never Safari
                    if let path = FriendLink.path(from: url) { linkArrived(path) } else if Navigation.opensOutside(url) { UIApplication.shared.open(url) }
                case .block: break
                }
            }
        }
        return nil
    }

    /// Whether a bridge message from this origin is Training's own page on the door in use (the main frame is checked
    /// by the handler). No door, no messages.
    func acceptsBridge(scheme: String, host: String) -> Bool {
        guard let door else { return false }
        return Navigation.isTrainingOrigin(scheme: scheme, host: host, door: door, bundled: bundled)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        presentOrSkip(a) { completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        presentOrSkip(a) { completionHandler(false) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        a.addTextField { $0.text = defaultText }
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(a.textFields?.first?.text) })
        presentOrSkip(a) { completionHandler(nil) }
    }

    private func presentOrSkip(_ a: UIAlertController, otherwise: () -> Void) {
        guard presentedViewController == nil, view.window != nil else { return otherwise() }
        present(a, animated: true)
    }

    // MARK: - The test build's status line (UI tests read it)

    private func addTestStatus() {
        let l = UILabel()
        l.numberOfLines = 0
        l.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        l.textColor = .white
        l.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        l.accessibilityIdentifier = "virt-status"
        l.translatesAutoresizingMaskIntoConstraints = false
        // each runs the Live Activity's own intent, the way the system does for a lock-screen press
        let press: (TimerCommand) -> Void = { c in _ = Task { _ = try? await TimerCommandIntent(c).perform() } }
        var actions: [(String, () -> Void)] = TimerCommand.allCases.map { c in (c.rawValue, { press(c) }) }
        // three Log set presses in the same moment (a double tap, or iOS handing one press over more than once)
        actions.append(("log3", { for _ in 0..<3 { press(.log) } }))
        // Log set with the page asleep (or no page: iOS started Virt just for the press): held, then handed over
        // when the page is up again
        actions.append(("logheld", {
            Engine.shared.pageAsleepForTest()
            press(.log)
        }))
        // the page is up again (after logheld): what's held is handed over
        actions.append(("wake", { Engine.shared.pageReady() }))
        actions.append(("rest", { Engine.shared.startRest(seconds: 90) }))
        actions.append(("start", { Engine.shared.startToday() }))
        actions.append(("settings", { [weak self] in self?.showSettings() }))
        // the Lock Screen's Finish for a walk, through the Live Activity's own intent
        actions.append(("walkstop", { _ = Task { _ = try? await WalkCommandIntent(.stop).perform() } }))
        // the server says this sign-in is gone (the test build never asks it)
        actions.append(("ranout", { [weak self] in Task { @MainActor in await self?.signInRanOut(.ranOut) } }))
        // the page loaded again (the stand-in page can't reload itself: its address isn't really it)
        actions.append(("reload", { [weak self] in self?.loadStart() }))
        let buttons = UIStackView(arrangedSubviews: actions.map { name, run -> UIButton in
            let b = UIButton(type: .system, primaryAction: UIAction(title: name) { _ in run() })
            b.accessibilityIdentifier = "dbg-\(name)"
            b.tintColor = .virtGold
            b.titleLabel?.adjustsFontSizeToFitWidth = true
            return b
        })
        buttons.distribution = .fillEqually
        buttons.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        let stack = UIStackView(arrangedSubviews: [l, buttons])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -60),
        ])
        statusLine = l
        Engine.shared.onChange = { [weak self] in self?.updateStatusLine() }
        updateStatusLine()
    }

    private func updateStatusLine() {
        guard let l = statusLine else { return }
        // the first screen shows on its own (its buttons sit where the status line does)
        l.superview?.isHidden = doorsHost != nil
        let host = web?.url?.host ?? "none"
        // which session the page was handed (VirtCore's AccountPlan): Virt's own, the old one, or Tyler's owner session
        var account = "none"
        if let s = friendSession { account = s.isOwner ? "owner" : s.isVirt ? "virt" : "old" }
        l.text = Engine.shared.status + " · host \(host)" + (errorHost != nil ? " · offline screen" : "") + " · error \(lastError)"
            + " · door \(door?.rawValue ?? (doorsHost != nil ? "asking" : "none"))\(guest ? " guest" : "")"
            + " · account \(account)"
            + " · page \(String((web?.url?.absoluteString ?? "none").prefix(48)))"
            + " · bundle \(BundleStore.shared.active?.version ?? "none")\(BundleStore.shared.note)"
            + " · prefs sent \(PrefsHub.shared.sent)"
            + " · style \(SoundBoard.shared.style.rawValue)"
        // fasting's own part, added on its own (the line above is already a long sum for the type checker)
        let fasting = FastingHub.shared.status
        l.text = (l.text ?? "") + " · " + fasting + " · loaded \(loadsFinished) · restarts \(contentRestarts)"
        // a friend's link (held on the phone, or none) and the scanner (Dec 17, 2026)
        let link = LinkInbox.current() != nil ? "held" : "none"
        l.text = (l.text ?? "") + " · link \(link) · links sent \(linksSent) · scan \(scanNote) · opens \(opensFromWebsite)"
        // walk or run's maps (Dec 18, 2026)
        l.text = (l.text ?? "") + " · walkmap \(walkHost != nil ? "up" : "down") · routemap \(routeHost != nil ? "up" : "down")"
        // over the live map the line stays readable by the UI tests but out of the screenshots and out of the way of
        // the map's own buttons (the test buttons aren't used there)
        let overMap = walkHost != nil
        l.textColor = overMap ? .clear : .white
        l.backgroundColor = overMap ? .clear : UIColor.black.withAlphaComponent(0.7)
        if let stack = l.superview as? UIStackView {
            stack.isUserInteractionEnabled = !overMap
            stack.arrangedSubviews.last?.isHidden = overMap
        }
        // Friends' push (Dec 18, 2026): iOS's setting, the token, what would be sent, and the last tap
        l.text = (l.text ?? "") + " · " + PushHub.shared.status
        view.bringSubviewToFront(l.superview ?? l)
    }
}

/// Hands the page's messages to the Engine. A separate object, so WebKit's strong hold on it doesn't keep the
/// controller alive.
///
/// Only Training's own page speaks here (Dec 2026, audit M4): the main frame, on the origin of the door in use
/// (Navigation.isTrainingOrigin). A message from an embedded frame or any other site, bound or not, is dropped before
/// it's read. WebKit calls this on the main thread, so each message is handled right here, in the order the page
/// posted them (no hop through a Task, which could reorder them).
final class BridgeHandler: NSObject, WKScriptMessageHandler {
    weak var shell: ShellController?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { self.handle(message) }
    }

    @MainActor private func handle(_ message: WKScriptMessage) {
        guard let shell, message.frameInfo.isMainFrame else { return }
        let origin = message.frameInfo.securityOrigin
        guard shell.acceptsBridge(scheme: origin.protocol, host: origin.host) else { return }
        let body = message.body
        // any message from the page, even one Virt doesn't read, says the page is up (the bundle's start watch)
        shell.bridgeSpoke()
        // and that it listens: a friend's link held on the phone goes to it now (VirtCore's LinkPlan)
        shell.pageSpokeForLinks()
        // the page's first word (`ready`): the page is up, so held commands go to it, and nothing more (VirtCore's
        // BridgeMessage.isReady): never the board (no sign of the workout: no screen awake, no live workout) and never
        // proof a bundle works
        if BridgeMessage.isReady(object: body) { return shell.pagePosted() }
        // a signed-in screen has drawn (`shown`, Dec 20): proof the bundle works, nothing else (BridgeMessage.isShown)
        if BridgeMessage.isShown(object: body) { shell.pageHealthy(); return shell.pagePosted() }
        // the You tab's settings, sign out and Delete account (VirtCore's AppRequest): a bad key or value is ignored,
        // and none of these ever goes to the Engine
        if AppRequest.isRequest(object: body) {
            if let r = AppRequest.decode(object: body) { shell.pageAsked(r, checked: UnsentAsk.checked(object: body)) }
            return
        }
        // the page's answer about what isn't saved yet (docs/unsent-2026-12.md): for the question Virt asked, nothing else
        if UnsentAsk.isAnswer(object: body) {
            if let a = UnsentAsk.answer(object: body) { shell.answerUnsent(id: a.id, a.unsent) }
            return
        }
        // a sent walk's map (docs/walk-send-map.md): before the walk's own messages, whose types start the same
        if RouteShareMessage.isMessage(object: body) {
            if let m = RouteShareMessage.decode(object: body) { shell.routeShareAsked(m) }
            shell.pagePosted()
            return
        }
        // who a walk is with (docs/walk-bridge.md, "Walking together"): before the walk's own messages too
        if TogetherMessage.isMessage(object: body) {
            if let m = TogetherMessage.decode(object: body), shell.togetherSession != nil { Engine.shared.togetherAsked(m) }
            shell.pagePosted()
            return
        }
        // a walk (docs/walk-bridge.md): never the timer's path
        if WalkMessage.isWalk(object: body) {
            if let w = WalkMessage.decode(object: body) {
                shell.pageHealthy()
                Engine.shared.receiveWalk(w)
            }
            shell.pagePosted()
            return
        }
        // a guest's "Sign in with Apple" on the try-a-workout page: Virt's own first screen
        if BridgeMessage.isGuestSignIn(object: body) { return shell.guestWantsSignIn() }
        // You's "Account and app settings" row: Virt's own settings sheet (sign out, Delete account)
        if BridgeMessage.isOpenSettings(object: body) { return shell.settingsFromPage() }
        // out of range, too long, or not a message: ignored (VirtCore's Limits)
        guard let m = BridgeMessage.decode(object: body) else { return }
        if BundleCheck.healthy(m) { shell.pageHealthy() }
        // fasting (docs/fasting-2026-12.md): its own side, never the timer's
        if case .fasting(let f) = m { shell.fastingFromPage(f) } else { Engine.shared.receive(m) }
        shell.pagePosted()
    }
}

/// Virt's own messages from a friend's page (not the website's `kinetic` bridge): only "signedOut", only from
/// app.virtstrength.com's main frame (in bundled mode, the bundle's own page too). A separate object, so WebKit's strong hold on it doesn't keep the controller alive.
final class AccountHandler: NSObject, WKScriptMessageHandler {
    weak var shell: ShellController?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, Navigation.isFriendOrigin(scheme: origin.protocol, host: origin.host, bundled: BundleMode.on),
              (message.body as? [String: Any])?["type"] as? String == "signedOut" else { return }
        Task { @MainActor in self.shell?.pageSignedOut() }
    }
}

/// A label with room around its text (the no-signal note).
final class PaddedLabel: UILabel {
    override func drawText(in rect: CGRect) { super.drawText(in: rect.insetBy(dx: 14, dy: 7)) }
    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize
        return CGSize(width: s.width + 28, height: s.height + 14)
    }
}

/// The plain offline screen: what happened, and Retry.
struct OfflineView: View {
    let detail: String
    /// "the studio" (Tyler's door, the test build's) or "Virt right now" (everyone's): "Can't reach Virt right now".
    var place = "the studio"
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            // the flat cream V (Dec 4) is transparent, so it sits on the page black as it is
            Image("VirtMark").resizable().scaledToFit().frame(width: 96, height: 96)
            Text("Can't reach \(place)").font(.title2.weight(.semibold)).foregroundStyle(Color.virtText)
            Text("Check the connection, then try again. A workout in progress is saved on the page and picks up where it was.")
                .font(.body).foregroundStyle(Color.virtMuted).multilineTextAlignment(.center)
            Text(detail).font(.footnote).foregroundStyle(Color.virtMuted.opacity(0.7)).multilineTextAlignment(.center)
            Button(action: retry) {
                Text("Retry").font(.headline).frame(maxWidth: 220).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.virtGold)
            .foregroundStyle(Color.virtOnGold)
            .accessibilityIdentifier("retry")
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.virtPage)
    }
}

extension UIColor {
    /// A CSS color as getComputedStyle gives it: "rgb(r, g, b)" or "rgba(r, g, b, a)". nil if it's see-through.
    convenience init?(css: String?) {
        guard let css, let open = css.firstIndex(of: "("), let close = css.lastIndex(of: ")") else { return nil }
        let n = css[css.index(after: open)..<close].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard n.count >= 3, (n.count < 4 || n[3] > 0.5) else { return nil }
        self.init(red: n[0] / 255, green: n[1] / 255, blue: n[2] / 255, alpha: 1)
    }

    /// True for a light color (dark status bar text on it).
    var isLight: Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getRed(&r, green: &g, blue: &b, alpha: &a) else { return false }
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.6
    }
}
