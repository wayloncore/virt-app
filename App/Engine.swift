import ActivityKit
import AVFoundation
import UIKit
import UserNotifications
import VirtCore
import WidgetKit

/// The web shell, as the Engine sees it: it hands commands to the page and can bring Training's front page up.
@MainActor protocol PageCommands: AnyObject {
    func send(_ command: TimerCommand)
    func send(page command: PageCommand)
    /// Hands the page a command and says afterward whether the page took it (false: the web view couldn't run it,
    /// say its page process was ended while the phone was locked).
    func send(page command: PageCommand, done: @escaping @MainActor (Bool) -> Void)
    /// Shows Training's front page unless a workout is going (Navigation.todayAction).
    func goToToday(midWorkout: Bool)
    /// The first-time reminders ask.
    func askAboutReminders()
    /// Walk or run (Dec 18, 2026): the live map over Training, taken away, and a kept route's full-screen map.
    func showWalkMap()
    func hideWalkMap()
    func showRouteMap(id: String)
    /// Walking together (Jan 1, 2027): whoever is signed in on the friends' door, for the one thing the app itself sends.
    var togetherSession: FriendSession? { get }
}

/// The native side of Training: it hears the page's messages, keeps the timer state (VirtCore's TimerBoard), and
/// turns it into the four things the web can't do well: the zero sound with the phone locked (the sound keeper), the Live
/// Activity, the screen kept awake, and the chime and buzz while the app is open.
///
/// Nothing here leaves the phone, with one exception, pending Tyler's approval with the website's switch: a walk with a
/// friend, while both said yes, sends its time, distance and state (App/WalkTogether.swift). No analytics, no AI.
@MainActor final class Engine {
    static let shared = Engine()

    private(set) var board = TimerBoard()
    weak var page: PageCommands?
    /// For the test build's status line.
    var onChange: (() -> Void)?
    private(set) var activityNote = "off"

    private var activity: Activity<VirtTimerAttributes>?
    /// Keeps the activity up between two of the page's steps (VirtCore's ActivityPlan, audit H2).
    private var activityPlan = ActivityPlan()
    /// Ends a kept activity once its grace has run out, if nothing else refreshed first.
    private var activityEndTimer: Timer?
    /// Updates go to the activity one at a time, newest wins (each refresh used to start its own update, in no
    /// guaranteed order).
    private var activityQueued: TimerDisplay?
    private var activityQueuedStale: Date?
    private var activityUpdating = false
    /// The countdown whose activity he swiped away (audit M7): not brought back until the next one.
    private var dismissal = ActivityDismissal()
    private var activityShownKey: String?
    private var chimeTimer: Timer?
    /// The walk going, if one is (VirtCore's WalkBoard), its route (on this phone only), and its sensors.
    var walk: WalkBoard?
    var walkRoute: [[Double]] = []
    /// A walk waiting for iOS's answer about location (VirtCore's WalkAsk): nothing of it has started.
    var walkAsk = WalkAsk()
    var walkWaiting: (id: String, title: String?, options: WalkStartOptions)?
    let walkTracker = WalkTracker()
    /// Who the walk is with, live (Jan 1, 2027; VirtCore's WalkTogether): only once the page says so.
    var together: WalkTogether?
    /// Said for a walk still waiting for iOS's answer about location.
    var togetherHeld: TogetherMessage?
    var walkFixesSinceSave = 0
    /// When the walk file was last written: at least every 5 s while fixes come in with Virt
    /// in front, 15 s with it away (a kill loses at most that much, and the straight line over the gap is added back).
    var walkSavedAt: Date?
    /// Precise Location is off for Virt (`walkPrecise`).
    var walkRough = false
    var walkEventTimer: Timer?
    var walkEventTicks = 0
    /// Whether the finished walk's route was kept on the phone for the page's answer (nil: not finished yet).
    var walkRouteKept: Bool?
    /// A walk found going at launch: the live map comes up once Training does.
    var walkMapAtLaunch = false
    /// The map's Finish is showing the whole route for a moment (the shell lets go of it).
    var mapHeld = false
    /// The walk ended with Virt away (the Lock Screen's Finish, or the quiet rule), this launch: its card may stay on the
    /// Lock Screen a while (VirtCore's WalkRule.display).
    var walkEndedAway = false
    /// When the Live Activity was last given the walk (at most every 10 s from fixes).
    var walkActivityAt: Date?
    /// Looks again when the sound keeper's rule lapses by itself (SoundKeeper.nextCheck).
    private var keeperStopTimer: Timer?
    /// True while Virt isn't on the screen (from the moment it starts to leave: the lock, the Home Screen, Control
    /// Center), which is when the lock-screen sound keeper runs. The test build's `-uitest-keeper-away` keeps it true
    /// so the UI tests can watch the keeper with the app open.
    private var away = false
    private let keeperAwayForTest = ProcessInfo.processInfo.arguments.contains("-uitest-keeper-away")
    private var tickTimers: [Timer] = []
    /// The zero whose sound has started (its identifier and end), so arming again never plays it twice.
    private var soundStarted: String?
    private var quietTimer: Timer?
    private var askedAboutReminders = false
    /// Log set from the lock screen: one press is one set (VirtCore's LogPress).
    private var logPress = LogPress()
    /// Log set presses the page hasn't been handed yet (no page, or it was loading): kept on the phone and handed over
    /// when Training is up (VirtCore's PendingLogs).
    private var pendingLogs = PendingLogs()
    /// The page's own word on whether a workout is open (`live` on `today`), and when it said it. nil from a page that
    /// doesn't say.
    private var pageLive: Bool?
    private var pageLiveAt: Date?
    /// Which screen the page says it's on (`screen` on `today`), and when it said it; nil from a page that doesn't say
    /// (the screen then stays awake only while a countdown runs). Forgotten when a new page loads.
    private var pageScreen: WorkoutScreen?
    private var pageScreenAt: Date?
    /// The last copies kept on the phone, so they're written only when they change.
    private var keptBoard: TimerBoard.Snapshot?
    private var keptLive: LiveWorkout.Memory?
    /// Commands for the page that wait until Training has loaded (Siri, widgets, reminders).
    private var queue = CommandQueue()
    /// The last `today` the page sent (also in the shared keychain, for the widgets).
    private(set) var today: TodayInfo?
    /// For the test build's status line.
    private(set) var lightTaps = 0
    private(set) var sentCommands: [String] = []

    // MARK: - Start

