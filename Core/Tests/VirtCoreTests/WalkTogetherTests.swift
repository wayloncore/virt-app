import XCTest
@testable import VirtCore

/// Walking together, live (Jan 1, 2027; docs/walk-bridge.md, "Walking together"): what the page may say, what's sent and
/// when, what the answers mean, and the friend's line in every state.
final class WalkTogetherTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_797_000_000)
    let room = "abcdefgh2345"

    func message(joined: Bool = true, ready: Bool = true) -> TogetherMessage {
        TogetherMessage(id: "walk-1797000000", room: room, name: "Sam", joined: joined, ready: ready)
    }
    func with(joined: Bool = true, ready: Bool = true) -> WalkTogether { WalkTogether(message(joined: joined, ready: ready))! }
    func board() -> WalkBoard { WalkBoard(id: "walk-1797000000", title: "Walk or run", now: t0, options: WalkStartOptions(unit: .mi)) }
    func sent(_ d: Data?) -> [String: Any] { d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:] }
    func on(_ state: String, _ rest: String = #","seconds":1326,"meters":1835,"ago":0"#) -> Data {
        Data(#"{"ok":true,"state":"on","friend":{"state":"\#(state)","startedAt":1797000100000\#(rest)}}"#.utf8)
    }

    func testWhatThePageMaySay() {
        XCTAssertEqual(TogetherMessage.decode(object: ["type": "walk.together", "id": "walk-1797000000", "room": room, "name": " Sam ", "joined": true, "ready": true]), message())
        // nothing said of the yes, or of the server having it: neither is assumed
        let bare = TogetherMessage.decode(object: ["type": "walk.together", "id": "w", "room": room, "name": "Sam"])
        XCTAssertEqual(bare?.joined, false)
        XCTAssertEqual(bare?.ready, false)
        // an empty room ends it
        XCTAssertEqual(TogetherMessage.decode(object: ["type": "walk.together", "id": "w", "room": ""])?.room, "")
        XCTAssertNil(WalkTogether(TogetherMessage(id: "w", room: "", name: "", joined: false)))
        for bad: [String: Any] in [["id": "w", "name": "Sam"], ["room": room, "name": "Sam"], ["id": "w", "room": "No/../pe", "name": "Sam"],
                                   ["id": "w", "room": room], ["id": "w", "room": room, "name": "  "], ["id": "w", "room": 5, "name": "Sam"]] {
            XCTAssertNil(TogetherMessage.decode(object: bad.merging(["type": "walk.together"]) { a, _ in a }), "\(bad)")
        }
        XCTAssertEqual(TogetherMessage.decode(object: ["type": "walk.together", "id": "w", "room": room, "name": String(repeating: "a", count: 90)])?.name.count, 20)
        // it's never one of the walk's own messages, and an older Virt ignores it
        XCTAssertTrue(TogetherMessage.isMessage(object: ["type": "walk.together"]))
        XCTAssertNil(WalkMessage.decode(object: ["type": "walk.together", "id": "w", "room": room, "name": "Sam"]))
    }

    /// Time, distance and the state; nothing of the walk before the friend says yes; never a place.
    func testWhatIsSent() {
        var w = board()
        for i in 0...60 {
            w.add(WalkFix(latitude: 1.5 + Double(i) * 0.0000126, longitude: 2.5, accuracy: 5, at: t0.addingTimeInterval(Double(i)), speed: 1.4, speedAccuracy: 0.3, course: 0),
                  now: t0.addingTimeInterval(Double(i)))
        }
        w.setSteps(120)
        var t = with(joined: false)
        XCTAssertEqual(sent(t.ask(w, now: t0.addingTimeInterval(60))).keys.sorted(), ["id"], "invited: nothing of the walk")
        t = with()
        let d = sent(t.ask(w, now: t0.addingTimeInterval(60)))
        XCTAssertEqual(d.keys.sorted(), ["id", "meters", "seconds", "state"])
        XCTAssertEqual(d["seconds"] as? Int, 60)
        XCTAssertGreaterThan(d["meters"] as? Int ?? 0, 50)
        XCTAssertEqual(d["state"] as? String, "walking")
        w.pause(now: t0.addingTimeInterval(61))
        XCTAssertEqual(sent(t.ask(w, now: t0.addingTimeInterval(70)))["state"] as? String, "paused")
        w.stop(now: t0.addingTimeInterval(80))
        let end = sent(t.ask(w, now: t0.addingTimeInterval(81)))
        XCTAssertEqual(end["state"] as? String, "finished")
        XCTAssertEqual(end["seconds"] as? Int, 61)
        // never answered: only that the walk ended, so the invite does
        var alone = with(joined: false)
        XCTAssertEqual(sent(alone.ask(w, now: t0)) as? [String: String], ["id": room, "state": "finished"])
        XCTAssertEqual(WalkTogether.liveURL.absoluteString, "https://app.virtstrength.com/live/train/walk-together/live")
        XCTAssertEqual(WalkTogether.stopURL.absoluteString, "https://app.virtstrength.com/live/train/walk-together/stop")
    }

    func testWhenItAsks() {
        var t = with()
        let w = board()
        XCTAssertTrue(t.due(now: t0, front: true, state: .running), "at once")
        _ = t.ask(w, now: t0)
        XCTAssertFalse(t.due(now: t0.addingTimeInterval(14), front: true, state: .running))
        XCTAssertTrue(t.due(now: t0.addingTimeInterval(15), front: true, state: .running))
        XCTAssertFalse(t.due(now: t0.addingTimeInterval(59), front: false, state: .running), "about once a minute, locked")
        XCTAssertTrue(t.due(now: t0.addingTimeInterval(60), front: false, state: .running))
        XCTAssertTrue(t.due(now: t0.addingTimeInterval(1), front: false, state: .paused), "a pause goes at once")
        XCTAssertTrue(t.due(now: t0.addingTimeInterval(1), front: false, state: .stopped), "and the finish")
        XCTAssertTrue(t.due(now: t0.addingTimeInterval(-500), front: false, state: .running), "a clock set back never stops it")
        // the server doesn't have the invite yet: nothing is asked, so it's never told the room isn't there
        var early = with(joined: false, ready: false)
        XCTAssertFalse(early.due(now: t0, front: true, state: .running))
        early.again(message(joined: false))
        XCTAssertTrue(early.due(now: t0, front: true, state: .running))
    }

    /// No signal: nothing changes but how old the line is.
    func testNoSignal() {
        var t = with()
        t.take(status: 200, body: on("walking"), now: t0, ended: false)
        XCTAssertEqual(t.line(now: t0), .init(word: "", seconds: 1326, meters: 1835, dim: false))
        for status in [0, 500, 503, 429, 401] { t.take(status: status, body: Data(), now: t0.addingTimeInterval(60), ended: false) }
        t.take(status: 200, body: Data("<html>".utf8), now: t0.addingTimeInterval(60), ended: false)
        XCTAssertEqual(t.phase, .on)
        XCTAssertEqual(t.line(now: t0.addingTimeInterval(149))?.word, "", "two locked phones are this far apart when all is well")
        XCTAssertEqual(t.line(now: t0.addingTimeInterval(190)), .init(word: "3 min ago", seconds: 1326, meters: 1835, dim: true))
        XCTAssertEqual(t.line(now: t0.addingTimeInterval(4_000))?.word, "Over an hour ago")
        // the friend's own signal is what's gone: the server says how long ago, whatever either clock says
        t.take(status: 200, body: on("walking", #","seconds":1400,"meters":1900,"ago":200"#), now: t0.addingTimeInterval(4_000), ended: false)
        XCTAssertEqual(t.line(now: t0.addingTimeInterval(4_000))?.word, "3 min ago")
        t.take(status: 200, body: on("walking", #","seconds":1500,"meters":2000,"ago":1"#), now: t0.addingTimeInterval(4_015), ended: false)
        XCTAssertEqual(t.line(now: t0.addingTimeInterval(4_015)), .init(word: "", seconds: 1500, meters: 2000, dim: false), "it catches up")
    }

    func testEveryState() {
        var t = with(joined: false)
        t.take(status: 200, body: Data(#"{"state":"waiting","friend":null}"#.utf8), now: t0, ended: false)
        XCTAssertEqual(t.line(now: t0)?.word, "Invited")
        XCTAssertEqual(t.heard, WalkFriend(state: "invited", seconds: nil, meters: nil))
        // an older Virt says nothing of its numbers
        t.take(status: 200, body: on("walking", ""), now: t0, ended: false)
        XCTAssertEqual(t.line(now: t0.addingTimeInterval(9_000)), .init(word: "Walking", seconds: nil, meters: nil, dim: false))
        XCTAssertEqual(t.heard, WalkFriend(state: "walking", seconds: nil, meters: nil))
        t.take(status: 200, body: on("paused"), now: t0, ended: false)
        XCTAssertEqual(t.line(now: t0.addingTimeInterval(900)), .init(word: "Paused", seconds: 1326, meters: 1835, dim: false), "a pause is a pause, however long")
        XCTAssertEqual(t.startedAt, 1_797_000_100_000)
        t.take(status: 200, body: on("finished", #","seconds":2310,"meters":3235,"ago":0"#), now: t0, ended: false)
        XCTAssertEqual(t.line(now: t0), .init(word: "Finished", seconds: 2310, meters: 3235, dim: false))
        XCTAssertFalse(t.due(now: t0.addingTimeInterval(600), front: true, state: .running), "it stops when either finishes")
        XCTAssertTrue(t.due(now: t0.addingTimeInterval(600), front: true, state: .stopped), "but this walk's own end is told once")
        t.take(status: 200, body: Data(#"{"state":"over","friend":null}"#.utf8), now: t0, ended: true)
        XCTAssertFalse(t.due(now: t0.addingTimeInterval(900), front: true, state: .stopped))
        XCTAssertEqual(t.heard, WalkFriend(state: "finished", seconds: 2310, meters: 3235), "theirs stays for the summary")

        var no = with(joined: false)
        no.take(status: 200, body: Data(#"{"state":"declined","friend":null}"#.utf8), now: t0, ended: false)
        XCTAssertEqual(no.line(now: t0.addingTimeInterval(9))?.word, "Can't this time")
        XCTAssertNil(no.line(now: t0.addingTimeInterval(10)), "then the line goes")
        XCTAssertFalse(no.due(now: t0.addingTimeInterval(60), front: true, state: .running))
        XCTAssertFalse(no.due(now: t0.addingTimeInterval(60), front: true, state: .stopped))
        XCTAssertEqual(no.heard.state, "over")

        XCTAssertEqual(with(joined: false, ready: false).line(now: t0)?.word, "Inviting")
        XCTAssertEqual(with(joined: true, ready: false).line(now: t0)?.word, "Joining")
    }

    /// Stopped by either, unfriended, blocked, the switch off: the line goes, nothing more is sent, and nobody hears why.
    func testItEndsQuietly() {
        for (status, body) in [(200, #"{"state":"over","friend":null}"#), (404, ""), (403, "{}")] {
            var t = with()
            t.take(status: 200, body: on("walking"), now: t0, ended: false)
            t.take(status: status, body: Data(body.utf8), now: t0.addingTimeInterval(15), ended: false)
            XCTAssertNil(t.line(now: t0.addingTimeInterval(15)))
            XCTAssertFalse(t.due(now: t0.addingTimeInterval(600), front: true, state: .running))
            XCTAssertFalse(t.due(now: t0.addingTimeInterval(600), front: true, state: .stopped))
            XCTAssertEqual(t.heard, WalkFriend(state: "over", seconds: nil, meters: nil))
        }
        var t = with()
        t.stop()
        XCTAssertNil(t.line(now: t0))
        XCTAssertFalse(t.due(now: t0, front: true, state: .stopped))
        XCTAssertEqual(sent(t.stopBody) as? [String: String], ["id": room])
    }

    func testAnAnswerWithNumbersThatCantBeIsReadWithoutThem() {
        var t = with()
        t.take(status: 200, body: on("walking"), now: t0, ended: false)
        for bad in [#","seconds":-1,"meters":5"#, #","seconds":5,"meters":1e12"#, #","seconds":"5","meters":5"#, #","seconds":99999,"meters":5"#] {
            t.take(status: 200, body: on("walking", bad), now: t0, ended: false)
            XCTAssertEqual(t.seconds, 1326)
            XCTAssertEqual(t.meters, 1835)
        }
        t.take(status: 200, body: on("somewhere"), now: t0, ended: false)
        XCTAssertEqual(t.friend, .walking)
    }

    func testTheirAverage() {
        var t = with()
        XCTAssertNil(t.averagePace(.mi))
        t.take(status: 200, body: on("walking"), now: t0, ended: false)
        XCTAssertEqual(WalkWords.paceClock(t.averagePace(.mi)), "19:23")
        XCTAssertEqual(WalkWords.distance(Double(t.meters!), unit: .mi), "1.14")
        XCTAssertEqual(WalkWords.clock(1326), "22:06")
        XCTAssertEqual(WalkWords.clock(3858), "1:04:18")
        XCTAssertEqual(WalkWords.clock(9), "0:09")
        t.take(status: 200, body: on("walking", #","seconds":100,"meters":150,"ago":0"#), now: t0, ended: false)
        XCTAssertNil(t.averagePace(.mi), "not before 200 m, as for your own")
    }

    /// Kept in the walk's file for a relaunch, only for its own walk; the page hears numbers only.
    func testKeptAndHeard() throws {
        var t = with()
        t.take(status: 200, body: on("walking"), now: t0, ended: false)
        let back = try JSONDecoder().decode(WalkTogether.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(WalkTogether.restored(back, walk: "walk-1797000000"), t)
        XCTAssertNil(WalkTogether.restored(back, walk: "walk-other"))
        XCTAssertNil(WalkTogether.restored(nil, walk: "walk-1797000000"))
        var e = board().event(now: t0)
        XCTAssertFalse(e.script.contains("friend"), "a walk with nobody says exactly what it always has")
        e.friend = t.heard
        XCTAssertTrue(e.script.contains(#""friend":{"meters":1835,"seconds":1326,"state":"walking"}"#), e.script)
    }

    func testWhoHasIt() {
        XCTAssertTrue(WalkTogether.tellsPage(door: .friend, guest: false))
        XCTAssertFalse(WalkTogether.tellsPage(door: .friend, guest: true))
        XCTAssertFalse(WalkTogether.tellsPage(door: nil, guest: false))
        XCTAssertTrue(PageStart.script(build: 128, together: true).contains("app.walkTogether = true;"))
        XCTAssertFalse(PageStart.script(build: 128).contains("walkTogether"))
    }
}
