import UIKit
import UserNotifications
import VirtCore
import WidgetKit

/// Fasting's native side (Tyler, Dec 15, 2026; docs/fasting-2026-12.md). Training's page runs the fast and sends
/// `fasting` (VirtCore's FastingInfo) on load and whenever it changes; Virt turns it into the two things the web can't
/// do with Virt closed: the notifications at the right moments, and the Fasting widget (its copy is kept in the shared
/// keychain, SharedStore). No Live Activity: iOS ends one after 8 hours.
///
/// - Each message replaces every pending fasting notification with the page's list (VirtCore's FastingPlan): plain
///   alerts with iOS's default sound, the page's own words, in their own category and thread (`virt.fasting`). The
///   reminders' (`virt.reminder.`) are never touched.
/// - Nothing is scheduled while iOS has notifications off or has never asked, and fasting asks iOS only on the page's
///   `fastingAlertsAsk` (`ask`), never on its own.
/// - A sign-out, a delete, a session that ran out (AccountPlan.Leave.clearsFasting) and a guest clear it all
///   (`clear`): pending and delivered notifications, and the widget's copy.
///
/// Nothing here leaves the phone. No server, no analytics, no AI.
@MainActor final class FastingHub {
    static let shared = FastingHub()

    /// The last `fasting` message as kept (also in the shared keychain, for the widget).
    private(set) var info: FastingInfo?
    /// For the test build's status line: fasting notifications iOS has pending, and whether it lets Virt notify.
    private(set) var scheduled = 0
    private(set) var permission: NotificationPermission = .notAsked
    /// One change at a time, in order: two messages close together can never leave the first one's notifications
    /// behind (each reads what's pending only after the one before has finished).
    private var work: Task<Void, Never>?

    /// At launch: the kept copy, and what iOS has. Nothing is changed (a launch before the phone's first unlock can't
    /// read the copy, and must never take the notifications away for that).
    func launched() {
        info = SharedStore.loadFasting()
        after { await self.readPhone() }
    }

    /// Virt came forward (the phone is unlocked): a copy a locked launch couldn't read is read now, and the
    /// notifications are put in place again, since iOS's setting may have changed in Settings meanwhile.
    func cameForward() {
        if info == nil { info = SharedStore.loadFasting() }
        if info == nil { return after { await self.readPhone() } }
        apply()
    }

    /// The page's `fasting` message (Training's own main frame, a signed-in door; never a guest's: ShellController).
    func receive(_ f: FastingInfo) {
        let kept = f.received(at: Date())
        let redraw = !kept.sameFasts(as: info)
        info = kept
        SharedStore.saveFasting(kept)
        if redraw { WidgetCenter.shared.reloadTimelines(ofKind: FastingPlan.widgetKind) }
        apply()
    }

    /// The page's `fastingAlertsAsk` (the person turned fasting notifications on): iOS asks for permission only if it
    /// never has (the options the reminders' "Remind me" asks for), then the notifications go in place and the page
    /// hears `kinetic:prefs` with `notifications: 'on' | 'off'`. If iOS has them off, the page shows the way to Settings
    /// itself (`openNotificationSettings`); Virt shows nothing of its own.
    func ask() {
        after {
            let center = UNUserNotificationCenter.current()
            if await center.notificationSettings().authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
            await self.applyNow()
            PrefsHub.shared.notificationsAsked()
        }
    }

    /// Everything fasting has on the phone goes: pending and delivered notifications, and the widget's copy, so nobody
    /// sees the last person's fast.
    func clear() {
        info = nil
        SharedStore.clearFasting()
        WidgetCenter.shared.reloadTimelines(ofKind: FastingPlan.widgetKind)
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

    // MARK: - The notifications

    private func apply() { after { await self.applyNow() } }

    /// Runs `step` after every change asked for before it.
    private func after(_ step: @escaping @MainActor @Sendable () async -> Void) {
        let previous = work
        work = Task { @MainActor in
            await previous?.value
            await step()
        }
    }

    /// Replaces the pending fasting notifications with the kept list (VirtCore's FastingPlan): the ones no longer on it
    /// go, and each one on it is added again, which replaces it in place (the same identifier). None while iOS doesn't
    /// let Virt notify.
    private func applyNow() async {
        let center = UNUserNotificationCenter.current()
        let allowed = Self.readPermission(await center.notificationSettings().authorizationStatus)
        let plan = FastingPlan.pending(info, now: Date(), permission: allowed)
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let remove = FastingPlan.toRemove(pending: pending, keep: plan)
        if !remove.isEmpty { center.removePendingNotificationRequests(withIdentifiers: remove) }
        for p in plan {
            let content = UNMutableNotificationContent()
            // the page's own words only, cut to length (VirtCore's Limits); Virt adds none
            content.title = p.title
            content.body = p.body
            content.sound = .default
            content.categoryIdentifier = FastingPlan.category
            content.threadIdentifier = FastingPlan.thread
            content.interruptionLevel = .active
            // the exact moment, whatever the time zone does meanwhile; never less than a second (iOS needs more than 0)
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, p.fireAt.timeIntervalSinceNow), repeats: false)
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
        @unknown default: return .denied
        }
    }
}