    func launched() {
        SoundBoard.shared.setUp()
        // a launch in the background (a lock-screen press, a Siri rest) is away; a normal launch comes to the screen
        away = UIApplication.shared.applicationState == .background
        BackgroundSound.shared.onChange = { [weak self] in self?.refresh() }
        // the workout as it was when Virt last ran (iOS may have ended the app since): a lock-screen button that woke
        // this launch still finds the set to log and keeps the Live Activity
        let now = Date()
        board = TimerBoard.restored(from: TimerBoard.Snapshot.decode(UserDefaults.standard.data(forKey: TimerBoard.Snapshot.key)), now: now)
        keptBoard = board.snapshot
        if let m = LiveWorkout.Memory.decode(UserDefaults.standard.data(forKey: LiveWorkout.Memory.key)) {
            keptLive = m
            // the page's own word carries across the launch, until the page speaks again
            if m.fromPage, m.stillLive(now: now) { pageLive = true; pageLiveAt = m.seenAt }
        }
        pendingLogs = PendingLogs.decode(UserDefaults.standard.data(forKey: PendingLogs.key)) ?? PendingLogs()
        today = SharedStore.loadToday()
        Reminders.shared.registerCategory()
        refreshReminders()
        // fasting's kept copy and what iOS has pending (nothing is changed at launch: App/Fasting.swift)
        FastingHub.shared.launched()
        // an activity left from before the app was closed: keep one to update, end any extra
        let left = Activity<VirtTimerAttributes>.activities
        activity = left.first
        for extra in left.dropFirst() { Task { await extra.end(nil, dismissalPolicy: .immediate) } }
        // a walk that was going when iOS ended Virt: it carries on (or its file goes, if it can't be one any more)
        restoreWalk(now: now)
        // walk or run's routes: a finished one nobody answered for 24 hours, and anything damaged, goes
        RouteStore.shared.cleanUp(now: now)
        // the workout timer never schedules a notification (Tyler, Nov 27: "I don't want all those notifications"):
        // any left waiting from an earlier build go
        UNUserNotificationCenter.current().getPendingNotificationRequests { reqs in
            let ids = TimerAlerts.pendingToRemove(reqs.map(\.identifier))
            if !ids.isEmpty { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids) }
        }
        refresh()
    }

    // MARK: - In

    func receive(_ message: BridgeMessage) {
        // the workout timer needs no notification permission (the sound keeper plays the zeros): only turning on the
        // reminders asks iOS (Reminders.swift)
        switch message {
        case .today(let t): return receiveToday(t)
        case .setLogged:
            if UIApplication.shared.applicationState == .active {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                SoundBoard.shared.play(.set)
                lightTaps += 1
            }
        case .workoutFinish: SoundBoard.shared.play(.finish)
        default: break
        }
        // a walk and a workout never at once (VirtCore's WalkRule): while a walk goes, the page's workout and timer
        // starts are ignored
        guard WalkRule.acceptsTimer(message, walk: walk) else { return }
        // a finished or closed workout isn't live, whatever the last `today` said
        if case .workoutFinish = message, pageLive != nil { pageLive = false; pageLiveAt = Date() }
        if case .workoutClose = message, pageLive != nil { pageLive = false; pageLiveAt = Date() }
        let wasGoing = board.workout != nil
        board.apply(message, now: Date())
        refresh()
        if wasGoing != (board.workout != nil) { refreshReminders() }
        // the workout's over: its alerts leave Notification Center too
        if wasGoing && board.workout == nil { clearDeliveredTimerAlerts(everything: true) }
    }

    // MARK: - Today, for the widgets, Siri and the reminders

    private func receiveToday(_ t: TodayInfo) {
        var t = t
        t.receivedAt = Date()
        if let live = t.live {
            pageLive = live
            pageLiveAt = t.receivedAt
            keepLive(now: Date())
        }
        let changed = !t.samePlan(as: today)
        today = t
        SharedStore.saveToday(t)
        #if DEBUG
        LockedRead.recheck()
        #endif
        if changed { WidgetCenter.shared.reloadAllTimelines() }
        pageScreen = t.workoutScreen
        pageScreenAt = t.receivedAt
        applyAwake(now: Date())
        armQuietCheck()
        refreshReminders()
        maybeAskAboutReminders()
        onChange?()
    }

    /// Someone signed out of a door (Virt's settings, or a friend's page): the widgets, Siri's "today" and the
    /// reminders forget that person's day, any timer and its Live Activity end, and the friendly reminders ask comes
    /// again for whoever signs in next.
    /// `keepingWork`: a sign-in ran out with work not saved yet (VirtCore's `KeptWork`): a walk going, or finished and
    /// not answered, and sets logged from the Lock Screen that the page hasn't heard, stay for the same person's next
    /// sign-in.
    func startFresh(keepingWork: Bool = false) {
        // a walk waiting for iOS's answer about location isn't the next person's
        walkAsk.cancel()
        walkWaiting = nil
        if !keepingWork { endWalk() }
        page?.hideWalkMap()
        board = TimerBoard()
        queue = CommandQueue()
        if !keepingWork {
            pendingLogs = PendingLogs()
            keepPendingLogs()
        }
        pageLive = nil
        pageLiveAt = nil
        pageScreen = nil
        pageScreenAt = nil
        refresh()
        clearDeliveredTimerAlerts(everything: true)
        today = nil
        SharedStore.clear()
        WidgetCenter.shared.reloadAllTimelines()
        Reminders.shared.enabled = nil
        Reminders.shared.movedTo = nil
        askedAboutReminders = false
        askNote = "not yet"
        refreshReminders()
    }

    func refreshReminders() {
        Reminders.shared.refresh(today: today, workoutGoing: board.workout != nil)
        // reminders on or off, from anywhere (the sheet, the page, the first-time ask): the page hears it
        PrefsHub.shared.update()
        onChange?()
    }

    /// The friendly ask, once, the first time Training says which days he trains and when, or that he trains any
    /// days (then it offers the streak's morning nudge; VirtCore's `ReminderLine.readyToAsk`). Never mid-workout.
    private func maybeAskAboutReminders() {
        guard Reminders.shared.enabled == nil, !askedAboutReminders else { return }
        guard board.workout == nil else { askNote = "later (mid-workout)"; return }
        guard ReminderLine.readyToAsk(today) else {
            askNote = "waiting for days and time"
            return
        }
        askedAboutReminders = true
        askNote = page == nil ? "no page" : "asked"
        page?.askAboutReminders()
    }

    /// For the test build's status line: what the reminders ask did.
    var askNote = "not yet"

    // MARK: - Commands for the page (Siri, widgets, quick actions, reminders)

    /// Opens Training to today and starts today's workout (once the page is ready).
    func startToday() {
        page?.goToToday(midWorkout: board.midWorkout(now: Date()))
        flush(queue.add(.startToday(since: Date()), now: Date()))
    }

    /// Opens Training to today (a widget tap, a reminder).
    func openToday() {
        page?.goToToday(midWorkout: board.midWorkout(now: Date()))
    }

    /// A rest from Siri, Shortcuts or a quick action: Virt starts it at once (alert, Live Activity), and the page
    /// takes it over when it hears.
    func startRest(seconds: Int) {
        let now = Date()
        guard WalkRule.acceptsTimerCommand(walk: walk) else { return }  // never a rest during a walk
        board.startNativeRest(seconds: seconds, now: now)
        refresh()
        flush(queue.add(.rest(endsAt: now.addingTimeInterval(TimeInterval(seconds))), now: now))
    }

    /// A new page is loading in the web view: commands wait.
    func pageLoading() {
        queue.pageLoading()
        // the new page says its screen again on load; until then, the plain rule
        pageScreen = nil
        pageScreenAt = nil
        applyAwake(now: Date())
    }

    /// Training is up and listening: send what's waiting, and the Log set presses it hasn't heard yet.
    func pageReady() {
        let now = Date()
        flush(queue.pageReady(now: now))
        let held = pendingLogs.take(now: now)
        keepPendingLogs()
        for c in held { deliver(c) }
        // a walk found running at page load: the page hears it straight away
        if walk != nil { sendWalkEvent() }
        // and a walk or run iOS ended Virt during comes back on its map
        if walkMapAtLaunch, let w = walk, w.active, w.walkOrRun {
            walkMapAtLaunch = false
            page?.showWalkMap()
        }
    }

    /// A Log set press for the page: handed over now when Training is up, otherwise held (on the phone) until it is.
    /// If the web view couldn't run it, it's held again; the page drops a press whose id it has already logged.
    private func deliver(_ cmd: PageCommand) {
        guard let page, queue.ready else { return hold(cmd) }
        if case .log = cmd { sentCommands.append("log") }
        page.send(page: cmd) { [weak self] took in
            if !took { self?.hold(cmd) }
        }
    }

    private func hold(_ cmd: PageCommand) {
        pendingLogs.hold(cmd)
        keepPendingLogs()
        onChange?()
    }

    private func keepPendingLogs() {
        UserDefaults.standard.set(pendingLogs.isEmpty ? nil : pendingLogs.encoded(), forKey: PendingLogs.key)
    }

    /// For the test build: the page counts as not ready (asleep, or iOS started Virt for a press with no screen), so
    /// the next presses are held; `pageReady()` hands them over.
    func pageAsleepForTest() { queue.pageLoading() }

    private func flush(_ commands: [PageCommand]) {
        for c in commands {
            page?.send(page: c)
            switch c {
            case .startToday: sentCommands.append("startToday")
            case .rest(let s): sentCommands.append("rest \(s)")
            case .timer(let t): sentCommands.append(t.rawValue)
            case .button(let t, _): sentCommands.append(t.rawValue)
            case .log: sentCommands.append("log")
            case .walkButton(let w, _): sentCommands.append(w.rawValue)
            case .walk: break
            }
        }
        if !commands.isEmpty { onChange?() }
    }

    /// Sounds turned off or on: the sound keeper stops or starts.
    func soundsChanged() { refresh() }

    /// The sound style changed: the keeper's zeros get the new sound.
    func soundStyleChanged() { refresh() }

    /// A lock-screen or Dynamic Island button, Control Center's Log set, or the test build's buttons. They run in
    /// Virt's process with the phone locked, so nothing here asks iOS for anything or needs the phone unlocked.
    func command(_ c: TimerCommand) {
        let now = Date()
        // one clock: no timer button or Log set during a walk (WalkRule)
        guard WalkRule.acceptsTimerCommand(walk: walk) else { return }
        if c == .log {
            // one press, one set: a burst counts once, and nothing goes with no set left to log (#573). It goes with the
            // moment it was pressed and its own id, so the page's rest lines up and a repeat is dropped.
            let cmd = logPress.press(board: &board, now: now, id: UUID().uuidString)
            refresh()
            if let cmd { deliver(cmd) }
            return
        }
        board.apply(c, now: now)
        refresh()
        // with the moment it was pressed, so a page that reads it doesn't lose the time it slept (audit M2)
        page?.send(page: .button(c, at: now))
    }

    /// The phone was unlocked: a `today` that couldn't be read at a locked launch is read now.
    func protectedDataAvailable() {
        if today == nil, let t = SharedStore.loadToday() {
            today = t
            refreshReminders()
        }
    }

    /// Virt is leaving the screen (the lock, the Home Screen, Control Center): the sound keeper takes over the zeros
    /// while a workout is going. It starts here, while Virt is still in front, so iOS lets the audio start.
    func willResignActive() {
        away = true
        refresh()
    }

    func didEnterBackground() {
        away = true
        refresh()
    }

    func becameActive() {
        away = false
        refresh()
        refreshReminders()
        // Virt's open: no workout-timer alert stays on the Lock Screen or in Notification Center
        clearDeliveredTimerAlerts(everything: true)
        // iOS's notification setting may have changed in Settings: the page hears the prefs again
        PrefsHub.shared.cameForward()
        // and fasting's notifications go in place again (none while iOS has them off)
        FastingHub.shared.cameForward()
        // a walk going: the map and the page have everything from while Virt was away, then the page once a second
        // (a finished walk still waiting for Save or Discard too: the page may have slept through its end)
        if let w = walk {
            if w.active, WalkLive.shared.shown { WalkLive.shared.update(board: w, route: walkRoute) }
            sendWalkEvent()
            armWalkEvents()
        }
        // a walk waiting for iOS's answer about location: read it again (the answer may have come while Virt was away)
        // (still unanswered after a second look: the page hears the 0-second denied), and a walk going with location
        // unanswered (an Allow Once that ran out) is asked now, the only time iOS shows its question
        walkCameForward()
        // a finished route nobody answered for 24 hours goes (at most hourly)
        RouteStore.shared.cleanUp()
        // Friends' push: registered again if iOS allows it (never asked here), and Friends' delivered notifications go if
        // the page is on Friends (App/Push.swift)
        PushHub.shared.cameForward()
    }

    // MARK: - The screen kept awake (only in the workout)

    /// VirtCore's rule: on the workout screen when the page says which screen it's on; otherwise only while a
    /// countdown runs.
    func keepAwake(now: Date) -> Bool {
        // never for a walk, a part of a workout or not: it measures with the phone locked, and a screen kept lit in a
        // pocket is the biggest drain there is
        walk?.active != true && board.keepAwake(now: now, screen: pageScreen, screenSaidAt: pageScreenAt)
    }

    private func applyAwake(now: Date) {
        UIApplication.shared.isIdleTimerDisabled = keepAwake(now: now)
    }

    // MARK: - Live workouts (no launch clip during one; the sound keeper plays its zeros)

    /// True while a workout is live: the page's word when it gives one, Virt's own rule otherwise (VirtCore's
    /// LiveWorkout).
    func liveWorkout(now: Date) -> Bool {
        LiveWorkout.isLive(pageLive: pageLive, pageSaidAt: pageLiveAt, board: board, now: now)
    }

    /// At a fresh launch or a scene iOS built again: was a workout live when Virt last ran?
    func liveAtLaunch(now: Date) -> Bool {
        liveWorkout(now: now) || (keptLive?.stillLive(now: now) ?? false)
    }

    /// Keeps the board and the live state on the phone (UserDefaults: readable with the phone locked after its first
    /// unlock, which is when the lock-screen buttons run), only when they change.
    private func keep(now: Date) {
        let snap = board.snapshot
        if snap != keptBoard {
            keptBoard = snap
            UserDefaults.standard.set(snap.encoded(), forKey: TimerBoard.Snapshot.key)
        }
        keepLive(now: now)
    }

    private func keepLive(now: Date) {
        let live = liveWorkout(now: now)
        if let k = keptLive, k.live == live, k.fromPage == (pageLive != nil), !live || now.timeIntervalSince(k.seenAt) < 30 { return }
        let m = LiveWorkout.Memory(live: live, seenAt: now, fromPage: pageLive != nil)
        keptLive = m
        UserDefaults.standard.set(m.encoded(), forKey: LiveWorkout.Memory.key)
    }

    // MARK: - Out

    func refresh() {
        let now = Date()
        board.expireNative(now: now)
        updateKeeper(now: now)
        updateActivity(now: now)
        applyAwake(now: now)
        armChime(now: now)
        armQuietCheck()
        keep(now: now)
        // each time Virt runs, the timer alerts already delivered go (one still sounding stays while in the background)
        clearDeliveredTimerAlerts(everything: UIApplication.shared.applicationState == .active)
        onChange?()
    }

    /// Takes the workout timer's delivered alerts out of Notification Center and off the Lock Screen (VirtCore's
    /// TimerAlerts). Reminders are never touched.
    private func clearDeliveredTimerAlerts(everything: Bool) {
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { list in
            let ids = TimerAlerts.toRemove(delivered: list.map { (id: $0.request.identifier, at: $0.date) }, now: Date(),
                                           everything: everything)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    /// The zero sound with the phone locked (Tyler, Nov 27): the sound keeper (App/BackgroundSound.swift) is on while a
    /// workout is going, Virt is away and Sounds is on (VirtCore's SoundKeeper.shouldRun), with every zero ahead
    /// scheduled. There's no notification for a timer zero, in any case (Tyler, Nov 27: "I don't want all those
    /// notifications"): if the keeper can't play (a call took the audio), that zero is silent and the keeper comes back
    /// after. The Live Activity still shows the timer.
    private func updateKeeper(now: Date) {
        // while the workout is live, as build 111 does, never on a far-off zero alone (audit H3)
        // Off for now (Tyler, Dec 12: switching to another app mid-workout quieted, then stopped, his music; "take it
        // out of the lock screen and figure out and build that later"). With the phone locked or Virt away there's no
        // sound and Virt never touches the audio session; the Live Activity still shows the timer. Only the UI tests'
        // -uitest-keeper-away still runs the keeper, so its tests keep checking it for when it comes back.
        let run = keeperAwayForTest && SoundKeeper.shouldRun(soundsOn: SoundBoard.shared.enabled, away: true, board: board,
                                                             live: liveWorkout(now: now), now: now)
        // Sounds off: no zeros at all (a count-in already sounding stops)
        let cues = SoundBoard.shared.enabled ? SoundKeeper.cues(board: board, style: SoundBoard.shared.style, now: now) : []
        BackgroundSound.shared.update(run: run, cues: cues, now: now)
        // look again when the rule can change by itself (the margin ends, the workout goes quiet past 45 minutes), so
        // the loop stops on time even if nothing else happens
        keeperStopTimer?.invalidate()
        keeperStopTimer = nil
        if run, let at = SoundKeeper.nextCheck(board: board, now: now) {
            let t = Timer(fire: at.addingTimeInterval(0.5), interval: 0, repeats: false) { _ in
                Task { @MainActor in self.refresh() }
            }
            RunLoop.main.add(t, forMode: .common)
            keeperStopTimer = t
        }
    }

    /// The Live Activity follows the board (VirtCore's ActivityPlan): shown and updated while there's something to
    /// show; kept up, with what's next in words, for a short grace between two of the page's steps (iOS won't start a
    /// new one with Virt in the background, audit H2); ended at once when the workout is over.
    private func updateActivity(now: Date) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            activityNote = "not allowed"
            return
        }
        // a walk shows instead of the timer (they never run at once); one that's finished only for a while, and never
        // over a timer (VirtCore's WalkRule.display)
        let display = WalkRule.display(walk: walk, endedAway: walkEndedAway, timer: board.display(now: now), now: now)
        let step = activityPlan.next(display: display, workoutGoing: board.workout != nil || display?.walk != nil, now: now)
        walkActivityAt = now
        switch step {
        case .show(let d):
            cancelActivityEnd()
            // stale at the zero: the system draws it again then, and the view moves on to the step running now
            show(d, stale: d.endsAt, allowNew: true)
        case .hold(let d, let until):
            show(d, stale: until, allowNew: false)
            armActivityEnd(at: until)
            if activity != nil { activityNote = "on (between)" }
        case .end:
            cancelActivityEnd()
            endActivity()
        }
    }

    /// What a swipe-away is remembered by: the countdown's id, or between sets the shown step's.
    private func activityKey(_ d: TimerDisplay) -> String { board.countdown?.id ?? d.id }

    private func show(_ d: TimerDisplay, stale: Date?, allowNew: Bool) {
        // swiped away from the lock screen: not brought back for this countdown (audit M7)
        if let a = activity, a.activityState == .dismissed {
            activity = nil
            activityQueued = nil
            // what he swiped away is what it was showing, not what comes next
            dismissal.dismissed(key: activityShownKey ?? activityKey(d))
        }
        if let a = activity, a.activityState == .active || a.activityState == .stale {
            activityQueued = d
            activityQueuedStale = stale
            activityShownKey = activityKey(d)
            pumpActivity()
            activityNote = "on"
        } else if allowNew, dismissal.mayStart(key: activityKey(d)) {
            do {
                activity = try Activity.request(attributes: VirtTimerAttributes(title: (d.walk == nil ? nil : walk?.title) ?? board.title),
                                                content: ActivityContent(state: d, staleDate: stale), pushType: nil)
                activityShownKey = activityKey(d)
                activityNote = "on"
            } catch {
                activity = nil
                activityNote = "error: \(error.localizedDescription)"
            }
        } else {
            activity = nil
            activityNote = dismissal.key == nil ? "off" : "off (dismissed)"
        }
    }

    /// One update at a time, in order; only the newest waiting one is sent.
    private func pumpActivity() {
        guard !activityUpdating else { return }
        activityUpdating = true
        Task { @MainActor in
            while let next = self.activityQueued, let a = self.activity {
                let stale = self.activityQueuedStale
                self.activityQueued = nil
                await a.update(ActivityContent(state: next, staleDate: stale))
            }
            self.activityQueued = nil
            self.activityUpdating = false
        }
    }

    private func endActivity() {
        activityQueued = nil
        // the workout's over: a new one may show its activity again
        if board.workout == nil { dismissal.workoutEnded() }
        guard let a = activity else { return }
        activity = nil
        activityNote = "off"
        Task { await a.end(nil, dismissalPolicy: .immediate) }
    }

    private func armActivityEnd(at until: Date) {
        activityEndTimer?.invalidate()
        let t = Timer(fire: until.addingTimeInterval(0.5), interval: 0, repeats: false) { _ in
            Task { @MainActor in self.updateActivity(now: Date()) }
        }
        RunLoop.main.add(t, forMode: .common)
        activityEndTimer = t
    }

    private func cancelActivityEnd() {
        activityEndTimer?.invalidate()
        activityEndTimer = nil
    }

    /// While the app is open: the zero's sound with its three-second count-in (Nov 27; VirtCore's `LeadIn`: the beats
    /// at -3, -2 and -1 s, or the ones that still fit, then the zero sound on the zero), and a strong buzz at the exact
    /// zero (away from the screen, the sound keeper plays the same sound instead).
    private func armChime(now: Date) {
        chimeTimer?.invalidate()
        chimeTimer = nil
        tickTimers.forEach { $0.invalidate() }
        tickTimers = []
        let ahead = board.alerts(now: now).min(by: { $0.fireAt < $1.fireAt })
        let aheadKey = ahead.map { SoundKeeper.key(identifier: $0.identifier, fireAt: $0.fireAt) }
        // a count-in for a zero that was paused, moved or skipped stops (with Sounds off, every one)
        SoundBoard.shared.stopCountIn(keeping: SoundBoard.shared.enabled ? aheadKey : nil, now: now)
        guard let next = ahead, let key = aheadKey else { return }
        let cue = next.cue
        chimeTimer = exactTimer(at: next.fireAt) { self.zero(cue) }
        guard soundStarted != key else { return }
        // the sound starts on the first beat that fits, so the zero sound lands on the zero
        let beats = LeadIn.beats(zero: next.fireAt, now: now, length: next.length)
        let soundAt = next.fireAt.addingTimeInterval(-TimeInterval(beats))
        let zeroAt = next.fireAt
        // a second ahead of the first beat: SoundBoard turns the music down first (which can take most of a second),
        // then works out the beats and the start from that moment, so the zero sound still lands on the zero
        let armAt = soundAt.addingTimeInterval(-SoundBoard.armLead)
        let length = next.length
        if armAt > now {
            tickTimers.append(exactTimer(at: armAt) { self.zeroSound(cue, key: key, zeroAt: zeroAt, length: length) })
        } else {
            zeroSound(cue, key: key, zeroAt: zeroAt, length: length)
        }
    }

    private func exactTimer(at: Date, _ run: @escaping @MainActor () -> Void) -> Timer {
        let t = Timer(fire: at, interval: 0, repeats: false) { _ in Task { @MainActor in run() } }
        t.tolerance = 0
        RunLoop.main.add(t, forMode: .common)
        return t
    }

    /// The zero's sound with its count-in, while the app is open. Once per zero, and never one the sound keeper has
    /// played.
    private func zeroSound(_ cue: SoundCue, key: String, zeroAt: Date, length: TimeInterval?) {
        guard soundStarted != key else { return }
        soundStarted = key
        // the lock-screen sound keeper has it (scheduled or already sounding): never twice
        if BackgroundSound.shared.covers(key) { return }
        if UIApplication.shared.applicationState == .active, SoundBoard.shared.playZero(cue, key: key, zeroAt: zeroAt, length: length) {
            // the app's count-in has started: if Virt leaves the screen during it, it plays on, and the keeper doesn't
            // start a second one
            BackgroundSound.shared.appStarted(key)
        }
    }

    private func zero(_ cue: SoundCue) {
        if UIApplication.shared.applicationState == .active {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 1)
            }
        }
        refresh()
    }

    /// A workout the page never finished lets the screen sleep after a quiet spell; check once a minute while on.
    private func armQuietCheck() {
        let on = board.workout != nil || pageScreen == .workout || walk != nil
        if on && quietTimer == nil {
            quietTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
                Task { @MainActor in
                    self.applyAwake(now: Date())
                    // between sets, the activity goes once the workout's gone quiet
                    if self.board.countdown == nil { self.updateActivity(now: Date()) }
                    self.checkWalkQuiet(now: Date())
                }
            }
        } else if !on {
            quietTimer?.invalidate()
            quietTimer = nil
        }
    }

    /// The intro's stages so far this launch, for the test build's status line (AppCover records them; never saved).
    var introSeen: [String] = []

    /// One line for the test build: the timer, alerts, screen and activity.
    var status: String {
        let now = Date()
        var parts: [String] = []
        if let c = board.countdown { parts.append("timer \(c.id) \(c.paused ? "paused" : "running")") } else { parts.append("timer none") }
        if let e = board.countdown?.endsAt { parts.append("ends at \(Int(e.timeIntervalSince1970.rounded()))") }
        parts.append("alerts \(board.alerts(now: now).count)")
        parts.append(keepAwake(now: now) ? "awake on" : "awake off")
        if let s = pageScreen { parts.append("screen \(s.rawValue)") }
        parts.append("activity \(activityNote)")
        parts.append(board.workout.map { "workout \($0.title)" } ?? "no workout")
        parts.append("next \(board.nextSet?.label ?? "none")")
        // the Live Activity's name for the timer ("Rest", "Next exercise": VirtCore's RestWords)
        parts.append("label \(board.display(now: now)?.label ?? "none")")
        parts.append("today \(today?.title ?? "none")\(today?.done == true ? " done" : "")")
        parts.append("store \(SharedStore.note)")
        parts.append("reminders \(Reminders.shared.count) (ask \(askNote))")
        parts.append("taps \(lightTaps)")
        parts.append("sound \(SoundBoard.shared.last)")
        let keeper = BackgroundSound.shared
        parts.append("sound keeper \(keeper.state.rawValue)")
        parts.append("cue \(keeper.nextCueAt.map { String(Int($0.timeIntervalSince1970.rounded())) } ?? "none")")
        parts.append("keeper-seen \(keeper.history.isEmpty ? "none" : keeper.history.joined(separator: ">"))")
        parts.append("held \(pendingLogs.count)")
        parts.append(walk.map { "walk \($0.state.rawValue) \(Int($0.meters.rounded())) m" } ?? (walkAsk.asking ? "walk asking" : "walk none"))
        #if DEBUG
        parts.append("walk-asks \(walkTracker.asks)")
        if let w = walk { parts.append("walk-time \(Int(w.moving(at: Date())))") }
        #endif
        // walk or run: full units so far, and the kept routes (App/Routes.swift)
        parts.append("units \(walk?.fullUnits ?? 0)")
        parts.append(RouteStore.shared.status)
        parts.append(RouteCourier.shared.status)
        parts.append(TogetherCourier.shared.status + " line " + (together?.line(now: Date()).map { $0.word.isEmpty ? "numbers" : $0.word } ?? "none"))
        parts.append("pictures \(RoutePictures.shared.served)/\(RoutePictures.shared.refused)")
        #if DEBUG
        parts.append("locked-read \(LockedRead.summary)")
        parts.append("intents \(IntentAudit.summary)")
        #endif
        parts.append("sent \(sentCommands.isEmpty ? "none" : sentCommands.joined(separator: ","))")
        parts.append("intro \(introSeen.joined(separator: ">"))")
        return parts.joined(separator: " · ")
    }
}

