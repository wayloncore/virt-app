import XCTest
@testable import VirtCore

/// Walk or run (Tyler, Dec 18, 2026; docs/walk-bridge.md, "Walk or run"): splits per mile or kilometer, the leftover
/// part with its pace, the fastest full unit, the average pace, the page's added fields checked like every other
/// message, a walk inside an open workout, the kept route's rules and its picture's address.
final class WalkOrRunTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_795_021_200)
    func s(_ n: TimeInterval) -> Date { t0.addingTimeInterval(n) }

    let lat0 = 37.3349, lon0 = -122.0090
    /// A fix as iOS gives it outdoors while walking: with its speed (`speed: nil` for one with none, as indoors).
    func fix(north m: Double, east e: Double = 0, at n: TimeInterval, accuracy: Double = 5, speed: Double? = 1.4) -> WalkFix {
        WalkFix(latitude: lat0 + m / 111_195.08, longitude: lon0 + e / (111_195.08 * cos(lat0 * .pi / 180)), accuracy: accuracy, at: s(n),
                speed: speed, speedAccuracy: speed == nil ? nil : 0.5)
    }

    /// Takes a fix the way the Engine does, keeping the route as it does: [lat, lon, t, meters] each time the fix
    /// becomes the board's anchor.
    func take(_ f: WalkFix, _ w: inout WalkBoard, _ route: inout [[Double]]) {
        let before = w.meters
        guard w.add(f, now: f.at), let a = w.anchor, w.meters > before || route.isEmpty else { return }
        route.append([a.latitude, a.longitude, a.at.timeIntervalSince1970, w.meters])
    }

    func mi(_ id: String = "walk_0001") -> WalkBoard {
        WalkBoard(id: id, title: "Walk", now: s(0), options: WalkStartOptions(unit: .mi))
    }

    // MARK: - Splits

    /// 2,500 s at 1.4 m/s: two full miles (each about 1,150 s), then 281 m in 201 s, at about 19:10 per mile.
    func testSplitsPerMile() {
        var w = mi()
        var route: [[Double]] = []
        for i in 0...2_500 { take(fix(north: 1.4 * Double(i), at: Double(i)), &w, &route) }
        XCTAssertEqual(w.meters, 3_500, accuracy: 10, "the smoothed line trails the last fix by a few meters")
        XCTAssertEqual(w.fullUnits, 2)
        for sp in w.splits { XCTAssertEqual(Double(sp.seconds), 1_609.344 / 1.4, accuracy: 3, "mile \(sp.n)") }
        XCTAssertEqual(Double(w.averagePace(now: s(2_500)) ?? 0), 1_609.344 / 1.4, accuracy: 5)
        let left = try? XCTUnwrap(w.last(now: s(2_500)))
        XCTAssertEqual(Double(left?.meters ?? 0), 3_500 - 2 * 1_609.344, accuracy: 10)
        XCTAssertEqual(Double(left?.paceSecPerUnit ?? 0), 1_609.344 / 1.4, accuracy: 30)
        XCTAssertEqual(w.fastest, w.splits.min(by: { $0.seconds < $1.seconds })?.n)
        // the splits and the last part add up to the time shown
        let e = w.event(now: s(2_500))
        XCTAssertEqual(w.splits.map(\.seconds).reduce(0, +) + (w.last(now: s(2_500))?.seconds ?? 0), e.movingSeconds)
        // the route on the phone: each fix the distance was measured from, with the meters there
        XCTAssertEqual(route.last?[3] ?? 0, w.meters, accuracy: 0.001)
        XCTAssertGreaterThan(route.count, 100, "the line moves every few fixes, past the fixes' noise")
    }

    /// Kilometers, with a minute's pause in the middle: the pause counts in no split.
    func testKilometersLeaveThePauseOut() {
        var w = WalkBoard(id: "walk_0002", title: "Walk", now: s(0), options: WalkStartOptions(unit: .km))
        for i in 0...400 { w.add(fix(north: 3 * Double(i), at: Double(i)), now: s(Double(i))) }
        w.pause(now: s(400))
        w.resume(now: s(460))
        for i in 461...1_100 { w.add(fix(north: 1_200 + 3 * Double(i - 461), at: Double(i)), now: s(Double(i))) }
        w.stop(now: s(1_100))
        XCTAssertEqual(w.moving(at: s(1_100)), 1_040)
        // 3 m/s: 333 s a kilometer; the second one holds the pause and isn't a second longer for it
        XCTAssertEqual(w.splits.count, 3)
        for (sp, truth) in zip(w.splits, [333.3, 334.3, 333.3]) { XCTAssertEqual(Double(sp.seconds), truth, accuracy: 3, "km \(sp.n)") }
        XCTAssertEqual(Double(w.averagePace(now: s(1_100)) ?? 0), 334, accuracy: 3)
        XCTAssertEqual(w.splits.map(\.seconds).reduce(0, +) + (w.last(now: s(1_100))?.seconds ?? 0), 1_040, "they add up to the time")
    }

    /// A faster second mile is the fastest, and the short last part shows its own pace (never a "fast mile").
    func testTheFastestFullMileIsTagged() {
        var w = mi()
        var t = 0.0, north = 0.0
        while north < 1_700 { w.add(fix(north: north, at: t), now: s(t)); north += 1.4; t += 1 }
        while north < 3_300 { w.add(fix(north: north, at: t), now: s(t)); north += 2; t += 1 }
        w.stop(now: s(t - 1))
        XCTAssertEqual(w.splits.count, 2)
        XCTAssertEqual(Double(w.splits[0].seconds), 1_150, accuracy: 3)
        XCTAssertEqual(Double(w.splits[1].seconds), 824, accuracy: 3)
        XCTAssertEqual(w.fastest, 2)
        XCTAssertEqual(Double(w.last(now: s(t - 1))?.paceSecPerUnit ?? 0), 1_609.344 / 2, accuracy: 40, "the last bit at its own pace")
    }

    func testOneMileOrLessHasNoFastest() {
        var w = mi()
        for i in 0...1_300 { w.add(fix(north: 1.4 * Double(i), at: Double(i)), now: s(Double(i))) }
        XCTAssertEqual(w.splits.count, 1)
        XCTAssertNil(w.fastest, "nothing to compare one mile with")
        var short = mi()
        for i in 0...100 { short.add(fix(north: 1.4 * Double(i), at: Double(i)), now: s(Double(i))) }
        XCTAssertEqual(short.splits, [])
        XCTAssertNil(short.averagePace(now: s(100)), "no average before 200 m")
        XCTAssertNotNil(short.last(now: s(100)))
        let older = WalkBoard(id: "walk:1", title: "Walk", now: s(0))
        XCTAssertNil(older.marks, "an older page's walk keeps no marks")
        XCTAssertEqual(older.splits, [])
        XCTAssertNil(older.last(now: s(100)))
    }

    /// The fix filter's speed limit (7 m/s) and a running pace (Dec 18 check): a 6:00 and a 5:00 mile are kept in
    /// full, steady or with the GPS wandering 2 m either way, and the walk never starts again from a new fix.
    func testARunningPaceIsKept() {
        for speed in [1_609.344 / 360, 1_609.344 / 300] {
            var clean = mi()
            for i in 0...1_800 { clean.add(fix(north: speed * Double(i), at: Double(i)), now: s(Double(i))) }
            XCTAssertEqual(clean.meters, speed * 1_800, accuracy: 10, "a steady run counts in full (the line trails the runner by a few meters)")
            var noisy = mi()
            for i in 0...1_800 {
                let j = Double((i * 37) % 5) - 2  // -2 ... 2 m
                noisy.add(fix(north: speed * Double(i) + j, east: -j / 2, at: Double(i)), now: s(Double(i)))
            }
            XCTAssertEqual(noisy.meters, speed * 1_800, accuracy: speed * 1_800 * 0.02, "within 2%: \(noisy.meters)")
            XCTAssertEqual(noisy.splits.count, Int(noisy.meters / 1_609.344))
            XCTAssertGreaterThanOrEqual(noisy.splits.count, 4)
            XCTAssertNotNil(noisy.averagePace(now: s(1_800)), "a running pace is a pace")
            XCTAssertNotNil(noisy.paceSecPerKm)
        }
    }

    // MARK: - The bridge

    func testWalkOrRunMessages() {
        let full: [String: Any] = ["type": "walk.start", "id": "walk_1795021200", "title": "Evening walk", "unit": "mi",
                                   "weekLine": "  24 of 30 min toward your week  ", "weekFraction": 0.8,
                                   "part": ["title": "Run", "index": 6, "of": 6]]
        XCTAssertEqual(WalkMessage.decode(object: full),
                       .start(id: "walk_1795021200", title: "Evening walk",
                              options: WalkStartOptions(unit: .mi, weekLine: "24 of 30 min toward your week", weekFraction: 0.8,
                                                        part: WalkPart(title: "Run", index: 6, of: 6))))
        XCTAssertEqual(WalkMessage.decode(object: ["type": "walk.start", "id": "w1"]), .start(id: "w1", title: nil), "an older page")
        func with(_ k: String, _ v: Any) -> [String: Any] { var d = full; d[k] = v; return d }
        // numbers out of range: the whole message is ignored
        XCTAssertNil(WalkMessage.decode(object: with("weekFraction", 1.5)))
        XCTAssertNil(WalkMessage.decode(object: with("weekFraction", -0.1)))
        XCTAssertNil(WalkMessage.decode(object: with("weekFraction", Double.nan)))
        XCTAssertNil(WalkMessage.decode(object: with("weekFraction", "half")))
        XCTAssertNil(WalkMessage.decode(object: with("part", ["index": 7, "of": 6])), "past the last part")
        XCTAssertNil(WalkMessage.decode(object: with("part", ["index": 0, "of": 6])))
        XCTAssertNil(WalkMessage.decode(object: with("part", ["index": 1, "of": 31])))
        XCTAssertNil(WalkMessage.decode(object: with("part", ["index": 1])))
        XCTAssertNil(WalkMessage.decode(object: with("part", "6 of 6")))
        // strings are cut; a unit Virt doesn't know is the phone's own
        guard case .start(_, _, let long)? = WalkMessage.decode(object: with("weekLine", String(repeating: "a", count: 200))) else { return XCTFail() }
        XCTAssertEqual(long.weekLine?.count, 60)
        guard case .start(_, _, let p)? = WalkMessage.decode(object: with("part", ["title": String(repeating: "b", count: 99), "index": 1, "of": 2])) else { return XCTFail() }
        XCTAssertEqual(p.part?.title.count, 40)
        guard case .start(_, _, let u)? = WalkMessage.decode(object: with("unit", "yd")) else { return XCTFail() }
        XCTAssertEqual(u.unit, WalkUnit.phone)
        XCTAssertEqual(u.weekFraction, 0.8)

        // keep, discard, delete, map: a route id only (it names a file)
        XCTAssertEqual(WalkMessage.decode(object: ["type": "walk.keep", "id": "walk_1795021200"]), .keep(id: "walk_1795021200"))
        XCTAssertEqual(WalkMessage.decode(object: ["type": "walk.discard", "id": "walk_1795021200"]), .discard(id: "walk_1795021200"))
        XCTAssertEqual(WalkMessage.decode(object: ["type": "walk.delete", "id": "walk-17950"]), .delete(id: "walk-17950"))
        XCTAssertEqual(WalkMessage.decode(object: ["type": "walk.map", "id": "ABCdef_9"]), .map(id: "ABCdef_9"))
        XCTAssertEqual(WalkMessage.decode(object: ["type": "walk.show"]), .show)
        for bad in ["walk:1795021200", "short", "../../etc", "walk 1795021200", String(repeating: "x", count: 41), "wälk_12345"] {
            XCTAssertNil(WalkMessage.decode(object: ["type": "walk.keep", "id": bad]), bad)
            XCTAssertNil(WalkMessage.decode(object: ["type": "walk.map", "id": bad]), bad)
        }
        XCTAssertNil(WalkMessage.decode(object: ["type": "walk.delete"]))
        XCTAssertTrue(PageStart.script(build: 123).contains("app.walkMap = true;"))
        XCTAssertTrue(PageStart.script(build: 123).contains("app.walks = true;"), "as before")
    }

    func testRouteIDs() {
        XCTAssertEqual(Limits.routeID("walk_1795"), "walk_1795")
        XCTAssertEqual(Limits.routeID("12345678"), "12345678")
        XCTAssertEqual(Limits.routeID(String(repeating: "a", count: 40))?.count, 40)
        for bad in [nil, "", "1234567", String(repeating: "a", count: 41), "walk:1795", "walk.1795", "walk/1795", "wa lk1795"] {
            XCTAssertNil(Limits.routeID(bad), bad ?? "nil")
        }
    }

    /// What the page hears: an older page's walk exactly as before; a walk or run adds its numbers (never a place),
    /// and says `finished` once it's over.
    func testTheEventForAWalkOrRun() throws {
        var w = WalkBoard(id: "walk_0001", title: "Walk", now: s(0), options: WalkStartOptions(unit: .mi, weekLine: "x", weekFraction: 0.5))
        for i in 0...2_500 { w.add(fix(north: 1.4 * Double(i), at: Double(i)), now: s(Double(i))) }
        w.setSteps(3_000)
        let running = try keys(w.event(now: s(2_500)))
        XCTAssertEqual(Set(running.keys), ["id", "state", "startedAt", "movingSeconds", "meters", "paceSecPerKm", "steps", "accuracy",
                                           "unit", "seconds", "paceSecPerUnit", "splits"])
        XCTAssertEqual(running["state"] as? String, "running")
        XCTAssertNil(running["markers"], "no markers (Tyler, Dec 18: a simple map)")
        XCTAssertEqual(Double((running["paceSecPerUnit"] as? NSNumber)?.intValue ?? 0), 1_150, accuracy: 5)
        w.stop(now: s(2_500))
        var done = w.event(now: s(2_600))
        done.route = true
        let o = try keys(done)
        XCTAssertEqual(o["state"] as? String, "finished")
        XCTAssertEqual((o["endedAt"] as? NSNumber)?.doubleValue, 1_795_023_700_000)
        XCTAssertEqual((o["seconds"] as? NSNumber)?.intValue, 2_500)
        XCTAssertEqual((o["fastest"] as? NSNumber)?.intValue, 2)
        XCTAssertEqual(o["route"] as? Bool, true)
        let last = try XCTUnwrap(o["last"] as? [String: Any])
        XCTAssertEqual(Double((last["paceSecPerUnit"] as? NSNumber)?.intValue ?? 0), 1_150, accuracy: 30)
        let splits = try XCTUnwrap(o["splits"] as? [[String: Any]])
        XCTAssertEqual(splits.map { ($0["n"] as? NSNumber)?.intValue }, [1, 2])
        // never a place: no coordinate in any form
        let script = done.script
        for word in ["latitude", "longitude", "lat", "lon", "heading", "course", "37.33", "-122.0", "points"] {
            XCTAssertFalse(script.contains(word), word)
        }
        // an older page's walk: the same keys as always, and `stopped`
        var old = WalkBoard(id: "walk:1", title: "Walk", now: s(0))
        for i in 0...300 { old.add(fix(north: 1.4 * Double(i), at: Double(i)), now: s(Double(i))) }
        old.stop(now: s(300))
        let before = try keys(old.event(now: s(300)))
        XCTAssertEqual(Set(before.keys), ["id", "state", "startedAt", "movingSeconds", "meters", "paceSecPerKm", "accuracy"])
        XCTAssertEqual(before["state"] as? String, "stopped")
    }

    func keys(_ e: WalkEvent) throws -> [String: Any] {
        let script = e.script
        let json = try XCTUnwrap(script.range(of: "detail: ").map { String(script[$0.upperBound...].dropLast(5)) })
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    /// A walk may be a part of a workout (Dec 18): it starts with a workout open, never while a countdown runs.
    func testAWalkMayStartInAnOpenWorkoutButNotDuringACountdown() {
        var b = TimerBoard()
        XCTAssertTrue(WalkRule.canStartWalk(board: b, now: s(0)))
        b.apply(.workoutStart(title: "Dumbbells"), now: s(0))
        XCTAssertTrue(WalkRule.canStartWalk(board: b, now: s(10)), "a workout open on the page")
        let rest = TimerStart(id: "rest:1", kind: .rest, label: "Rest", endsAt: s(100), startedAt: s(10), next: "")
        b.apply(.timerStart(rest), now: s(10))
        XCTAssertFalse(WalkRule.canStartWalk(board: b, now: s(20)), "a rest is running")
        b.apply(.timerPause(id: "rest:1", remaining: 80), now: s(20))
        XCTAssertFalse(WalkRule.canStartWalk(board: b, now: s(21)), "a paused rest would come back as a second clock")
        b.apply(.timerResume(id: "rest:1", endsAt: s(101)), now: s(21))
        XCTAssertFalse(WalkRule.canStartWalk(board: b, now: s(22)))
        XCTAssertTrue(WalkRule.canStartWalk(board: b, now: s(102)), "past its zero")
        // during the walk: no workout or timer starts, as before
        let w = WalkBoard(id: "walk_0001", title: "Walk", now: s(200), options: WalkStartOptions(unit: .mi))
        XCTAssertFalse(WalkRule.acceptsTimer(.timerStart(rest), walk: w))
        XCTAssertFalse(WalkRule.acceptsTimer(.workoutStart(title: "x"), walk: w))
        XCTAssertTrue(WalkRule.acceptsTimer(.setNext(nil), walk: w))
        XCTAssertTrue(WalkRule.acceptsTimer(.timerEnd(id: "rest:1"), walk: w), "endings still count")
        XCTAssertFalse(WalkRule.acceptsTimer(.timerResume(id: "rest:1", endsAt: s(300)), walk: w), "no paused rest comes back")
        XCTAssertTrue(WalkRule.acceptsTimer(.timerResume(id: "rest:1", endsAt: s(300)), walk: nil))
        // and no timer button or Siri rest: Log set, pause, skip, ±15 all wait for the walk to end
        XCTAssertFalse(WalkRule.acceptsTimerCommand(walk: w))
        XCTAssertTrue(WalkRule.acceptsTimerCommand(walk: nil))
        var over = w
        over.stop(now: s(400))
        XCTAssertTrue(WalkRule.acceptsTimerCommand(walk: over), "a finished walk waiting for its answer holds nothing up")
    }

    /// One clock on the board and one thing on the Live Activity: with a walk going, a page's timer start is ignored,
    /// so the board never holds a countdown beside the walk.
    func testTheBoardNeverHoldsACountdownBesideAWalk() {
        var b = TimerBoard()
        let w = WalkBoard(id: "walk_0002", title: "Walk", now: s(0), options: WalkStartOptions(unit: .mi))
        let rest = TimerStart(id: "rest:2", kind: .rest, label: "Rest", endsAt: s(100), startedAt: s(10), next: "")
        for m in [BridgeMessage.workoutStart(title: "x"), .timerStart(rest), .timerResume(id: "rest:2", endsAt: s(90))]
            where WalkRule.acceptsTimer(m, walk: w) { b.apply(m, now: s(10)) }
        XCTAssertNil(b.countdown)
        XCTAssertFalse(b.countdownRunning(now: s(20)))
    }

    /// iOS ended Virt mid-walk: the splits come back with the walk. A file from build 122 (no new fields) reads as an
    /// older page's walk.
    func testRestoreKeepsTheSplits() throws {
        var w = WalkBoard(id: "walk_0001", title: "Walk", now: s(0),
                          options: WalkStartOptions(unit: .km, weekLine: "Workout 41 min", weekFraction: 0.25,
                                                    part: WalkPart(title: "Run", index: 6, of: 6)))
        for i in 0...1_000 { w.add(fix(north: 1.4 * Double(i), at: Double(i)), now: s(Double(i))) }
        let back = try XCTUnwrap(WalkBoard.restored(WalkBoard.decode(w.encoded()), now: s(1_000)))
        XCTAssertEqual(back, w)
        XCTAssertEqual(back.splits.count, 1)
        XCTAssertEqual(back.part?.of, 6)
        XCTAssertEqual(back.weekLine, "Workout 41 min")
        // build 122's file: none of the new keys
        var o = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(w.encoded())) as? [String: Any])
        for k in ["unit", "marks", "weekLine", "weekFraction", "part"] { o[k] = nil }
        let old = try XCTUnwrap(WalkBoard.restored(WalkBoard.decode(JSONSerialization.data(withJSONObject: o)), now: s(1_000)))
        XCTAssertNil(old.unit)
        XCTAssertFalse(old.walkOrRun)
        // a damaged copy: dropped
        for (k, v) in [("marks", [5.0, 1.0]), ("weekFraction", 3.0)] as [(String, Any)] {
            var bad = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(w.encoded())) as? [String: Any])
            bad[k] = v
            XCTAssertNil(WalkBoard.restored(WalkBoard.decode(try JSONSerialization.data(withJSONObject: bad)), now: s(1_000)), k)
        }
    }

    // MARK: - Words

    func testWords() {
        XCTAssertEqual(WalkWords.duration(568), "9 min 28 sec")
        XCTAssertEqual(WalkWords.duration(45), "45 sec")
        XCTAssertEqual(WalkWords.duration(3_912), "1 hr 5 min 12 sec")
        XCTAssertEqual(WalkWords.spoken(1_458), "24 minutes 18 seconds")
        XCTAssertEqual(WalkWords.spoken(3_601), "1 hour 0 minutes 1 second")
        XCTAssertEqual(WalkWords.timeParts(1_458).map(\.value), ["24", "18"])
        XCTAssertEqual(WalkWords.timeParts(1_458).map(\.unit), ["min", "sec"])
        XCTAssertEqual(WalkWords.timeParts(65).map(\.value), ["1", "05"])
        XCTAssertEqual(WalkWords.timeParts(5).map(\.value), ["0", "05"])
        XCTAssertEqual(WalkWords.timeParts(3_912).map(\.value), ["1", "05", "12"])
        XCTAssertEqual(WalkWords.timeParts(3_912).map(\.unit), ["hr", "min", "sec"])
        XCTAssertEqual(WalkWords.distance(1_802.465, unit: .mi), "1.12")
        XCTAssertEqual(WalkWords.distance(1_240, unit: .km), "1.24")
        XCTAssertEqual(WalkWords.distance(.nan, unit: .km), "0.00")
        XCTAssertEqual(WalkWords.distance(165_000, unit: .km), "165.0")
        XCTAssertEqual(WalkWords.paceClock(1_127), "18:47")
        XCTAssertEqual(WalkWords.paceClock(545), "9:05")
        XCTAssertEqual(WalkWords.paceClock(3_730), "1:02:10")
        XCTAssertEqual(WalkWords.paceClock(nil), "--:--")
        XCTAssertEqual(WalkWords.averageLabel(.mi), "Average mile")
        XCTAssertEqual(WalkWords.averageLabel(.km), "Average kilometer")
    }

    // MARK: - Kept routes

    /// Whose routes: the Apple ID's mark when the session has one; otherwise one from the session's own line that
    /// stays the same when an old session is swapped; never a token; nobody's for a guest.
    func testAccountMarks() throws {
        let apple = try XCTUnwrap(RouteOwner.appleMark(user: "001234.abcdef.0942"))
        XCTAssertTrue(RouteOwner.isMark(apple))
        XCTAssertEqual(RouteOwner.appleMark(user: "001234.abcdef.0942"), apple, "the same Apple ID, the same mark")
        XCTAssertNotEqual(RouteOwner.appleMark(user: "001234.abcdef.0943"), apple)
        XCTAssertNil(RouteOwner.appleMark(user: " "))
        let oldToken = String(repeating: "a1", count: 20)
        let old = FriendSession(token: oldToken, name: "Sam")
        let swapped = FriendSession(token: "Vacct" + String(repeating: "b", count: 64), name: "Sam", from: SessionItems.swapMark(of: oldToken))
        XCTAssertEqual(RouteOwner.mark(door: .friend, guest: false, session: old), RouteOwner.mark(door: .friend, guest: false, session: swapped),
                       "an exchange doesn't change whose routes they are")
        let m = try XCTUnwrap(RouteOwner.mark(door: .friend, guest: false, session: old))
        XCTAssertTrue(RouteOwner.isMark(m))
        XCTAssertFalse(m.contains(oldToken))
        XCTAssertNotEqual(m, SessionItems.swapMark(of: oldToken), "not the swap mark either")
        var signedIn = old
        signedIn.accountMark = apple
        XCTAssertEqual(RouteOwner.mark(door: .friend, guest: false, session: signedIn), apple)
        XCTAssertEqual(RouteOwner.marks(of: signedIn), [apple, m], "Delete account takes both")
        signedIn.accountMark = "not a mark"
        XCTAssertEqual(RouteOwner.mark(door: .friend, guest: false, session: signedIn), m)
        XCTAssertNil(RouteOwner.mark(door: .friend, guest: true, session: nil), "a guest keeps no route")
        XCTAssertNil(RouteOwner.mark(door: .friend, guest: false, session: nil))
        XCTAssertNil(RouteOwner.mark(door: nil, guest: false, session: old))
        XCTAssertEqual(RouteOwner.mark(door: .tyler, guest: false, session: nil), RouteOwner.studioMark)
        let other = FriendSession(token: String(repeating: "c2", count: 20), name: "Alex")
        XCTAssertNotEqual(RouteOwner.mark(door: .friend, guest: false, session: other), m, "another account, another folder")
        // the mark is kept on the session: an added, optional field the build before skips
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(FriendSession(token: oldToken, name: "Sam").encoded())) as? [String: Any])
        XCTAssertNil(o["accountMark"], "left out when there's none")
        XCTAssertEqual(FriendSession.decode(try XCTUnwrap(signedIn.encoded()))?.accountMark, "not a mark")
    }

    /// The server's own account id is the mark once it's known (sign-in, exchange and `me` all name it), the same for
    /// every session of that account; the owner has one fixed mark; the marks before it are listed for the move.
    func testTheServersAccountIdIsTheMark() throws {
        let virtToken = "Vacct" + String(repeating: "d", count: 64)
        let body = Data(#"{"ok":true,"account":{"id":"acct_7Hq2","name":"Sam","created":1},"token":"\#(virtToken)","expires":9999999999999}"#.utf8)
        guard case .signedIn(let s) = VirtAccount.outcome(status: 200, body: body) else { return XCTFail("signed in") }
        let m = try XCTUnwrap(RouteOwner.idMark("acct_7Hq2", path: "virt"))
        XCTAssertEqual(s.accountMark, m)
        XCTAssertEqual(RouteOwner.mark(of: s), m)
        XCTAssertFalse(m.contains("acct_7Hq2"), "a salted hash, never the id or a token")
        XCTAssertNotEqual(m, RouteOwner.idMark("acct_7Hq2", path: "players"), "the old path's ids are another space")
        // another session of the same account (a new sign-in on this phone): the same mark
        let again = Data(#"{"ok":true,"account":{"id":"acct_7Hq2","name":"Sam"},"token":"Vacct\#(String(repeating: "e", count: 64))"}"#.utf8)
        guard case .signedIn(let s2) = VirtAccount.outcome(status: 200, body: again) else { return XCTFail("signed in") }
        XCTAssertEqual(RouteOwner.mark(of: s2), m)
        XCTAssertEqual(RouteOwner.accountID(in: Data(#"{"ok":true,"account":{"id":42}}"#.utf8)), "42")
        XCTAssertNil(RouteOwner.accountID(in: Data(#"{"ok":true}"#.utf8)))
        // a session from before (an Apple mark, or none) learns the id from `me`: its old marks are listed after it
        var before = FriendSession(token: virtToken, name: "Sam")
        before.accountMark = RouteOwner.appleMark(user: "001234.abcdef.0942")
        let after = RouteOwner.marked(before, answer: Data(#"{"ok":true,"account":{"id":"acct_7Hq2"}}"#.utf8))
        XCTAssertEqual(RouteOwner.marks(of: after).first, m)
        XCTAssertTrue(RouteOwner.marks(of: after).contains(try XCTUnwrap(before.accountMark)), "the Apple mark's routes move too")
        XCTAssertEqual(RouteOwner.marked(after, answer: Data(#"{"account":{"id":"acct_7Hq2"}}"#.utf8)), after, "known already: unchanged")
        XCTAssertEqual(RouteOwner.marks(of: before).count, 2)
        // the owner: one fixed mark, whatever the session
        let owner = FriendSession(token: String(repeating: "f3", count: 20), name: "T", owner: true)
        XCTAssertEqual(RouteOwner.mark(door: .friend, guest: false, session: owner), RouteOwner.ownerMark)
        XCTAssertEqual(RouteOwner.marked(owner, answer: body), owner, "the owner's mark never changes")
        XCTAssertEqual(RouteOwner.marks(of: owner).first, RouteOwner.ownerMark)
    }

    /// The pictures' cache stays bounded: past the limit, the oldest routes' pictures go first, down to the target.
    func testThePictureCacheIsBounded() {
        let mb = 1_024 * 1_024
        XCTAssertEqual(RoutePlan.picturesToDrop([("a.png", 1, 10 * mb), ("b.png", 2, 10 * mb)]), [])
        let many = (0..<10).map { (name: "r\($0).png", finishedAt: Double(100 - $0), bytes: 6 * mb) }
        let gone = RoutePlan.picturesToDrop(many)
        XCTAssertEqual(gone, ["r9.png", "r8.png", "r7.png", "r6.png", "r5.png", "r4.png"], "oldest first, down to 24 MB")
    }

    func testAKeptRouteFromAWalk() throws {
        var w = mi()
        var route: [[Double]] = []
        for i in 0...2_500 { take(fix(north: 1.4 * Double(i), at: Double(i)), &w, &route) }
        w.stop(now: s(2_500))
        let r = try XCTUnwrap(KeptRoute.make(board: w, route: route, now: s(2_510)))
        XCTAssertEqual(r.v, 1)
        XCTAssertEqual(r.id, "walk_0001")
        XCTAssertEqual(r.finishedAt, 1_795_023_710_000)
        XCTAssertEqual(r.points.count, route.count)
        XCTAssertEqual(r.points.first, [37.3349, -122.009])
        XCTAssertTrue(r.points.allSatisfy { $0.count == 2 }, "no times kept, only the line")
        XCTAssertEqual(r.unit, "mi")
        XCTAssertEqual(r.seconds, 2_500)
        XCTAssertTrue(r.drawable)
        XCTAssertTrue(r.sane)
        XCTAssertEqual(KeptRoute.decode(r.encoded()), r)
        // an older page's id can't name a file: nothing is kept
        let older = WalkBoard(id: "walk:1795021200", title: "Walk", now: s(0))
        XCTAssertNil(KeptRoute.make(board: older, route: route, now: s(10)))
        // one fix: nothing to draw
        let one = try XCTUnwrap(KeptRoute.make(board: mi(), route: [route[0]], now: s(10)))
        XCTAssertFalse(one.drawable)
        // a long route is thinned only past the cap, keeping its shape (Douglas-Peucker, a few meters at most): a long
        // straight stretch loses its middle points, every corner of a zigzag stays
        let straight = (0..<30_000).map { [37.3349 + Double($0) * 1e-5, -122.009, Double($0), Double($0)] }
        let thin = try XCTUnwrap(KeptRoute.make(board: mi(), route: straight, now: s(10)))
        XCTAssertLessThanOrEqual(thin.points.count, KeptRoute.maxPoints)
        XCTAssertEqual(thin.points.first, [37.3349, -122.009])
        XCTAssertEqual(thin.points.last, [RouteGeometry.round6(37.3349 + 29_999e-5), -122.009])
        let zig = (0..<25_000).map { i -> [Double] in [37.3349 + Double(i) * 2e-6, -122.009 + (i / 50 % 2 == 0 ? 0 : 1e-4), 0, 0] }
        let kept = RouteGeometry.thinned(zig.map { [$0[0], $0[1]] }, to: KeptRoute.maxPoints)
        XCTAssertLessThanOrEqual(kept.count, KeptRoute.maxPoints)
        for p in zig.map({ [$0[0], $0[1]] }) where Int.random(in: 0..<50) == 0 {
            XCTAssertLessThan(RouteGeometry.distance(from: p, toLine: kept), 5.01, "the shape is kept to within 5 m")
        }
        // damaged files are not routes
        XCTAssertNil(KeptRoute.decode(Data("{}".utf8)))
        var bad = r
        bad.points.append([95, 0])
        XCTAssertNil(KeptRoute.decode(bad.encoded()))
        bad = r
        bad.id = "../x"
        XCTAssertNil(KeptRoute.decode(bad.encoded()))
        // a later version's file with fields this one doesn't know still reads
        var o = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(r.encoded())) as? [String: Any])
        o["v"] = 2
        o["color"] = "gold"
        XCTAssertNotNil(KeptRoute.decode(try JSONSerialization.data(withJSONObject: o)))
        XCTAssertEqual(RouteGeometry.bounds([[1, 2], [3, -4], [2, 0]])?.north, 3)
        XCTAssertEqual(RouteGeometry.bounds([[1, 2], [3, -4], [2, 0]])?.west, -4)
        XCTAssertNil(RouteGeometry.bounds([]))
    }

    /// What a launch (or Virt coming forward) deletes: a finished route nobody answered for 24 hours, a damaged one,
    /// a picture with no route, anything not Virt's. A kept route stays, however old.
    func testCleanup() {
        let names = ["walk_0001.json", "walk_0001.dark.780x520.png", "walk_0002.json", "walk_0003.json", "walk_0003.light.780x520.png",
                     "walk_0009.dark.780x520.png", "notes.txt", "walk_0002.tmp", ".DS_Store"]
        let at: [String: Date] = ["walk_0001": s(0), "walk_0002": s(-2 * 24 * 3_600)]  // walk_0003 unreadable
        let now = s(3_600)
        let finished = RoutePlan.cleanup(folder: .finished, names: names, finishedAt: { at[$0] }, now: now)
        XCTAssertEqual(Set(finished), ["walk_0002.json", "walk_0002.tmp", "walk_0003.json", "walk_0003.light.780x520.png",
                                       "walk_0009.dark.780x520.png", "notes.txt", ".DS_Store"])
        let kept = RoutePlan.cleanup(folder: .kept, names: names, finishedAt: { at[$0] }, now: now)
        XCTAssertEqual(Set(kept), ["walk_0002.tmp", "walk_0003.json", "walk_0003.light.780x520.png", "walk_0009.dark.780x520.png",
                                   "notes.txt", ".DS_Store"], "a kept route stays, however old")
        // 24 hours exactly is still in time; a day ahead of the clock is a clock that went back
        XCTAssertEqual(RoutePlan.cleanup(folder: .finished, names: ["walk_0001.json"], finishedAt: { _ in s(0) }, now: s(24 * 3_600)), [])
        XCTAssertEqual(RoutePlan.cleanup(folder: .finished, names: ["walk_0001.json"], finishedAt: { _ in s(0) }, now: s(24 * 3_600 + 1)),
                       ["walk_0001.json"])
        XCTAssertEqual(RoutePlan.cleanup(folder: .finished, names: ["walk_0001.json"], finishedAt: { _ in s(2 * 24 * 3_600) }, now: s(0)),
                       ["walk_0001.json"])
        XCTAssertEqual(RoutePlan.files(of: "walk_0001", in: names), ["walk_0001.json", "walk_0001.dark.780x520.png"])
        XCTAssertEqual(RoutePlan.files(of: "walk_000", in: ["walk_0001.json", "walk_000.json"]), ["walk_000.json"], "a name is its id up to the dot")
        XCTAssertEqual(RoutePlan.keep(inFinished: true, inKept: false), .move)
        XCTAssertEqual(RoutePlan.keep(inFinished: true, inKept: true), .move, "a newer finish of the same walk wins")
        XCTAssertEqual(RoutePlan.keep(inFinished: false, inKept: true), .already)
        XCTAssertEqual(RoutePlan.keep(inFinished: false, inKept: false), .missing)
    }

    func testThePicturesAddress() {
        func u(_ s: String) -> URL? { URL(string: s) }
        XCTAssertEqual(RoutePicture.request(u("virt-app://route/walk_1795021200.png?theme=light&w=1290")),
                       RoutePicture.Request(id: "walk_1795021200", theme: .light, width: 1_290, height: 860))
        XCTAssertEqual(RoutePicture.request(u("virt-app://route/walk_1795021200.png?w=780&h=300&v=2")),
                       RoutePicture.Request(id: "walk_1795021200", theme: .dark, width: 780, height: 300))
        XCTAssertEqual(RoutePicture.request(u("virt-app://route/walk_1795021200.png"))?.width, 780)
        XCTAssertEqual(RoutePicture.request(u("virt-app://route/walk_1795021200.png?w=320"))?.height, 213)
        XCTAssertEqual(RoutePlan.pictureName(RoutePicture.Request(id: "walk_1795021200", theme: .dark, width: 780, height: 520)),
                       "walk_1795021200.dark.780x520.passes.png")
        XCTAssertEqual(RoutePlan.olderPictureNames(RoutePicture.Request(id: "walk_1795021200", theme: .dark, width: 780, height: 520)),
                       ["walk_1795021200.dark.780x520.png", "walk_1795021200.dark.780x520.smooth.png"])
        for bad in ["virt-app://route/walk_1795021200.jpg", "virt-app://route/walk:1795.png", "virt-app://route/short.png",
                    "virt-app://route/a/walk_1795021200.png", "virt-app://route/walk_1795021200.png?theme=gray",
                    "virt-app://route/walk_1795021200.png?w=100", "virt-app://route/walk_1795021200.png?w=2000",
                    "virt-app://route/walk_1795021200.png?w=7.5e2", "virt-app://route/walk_1795021200.png?w=-780",
                    "virt-app://route/walk_1795021200.png?w=320&h=1000", "virt-app://train/walk_1795021200.png",
                    "https://route/walk_1795021200.png", "virt-app://route:8080/walk_1795021200.png",
                    "virt-app://x@route/walk_1795021200.png", "virt-app://route/walk_1795021200.png#a", "virt-app://route/"] {
            XCTAssertNil(RoutePicture.request(u(bad)), bad)
        }
        XCTAssertTrue(RoutePicture.isRoute(u("virt-app://route/anything")))
        XCTAssertFalse(RoutePicture.isRoute(u("virt-app://train/")), "the bundle's own host is untouched")
        XCTAssertFalse(Navigation.isBundled(u("virt-app://route/walk_1795021200.png")))
    }
}
