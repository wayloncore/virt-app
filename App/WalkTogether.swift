import UIKit
import VirtCore

/// Walking together, live (Tyler, Jan 1, 2027; docs/walk-bridge.md, "Walking together"; the rules are VirtCore's
/// WalkTogether): the one place Virt itself sends a walk's numbers from. Only for a walk the page says is with a friend, and
/// only its time, distance and state, straight to app.virtstrength.com with the session, no redirect (`FriendAPI.send`),
/// nothing logged. One ask at a time; a failed one is simply asked again when it's next due, so a bad signal costs nothing
/// and the walk never hears of it. The test build never touches the network: a stand-in friend answers (VIRT_TOGETHER).
@MainActor final class TogetherCourier {
    static let shared = TogetherCourier()

    private(set) var busy = false
    /// Something changed (a pause, the finish) while an ask was on its way: asked again right after.
    var again = false
    private let testing: Bool
    private var sent = 0
    private var last = "none"

    private init() {
        #if DEBUG
        testing = ProcessInfo.processInfo.arguments.contains("-uitest")
        #else
        testing = false
        #endif
    }

    /// For the test build's status line.
    var status: String { "together asks \(sent) last \(last)" }

    func live(_ body: Data, session: FriendSession, done: @escaping @MainActor (Int, Data) -> Void) {
        busy = true
        sent += 1
        last = String(decoding: body, as: UTF8.self)
        // a finish from the Lock Screen still goes as Virt is put away
        let background = UIApplication.shared.beginBackgroundTask(withName: "virt.walk.together")
        Task { @MainActor in
            let (status, data) = await self.call(WalkTogether.liveURL, body, session)
            self.busy = false
            done(status, data)
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        }
    }

    func stop(_ body: Data, session: FriendSession) {
        again = false
        let background = UIApplication.shared.beginBackgroundTask(withName: "virt.walk.together.stop")
        Task { @MainActor in
            // once more if it didn't go; after that the server ends it on its own
            if await self.call(WalkTogether.stopURL, body, session).0 == 0 { _ = await self.call(WalkTogether.stopURL, body, session) }
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        }
    }

    private func call(_ url: URL, _ body: Data, _ s: FriendSession) async -> (Int, Data) {
        #if DEBUG
        if testing { return standIn(url) }
        #endif
        return await FriendAPI.send(url, body: body, token: s.token, timeout: 10)
    }

    #if DEBUG
    private var began: Date?
    /// A made-up friend: VIRT_TOGETHER is `invited`, `declined`, `walking`, `paused`, `quiet` (3 minutes without a word),
    /// `finished` or `older` (says nothing). Any but the first two was invited for the first `VIRT_TOGETHER_AFTER` seconds (0).
    private func standIn(_ url: URL) -> (Int, Data) {
        if url == WalkTogether.stopURL { return (200, Data(#"{"ok":true,"state":"over"}"#.utf8)) }
        let env = ProcessInfo.processInfo.environment, now = Date()
        let start = began ?? now
        began = start
        let after = env["VIRT_TOGETHER_AFTER"].flatMap(Double.init) ?? 0
        var kind = env["VIRT_TOGETHER"] ?? "walking"
        if now.timeIntervalSince(start) < after { kind = "invited" }
        let at = Int((now.timeIntervalSince1970 - 1_326) * 1_000)
        func on(_ state: String, _ numbers: String) -> (Int, Data) {
            (200, Data(#"{"ok":true,"state":"on","friend":{"state":"\#(state)","startedAt":\#(at)\#(numbers)}}"#.utf8))
        }
        switch kind {
        case "invited": return (200, Data(#"{"ok":true,"state":"waiting","friend":null}"#.utf8))
        case "declined": return (200, Data(#"{"ok":true,"state":"declined","friend":null}"#.utf8))
        case "older": return on("walking", "")
        case "paused": return on("paused", #","seconds":1326,"meters":1835,"ago":0"#)
        case "quiet": return on("walking", #","seconds":1180,"meters":1642,"ago":190"#)
        case "finished": return on("finished", #","seconds":2310,"meters":3235,"ago":0"#)
        default: return on("walking", #","seconds":1326,"meters":1835,"ago":0"#)
        }
    }
    #endif
}