// MARK: - Walks (docs/walk-bridge.md; the rules are VirtCore's WalkBoard)

extension Engine {
    /// The page's `walk.*` messages.
    func receiveWalk(_ m: WalkMessage) {
        let now = Date()
        switch m {
        case .start(let id, let title, let options):
            // one walk at a time: a start while one goes just says what's going (and a walk or run shows its map)
            if let w = walk, w.active {
                if w.walkOrRun { page?.showWalkMap() }
                return sendWalkEvent()
            }
            // a finished walk still waiting for its answer: the page hears that one (its summary, to Save or Discard)
            // instead of a start that would drop it
            if let w = walk, w.waitsForAnswer(now: now) { return sendWalkEvent() }
            // a walk may be a part of an open workout, never while a countdown runs (VirtCore's WalkRule)
            guard WalkRule.canStartWalk(board: board, now: now) else {
                return sendWalk(WalkEvent.refused(id: id, state: "busy", reason: "workout", now: now))
            }
            // what iOS says about location, read now (never a refusal remembered from before: he may have turned it
            // on in Settings since). Never asked: ask, and start nothing until iOS answers (`walkAuth`).
            switch walkAsk.start(id: id, auth: walkTracker.auth) {
            case .refuse:
                walkWaiting = nil
                return sendWalk(WalkEvent.refused(id: id, state: "denied", reason: "location", now: now))
            case .ask:
                walkWaiting = (id, title, options)
                walkTracker.ask()
                refresh()
            case .start:
                walkWaiting = nil
                beginWalk(id: id, title: title, options: options, now: now)
            case .wait, .recheck: break
            }
        case .stop(let id, _) where walkWaiting?.id == id:
            // the page gave up on a walk that was still waiting for iOS's answer: nothing started, nothing to send
            walkAsk.cancel(id: id)
            walkWaiting = nil
            refresh()
        case .pause(let id):
            guard var w = walk, w.id == id else { return }
            w.pause(now: now)
            walk = w
            walkChanged(now: now, save: true)
        case .resume(let id):
            guard var w = walk, w.id == id else { return }
            w.resume(now: now)
            walk = w
            walkChanged(now: now, save: true)
        case .stop(let id, let keep):
            // the page's Finish, or its answer (VirtCore's `stopIsTheAnswer`). A Finish: the last numbers, then the walk
            // and its route wait on the phone for Save walk or Discard, however it ended. An answer: the board goes
            // (`keep: false` discards the route now).
            guard var w = walk, w.id == id else { return }
            let answers = w.stopIsTheAnswer(keep: keep)
            w.stop(now: now)
            walk = w
            walkTracker.stop()
            if !answers {
                finishRoute(w, now: now)
                page?.hideWalkMap()
                walkChanged(now: now, save: true)
                break
            }
            if keep { finishRoute(w, now: now) } else { dropRoute(id) }
            page?.hideWalkMap()
            sendWalkEvent()
            endWalk()
        case .keep(let id):
            RouteStore.shared.keep(id: id)
            walkAnswered(id)
        case .discard(let id):
            RouteStore.shared.remove(id: id)
            walkAnswered(id)
        case .delete(let id):
            RouteStore.shared.remove(id: id)
            walkAnswered(id)
        case .map(let id):
            page?.showRouteMap(id: id)
        case .show:
            if let w = walk, w.active, w.walkOrRun { page?.showWalkMap() }
        }
        onChange?()
    }

