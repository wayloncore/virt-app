import Foundation
import VirtCore

/// A friend's link held on the phone until the page can take it (VirtCore's `PendingLink`, `LinkPlan`): iOS opened Virt
/// with it before Training was up, or nobody is signed in yet (a guest, the first screen), so it waits for the sign-in.
/// Only the newest is kept, for a day. Only the checked path is ever kept (`FriendLink.path(from:)`), never the link.
enum LinkInbox {
    /// Holds a checked path (a new one replaces the one before).
    static func hold(_ path: String, now: Date = Date()) {
        let held = PendingLink(path: path, at: now)
        guard held.usable(now: now), let data = held.encoded() else { return }
        UserDefaults.standard.set(data, forKey: PendingLink.key)
    }

    /// The held link, if it's still to be handed over; a stale or damaged copy goes.
    static func current(now: Date = Date()) -> PendingLink? {
        guard let data = UserDefaults.standard.data(forKey: PendingLink.key) else { return nil }
        guard let held = PendingLink.decode(data), held.usable(now: now) else {
            UserDefaults.standard.removeObject(forKey: PendingLink.key)
            return nil
        }
        return held
    }

    /// The page took it: it goes (only if it's still the one that was handed over; a newer link stays).
    static func handedOver(_ path: String) {
        guard current()?.path == path else { return }
        UserDefaults.standard.removeObject(forKey: PendingLink.key)
    }

    /// The test build's reset.
    static func forget() { UserDefaults.standard.removeObject(forKey: PendingLink.key) }
}
