import UIKit
import UserNotifications
import VirtCore
import WidgetKit

/// The shell, as fasting sees it: whether someone is signed in on a door that can have fasting.
@MainActor protocol FastingDoor: AnyObject {
    var door: Door? { get }
    var isGuest: Bool { get }
}

/// Fasting's native side (Tyler, Dec 15, 2026; docs/fasting-2026-12.md). Training's page runs the fast and sends
/// `fasting` (VirtCore's FastingInfo) on load and whenever it changes; Virt turns it into the two things the web can't
/// do with Virt closed: the notifications at the right moments, and the Fasting widget (its copy is kept in the shared
/// keychain, SharedStore). No Live Activity: iOS ends one after 8 hours.
///
/// - Each message replaces every pending fasting notification with the page's list (VirtCore's
///   FastingPlan.replacement): plain alerts with iOS's default sound, the page's own words, in their own category and
///   thread (`virt.fasting`). The reminders' (`virt.reminder.`) are never touched.
/// - Nothing is scheduled while iOS has notifications off or has never asked, and fasting asks iOS only on the page's
///   `fastingAlertsAsk` (`ask`), never on its own.
/// - The kept list is put in place again only while someone is signed in on a door that can have fasting, and only a
///   list the page sent since this launch (FastingPlan.reapplies): a copy an earlier launch kept may be someone else's.
/// - A sign-out, a delete, a session that ran out (AccountPlan.Leave.clearsFasting), a launch with no one signed in
///   (AccountPlan.clearsLeftoversAtLaunch) and a guest clear it all (`clear`): pending and delivered notifications, and
///   the widget's copy.
/// - The widget is asked to draw again at launch, each time Virt comes forward, when the clock or the time zone changes,
///   and when the fasts change, so "ends 8:30 AM" follows the phone's zone.
///
/// Nothing here leaves the phone. No server, no analytics, no AI.
@MainActor final class FastingHub {
    static let shared = FastingHub()

    /// The shell (who's signed in).
    weak var doors: FastingDoor?
    /// The last `fasting` message as kept (also in the shared keychain, for the widget).
    private(set) var info: FastingInfo?
    /// The page has sent `info` since this launch (a copy read back at launch was never sent by this person's page).
    private var sentThisLaunch = false
    /// For the test build's status line: fasting notifications iOS has pending, and whether it lets Virt notify.
    private(set) var scheduled = 0
    private(set) var permission: NotificationPermission = .notAsked
    /// One change at a time, in order: two messages close together can never leave the first one's notifications
    /// behind (each reads what's pending only after the one before has finished).
    private var work: Task<Void, Never>?
    private var watchingTime = false

    /// At launch: the kept copy (for the status line), the widget drawn again, and what iOS has. No notification is
    /// changed (a launch before the phone's first unlock can't read the copy, and must never take them away for that).
    func launched() {
        info = SharedStore.loadFasting()
        redrawWidget()
        watchTime()
        after { await self.readPhone() }
    }

    /// Virt came forward (the phone is unlocked): the widget is drawn again, and the page's list is put in place again,
    /// since iOS's setting may have changed in Settings meanwhile; only while someone is signed in and the list is the
    /// one their page sent since this launch.
    func cameForward() {
        redrawWidget()
        if info == nil { info = SharedStore.loadFasting() }
        guard mayApply else { return after { await self.readPhone() } }
        apply()
    }

    /// The page's `fasting` message (Training's own main frame, a signed-in door; never a guest's: ShellController).
    func receive(_ f: FastingInfo) {
        let kept = f.received(at: Date())
        let redraw = !kept.sameFasts(as: info)
        info = kept
        sentThisLaunch = true
        SharedStore.saveFasting(kept)
        if redraw { redrawWidget() }
        apply()
    }

    /// The page's `fastingAlertsAsk` (the person turned fasting notifications on): iOS asks for permission only if it
    /// never has (the options the reminders' "Remind me" asks for). Once its question has closed, or at once if it was
    /// decided already, the page hears `kinetic:prefs` with `notificationsAsked` and the real `notifications`: that's
    /// the page's answer. Then the page's list goes in place. If iOS has them off, the page shows the way to Settings
    /// itself (`openNotificationSettings`); Virt shows nothing of its own.
    func ask() {
        after {
            let center = UNUserNotificationCenter.current()
            if await center.notificationSettings().authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
            await PrefsHub.shared.answerFastingAsk()
            await self.applyNow()
        }
    }