    /// The page answered a finished walk (Save walk, Discard, or deleted it): the board waiting for it goes.
    private func walkAnswered(_ id: String) {
        guard let w = walk, w.id == id, w.state == .stopped else { return }
        endWalk()
    }

    /// The walk's lock-screen buttons (WalkCommandIntent runs in the app): applied at once, then handed to the page
    /// with the moment they were pressed.
    func walkCommand(_ c: WalkCommand) {
        let now = Date()
        guard var w = walk, w.active else { return }
        switch c {
        case .pause: w.pause(now: now)
        case .resume: w.resume(now: now)
        case .stop: w.stop(now: now)
        }
        walk = w
        if c == .stop { walkEndedAway = true }
        page?.send(page: .walkButton(c, at: now))
        if c == .stop {
            // the page saves it when it hears; the summary waits in the board until then, and a walk or run's route
            // waits on the phone for its answer
            walkTracker.stop()
            finishRoute(w, now: now)
            page?.hideWalkMap()
            walkChanged(now: now, save: true)
        } else {
            walkChanged(now: now, save: true)
        }
    }

    /// The live map's own Pause, Resume and Finish: exactly what the page's own buttons do, and the page hears the
    /// same `kinetic:walk` events (no `kinetic:command`: the page didn't press anything).
    func walkFromMap(_ c: WalkCommand, holdMap: Bool = false) {
        let now = Date()
        guard var w = walk, w.active else { return }
        switch c {
        case .pause:
            w.pause(now: now)
            walk = w
            walkChanged(now: now, save: true)
        case .resume:
            w.resume(now: now)
            walk = w
            walkChanged(now: now, save: true)
        case .stop:
            w.stop(now: now)
            walk = w
            walkTracker.stop()
            finishRoute(w, now: now)
            // the map shows the whole route for a moment first (the shell takes it away; 1:46 PM)
            mapHeld = holdMap
            if !holdMap { page?.hideWalkMap() }
            // the page under the map hears `finished` now, and the walk waits on the phone for its Save or Discard, as
            // after every other end (iOS may close Virt before the person answers)
            walkChanged(now: now, save: true)
        }
    }

