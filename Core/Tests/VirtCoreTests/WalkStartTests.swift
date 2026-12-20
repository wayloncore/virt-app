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

    /// He swiped home during the question, or iOS showed none (Location Services off for the whole phone): never
    /// left on "Starting".
    func testComingForwardUnansweredGivesUpAfterASecondLook() {
        var a = WalkAsk()
        XCTAssertEqual(a.start(id: "walk:1", auth: .notDetermined), .ask)
        XCTAssertEqual(a.cameForward(auth: .notDetermined), .recheck)
        XCTAssertTrue(a.asking, "it waits for the second look, and never asks again by itself")
        XCTAssertEqual(a.recheck(auth: .notDetermined), .refuse)
        XCTAssertFalse(a.asking)
        XCTAssertEqual(a.recheck(auth: .notDetermined), .wait, "one denied")
        XCTAssertEqual(a.cameForward(auth: .notDetermined), .wait)
        // Try again asks again
        XCTAssertEqual(a.start(id: "walk:2", auth: .notDetermined), .ask)
        XCTAssertGreaterThan(WalkAsk.recheckAfter, 1)
    }

    /// iOS put its question up again as Virt came back (Virt isn't in front at the second look): it keeps waiting,
    /// and the answer, or the next time Virt comes forward, settles it. One denied at most.
    func testTheSecondLookGivesUpOnlyWithVirtInFront() {
        var a = WalkAsk()
        _ = a.start(id: "walk:1", auth: .notDetermined)
        XCTAssertEqual(a.cameForward(auth: .notDetermined), .recheck)
        XCTAssertEqual(a.recheck(auth: .notDetermined, inFront: false), .wait)
        XCTAssertTrue(a.asking, "still waiting for iOS")
        XCTAssertEqual(a.answer(auth: .allowed), .start, "then Allow starts it")
        XCTAssertFalse(a.asking)
        // not in front, then in front again with still no answer: the next coming forward gives up
        _ = a.start(id: "walk:2", auth: .notDetermined)
        XCTAssertEqual(a.cameForward(auth: .notDetermined), .recheck)
        XCTAssertEqual(a.recheck(auth: .notDetermined, inFront: false), .wait)
        XCTAssertEqual(a.cameForward(auth: .notDetermined), .recheck)
        XCTAssertEqual(a.recheck(auth: .notDetermined, inFront: true), .refuse)
        XCTAssertEqual(a.recheck(auth: .notDetermined, inFront: true), .wait, "one denied")
        // an answer read at the second look counts in front or not
        _ = a.start(id: "walk:3", auth: .notDetermined)
        XCTAssertEqual(a.recheck(auth: .denied, inFront: false), .refuse)
    }

    func testComingForwardWithTheAnswerStartsOrRefuses() {
        var a = WalkAsk()
        _ = a.start(id: "walk:1", auth: .notDetermined)
        XCTAssertEqual(a.cameForward(auth: .allowed), .start)
        _ = a.start(id: "walk:2", auth: .notDetermined)
        XCTAssertEqual(a.cameForward(auth: .denied), .refuse)
        // the answer lands between coming forward and the second look
        _ = a.start(id: "walk:3", auth: .notDetermined)
        XCTAssertEqual(a.cameForward(auth: .notDetermined), .recheck)
        XCTAssertEqual(a.recheck(auth: .allowed), .start)
        // or through iOS's own callback first: the second look then finds nobody waiting
        _ = a.start(id: "walk:4", auth: .notDetermined)
        XCTAssertEqual(a.cameForward(auth: .notDetermined), .recheck)
        XCTAssertEqual(a.answer(auth: .allowed), .start)
        XCTAssertEqual(a.recheck(auth: .allowed), .wait)
        // nobody waiting: coming forward does nothing
        XCTAssertEqual(a.cameForward(auth: .notDetermined), .wait)
    }

    /// An Allow Once that ran out under a walk that's going: asked as Virt comes forward, only then, and once for that
    /// walk this launch (with Location Services off for the whole phone, iOS's alert would otherwise come straight back
    /// after each Cancel).
    func testAWalkGoingWithLocationUnansweredAsksOnReturn() {
        var a = WalkAsk()
        XCTAssertFalse(a.asksOnReturn(walk: nil, auth: .notDetermined), "never with no walk")
        XCTAssertFalse(a.asksOnReturn(walk: "walk:1", auth: .allowed))
        XCTAssertFalse(a.asksOnReturn(walk: "walk:1", auth: .denied))
        XCTAssertFalse(a.asksOnReturn(walk: "walk:1", auth: .restricted))
        XCTAssertTrue(a.asksOnReturn(walk: "walk:1", auth: .notDetermined))
        XCTAssertFalse(a.asksOnReturn(walk: "walk:1", auth: .notDetermined), "once for that walk: never a loop")
        XCTAssertTrue(a.asksOnReturn(walk: "walk:2", auth: .notDetermined), "a later walk is asked")
        XCTAssertFalse(a.asking, "never a waiting start")
    }

    /// At a relaunch the walk is restored and Virt comes forward, in either order (the restore asks too when Virt is
    /// already in front, the Engine's restoreWalk): whichever comes second finds the walk, and it's asked exactly once.
    func testTheAskOnReturnHappensOnceWhicheverComesSecond() throws {
        // restore first (no walk at coming forward is impossible here), then coming forward: asked then
        var a = WalkAsk()
        XCTAssertTrue(a.asksOnReturn(walk: "walk:1", auth: .notDetermined), "coming forward after the restore")
        XCTAssertFalse(a.asksOnReturn(walk: "walk:1", auth: .notDetermined), "the restore's own look: already asked")
        // coming forward first, with no walk yet: nothing; then the restore with Virt in front: asked then
        var b = WalkAsk()
        XCTAssertFalse(b.asksOnReturn(walk: nil, auth: .notDetermined), "nothing restored yet")
        XCTAssertTrue(b.asksOnReturn(walk: "walk:1", auth: .notDetermined), "the restore, Virt in front")
        XCTAssertFalse(b.asksOnReturn(walk: "walk:1", auth: .notDetermined))
        // and the Engine wires both places
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let engine = try String(contentsOf: root.appendingPathComponent("App/Engine.swift"), encoding: .utf8)
        let start = try XCTUnwrap(engine.range(of: "func restoreWalk("))
        let rest = engine[start.upperBound...]
        let body = rest[..<(rest.range(of: "\n    }\n")?.lowerBound ?? rest.endIndex)]
        XCTAssertTrue(body.contains("walkCameForward()"), "a restore with Virt in front asks too")
        XCTAssertTrue(body.contains("applicationState == .active"), "only in front: a background launch can't show iOS's question")
    }

    /// A walk being over (an older finished walk answered, the 30-minute cleanup) never drops a start that's waiting
    /// for iOS: only a sign-out does.
    func testEndingAWalkKeepsAWaitingStart() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let engine = try String(contentsOf: root.appendingPathComponent("App/Engine.swift"), encoding: .utf8)
        func body(_ name: String) throws -> Substring {
            let start = try XCTUnwrap(engine.range(of: "func \(name)("))
            let rest = engine[start.upperBound...]
            let end = rest.range(of: "\n    }\n")?.lowerBound ?? rest.endIndex
            return rest[..<end]
        }
        XCTAssertFalse(try body("endWalk").contains("walkAsk.cancel"), "endWalk leaves the wait alone")
        XCTAssertFalse(try body("endWalk").contains("walkWaiting = nil"))
        XCTAssertTrue(try body("startFresh").contains("walkAsk.cancel()"), "a sign-out ends the wait")
        XCTAssertFalse(try body("restoreWalk").contains(".ask()"), "a background relaunch can't show iOS's question")
        XCTAssertTrue(try body("becameActive").contains("walkCameForward()"))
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
