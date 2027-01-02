import UIKit
import VirtCore

/// A sent walk's map (Tyler, Jan 1, 2027; docs/walk-send-map.md; the rules are VirtCore's RouteShare.swift): the one place
/// in Virt a route is sent from or comes in. Only when the page asks for it: to send, the person's own kept route for a
/// walk they just sent to a friend with its map; to fetch, the one that came with a walk they confirmed. Straight to
/// app.virtstrength.com with the session, no redirect (`FriendAPI.send`), nothing logged, and the page never gets a point.
/// The test build never touches the network here: a stand-in server in memory keeps what was sent, for the fetch.
@MainActor final class RouteCourier {
    static let shared = RouteCourier()

    private let testing: Bool
    private var standIn: [String: Data] = [:]
    /// One thing at a time, in order.
    private var work: Task<Void, Never>?
    /// For the test build's status line.
    private var sent = 0, got = 0, done = 0
    private var last = "none"

    private init() {
        #if DEBUG
        testing = ProcessInfo.processInfo.arguments.contains("-uitest")
        #else
        testing = false
        #endif
    }

    var status: String { "map sent \(sent) got \(got) done \(done) (\(last))" }

    /// `now`: whoever is signed in when the answer comes, so nothing is kept for the wrong person.
    func ask(_ m: RouteShareMessage, session: FriendSession, now: @escaping @MainActor () -> FriendSession?,
             answer: @escaping @MainActor (RouteShareAnswer) -> Void) {
        let before = work
        // finishes if Virt is sent away meanwhile
        let background = UIApplication.shared.beginBackgroundTask(withName: "virt.walk.map")
        work = Task { @MainActor in
            await before?.value
            let state: RouteShareAnswer.State
            if now()?.token != session.token {
                state = .gone
            } else {
                switch m {
                case .send(let id, let item): state = await self.send(id: id, item: item, session: session)
                case .get(let id, let item): state = await self.get(id: id, item: item, session: session, now: now)
                }
            }
            self.last = state.rawValue
            answer(RouteShareAnswer(to: m, state: state))
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        }
    }

    private func send(id: String, item: String, session: FriendSession) async -> RouteShareAnswer.State {
        guard let found = RouteStore.shared.find(id), let line = RouteShare.line(of: found.route),
              let body = RouteShare.body(item: item, line: line) else { return .noRoute }
        let (status, _) = await call(RouteShare.url, "POST", body, item: item, session)
        if let no = RouteShare.refusal(status: status) { return no }
        sent += 1
        return .sent
    }

    private func get(id: String, item: String, session: FriendSession, now: @MainActor () -> FriendSession?) async -> RouteShareAnswer.State {
        guard let mark = RouteStore.shared.owner else { return .gone }
        // asked again after the word to the server was lost: it's here already, so only that word goes
        if RouteStore.shared.find(id) == nil {
            let (status, data) = await call(RouteShare.getURL(item: item), "GET", nil, item: item, session)
            if let no = RouteShare.refusal(status: status) { return no }
            guard RouteShare.stillTheirs(tokenThen: session.token, tokenNow: now()?.token, markThen: mark, markNow: RouteStore.shared.owner) else { return .gone }
            guard let route = RouteShare.route(from: data, id: id, now: Date()) else { return .gone }
            guard RouteStore.shared.keepReceived(route) else { return .failed }
            got += 1
        }
        // the server's copy goes now; if this is lost, the page asks again, or it runs out there within a day
        let (status, _) = await call(RouteShare.url, "DELETE", RouteShare.doneBody(item: item), item: item, session)
        if RouteShare.refusal(status: status) == nil { done += 1 }
        return .stored
    }

    private func call(_ url: URL, _ method: String, _ body: Data?, item: String, _ s: FriendSession) async -> (Int, Data) {
        guard testing else { return await FriendAPI.send(url, method: method, body: body, token: s.token) }
        switch method {
        case "POST": standIn[item] = body; return (200, Data())
        case "DELETE": return (standIn.removeValue(forKey: item) == nil ? 404 : 200, Data())
        default: return standIn[item].map { (200, $0) } ?? (404, Data())
        }
    }
}