    func walkFixes(_ fixes: [WalkFix]) {
        // with the phone locked, fixes are what keeps Virt running: the friend's numbers ride on them (at most once a minute)
        defer { togetherTick() }
        guard var w = walk, w.active else { return }
        let now = Date()
        let units = w.fullUnits
        var kept = 0
        for f in fixes {
            let before = w.meters
            guard w.add(f, now: now) else { continue }
            kept += 1
            // the route: each point the distance moved on to (on the smoothed line), with the meters there, and the
            // first one; standing still draws nothing
            if let a = w.anchor, w.meters > before || walkRoute.isEmpty, walkRoute.count < WalkStore.maxPoints {
                walkRoute.append([a.latitude, a.longitude, a.at.timeIntervalSince1970, w.meters])
            }
        }
        walk = w
        walkFixesSinceSave += kept
        // a full mile or kilometer passed: kept on the phone and told to everyone now
        if w.fullUnits != units {
            walkFixesSinceSave = 0
            walkSavedAt = now
            return walkChanged(now: now, save: true)
        }
        // otherwise as little as each needs (Dec 29, 2026, the battery): the file every 5 s in front and 15 s away (it
        // holds the whole route), the map while it's up, the Live Activity every 10 s; the page has its own timer
        let front = UIApplication.shared.applicationState == .active
        if kept > 0, walkSavedAt.map({ now.timeIntervalSince($0) >= (front ? 5 : 15) }) ?? true {
            walkFixesSinceSave = 0
            walkSavedAt = now
            WalkStore.save(WalkStore.File(board: w, route: walkRoute, together: together))
            onChange?()
        }
        if kept > 0, front { WalkLive.shared.moved(board: w, route: walkRoute, now: now) }
        if walkActivityAt.map({ now.timeIntervalSince($0) >= 10 }) ?? true { refresh() }
    }