    /// Everything fasting has on the phone goes: pending and delivered notifications, and the widget's copy, so nobody
    /// sees the last person's fast.
    func clear() {
        info = nil
        sentThisLaunch = false
        SharedStore.clearFasting()
        redrawWidget()
        after {
            let center = UNUserNotificationCenter.current()
            let pending = FastingPlan.all(await center.pendingNotificationRequests().map(\.identifier))
            if !pending.isEmpty { center.removePendingNotificationRequests(withIdentifiers: pending) }
            let delivered = FastingPlan.all(await center.deliveredNotifications().map(\.request.identifier))
            if !delivered.isEmpty { center.removeDeliveredNotifications(withIdentifiers: delivered) }
            await self.readPhone()
        }
    }

    /// For the test build's status line: "fasting 2 alerts · widget fasting · notify allowed".
    var status: String {
        FastingPlan.statusLine(scheduled: scheduled, display: info.display(at: Date()), permission: permission)
    }

    // MARK: - The widget

    private func redrawWidget() { WidgetCenter.shared.reloadTimelines(ofKind: FastingPlan.widgetKind) }

    /// The clock was set, the day turned over, or the time zone changed: the widget's times are drawn again.
    private func watchTime() {
        guard !watchingTime else { return }
        watchingTime = true
        let names: [Notification.Name] = [UIApplication.significantTimeChangeNotification, .NSSystemTimeZoneDidChange]
        for name in names {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { FastingHub.shared.timeChanged() }
            }
        }
    }

    func timeChanged() { redrawWidget() }

    // MARK: - The notifications

    /// Someone is signed in on a door that can have fasting, and the kept list is the one their page sent.
    private var mayApply: Bool {
        FastingPlan.reapplies(door: doors?.door, guest: doors?.isGuest ?? true, sentThisLaunch: sentThisLaunch)
    }

    private func apply() { after { await self.applyNow() } }

    /// Runs `step` after every change asked for before it.
    private func after(_ step: @escaping @MainActor @Sendable () async -> Void) {
        let previous = work
        work = Task { @MainActor in
            await previous?.value
            await step()
        }
    }

    /// Replaces the pending fasting notifications with the kept list (VirtCore's FastingPlan.replacement), in order:
    /// the ones no longer on it go (one about to show stays), then each one on it is added again, which replaces it in
    /// place (the same identifier). None while iOS doesn't let Virt notify, or with no one signed in.
    private func applyNow() async {
        let center = UNUserNotificationCenter.current()
        let allowed = Self.readPermission(await center.notificationSettings().authorizationStatus)
        let scheduledNow = await center.pendingNotificationRequests().map { r in
            FastingPlan.Scheduled(identifier: r.identifier,
                                  fireAt: (r.content.userInfo[FastingPlan.userInfoKey] as? Double).map { Date(timeIntervalSince1970: $0) })
        }
        let step = FastingPlan.replacement(info, pending: scheduledNow, now: Date(), permission: allowed, signedIn: mayApply)
        if !step.remove.isEmpty { center.removePendingNotificationRequests(withIdentifiers: step.remove) }
        for p in step.add {
            // worked out at the moment it's added: one due within a second isn't added (never clamped up to one)
            guard let wait = FastingPlan.wait(until: p.fireAt, now: Date()) else { continue }
            let content = UNMutableNotificationContent()
            // the page's own words only, cut to length (VirtCore's Limits); Virt adds none
            content.title = p.title
            content.body = p.body
            content.sound = .default
            content.categoryIdentifier = FastingPlan.category
            content.threadIdentifier = FastingPlan.thread
            content.interruptionLevel = .active
            // its moment, read back by the next replacement (a notification about to show is left alone)
            content.userInfo = [FastingPlan.userInfoKey: p.fireAt.timeIntervalSince1970]
            // the exact moment, whatever the time zone does meanwhile
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: p.identifier, content: content, trigger: trigger))
        }
        await readPhone()
    }

    /// What iOS has now: its setting, and the fasting notifications pending (both set together, so the status line
    /// never shows one fresh and the other stale).
    private func readPhone() async {
        let center = UNUserNotificationCenter.current()
        let allowed = Self.readPermission(await center.notificationSettings().authorizationStatus)
        let count = FastingPlan.all(await center.pendingNotificationRequests().map(\.identifier)).count
        permission = allowed
        scheduled = count
        Engine.shared.onChange?()
    }

    static func readPermission(_ s: UNAuthorizationStatus) -> NotificationPermission {
        switch s {
        case .notDetermined: return .notAsked
        case .denied: return .denied
        case .authorized, .provisional, .ephemeral: return .allowed
        // a state a later iOS adds: never scheduled, and the page hears "on" for it, as before
        @unknown default: return .other
        }
    }
}
