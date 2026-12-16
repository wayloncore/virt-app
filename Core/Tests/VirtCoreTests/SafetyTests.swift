import XCTest
@testable import VirtCore

/// Dec 2026 audit, part 1: nothing the page sends (or a damaged copy on the phone) can crash Virt or keep it busy, and
/// the Live Activity stays up between two of the page's steps.
final class SafetyTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_795_021_200)
    func s(_ n: TimeInterval) -> Date { t0.addingTimeInterval(n) }
    func read(_ json: String) -> BridgeMessage? { BridgeMessage.decode(Data(json.utf8)) }

    // MARK: - H1: numbers out of range make the message invalid

    func testHugeNumbersAreIgnoredNeverTrapped() {
        XCTAssertNil(read(#"{"type":"timer.start","id":"rest:1","kind":"rest","endsAt":1e300,"startedAt":0}"#))
        XCTAssertNil(read(#"{"type":"timer.start","id":"rest:1","kind":"rest","endsAt":-5,"startedAt":0}"#))
        XCTAssertNil(read(#"{"type":"timer.start","id":"rest:1","kind":"rest","endsAt":1000,"startedAt":1e300}"#))
        XCTAssertNil(read(#"{"type":"timer.start","id":"int:1","kind":"work","endsAt":1000,"startedAt":0,"upcoming":[{"id":"int:2","endsAt":1e300}]}"#))
        XCTAssertNil(read(#"{"type":"timer.pause","id":"rest:1","remaining":1e300}"#))
        XCTAssertNil(read(#"{"type":"timer.resume","id":"rest:1","endsAt":1e300}"#))
        XCTAssertNil(read(#"{"type":"workout.finish","summary":{"mins":1e300,"exercises":1,"sets":1,"steps":0}}"#))
        XCTAssertNil(read(#"{"type":"workout.finish","summary":{"mins":1,"exercises":-1e300,"sets":1,"steps":0}}"#))
        XCTAssertNil(read(#"{"type":"set.next","next":{"exercise":"Row","set":1e300,"of":3,"label":"Row · set 1 of 3"}}"#))
        XCTAssertNil(read(#"{"type":"set.next","next":{"exercise":"Row","set":1,"of":3,"rest":1e300,"label":"Row · set 1 of 3"}}"#))
        XCTAssertNil(read(#"{"type":"set.next","next":{"exercise":"Row","set":1,"of":3,"weight":1e300,"label":"Row · set 1 of 3"}}"#))
        XCTAssertNil(read(#"{"type":"timer.start","id":"rest:1","kind":"rest","endsAt":1000,"startedAt":0,"nextSet":{"set":1,"of":1e300,"label":"x"}}"#))
        // in range: as before
        XCTAssertNotNil(read(#"{"type":"workout.finish","summary":{"mins":42,"exercises":5,"sets":17,"steps":0}}"#))
        XCTAssertEqual(read(#"{"type":"set.next","next":null}"#), .setNext(nil), "no set is still a message")
    }

    func testTodayDropsOnlyTheBadField() {
        guard case .today(let t)? = read(#"{"type":"today","title":"Legs A","minutes":1e300,"weekDone":2,"trainingDays":[1e300,1,3,-4,9,5]}"#) else {
            return XCTFail("today still reads")
        }
        XCTAssertNil(t.minutes, "out of range: skipped, like a field of the wrong type")
        XCTAssertEqual(t.weekDone, 2)
        XCTAssertEqual(t.trainingDays, [1, 3, 5], "days 0 to 6 only")
        XCTAssertEqual(t.title, "Legs A")
    }

    func testStringsAndListsAreCapped() {
        let long = String(repeating: "x", count: 5000)
        guard case .timerStart(let st)? = read(#"{"type":"timer.start","id":"rest:1","kind":"rest","label":"\#(long)","endsAt":1000,"startedAt":0,"next":{"label":"\#(long)"}}"#) else {
            return XCTFail("a long label is cut, not refused")
        }
        XCTAssertEqual(st.label.count, Limits.text)
        XCTAssertEqual(st.next.count, Limits.text)
        XCTAssertNil(read(#"{"type":"timer.end","id":"\#(long)"}"#), "an id has to match exactly: too long is invalid")
        let steps = (1...200).map { #"{"id":"int:\#($0)","kind":"work","label":"x","endsAt":\#(1000 + $0 * 1000)}"# }.joined(separator: ",")
        guard case .timerStart(let many)? = read(#"{"type":"timer.start","id":"int:0","kind":"work","endsAt":1000,"startedAt":0,"upcoming":[\#(steps)]}"#) else {
            return XCTFail()
        }
        XCTAssertEqual(many.upcoming.count, Limits.upcoming)
        let then = (1...40).map { #"{"exercise":"Row","set":\#($0),"of":40,"label":"Row · set \#($0) of 40"}"# }.joined(separator: ",")
        guard case .setNext(let n?)? = read(#"{"type":"set.next","next":{"exercise":"Row","set":1,"of":40,"label":"Row · set 1 of 40","then":[\#(then)]}}"#) else {
            return XCTFail()
        }
        XCTAssertEqual(n.thenSets?.count, Limits.thenSets)
        guard case .setLogged(let name)? = read(#"{"type":"set.logged","exercise":"\#(long)"}"#) else { return XCTFail() }
        XCTAssertEqual(name?.count, Limits.text)
    }

    func testTheClockIsTotal() {
        XCTAssertEqual(TimerDisplay.clock(1e300), "5999:59")
        XCTAssertEqual(TimerDisplay.clock(-1e300), "0:00")
        XCTAssertEqual(TimerDisplay.clock(.infinity), "0:00")
        XCTAssertEqual(TimerDisplay.clock(.nan), "0:00")
        XCTAssertEqual(TimerDisplay.clock(90), "1:30")
        XCTAssertEqual(LeadIn.beats(zero: Date(timeIntervalSince1970: 1e15), now: s(0), length: 1e300), 3)
        XCTAssertEqual(LeadIn.beats(zero: s(10), now: s(0), length: .nan), 3, "a length that isn't a number neither traps nor shortens it")
        XCTAssertEqual(LeadIn.beats(zero: s(-1e300), now: s(0), length: nil), 0)
    }

    /// A board built straight from out-of-range values (no page sends them now) still draws without trapping.
    func testABoardWithAbsurdTimesStillDraws() {
        var b = TimerBoard()
        let far = Date(timeIntervalSince1970: 1e15)
        b.apply(.timerStart(TimerStart(id: "int:0", kind: .work, label: "Work", endsAt: s(10), startedAt: s(0), next: "x",
                                       upcoming: [Step(id: "int:1", kind: .work, label: "x", endsAt: s(20))])), now: s(0))
        b.countdown?.upcoming = [(step: Step(id: "int:1", kind: .work, label: "x", endsAt: far), after: 1e300)]
        XCTAssertEqual(b.alerts(now: s(0)).count, 2)
        _ = b.display(now: s(0))
        _ = SoundKeeper.cues(board: b, style: .chime, now: s(0))
    }

    /// A damaged copy (or one kept from a page that sent a far-off end) is dropped at launch, never read.
    func testABadSavedBoardIsDropped() {
        var b = TimerBoard()
        b.apply(.workoutStart(title: "Legs A"), now: s(0))
        b.apply(.timerStart(TimerStart(id: "rest:0", kind: .rest, label: "Rest", endsAt: s(90), startedAt: s(0), next: "")), now: s(0))
        XCTAssertNotNil(TimerBoard.restored(from: b.snapshot, now: s(10)).countdown, "a good copy reads")
        var bad = b.snapshot
        bad.countdown?.endsAt = Date(timeIntervalSince1970: 1e300)
        XCTAssertEqual(TimerBoard.restored(from: bad, now: s(10)), TimerBoard())
        var far = b.snapshot
        far.countdown?.endsAt = s(10 + Limits.maxAhead + 60)
        XCTAssertEqual(TimerBoard.restored(from: far, now: s(10)), TimerBoard(), "an end hours away: dropped")
        var odd = b.snapshot
        odd.countdown?.remaining = .infinity
        XCTAssertEqual(TimerBoard.restored(from: odd, now: s(10)), TimerBoard())
        var oddStep = b.snapshot
        oddStep.countdown?.upcoming = [.init(id: "x", kind: "work", label: "x", endsAt: nil, after: 1e300)]
        XCTAssertEqual(TimerBoard.restored(from: oddStep, now: s(10)), TimerBoard())
        // through JSON, as it's kept
        let data = bad.encoded()
        XCTAssertEqual(TimerBoard.restored(from: TimerBoard.Snapshot.decode(data), now: s(10)), TimerBoard())
    }

    // MARK: - Fasting (Dec 15, 2026): the page's `fasting` message

    /// A number out of range anywhere, a fast that isn't one, or no list of alerts: the whole message is ignored, so the
    /// notifications and the widget keep the last good one.
    func testABadFastingMessageIsIgnoredWhole() {
        let ok = #"{"start":1795000000000,"end":1795057600000}"#  // 16 hours
        XCTAssertNotNil(read(#"{"type":"fasting","now":\#(ok),"next":\#(ok),"alerts":[]}"#))
        let bad = [
            // numbers out of range, wherever they are
            #"{"type":"fasting","now":{"start":1e300,"end":1795057600000},"next":null,"alerts":[]}"#,
            #"{"type":"fasting","now":{"start":-5,"end":1795057600000},"next":null,"alerts":[]}"#,
            #"{"type":"fasting","now":null,"next":{"start":1795000000000,"end":1e300},"alerts":[]}"#,
            #"{"type":"fasting","now":null,"next":null,"alerts":[{"id":"a","at":1e300,"title":"x"}]}"#,
            #"{"type":"fasting","now":null,"next":null,"alerts":[{"id":"bad id","at":-1,"title":"x"}]}"#,
            // a fast that isn't one: ends before it starts, or as it starts, or is missing a moment
            #"{"type":"fasting","now":{"start":1795057600000,"end":1795000000000},"next":null,"alerts":[]}"#,
            #"{"type":"fasting","now":{"start":1795000000000,"end":1795000000000},"next":null,"alerts":[]}"#,
            #"{"type":"fasting","now":{"start":1795000000000},"next":null,"alerts":[]}"#,
            #"{"type":"fasting","now":null,"next":{"end":1795000000000},"alerts":[]}"#,
            #"{"type":"fasting","now":{},"next":null,"alerts":[]}"#,
            #"{"type":"fasting","now":{"start":"8 AM","end":1795000000000},"next":null,"alerts":[]}"#,
            #"{"type":"fasting","now":"yes","next":null,"alerts":[]}"#,
            #"{"type":"fasting","now":true,"next":null,"alerts":[]}"#,
            #"{"type":"fasting","now":[1795000000000,1795057600000],"next":null,"alerts":[]}"#,
            // no list of alerts (an empty list is fine: it clears them)
            #"{"type":"fasting","now":null,"next":null}"#,
            #"{"type":"fasting","now":null,"next":null,"alerts":null}"#,
            #"{"type":"fasting","now":null,"next":null,"alerts":{"id":"a"}}"#,
            #"{"type":"fasting","now":null,"next":null,"alerts":"none"}"#,
        ]
        for m in bad { XCTAssertNil(read(m), m) }
    }

    func testAFastIsAt73HoursAtMost() {
        XCTAssertEqual(Limits.longestFast, 73 * 60 * 60, "a 3-day fast and an hour to spare")
        let start = 1_795_000_000_000
        let limit = Int(Limits.longestFast * 1000)
        XCTAssertNotNil(read(#"{"type":"fasting","now":{"start":\#(start),"end":\#(start + limit)},"next":null,"alerts":[]}"#))
        XCTAssertNil(read(#"{"type":"fasting","now":{"start":\#(start),"end":\#(start + limit + 1)},"next":null,"alerts":[]}"#))
        XCTAssertNil(read(#"{"type":"fasting","now":null,"next":{"start":\#(start),"end":\#(start + 2 * limit)},"alerts":[]}"#))
    }

    func testFastingStringsListsAndIdsAreCapped() throws {
        XCTAssertEqual(Limits.fastingAlerts, 40)
        XCTAssertEqual(Limits.fastingTitle, 60)
        XCTAssertEqual(Limits.fastingBody, 120)
        XCTAssertEqual(Limits.fastingAhead, 8 * 24 * 60 * 60)
        // more than 40: the first 40, as listed
        let list = (1...200).map { #"{"id":"a\#($0)","at":\#(1_795_000_000_000 + $0 * 60_000),"title":"T"}"# }.joined(separator: ",")
        guard case .fasting(let f)? = read(#"{"type":"fasting","now":null,"next":null,"alerts":[\#(list)]}"#) else { return XCTFail() }
        XCTAssertEqual(f.alerts.count, Limits.fastingAlerts)
        XCTAssertEqual(f.alerts.first?.id, "a1")
        XCTAssertEqual(f.alerts.last?.id, "a40")
        // titles and bodies cut, never refused
        let long = String(repeating: "x", count: 5000)
        guard case .fasting(let w)? = read(#"{"type":"fasting","now":null,"next":null,"alerts":[{"id":"a","at":1795000000000,"title":"\#(long)","body":"\#(long)"}]}"#) else {
            return XCTFail()
        }
        XCTAssertEqual(w.alerts.first?.title.count, Limits.fastingTitle)
        XCTAssertEqual(w.alerts.first?.body.count, Limits.fastingBody)
        // ids: 1 to 40 of letters, digits, ":", "_" and "-"; a bad one drops that alert only
        XCTAssertEqual(Limits.fastingID("end:1795051800000"), "end:1795051800000")
        XCTAssertEqual(Limits.fastingID("a_B-9:"), "a_B-9:")
        XCTAssertEqual(Limits.fastingID(String(repeating: "x", count: Limits.fastingIDLength))?.count, 40)
        let badIDs: [String?] = [nil, "", String(repeating: "x", count: 41), "a b", "a.b", "a/b", "é", "a\n", "a\u{0}", "\u{1F600}"]
        for id in badIDs { XCTAssertNil(Limits.fastingID(id), String(describing: id)) }
        XCTAssertEqual(Limits.cut("abcdef", to: 3), "abc")
        XCTAssertEqual(Limits.cut("ab", to: 3), "ab")
        XCTAssertEqual(Limits.cut("ab", to: -1), "", "never traps")
    }

    /// A damaged copy kept on the phone never draws a fast that can't be one, and never traps.
    func testADamagedFastingCopyIsDropped() throws {
        let odd = FastingInfo(now: FastingSpan(start: Date(timeIntervalSince1970: 1e15), end: Date(timeIntervalSince1970: 2e15)),
                              next: FastingSpan(start: s(0), end: s(-10)))
        let back = try XCTUnwrap(FastingInfo.decodeStored(try XCTUnwrap(odd.encoded())))
        XCTAssertNil(back.now)
        XCTAssertNil(back.next)
        XCTAssertEqual(back.display(at: s(0)).state, .none)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let midnight = utc.date(byAdding: .day, value: 1, to: utc.startOfDay(for: s(0)))!
        XCTAssertTrue(FastingPlan.timeline(odd, from: s(0), calendar: utc) == ([s(0)], midnight), "nothing usable: one entry, midnight")
        // a damaged later entry is dropped too, never drawn
        let later = FastingInfo(later: [FastingSpan(start: Date(timeIntervalSince1970: 1e15), end: Date(timeIntervalSince1970: 2e15))])
        XCTAssertEqual(try XCTUnwrap(FastingInfo.decodeStored(try XCTUnwrap(later.encoded()))).later, [])
        XCTAssertEqual(later.display(at: s(0)).state, .none)
    }

    // MARK: - H3: an end hours away is ignored

    func testEndsHoursAwayAreIgnored() {
        var b = TimerBoard()
        b.apply(.workoutStart(title: "Legs A"), now: s(0))
        b.apply(.timerStart(TimerStart(id: "rest:0", kind: .rest, label: "Rest", endsAt: s(60), startedAt: s(0), next: "",
                                       upcoming: [Step(id: "far", kind: .work, label: "x", endsAt: s(Limits.maxAhead + 100))])), now: s(0))
        XCTAssertEqual(b.countdown?.upcoming.count, 0, "a later step out of reach is dropped")
        b.apply(.pause, now: s(10))
        b.apply(.timerResume(id: "rest:0", endsAt: s(Limits.maxAhead + 100)), now: s(20))
        XCTAssertEqual(b.countdown?.paused, true, "a resume hours away is ignored")
        b.apply(.timerResume(id: "rest:0", endsAt: s(70)), now: s(20))
        XCTAssertEqual(b.countdown?.endsAt, s(70))
        XCTAssertEqual(b.lastMessageAt, s(20))
        b.apply(.timerStart(TimerStart(id: "rest:far", kind: .rest, label: "Rest", endsAt: s(Limits.maxAhead + 100), startedAt: s(30), next: "")), now: s(30))
        XCTAssertEqual(b.countdown?.id, "rest:0", "ignored whole")
        XCTAssertEqual(b.lastMessageAt, s(20), "and not a sign of the workout")
    }

    // MARK: - M1: Skip on a warm-up

    /// The warm-up hold with its 1:00 rest planned after it: the page's Skip on a hold starts no rest, so the lock
    /// screen's doesn't either. An interval still moves on to its next phase.
    func testSkipOnAWarmUpStartsNoRest() {
        var b = TimerBoard()
        b.apply(.workoutStart(title: "Legs A"), now: s(0))
        b.apply(.timerStart(TimerStart(id: "hold:0", kind: .hold, label: "Warm-up", endsAt: s(300), startedAt: s(0), next: "Logged at the time",
                                       upcoming: [Step(id: "rest:300000", kind: .rest, label: "Rest", endsAt: s(360))])), now: s(0))
        b.apply(.skip, now: s(100))
        XCTAssertNil(b.countdown, "no invented 1:00 rest")
        XCTAssertTrue(b.alerts(now: s(100)).isEmpty)
        XCTAssertFalse(SoundKeeper.shouldRun(soundsOn: true, away: true, board: b, live: false, now: s(100 + SoundKeeper.margin + 1)))
    }

    // MARK: - M3: stale upcoming

    func testASameIdRestartReplacesTheStepsAfterIt() {
        var b = TimerBoard()
        let plan = [Step(id: "int:1", kind: .intervalRest, label: "Recovery", endsAt: s(45))]
        b.apply(.timerStart(TimerStart(id: "int:0", kind: .work, label: "Work", endsAt: s(30), startedAt: s(0), next: "Recovery", upcoming: plan)), now: s(0))
        XCTAssertEqual(b.alerts(now: s(1)).count, 2)
        b.apply(.timerStart(TimerStart(id: "int:0", kind: .work, label: "Work", endsAt: s(40), startedAt: s(0), next: "Done")), now: s(5))
        XCTAssertEqual(b.alerts(now: s(6)).map(\.fireAt), [s(40)], "nothing follows now: no phantom zero")
    }

    // MARK: - H2 and section 4: the activity between two of the page's steps

    /// The warm-up hold runs out with the page awake: it sends `timer.end`, then `timer.start` for the rest it
    /// already listed in `upcoming`. The board moves straight on to that rest at the end, so there's never a moment
    /// with nothing to show, and the page's start just confirms it (same id, same end).
    func testANaturalEndRollsOnToTheStepThePageListed() {
        var b = TimerBoard()
        b.apply(.workoutStart(title: "Legs A"), now: s(0))
        b.apply(.timerStart(TimerStart(id: "hold:0", kind: .hold, label: "Warm-up", endsAt: s(300), startedAt: s(0), next: "Logged at the time",
                                       upcoming: [Step(id: "rest:300000", kind: .rest, label: "Rest", endsAt: s(360))])), now: s(0))
        b.apply(.timerEnd(id: "hold:0"), now: s(300))
        XCTAssertEqual(b.countdown?.id, "rest:300000")
        XCTAssertEqual(b.display(now: s(300))?.endsAt, s(360))
        XCTAssertEqual(b.display(now: s(300))?.progressFrom, s(300))
        b.apply(.timerStart(TimerStart(id: "rest:300000", kind: .rest, label: "Rest", endsAt: s(360), startedAt: s(300), next: "set 1 of Squat")), now: s(301))
        XCTAssertEqual(b.display(now: s(301))?.endsAt, s(360))
        XCTAssertEqual(b.display(now: s(301))?.next, "set 1 of Squat")
        XCTAssertEqual(b.alerts(now: s(301)).map(\.fireAt), [s(360)])
        // nothing listed: it ends as before
        var c = TimerBoard()
        c.apply(.timerStart(TimerStart(id: "hold:0", kind: .hold, label: "Plank", endsAt: s(30), startedAt: s(0), next: "")), now: s(0))
        c.apply(.timerEnd(id: "hold:0"), now: s(30))
        XCTAssertNil(c.countdown)
    }

    func testTheActivityIsKeptBetweenTwoSteps() {
        var plan = ActivityPlan()
        let hold = TimerDisplay(id: "hold:0", kind: .hold, label: "Warm-up", next: "Logged at the time", endsAt: s(300))
        XCTAssertEqual(plan.next(display: hold, workoutGoing: true, now: s(0)), .show(hold))
        // timer.end, and nothing to show yet: kept, with words, never a new activity
        let gap = plan.next(display: nil, workoutGoing: true, now: s(300))
        guard case .hold(let between, let until) = gap else { return XCTFail("kept: \(gap)") }
        XCTAssertEqual(until, s(300 + ActivityPlan.grace))
        XCTAssertEqual(between.betweenSets, true)
        XCTAssertNil(between.endsAt, "never a clock at 0:00")
        XCTAssertEqual(between.setExercise, "Up next")
        XCTAssertFalse(ActivityPlan.allowsNew(gap))
        // timer.start: the same activity, updated
        let rest = TimerDisplay(id: "rest:1", kind: .rest, label: "Rest", next: "set 1 of Squat", endsAt: s(360))
        XCTAssertEqual(plan.next(display: rest, workoutGoing: true, now: s(301)), .show(rest))
        // a gap that lasts: ended after the grace
        _ = plan.next(display: nil, workoutGoing: true, now: s(400))
        XCTAssertNotEqual(plan.next(display: nil, workoutGoing: true, now: s(400 + ActivityPlan.grace - 1)), .end)
        XCTAssertEqual(plan.next(display: nil, workoutGoing: true, now: s(400 + ActivityPlan.grace)), .end)
        // the workout's over: at once
        var p = ActivityPlan()
        _ = p.next(display: rest, workoutGoing: true, now: s(0))
        XCTAssertEqual(p.next(display: nil, workoutGoing: false, now: s(1)), .end)
        // nothing ever shown: nothing to keep
        var q = ActivityPlan()
        XCTAssertEqual(q.next(display: nil, workoutGoing: true, now: s(0)), .end)
    }

    func testBetweenWordsFromWhatWasShowing() {
        let rest = TimerDisplay(id: "rest:1", kind: .rest, label: "Rest", next: "plank")
        XCTAssertEqual(TimerDisplay.between(after: rest).setExercise, "Plank")
        XCTAssertEqual(TimerDisplay.between(after: rest).setDetail, "Up next")
        var set = TimerDisplay(id: "set:Row:2", kind: .other, label: "Row", next: "")
        set.betweenSets = true
        set.logButton = "Log set 2"
        set.nextSet = "Row · set 2 of 3"
        set.setExercise = "Row"
        let kept = TimerDisplay.between(after: set)
        XCTAssertNil(kept.logButton, "no Log set once the board has no set to log")
        XCTAssertEqual(kept.setExercise, "Row")
    }

    // MARK: - M4: only Training's own page speaks on the bridge, and links open only web, mail and phone

    func testOnlyTrainingsOwnOriginForTheDoor() {
        XCTAssertTrue(Navigation.isTrainingOrigin(scheme: "https", host: "app.virtstrength.com", door: .friend, bundled: false))
        XCTAssertFalse(Navigation.isTrainingOrigin(scheme: "https", host: "train.time2play.live", door: .friend, bundled: false), "not the old address")
        XCTAssertFalse(Navigation.isTrainingOrigin(scheme: "https", host: "virtstrength.com", door: .friend, bundled: false))
        XCTAssertTrue(Navigation.isTrainingOrigin(scheme: "virt-app", host: "train", door: .friend, bundled: true))
        XCTAssertFalse(Navigation.isTrainingOrigin(scheme: "virt-app", host: "train", door: .friend, bundled: false))
        XCTAssertFalse(Navigation.isTrainingOrigin(scheme: "https", host: "studio.tyleralocke.com", door: .friend, bundled: false))
        XCTAssertFalse(Navigation.isTrainingOrigin(scheme: "https", host: "tyleralocke.com", door: .friend, bundled: true))
        XCTAssertFalse(Navigation.isTrainingOrigin(scheme: "http", host: "app.virtstrength.com", door: .friend, bundled: false))
        XCTAssertTrue(Navigation.isTrainingOrigin(scheme: "https", host: "studio.tyleralocke.com", door: .tyler, bundled: false))
        XCTAssertFalse(Navigation.isTrainingOrigin(scheme: "https", host: "app.virtstrength.com", door: .tyler, bundled: false))
        XCTAssertFalse(Navigation.isTrainingOrigin(scheme: "https", host: "appleid.apple.com", door: .tyler, bundled: false))
    }

    func testOnlyWebMailAndPhoneOpenOutside() {
        for ok in ["https://example.com/", "http://example.com/", "mailto:a@example.com", "tel:5551234"] {
            XCTAssertTrue(Navigation.opensOutside(URL(string: ok)), ok)
        }
        for no in ["sms:5551234", "facetime:x", "maps:q", "itms-apps://x", "file:///etc/passwd", "javascript:alert(1)", "prefs:root", "virt://rest"] {
            XCTAssertFalse(Navigation.opensOutside(URL(string: no)), no)
        }
        XCTAssertFalse(Navigation.opensOutside(nil))
        XCTAssertEqual(Navigation.choose(URL(string: "sms:5551234"), mainFrame: true, door: .friend), .block)
    }

    // MARK: - M2: Pause from the lock screen while the page sleeps

    func testALockScreenPauseKeepsTheTimeLeftAtThePress() {
        var b = TimerBoard()
        b.apply(.workoutStart(title: "Legs A"), now: s(0))
        b.apply(.timerStart(TimerStart(id: "rest:0", kind: .rest, label: "Rest", endsAt: s(90), startedAt: s(0), next: "")), now: s(0))
        b.apply(.pause, now: s(10))
        XCTAssertEqual(b.countdown?.remaining, 80)
        // the page wakes 25 s later and pauses at its own now
        b.apply(.timerPause(id: "rest:0", remaining: 55), now: s(35))
        XCTAssertEqual(b.countdown?.remaining, 80, "the press's time wins: nothing lost to the sleep")
        b.apply(.resume, now: s(60))
        XCTAssertEqual(b.countdown?.endsAt, s(140))
        // the page's own pause (no press): taken as it is
        var c = TimerBoard()
        c.apply(.timerStart(TimerStart(id: "rest:0", kind: .rest, label: "Rest", endsAt: s(90), startedAt: s(0), next: "")), now: s(0))
        c.apply(.timerPause(id: "rest:0", remaining: 55), now: s(35))
        XCTAssertEqual(c.countdown?.remaining, 55)
        // a page answer far shorter than the sleep could explain is a real change: taken
        var d = TimerBoard()
        d.apply(.timerStart(TimerStart(id: "rest:0", kind: .rest, label: "Rest", endsAt: s(90), startedAt: s(0), next: "")), now: s(0))
        d.apply(.pause, now: s(10))
        d.apply(.timerPause(id: "rest:0", remaining: 20), now: s(12))
        XCTAssertEqual(d.countdown?.remaining, 20)
    }

    func testButtonsGoToThePageWithTheirMoment() {
        let at = Date(timeIntervalSince1970: 1_795_021_200.5)
        XCTAssertEqual(PageCommand.button(.pause, at: at).script,
                       "window.dispatchEvent(new CustomEvent('kinetic:command', { detail: { command: 'pause', at: 1795021200500 } }));")
    }

    // MARK: - M5: a bundle that starts but never shows it works

    func testABundleThatNeverShowsItWorksFailsOnItsSecondLaunch() {
        var st = BundleState(current: "v2", previous: "v1", build: 112)
        XCTAssertFalse(st.strike("v2"), "one slow or offline launch never fails it")
        XCTAssertFalse(st.hasFailed("v2"))
        XCTAssertTrue(st.strike("v2"))
        XCTAssertTrue(st.hasFailed("v2"))
        XCTAssertEqual(st.current, "v1", "the one before takes over")
        var p = BundleState(current: "v3", build: 112)
        _ = p.strike("v3")
        p.prove("v3")
        XCTAssertFalse(p.strike("v3"), "proven: never struck")
        XCTAssertEqual(BundleState.decode(Data(#"{"current":"v9"}"#.utf8))?.strikes, nil, "an older copy reads")
        XCTAssertTrue(BundleCheck.healthy(.today(TodayInfo(title: "Legs A"))))
        XCTAssertTrue(BundleCheck.healthy(.setNext(nil)))
        XCTAssertFalse(BundleCheck.healthy(.unknown(type: "ready")), "its first word isn't proof")
    }

    // MARK: - M7: an activity swiped away stays away for that countdown

    func testASwipedAwayActivityStaysAway() {
        var d = ActivityDismissal()
        XCTAssertTrue(d.mayStart(key: "rest:1"))
        d.dismissed(key: "rest:1")
        XCTAssertFalse(d.mayStart(key: "rest:1"), "not brought back for the same rest")
        XCTAssertFalse(d.mayStart(key: "rest:1"))
        XCTAssertTrue(d.mayStart(key: "rest:2"), "the next countdown may show one")
        XCTAssertTrue(d.mayStart(key: "rest:1"), "and the swipe is forgotten")
        d.dismissed(key: "set:Row:2")
        d.workoutEnded()
        XCTAssertTrue(d.mayStart(key: "set:Row:2"))
    }
}