    func walkSteps(_ n: Int, at: Date = Date()) {
        guard var w = walk, w.active else { return }
        w.setSteps(n, at: at)
        walk = w
    }

    /// The walk starts: its board, its sensors, its Live Activity and, for a walk or run, its map. Only ever with
    /// location allowed, so its time counts from here (after iOS's question, when there was one).
    private func beginWalk(id: String, title: String?, options: WalkStartOptions, now: Date) {
        // a finished walk past its day (one still waiting for its answer never gets here: `receiveWalk`)
        if walk != nil { endWalk() }
        walk = WalkBoard(id: id, title: title ?? "Walk", now: now, options: options)
        walkRoute = []
        walkRouteKept = nil
        walkEndedAway = false
        walkTracker.start(since: now)
        walkPrecise(walkTracker.precise)
        walkChanged(now: now, save: true)
        // a walk-or-run page (it sent `unit`): the native map over the page, at once
        if walk?.walkOrRun == true { page?.showWalkMap() }
        if let m = togetherHeld {
            togetherHeld = nil
            togetherAsked(m)
        }
    }

    /// What iOS says about location now: its answer to the question, a change in Settings, or a fresh read as Virt
    /// comes forward. A walk that was waiting starts (Allow) or the page hears the 0-second `denied` (Don't Allow);
    /// a walk that's going ends only when location is off for Virt.
    func walkAuth(_ auth: WalkAuth, precise: Bool) {
        walkStep(walkAsk.answer(auth: auth))
        if WalkAsk.endsWalk(auth: auth) {
            walkDenied()
        } else if auth == .allowed, walk?.active == true {
            walkTracker.resume()
        }
        walkPrecise(precise)
    }

