import XCTest
@testable import VirtCore

/// Walks (Dec 2026, docs/walk-bridge.md): the fix filter, distance, moving time, pace, the quiet rule, restore, the
/// bridge's words, and a walk and a workout never at once.
final class WalkTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_795_021_200)
    func s(_ n: TimeInterval) -> Date { t0.addingTimeInterval(n) }

    /// Meters north of a fixed start, as a fix (one degree of latitude is about 111,195 m on this Earth).
    let lat0 = 37.3349, lon0 = -122.0090
    /// A fix as iOS gives it outdoors while walking: with its speed (`speed: nil` for one with none, as indoors).
    func fix(north m: Double, east e: Double = 0, at n: TimeInterval, accuracy: Double = 5, speed: Double? = 1.4) -> WalkFix {
        let dLat = m / 111_195.08
        let dLon = e / (111_195.08 * cos(lat0 * .pi / 180))
        return WalkFix(latitude: lat0 + dLat, longitude: lon0 + dLon, accuracy: accuracy, at: s(n), speed: speed, speedAccuracy: speed == nil ? nil : 0.5)
    }

    func walking(_ seconds: Int, speed: Double = 1.4, from start: TimeInterval = 0, board: inout WalkBoard) {
        for i in 0...seconds {
            let t = start + Double(i)
            board.add(fix(north: speed * Double(i), at: t), now: s(t))
        }
    }

    func testHaversine() {
        let a = fix(north: 0, at: 0), b = fix(north: 1_000, at: 1)
        XCTAssertEqual(Haversine.meters(a, b), 1_000, accuracy: 1)
        XCTAssertEqual(Haversine.meters(a, a), 0)
        let c = fix(north: 0, east: 500, at: 1)
        XCTAssertEqual(Haversine.meters(a, c), 500, accuracy: 1)
    }

    func testAStraightWalkAddsUp() {
        var w = WalkBoard(id: "walk:1", title: "Evening walk", now: s(0))
        walking(600, board: &w)  // 10 minutes at 1.4 m/s: 840 m
        XCTAssertEqual(w.meters, 840, accuracy: 10)
        XCTAssertEqual(w.moving(at: s(600)), 600)
        let pace = try? XCTUnwrap(w.paceSecPerKm)
        XCTAssertEqual(Double(pace ?? 0), 1000 / 1.4, accuracy: 15, "about 11:54 per km")
        let e = w.event(now: s(600))
        XCTAssertEqual(e.state, "running")
        XCTAssertEqual(e.movingSeconds, 600)
        XCTAssertEqual(e.accuracy, "good")
        XCTAssertEqual(e.startedAt, 1_795_021_200_000)
    }

    func testNoPaceBeforeTwoHundredMeters() {
        var w = WalkBoard(id: "walk:1", title: "", now: s(0))
        XCTAssertEqual(w.title, "Walk")
        walking(100, board: &w)  // 140 m
        XCTAssertNil(w.paceSecPerKm)
    }

    /// Standing still with the GPS wandering a few meters: no distance.
    func testNoiseStandingStillAddsNothing() {
        var w = WalkBoard(id: "walk:1", title: "Walk", now: s(0))
        for i in 0...300 {
            let j = Double((i * 37) % 7) - 3  // -3 ... 3 m
            w.add(fix(north: j, east: -j / 2, at: Double(i), accuracy: 12, speed: nil), now: s(Double(i)))
        }
        XCTAssertLessThan(w.meters, 15, "noise isn't a walk: \(w.meters)")
    }

    func testBadFixesAreDropped() {
        var w = WalkBoard(id: "walk:1", title: "Walk", now: s(0))
        XCTAssertTrue(w.add(fix(north: 0, at: 1), now: s(1)))
        XCTAssertFalse(w.add(fix(north: 10, at: 2, accuracy: 65), now: s(2)), "too vague")
        XCTAssertFalse(w.add(WalkFix(latitude: .nan, longitude: 0, accuracy: 5, at: s(3)), now: s(3)))
        XCTAssertFalse(w.add(WalkFix(latitude: 91, longitude: 0, accuracy: 5, at: s(3)), now: s(3)))
        XCTAssertFalse(w.add(WalkFix(latitude: 0, longitude: 0, accuracy: -1, at: s(3)), now: s(3)), "Core Location's invalid fix")
        XCTAssertFalse(w.add(fix(north: 10, at: 30), now: s(4)), "ahead of the clock")
        XCTAssertFalse(w.add(fix(north: 10, at: 0.5), now: s(4)), "out of order")
        XCTAssertFalse(w.add(fix(north: 10, at: 1), now: s(4)), "the same fix twice")
        XCTAssertFalse(w.add(fix(north: 10, at: -100), now: s(4)), "from before the walk")
        XCTAssertEqual(w.meters, 0)
        XCTAssertEqual(w.accuracy(now: s(4)), "weak", "the vague fix still says the signal is weak")
    }

    /// One fix 400 m off for a moment (a reflection): dropped, and the walk carries on.
    func testAJumpIsDropped() {
        var w = WalkBoard(id: "walk:1", title: "Walk", now: s(0))
        walking(60, board: &w)  // 84 m
        let before = w.meters
        XCTAssertFalse(w.add(fix(north: 84 + 400, at: 61), now: s(61)))
        XCTAssertEqual(w.meters, before)
        XCTAssertTrue(w.add(fix(north: 84 + 5.6, at: 64), now: s(64)))
        XCTAssertEqual(before, 78.4, accuracy: 1, "the smoothed line trails the walk a little")
        XCTAssertEqual(w.meters, 89.6, accuracy: 0.5, "and catches up: nothing lost to the jump")
    }

    /// One bad kept fix can't freeze the walk: after several jumps in a row it starts again from the newest.
    func testStuckOnABadAnchorRecovers() {
        var w = WalkBoard(id: "walk:1", title: "Walk", now: s(0))
        w.add(fix(north: 5_000, at: 0), now: s(0))  // a wild first fix
        for i in 1...WalkBoard.stuckLimit { w.add(fix(north: Double(i) * 1.4, at: Double(i)), now: s(Double(i))) }
        XCTAssertEqual(w.meters, 0, "nothing counted from the wild one")
        walking(100, from: Double(WalkBoard.stuckLimit + 1), board: &w)
        XCTAssertGreaterThan(w.meters, 100)
    }

    /// Through a tunnel: two minutes with no fix, then the straight line at a walking speed counts.
    func testATunnelGapCountsTheStraightLine() {
        var w = WalkBoard(id: "walk:1", title: "Walk", now: s(0))
        walking(60, board: &w)  // 84 m
        XCTAssertEqual(w.accuracy(now: s(170)), "none", "no fix for over a minute")
        w.add(fix(north: 84 + 168, at: 180), now: s(180))  // 168 m in 120 s
        XCTAssertEqual(w.meters, 252, accuracy: 3)
        // a gap whose straight line is too fast (a drive): starts again from there, counting nothing
        let before = w.meters
        w.add(fix(north: 252 + 5_000, at: 400), now: s(400))
        XCTAssertEqual(w.meters, before)
        w.add(fix(north: 252 + 5_000 + 14, at: 410), now: s(410))
        XCTAssertEqual(w.meters, before + 14, accuracy: 1)
    }

    func testPauseLeavesTimeAndDistanceOut() {
        var w = WalkBoard(id: "walk:1", title: "Walk", now: s(0))
        walking(100, board: &w)  // 140 m
        w.pause(now: s(100))
        // walking on while paused (a shop): not counted
        for i in 101...200 { w.add(fix(north: 140 + Double(i - 100), at: Double(i)), now: s(Double(i))) }
        XCTAssertEqual(w.meters, 140, accuracy: 3)
        XCTAssertEqual(w.moving(at: s(200)), 100)
        XCTAssertEqual(w.event(now: s(200)).state, "paused")
        w.resume(now: s(200))
        // the first fix after the pause starts again (no jump across the pause)
        w.add(fix(north: 1_000, at: 201), now: s(201))
        w.add(fix(north: 1_014, at: 211), now: s(211))
        XCTAssertEqual(w.meters, 154, accuracy: 3)
        XCTAssertEqual(w.moving(at: s(211)), 111)
        w.stop(now: s(220))
        XCTAssertEqual(w.moving(at: s(9_999)), 120, "stopped: the clock stops")
        XCTAssertEqual(w.event(now: s(9_999)).state, "stopped")
        XCTAssertFalse(w.add(fix(north: 1_030, at: 230), now: s(230)))
    }

    func testClockChanges() {
        var w = WalkBoard(id: "walk:1", title: "Walk", now: s(1_000))
        XCTAssertEqual(w.moving(at: s(0)), 0, "a clock set back reads 0, never less")
        XCTAssertEqual(w.moving(at: s(1_000 + 3 * WalkBoard.maxLength)), WalkBoard.maxLength, "a clock set far ahead is capped")
        w.pause(now: s(1_100))
        w.resume(now: s(500))  // the clock went back during the pause
        XCTAssertEqual(w.pausedTotal, 0, "no negative pause")
        XCTAssertFalse(w.isQuiet(now: s(0)), "a clock set back isn't quiet")
    }

    func testQuiet() {
        var w = WalkBoard(id: "walk:1", title: "Walk", now: s(0))
        walking(10, board: &w)
        XCTAssertFalse(w.isQuiet(now: s(10 + WalkBoard.quietLimit - 1)))
        XCTAssertTrue(w.isQuiet(now: s(10 + WalkBoard.quietLimit)))
        w.heard(now: s(1_000))
        XCTAssertFalse(w.isQuiet(now: s(10 + WalkBoard.quietLimit)))
        w.stop(now: s(1_000), reason: "quiet")
        XCTAssertEqual(w.event(now: s(1_000)).reason, "quiet")
        XCTAssertFalse(w.isQuiet(now: s(99_999)))
    }

    func testStepsOnlyGoUp() {
        var w = WalkBoard(id: "walk:1", title: "Walk", now: s(0))
        w.setSteps(100)
        w.setSteps(90)
        w.setSteps(-5)
        w.setSteps(10_000_000)
        XCTAssertEqual(w.steps, 100)
    }

    /// iOS ended Virt mid-walk and launched it again for a fix: the walk comes back from its file, and goes on.
    func testRestoreAfterARelaunch() throws {
        var w = WalkBoard(id: "walk:1", title: "Walk", now: s(0))
        walking(100, board: &w)
        let back = try XCTUnwrap(WalkBoard.restored(WalkBoard.decode(w.encoded()), now: s(400)))
        XCTAssertEqual(back, w)
        var b = back
        b.add(fix(north: 140 + 1.4 * 300, at: 400), now: s(400))  // 300 s later, walking on: the straight line
        XCTAssertEqual(b.meters, 560, accuracy: 5)
        XCTAssertNil(WalkBoard.restored(w, now: s(WalkBoard.maxLength + 1)), "too old")
        var stopped = w
        stopped.stop(now: s(200))
        XCTAssertEqual(WalkBoard.restored(WalkBoard.decode(stopped.encoded()), now: s(201)), stopped, "finished, waiting for its answer")
        XCTAssertNil(WalkBoard.decode(Data("nope".utf8)))
        // a damaged copy: dropped
        let bad = try XCTUnwrap(String(data: try XCTUnwrap(w.encoded()), encoding: .utf8))
            .replacingOccurrences(of: #""meters":"#, with: #""meters":1e300,"was":"#)
        XCTAssertNil(WalkBoard.restored(WalkBoard.decode(Data(bad.utf8)), now: s(400)))
    }

    /// A finished walk nobody has answered (Dec 31, 2026): kept 24 hours, as its route is, through a relaunch, with the
    /// same final numbers; then gone.
    func testAFinishedWalkWaitsADayForItsAnswer() throws {
        let day = WalkBoard.answerWindow
        XCTAssertEqual(day, 24 * 60 * 60)
        XCTAssertEqual(day, RoutePlan.answerWindow, "its route and its numbers go together")
        for unit: WalkUnit? in [nil, .mi] {
            var w = WalkBoard(id: "walk_123456", title: "Walk", now: s(0), options: WalkStartOptions(unit: unit))
            walking(100, board: &w)
            XCTAssertFalse(w.waitsForAnswer(now: s(100)), "going, not waiting")
            w.stop(now: s(100))
            let said = w.event(now: s(100))
            for after in [0, WalkBoard.quietLimit + 1, WalkBoard.maxLength + 1, day] {
                let back = try XCTUnwrap(WalkBoard.restored(WalkBoard.decode(w.encoded()), now: s(100 + after)), "\(after)")
                XCTAssertTrue(back.waitsForAnswer(now: s(100 + after)))
                let e = back.event(now: s(100 + after))
                XCTAssertEqual(e.state, unit == nil ? "stopped" : "finished")
                XCTAssertEqual(e.movingSeconds, said.movingSeconds, "its time stands still")
                XCTAssertEqual(e.meters, said.meters)
                XCTAssertEqual(e.endedAt, said.endedAt)
            }
            XCTAssertFalse(w.waitsForAnswer(now: s(101 + day)))
            XCTAssertNil(WalkBoard.restored(w, now: s(101 + day)), "a day later it goes")
            XCTAssertNotNil(WalkBoard.restored(w, now: s(100 - 3_600)), "a clock set back keeps it")
            XCTAssertNil(WalkBoard.restored(w, now: s(99 - day)))
        }
    }

    /// However it ends, it waits the same way; only the page's answer lets it go. A page without the map answers with its
    /// one `walk.stop`, as its contract says.
    func testEveryEndWaitsForThePagesAnswer() {
        for unit: WalkUnit? in [nil, .mi] {
            let going = WalkBoard(id: "walk_123456", title: "Walk", now: s(0), options: WalkStartOptions(unit: unit))
            XCTAssertEqual(going.stopIsTheAnswer(keep: true), unit == nil, "with the map, Finish isn't Save")
            XCTAssertTrue(going.stopIsTheAnswer(keep: false), "a discard is an answer")
            for reason in [nil, "quiet", WalkBoard.locationOff] {
                var w = going
                w.stop(now: s(100), reason: reason)
                XCTAssertTrue(w.waitsForAnswer(now: s(100 + WalkBoard.answerWindow)), reason ?? "finished")
                XCTAssertTrue(w.stopIsTheAnswer(keep: true) && w.stopIsTheAnswer(keep: false))
            }
        }
    }

    /// Location turned off mid-walk: `denied` with the numbers it had, the same after a relaunch (a walk or run with its
    /// final numbers too).
    func testAWalkEndedByLocationOffSaysSoEveryTime() throws {
        for unit: WalkUnit? in [nil, .km] {
            var w = WalkBoard(id: "walk_123456", title: "Walk", now: s(0), options: WalkStartOptions(unit: unit))
            walking(100, board: &w)
            w.stop(now: s(100), reason: WalkBoard.locationOff)
            let back = try XCTUnwrap(WalkBoard.restored(WalkBoard.decode(w.encoded()), now: s(5_000)))
            for e in [w.event(now: s(100)), back.event(now: s(5_000))] {
                XCTAssertEqual(e.state, "denied")
                XCTAssertEqual(e.reason, "location")
                XCTAssertEqual(e.accuracy, "none")
                XCTAssertEqual(e.movingSeconds, 100)
                XCTAssertGreaterThan(e.meters, 100)
                XCTAssertEqual(e.endedAt != nil, unit != nil)
                XCTAssertEqual(e.last != nil, unit != nil)
            }
        }
    }

    /// Waiting a day never means a day on the Lock Screen, or a workout's timer hidden behind it.
    func testAWaitingWalkLeavesTheLockScreen() {
        var w = WalkBoard(id: "walk_123456", title: "Walk", now: s(0))
        let timer = TimerDisplay(id: "rest:1", kind: .rest, label: "Rest", next: "", paused: false)
        func shows(_ w: WalkBoard?, away: Bool = true, _ timer: TimerDisplay?, _ at: TimeInterval) -> TimerDisplay? {
            WalkRule.display(walk: w, endedAway: away, timer: timer, now: s(at))
        }
        XCTAssertNotNil(shows(w, away: false, timer, 50_000)?.walk, "going: always the walk")
        w.stop(now: s(100))
        XCTAssertNotNil(shows(w, nil, 100)?.walk)
        XCTAssertNil(shows(w, away: false, nil, 100), "finished on the screen: off the Lock Screen at once")
        XCTAssertEqual(shows(w, timer, 100), timer, "a timer comes first")
        XCTAssertNil(shows(w, nil, 101 + WalkBoard.quietLimit))
        XCTAssertEqual(shows(nil, timer, 0), timer)
        XCTAssertTrue(WalkRule.acceptsTimerCommand(walk: w), "and it never holds a workout up")
    }

    // MARK: - The bridge

    func testWalkMessages() {
        XCTAssertEqual(WalkMessage.decode(object: ["type": "walk.start", "id": "w1", "title": "Morning walk"]), .start(id: "w1", title: "Morning walk"))
        XCTAssertEqual(WalkMessage.decode(object: ["type": "walk.start", "id": "w1"]), .start(id: "w1", title: nil))
        XCTAssertEqual(WalkMessage.decode(object: ["type": "walk.pause", "id": "w1"]), .pause(id: "w1"))
        XCTAssertEqual(WalkMessage.decode(object: ["type": "walk.resume", "id": "w1"]), .resume(id: "w1"))
        XCTAssertEqual(WalkMessage.decode(object: ["type": "walk.stop", "id": "w1", "keep": false]), .stop(id: "w1", keep: false))
        XCTAssertEqual(WalkMessage.decode(object: ["type": "walk.stop", "id": "w1"]), .stop(id: "w1", keep: true), "left out: kept")
        XCTAssertNil(WalkMessage.decode(object: ["type": "walk.start"]), "an id is needed")
        XCTAssertNil(WalkMessage.decode(object: ["type": "walk.start", "id": String(repeating: "x", count: 500)]))
        XCTAssertNil(WalkMessage.decode(object: ["type": "walk.lap", "id": "w1"]))
        XCTAssertTrue(WalkMessage.isWalk(object: ["type": "walk.lap"]))
        XCTAssertFalse(WalkMessage.isWalk(object: ["type": "timer.start"]))
        XCTAssertEqual(AppRequest.decode(object: ["type": "openLocationSettings"]), .openLocationSettings)
        XCTAssertTrue(PageStart.script(build: 112).contains("app.walks = true;"))
    }

    func testTheEventCarriesNumbersOnly() throws {
        var w = WalkBoard(id: "w1", title: "Walk", now: s(0))
        walking(300, board: &w)
        w.setSteps(420)
        let script = w.event(now: s(300)).script
        XCTAssertTrue(script.hasPrefix("window.dispatchEvent(new CustomEvent('kinetic:walk', { detail: {"))
        let json = try XCTUnwrap(script.range(of: "detail: ").map { String(script[$0.upperBound...].dropLast(5)) })
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(Set(o.keys), ["id", "state", "startedAt", "movingSeconds", "meters", "paceSecPerKm", "steps", "accuracy"])
        XCTAssertEqual(Double((o["meters"] as? NSNumber)?.intValue ?? 0), 414, accuracy: 3, "the smoothed line, a few meters behind the last fix")
        XCTAssertEqual((o["steps"] as? NSNumber)?.intValue, 420)
        XCTAssertFalse(script.contains(String(lat0)), "never a place")
        XCTAssertFalse(script.contains("latitude"))
        let denied = WalkEvent.refused(id: "w1", state: "denied", reason: "location", now: s(0))
        XCTAssertEqual(denied.state, "denied")
        XCTAssertEqual(PageCommand.walkButton(.pause, at: s(0.5)).script,
                       "window.dispatchEvent(new CustomEvent('kinetic:command', { detail: { command: 'walk.pause', at: 1795021200500 } }));")
    }

    /// The Live Activity's content: readable by the build before (only fields it knows, plus `walk`, which it skips).
    func testTheActivityShowsAWalkTheBuildBeforeCanRead() throws {
        var w = WalkBoard(id: "w1", title: "Walk", now: s(0))
        walking(300, board: &w)
        let d = w.display(now: s(300))
        XCTAssertEqual(d.countsUpFrom, s(0), "the build before draws the moving time as a stopwatch")
        XCTAssertEqual(d.label, "Walk")
        XCTAssertEqual(d.walk?.meters ?? 0, 414, accuracy: 3)
        XCTAssertNil(d.endsAt)
        XCTAssertEqual(d.current(at: s(400)), d, "nothing to roll on")
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(d)) as? [String: Any])
        let before: Set<String> = ["id", "kind", "label", "next", "endsAt", "countsUpFrom", "progressFrom", "paused", "remaining", "fraction",
                                   "nextEndsAt", "elapsed", "nextSet", "logButton", "betweenSets", "setExercise", "setDetail", "later"]
        XCTAssertEqual(Set(o.keys).subtracting(before), ["walk"])
        XCTAssertEqual(o["kind"] as? String, "other", "no new kind: the build before's decoder knows every value")
        w.pause(now: s(300))
        let p = w.display(now: s(500))
        XCTAssertTrue(p.paused)
        XCTAssertEqual(p.elapsed, 300)
        XCTAssertEqual(p.walk?.paused, true)
    }

    func testFormats() {
        XCTAssertEqual(WalkFormat.distance(1_240, miles: false), "1.24 km")
        XCTAssertEqual(WalkFormat.distance(320.4, miles: false), "320 m")
        XCTAssertEqual(WalkFormat.distance(1_609.344, miles: true), "1.00 mi")
        XCTAssertEqual(WalkFormat.distance(.nan, miles: false), "0 m")
        XCTAssertEqual(WalkFormat.pace(750, miles: false), "12:30 /km")
        XCTAssertEqual(WalkFormat.pace(750, miles: true), "20:07 /mi")
        XCTAssertEqual(WalkFormat.pace(nil, miles: false), "-- /km")
    }

    // MARK: - A walk and a workout timer never at once (since Dec 18, a walk may start with a workout open)

    func testAWalkAndAWorkoutNeverAtOnce() {
        var b = TimerBoard()
        XCTAssertTrue(WalkRule.canStartWalk(board: b, now: s(0)))
        b.apply(.workoutStart(title: "Legs A"), now: s(0))
        XCTAssertTrue(WalkRule.canStartWalk(board: b, now: s(10)), "a workout open, no countdown: a walk may be a part of it")
        b.apply(.timerStart(TimerStart(id: "rest:0", kind: .rest, label: "Rest", endsAt: s(100), startedAt: s(10), next: "")), now: s(10))
        XCTAssertFalse(WalkRule.canStartWalk(board: b, now: s(20)), "a countdown running")
        var w = WalkBoard(id: "w1", title: "Walk", now: s(0))
        let rest = BridgeMessage.timerStart(TimerStart(id: "rest:1", kind: .rest, label: "Rest", endsAt: s(90), startedAt: s(0), next: ""))
        XCTAssertFalse(WalkRule.acceptsTimer(rest, walk: w))
        XCTAssertFalse(WalkRule.acceptsTimer(.workoutStart(title: "x"), walk: w))
        XCTAssertTrue(WalkRule.acceptsTimer(.timerEnd(id: "rest:1"), walk: w), "endings still count")
        XCTAssertTrue(WalkRule.acceptsTimer(rest, walk: nil))
        w.stop(now: s(5))
        XCTAssertTrue(WalkRule.acceptsTimer(rest, walk: w))
    }
}
