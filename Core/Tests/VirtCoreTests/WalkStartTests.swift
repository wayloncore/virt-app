import XCTest
@testable import VirtCore

/// The order a walk starts in (Dec 19, 2026, build 123's first-walk bug): ask first, wait, then start or refuse.
final class WalkStartTests: XCTestCase {
    func testAllowedStartsAtOnce() {
        var a = WalkAsk()
        XCTAssertEqual(a.start(id: "walk:1", auth: .allowed), .start)
        XCTAssertFalse(a.asking)
    }

    func testNeverAskedAsksAndWaitsThenAllowStarts() {
        var a = WalkAsk()
        XCTAssertEqual(a.start(id: "walk:1", auth: .notDetermined), .ask)
        XCTAssertTrue(a.asking)
        XCTAssertEqual(a.waiting, "walk:1")
        // iOS reports "not determined" again while its question is up (and as Virt goes inactive under it): still waiting
        XCTAssertEqual(a.answer(auth: .notDetermined), .wait)
        XCTAssertEqual(a.answer(auth: .notDetermined), .wait)
        XCTAssertTrue(a.asking, "nothing ends while asking")
        // Allow While Using, or Allow Once: both read allowed
        XCTAssertEqual(a.answer(auth: .allowed), .start)
        XCTAssertFalse(a.asking)
        // the answer counts once
        XCTAssertEqual(a.answer(auth: .allowed), .wait)
    }

    func testDontAllowRefusesWithNothingStarted() {
        var a = WalkAsk()
        XCTAssertEqual(a.start(id: "walk:1", auth: .notDetermined), .ask)
        XCTAssertEqual(a.answer(auth: .denied), .refuse)
        XCTAssertFalse(a.asking)
        XCTAssertEqual(a.answer(auth: .denied), .wait, "one denied, not two")
    }

    func testRestrictedRefuses() {
        var a = WalkAsk()
        XCTAssertEqual(a.start(id: "walk:1", auth: .restricted), .refuse)
        XCTAssertEqual(a.start(id: "walk:2", auth: .notDetermined), .ask)
        XCTAssertEqual(a.answer(auth: .restricted), .refuse)
    }

    func testDeniedThenTurnedOnInSettingsStartsWithNoRelaunch() {
        var a = WalkAsk()
        XCTAssertEqual(a.start(id: "walk:1", auth: .denied), .refuse)
        XCTAssertFalse(a.asking, "nothing is stuck after a refusal")
        // back from Settings with location on: coming forward changes nothing by itself, and the next Start works
        XCTAssertEqual(a.answer(auth: .allowed), .wait)
        XCTAssertEqual(a.start(id: "walk:2", auth: .allowed), .start)
    }

    func testRefusedAtTheQuestionThenTurnedOnInSettings() {
        var a = WalkAsk()
        XCTAssertEqual(a.start(id: "walk:1", auth: .notDetermined), .ask)
        XCTAssertEqual(a.answer(auth: .denied), .refuse)
        XCTAssertEqual(a.start(id: "walk:2", auth: .denied), .refuse)
        XCTAssertEqual(a.start(id: "walk:3", auth: .allowed), .start)
    }

    func testAllowOnceThatRanOutAsksAgain() {
        var a = WalkAsk()
        XCTAssertEqual(a.start(id: "walk:1", auth: .allowed), .start)
        // the next day iOS is back to "not determined"
        XCTAssertEqual(a.start(id: "walk:2", auth: .notDetermined), .ask)
        XCTAssertEqual(a.answer(auth: .allowed), .start)
    }

    func testASecondStartWhileAskingTakesTheWaitOver() {
        var a = WalkAsk()
        XCTAssertEqual(a.start(id: "walk:1", auth: .notDetermined), .ask)
        XCTAssertEqual(a.start(id: "walk:2", auth: .notDetermined), .ask)
        XCTAssertEqual(a.waiting, "walk:2")
        XCTAssertEqual(a.answer(auth: .allowed), .start)
    }

    func testCancelWhileAsking() {
        var a = WalkAsk()
        _ = a.start(id: "walk:1", auth: .notDetermined)
        a.cancel(id: "walk:other")
        XCTAssertTrue(a.asking)
        a.cancel(id: "walk:1")
        XCTAssertFalse(a.asking)
        XCTAssertEqual(a.answer(auth: .allowed), .wait, "a cancelled start never starts")
        _ = a.start(id: "walk:2", auth: .notDetermined)
        a.cancel()
        XCTAssertFalse(a.asking)
    }

    /// A Core Location error ends a walk only when iOS itself says location is off right now.
    func testAnErrorWhileAllowedNeverEndsTheWalk() {
        XCTAssertFalse(WalkAsk.endsWalk(auth: .allowed), "a GPS gap: the gap rules apply")
        XCTAssertFalse(WalkAsk.endsWalk(auth: .notDetermined), "iOS's question up, or Allow Once run out")
        XCTAssertTrue(WalkAsk.endsWalk(auth: .denied))
        XCTAssertTrue(WalkAsk.endsWalk(auth: .restricted))
    }

    /// Don't Allow reaches the page as the 0-second `denied` it already shows "Location is off" for: no time, no
    /// distance, no unit (so never a summary).
    func testTheRefusalIsTheZeroSecondDenied() throws {
        let e = WalkEvent.refused(id: "walk:1", state: "denied", reason: "location", now: Date(timeIntervalSince1970: 1_795_021_200))
        XCTAssertEqual(e.movingSeconds, 0)
        XCTAssertEqual(e.meters, 0)
        XCTAssertEqual(e.state, "denied")
        XCTAssertEqual(e.reason, "location")
        XCTAssertNil(e.unit)
    }

    /// A walk started on the answer counts its time from the answer, not from the tap.
    func testTheWalksTimeStartsAtTheAnswer() {
        let tap = Date(timeIntervalSince1970: 1_795_021_200), answer = tap.addingTimeInterval(7)
        var a = WalkAsk()
        XCTAssertEqual(a.start(id: "walk:1", auth: .notDetermined), .ask)
        XCTAssertEqual(a.answer(auth: .allowed), .start)
        let w = WalkBoard(id: "walk:1", title: "Walk", now: answer)
        XCTAssertEqual(w.moving(at: answer), 0)
        XCTAssertEqual(w.moving(at: answer.addingTimeInterval(3)), 3)
    }

    /// The app's side keeps the order: the tracker never asks and starts in one go, and an error re-reads iOS.
    func testTheAppAsksBeforeItStarts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let walks = try String(contentsOf: root.appendingPathComponent("App/Walks.swift"), encoding: .utf8)
        let start = try XCTUnwrap(walks.range(of: "func start(since: Date)"))
        let stop = try XCTUnwrap(walks.range(of: "func stop()"))
        XCTAssertFalse(walks[start.lowerBound..<stop.lowerBound].contains("requestWhenInUseAuthorization"), "start never asks")
        let fail = try XCTUnwrap(walks.range(of: "didFailWithError"))
        XCTAssertTrue(walks[fail.lowerBound...].contains("WalkAsk.endsWalk(auth: auth)"), "an error re-reads what iOS says")
        let engine = try String(contentsOf: root.appendingPathComponent("App/Engine.swift"), encoding: .utf8)
        XCTAssertTrue(engine.contains("walkAsk.start(id: id, auth: walkTracker.auth)"), "what iOS says is read fresh at every start")
    }
}