    /// Virt came forward (VirtCore's WalkAsk). A start still waiting for iOS: its answer is read again, and once more
    /// 2 seconds on; still unanswered then with Virt in front (he left during the question, or iOS showed none), the
    /// page hears the 0-second `denied` instead of waiting forever. Virt not in front then (iOS put its question up
    /// again, or he left again): it keeps waiting, for the answer or the next time Virt comes forward. A walk going
    /// with location unanswered: iOS is asked, once for that walk this launch.
    func walkCameForward() {
        if walkAsk.asking {
            let step = walkAsk.cameForward(auth: walkTracker.auth)
            if step == .recheck {
                let id = walkAsk.waiting
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(WalkAsk.recheckAfter * 1_000_000_000))
                    guard let self, self.walkAsk.waiting == id else { return }
                    let inFront = UIApplication.shared.applicationState == .active
                    self.walkStep(self.walkAsk.recheck(auth: self.walkTracker.auth, inFront: inFront))
                }
            } else {
                walkStep(step)
            }
        } else if walkAsk.asksOnReturn(walk: walk?.active == true ? walk?.id : nil, auth: walkTracker.auth) {
            walkTracker.ask()
            refresh()
        }
    }

    /// What a waiting start does next.
    private func walkStep(_ step: WalkAsk.Step) {
        let now = Date()
        switch step {
        case .start:
            guard let p = walkWaiting else { break }
            walkWaiting = nil
            if let w = walk, w.active {
                sendWalkEvent()
            } else if WalkRule.canStartWalk(board: board, now: now) {
                beginWalk(id: p.id, title: p.title, options: p.options, now: now)
            } else {
                // a countdown started while iOS was asking
                sendWalk(WalkEvent.refused(id: p.id, state: "busy", reason: "workout", now: now))
                refresh()
            }
        case .refuse:
            if let p = walkWaiting { sendWalk(WalkEvent.refused(id: p.id, state: "denied", reason: "location", now: now)) }
            walkWaiting = nil
            refresh()
        case .ask, .wait, .recheck: break
        }
    }

    /// Location turned off for Virt in Settings mid-walk: the page hears `denied`, and the walk stops with what it
    /// had (a walk or run's route waits for its answer, as after any finish). Never from iOS's first question: no
    /// walk exists while that's up.
    private func walkDenied() {
        guard var w = walk, w.active else { return }
        let now = Date()
        w.stop(now: now, reason: WalkBoard.locationOff)
        walk = w
        walkTracker.stop()
        finishRoute(w, now: now)
        page?.hideWalkMap()
        // iOS often closes an app whose Location was just turned off: it waits for its answer, as after any end
        walkChanged(now: now, save: true)
    }

    /// No fix and no button for 30 minutes: it ends (the page hears `stopped`, or `finished` for a walk or run, with
    /// reason `quiet`).
    func checkWalkQuiet(now: Date) {
        // finished and never answered by the page (it stayed asleep): it waits 24 hours, as its route does, then goes
        if let w = walk, w.state == .stopped {
            if !w.waitsForAnswer(now: now) { endWalk() }
            return
        }
        guard var w = walk, w.isQuiet(now: now) else { return }
        w.stop(now: now, reason: "quiet")
        walk = w
        walkEndedAway = true
        walkTracker.stop()
        finishRoute(w, now: now)
        page?.hideWalkMap()
        // often with the phone in a pocket and the page asleep: it waits for its answer, as after a lock-screen Finish
        walkChanged(now: now, save: true)
    }

    /// A walk or run that just ended: its route is written for the page's answer (Save walk or Discard), under the
    /// signed-in account's mark (VirtCore's RoutePlan). Only once per walk. False when there's nothing to draw, nobody
    /// to keep it for (a guest), or an older page's walk.
    @discardableResult
    func finishRoute(_ w: WalkBoard, now: Date) -> Bool {
        if let k = walkRouteKept { return k }
        // nobody known yet (a launch before the sign-in is read; a guest): asked again as the page is told
        guard let mark = RouteStore.shared.owner else { return false }
        guard w.walkOrRun, let r = KeptRoute.make(board: w, route: walkRoute, now: now), r.drawable else {
            walkRouteKept = false
            return false
        }
        let ok = RouteStore.shared.writeFinished(r, mark: mark)
        walkRouteKept = ok
        return ok
    }

    /// The page's Finish with `keep: false`: nothing of the route stays.
    private func dropRoute(_ id: String) {
        walkRouteKept = false
        if Limits.routeID(id) != nil { RouteStore.shared.remove(id: id) }
    }

    /// The walk as it stands, to the page (`kinetic:walk`).
    func sendWalkEvent() {
        guard let w = walk else { return }
        let now = Date()
        // finished more than a day ago: too late to answer, never shown again
        if w.state == .stopped, !w.waitsForAnswer(now: now) { return endWalk() }
        var e = w.event(now: now)
        if w.walkOrRun, w.state == .stopped {
            // after a relaunch, whether its route is still on the phone is read from the routes themselves, once
            // someone is signed in; one that couldn't be written at the finish is written then, dated from the finish
            if walkRouteKept == nil, RouteStore.shared.owner != nil {
                if RouteStore.shared.find(w.id) != nil { walkRouteKept = true } else { finishRoute(w, now: w.endedAt ?? now) }
            }
            e.route = walkRouteKept ?? false
        }
        sendWalk(e)
    }

    func sendWalk(_ e: WalkEvent) {
        var e = e
        if walkRough { e.precise = false }
        if let t = together, t.walk == e.id { e.friend = t.heard }
        page?.send(page: .walk(e))
    }

    /// Precise Location off for Virt (`walkRough`): iOS sends only a rough area, which the board drops (rule 1), so
    /// the distance waits. The walk never stops for it: the time runs, the map says so plainly with the way to
    /// Settings, and the distance reads "--" rather than a 0.00 that looks measured. Turned back on, it counts on.
    func walkPrecise(_ precise: Bool) {
        guard walkRough == precise else { return }
        walkRough = !precise
        WalkLive.shared.rough = walkRough
        if walk != nil { sendWalkEvent() }
    }

    /// After a change: kept on the phone (when `save`), the Live Activity, the live map, the page.
    func walkChanged(now: Date, save: Bool) {
        if save, let w = walk { WalkStore.save(WalkStore.File(board: w, route: walkRoute, together: together)) }
        if let w = walk, w.active { walkTracker.rest(w.state == .paused) }
        refresh()
        WalkLive.shared.update(board: walk, route: walkRoute)
        sendWalkEvent()
        armWalkEvents()
        // a pause, a resume or the finish goes to the friend at once
        togetherTick(changed: true)
    }

    /// The walk's gone (saved, discarded, unanswered for a day, signed out): the sensors stop, the file goes, the activity ends.
    /// A walk or run's route, if it was kept for the page's answer, stays in finished/ (App/Routes.swift).
    func endWalk() {
        walkTracker.stop()
        WalkStore.delete()
        walk = nil
        together = nil
        togetherHeld = nil
        WalkLive.shared.with = nil
        walkRoute = []
        walkRouteKept = nil
        walkEndedAway = false
        walkMapAtLaunch = false
        walkFixesSinceSave = 0
        walkSavedAt = nil
        walkEventTimer?.invalidate()
        walkEventTimer = nil
        // a map held on the whole route keeps its line until the shell takes it away
        if !mapHeld { WalkLive.shared.clear() }
        refresh()
    }

    /// Once a second while a walk goes and Virt is open, the page hears it; every 5 s while the map covers it. A page
    /// asleep in the background isn't sent anything (it hears the walk when it loads or comes forward), and the timer
    /// stops there, so it never wakes the phone in a pocket; `becameActive` starts it again.
    func armWalkEvents() {
        guard walk != nil, walkEventTimer == nil else { return }
        walkEventTicks = 0
        walkEventTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in
                guard Engine.shared.walk != nil, UIApplication.shared.applicationState != .background else {
                    Engine.shared.walkEventTimer?.invalidate()
                    Engine.shared.walkEventTimer = nil
                    return
                }
                Engine.shared.walkEventTicks += 1
                Engine.shared.togetherTick()
                if WalkLive.shared.shown, Engine.shared.walkEventTicks % 5 != 0 { return }
                if UIApplication.shared.applicationState == .active { Engine.shared.sendWalkEvent() }
            }
        }
    }

    // MARK: Walking together (Jan 1, 2027; docs/walk-bridge.md; the rules are VirtCore's WalkTogether)

    /// The page says who this walk is with, or (an empty room) that it's with nobody after all.
    func togetherAsked(_ m: TogetherMessage) {
        guard let w = walk, w.id == m.id else {
            if walkWaiting?.id == m.id { togetherHeld = m.room.isEmpty ? nil : m }
            return
        }
        guard w.walkOrRun else { return }
        if var t = together, t.walk == m.id, t.room == m.room {
            t.again(m)
            together = t
        } else {
            together = WalkTogether(m)
        }
        togetherChanged()
        togetherTick()
    }

    /// Asks when it's due (WalkTogether.due): every 15 seconds with Virt in front, about once a minute locked or away, and
    /// at once for a pause, a resume and the finish. Nothing at all without a friend on this walk.
    func togetherTick(changed: Bool = false) {
        guard var t = together, let w = walk, t.walk == w.id, let s = page?.togetherSession else { return }
        let now = Date(), ended = w.state == .stopped
        guard !TogetherCourier.shared.busy else {
            if changed { TogetherCourier.shared.again = true }
            return
        }
        guard t.due(now: now, front: UIApplication.shared.applicationState == .active, changed: changed, ended: ended),
              let body = t.ask(w, now: now) else { return }
        together = t
        TogetherCourier.shared.live(body, session: s) { [weak self] status, data in
            guard let self, var t = self.together, t.walk == w.id, self.page?.togetherSession?.token == s.token else { return }
            // stopped here while the answer was on its way: it stays stopped
            guard t.phase != .over else { return }
            let was = t.heard
            t.take(status: status, body: data, now: Date(), ended: ended)
            self.together = t
            self.togetherChanged()
            // the page hears a yes, a finish or an end now rather than with its next word
            if t.heard.state != was.state || ended { self.sendWalkEvent() }
            if TogetherCourier.shared.again {
                TogetherCourier.shared.again = false
                self.togetherTick(changed: true)
            }
        }
    }

    /// "Stop sharing with Sam": the line goes at once, and the server drops both people's numbers. The walk goes on.
    func togetherStop() {
        guard var t = together else { return }
        let body = t.stopBody
        t.stop()
        together = t
        togetherChanged()
        sendWalkEvent()
        if let body, let s = page?.togetherSession { TogetherCourier.shared.stop(body, session: s) }
    }

    private func togetherChanged() {
        WalkLive.shared.with = together
        if let w = walk { WalkStore.save(WalkStore.File(board: w, route: walkRoute, together: together)) }
        onChange?()
    }

    func restoreWalk(now: Date) {
        guard let f = WalkStore.load() else { return }
        guard let w = WalkBoard.restored(f.board, now: now) else { return WalkStore.delete() }
        walk = w
        walkRoute = f.route
        together = WalkTogether.restored(f.together, walk: w.id)
        WalkLive.shared.with = together
        // finished before iOS ended Virt, and not answered yet: nothing to measure or draw, only the page to tell
        guard w.active else { return armWalkEvents() }
        walkMapAtLaunch = w.walkOrRun
        WalkLive.shared.update(board: w, route: walkRoute)
        // (an Allow Once that ran out while Virt was gone is asked again when Virt comes forward, `walkCameForward`:
        // iOS shows its question only then)
        walkTracker.start(since: w.startedAt)
        walkTracker.rest(w.state == .paused)
        walkPrecise(walkTracker.precise)
        armWalkEvents()
        // already in front (a restore that lands after Virt came forward): asked now, once for this walk, the same as
        // coming forward would; whichever comes second, the walk is asked (VirtCore's WalkAsk.asksOnReturn)
        if UIApplication.shared.applicationState == .active { walkCameForward() }
    }
}

/// A walk's lock-screen buttons arrive here (WalkCommandIntent runs in the app).
enum WalkSink {
    static func run(_ c: WalkCommand) async {
        await MainActor.run { Engine.shared.walkCommand(c) }
    }
}

/// Lock-screen buttons arrive here (TimerCommandIntent runs in the app).
enum CommandSink {
    static func run(_ c: TimerCommand) async {
        await MainActor.run { Engine.shared.command(c) }
    }
}

/// Holds back Virt's own timer alerts while the app is open (the app chimes then); shows everything else.
final class AlertPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AlertPresenter()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let request = notification.request
        // the timer chimes itself while the app is open, a reminder isn't needed with Virt already open, and a Friends
        // push shows on the page's own live banner (VirtCore's ForegroundShow); fasting's show as before
        let shows = ForegroundShow.shows(identifier: request.identifier, thread: request.content.threadIdentifier,
                                         remote: request.trigger is UNPushNotificationTrigger)
        completionHandler(shows ? [.banner, .sound] : [])
    }

    /// A reminder's buttons: Move it (an hour later, without opening Virt), Start, or a tap (opens to today). A tapped
    /// Friends push opens its path on the page (PushHub).
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let request = response.notification.request
        if PushPlan.isFriendsPush(thread: request.content.threadIdentifier, remote: request.trigger is UNPushNotificationTrigger) {
            if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
                tapped(userInfo: request.content.userInfo, thread: request.content.threadIdentifier,
                       remote: request.trigger is UNPushNotificationTrigger)
            }
            return completionHandler()
        }
        guard request.identifier.hasPrefix(ReminderPlan.prefix) else { return completionHandler() }
        let due = (request.trigger as? UNCalendarNotificationTrigger).flatMap { Calendar.current.date(from: $0.dateComponents) }
            ?? response.notification.date
        let action = response.actionIdentifier
        Task { @MainActor in
            switch action {
            case Reminders.moveAction: Reminders.shared.move(due: due)
            case Reminders.startAction: Engine.shared.startToday()
            case UNNotificationDefaultActionIdentifier: Engine.shared.openToday()
            default: break
            }
            completionHandler()
        }
    }

    /// A tapped Friends push: its `p`, read and checked here (VirtCore's `PushPlan.path(fromPush:)`: "/friends" or a
    /// friend's link path), goes to PushHub, which hands it to the page only for someone signed in. The test build's
    /// stand-in tap (VIRT_TEST_PUSH_TAP) comes through here too.
    func tapped(userInfo: [AnyHashable: Any], thread: String, remote: Bool) {
        guard PushPlan.isFriendsPush(thread: thread, remote: remote) else { return }
        let path = PushPlan.path(fromPush: userInfo)
        Task { @MainActor in PushHub.shared.tapped(path: path) }
    }
}
