import XCTest
@testable import VirtCore

/// The `today` message, what the widgets show from it (fresh, a day old, a week old), and the workout reminders.
final class TodayTests: XCTestCase {
    /// A fixed calendar (New York's standard time), so the tests don't depend on the machine's time zone.
    let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: -5 * 3600)!
        return c
    }()
    /// Wednesday, Nov 18 2026 at noon.
    let wedNoon = Date(timeIntervalSince1970: 1_795_021_200)
    func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h, minute: m))!
    }

    /// Mon, Wed, Fri at 6:30 PM.
    func wed(_ change: (inout TodayInfo) -> Void = { _ in }) -> TodayInfo {
        var t = TodayInfo(date: "2026-11-18", title: "Legs A", kind: "workout", done: false, minutes: 45, weekDone: 1,
                          weekPlanned: 3, streakWeeks: 3, trainingDays: [1, 3, 5], usualTime: "18:30")
        change(&t)
        return t
    }

    // MARK: - The message

    func testReadsTheMessageAsPlanned() {
        let json = #"{"type":"today","date":"2026-11-18","title":"Legs A","kind":"workout","done":false,"minutes":45,"weekDone":1,"weekPlanned":3,"streakWeeks":3,"trainingDays":[1,3,5],"usualTime":"18:30","later":"ignored"}"#
        XCTAssertEqual(BridgeMessage.decode(Data(json.utf8)), .today(wed()))
    }

    func testEveryFieldIsOptionalAndWrongTypesAreSkipped() {
        XCTAssertEqual(BridgeMessage.decode(Data(#"{"type":"today"}"#.utf8)), .today(TodayInfo()))
        let odd = #"{"type":"today","title":7,"done":1,"minutes":"lots","weekDone":2.0,"trainingDays":[1,"x"]}"#
        XCTAssertEqual(BridgeMessage.decode(Data(odd.utf8)), .today(TodayInfo(done: true, weekDone: 2)))
        let nested = #"{"type":"today","today":{"title":"Push B","kind":"workout"}}"#
        XCTAssertEqual(BridgeMessage.decode(Data(nested.utf8)), .today(TodayInfo(title: "Push B", kind: "workout")))
    }

    func testFromWebKitObject() {
        let obj: [String: Any] = ["type": "today", "title": "Legs A", "done": true, "trainingDays": [1, 3]]
        XCTAssertEqual(BridgeMessage.decode(object: obj), .today(TodayInfo(title: "Legs A", done: true, trainingDays: [1, 3])))
        XCTAssertEqual(BridgeMessage.decode(object: ["type": "set.logged", "exercise": "Squat"]), .setLogged(exercise: "Squat"))
    }

    func testStoredCopyRoundTripsAndOlderCopiesRead() {
        var t = wed()
        t.receivedAt = wedNoon
        XCTAssertEqual(t.encoded().flatMap(TodayInfo.decodeStored), t)
        // a copy with fewer fields (an older Virt) and one with more (a newer one): both read
        XCTAssertEqual(TodayInfo.decodeStored(Data(#"{"title":"Legs A"}"#.utf8)), TodayInfo(title: "Legs A"))
        XCTAssertEqual(TodayInfo.decodeStored(Data(#"{"title":"Legs A","moodRing":true}"#.utf8))?.title, "Legs A")
        XCTAssertTrue(t.samePlan(as: wed()), "only the arrival time differs")
        XCTAssertFalse(t.samePlan(as: wed { $0.done = true }))
        XCTAssertFalse(t.samePlan(as: nil))
    }

    func testSmallReaders() {
        XCTAssertEqual(TodayInfo.clockLabel("18:30"), "6:30 PM")
        XCTAssertEqual(TodayInfo.clockLabel("07:05"), "7:05 AM")
        XCTAssertEqual(TodayInfo.clockLabel("00:00"), "12:00 AM")
        XCTAssertEqual(TodayInfo.clockLabel("12:15"), "12:15 PM")
        XCTAssertNil(TodayInfo.clockLabel("25:00"))
        XCTAssertNil(TodayInfo.clockLabel("soon"))
        XCTAssertNil(TodayInfo.day("2026-02-31", calendar: cal))
        XCTAssertEqual(TodayInfo.day("2026-11-18", calendar: cal), at(18, 0))
        XCTAssertEqual(TodayInfo.weekStart(wedNoon, calendar: cal), at(16, 0), "weeks start Monday")
        XCTAssertEqual(TodayInfo.weekStart(at(22, 20), calendar: cal), at(16, 0), "Sunday is the week's last day")
        XCTAssertEqual(TodayInfo.daysLine([5, 1, 3]), "Mon, Wed and Fri")
        XCTAssertEqual(TodayInfo.daysLine([0, 6]), "Sat and Sun")
        XCTAssertEqual(TodayInfo.daysLine([0, 1, 2, 3, 4, 5, 6]), "every day")
    }

    // MARK: - What the widgets show

    func testNoMessageYet() {
        let s = Optional<TodayInfo>.none.status(now: wedNoon, calendar: cal)
        XCTAssertFalse(s.hasData)
        XCTAssertEqual(s.statusLine, "Open Virt to load today")
        XCTAssertEqual(s.nextLines.title, "Open Virt")
        XCTAssertEqual(s.ring, 0)
    }

    func testAFreshWorkoutDay() {
        let s = wed().status(now: wedNoon, calendar: cal)
        XCTAssertTrue(s.fresh)
        XCTAssertEqual(s.day, .workout)
        XCTAssertEqual(s.title, "Legs A")
        XCTAssertEqual(s.caption, "TODAY")
        XCTAssertEqual(s.statusLine, "About 45 min")
        XCTAssertEqual(s.weekLine, "1 of 3 this week")
        XCTAssertEqual(s.streakLine, "3-week streak")
        XCTAssertEqual(s.ring, 1.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(s.next?.inDays, 0)
        XCTAssertEqual(s.next?.at, at(18, 18, 30))
        XCTAssertEqual(s.nextLines.caption, "TODAY · 6:30 PM")
        XCTAssertEqual(s.nextLines.title, "Legs A")
        XCTAssertEqual(s.inlineLine, "Legs A · 6:30 PM")
    }

    func testDoneTodayPointsAtTheNextTrainingDay() {
        let s = wed { $0.done = true; $0.weekDone = 2 }.status(now: wedNoon, calendar: cal)
        XCTAssertEqual(s.statusLine, "Done")
        XCTAssertEqual(s.next?.inDays, 2)
        XCTAssertEqual(s.next?.weekday, 5)
        XCTAssertEqual(s.nextLines.caption, "NEXT WORKOUT")
        XCTAssertEqual(s.nextLines.title, "Friday")
        XCTAssertEqual(s.nextLines.detail, "6:30 PM · done today")
        XCTAssertEqual(s.inlineLine, "Done today · 2 of 3")
    }

    func testARestDay() {
        let s = wed { $0.kind = "rest"; $0.title = "Rest day"; $0.minutes = nil }.status(now: wedNoon, calendar: cal)
        XCTAssertEqual(s.day, .rest)
        XCTAssertEqual(s.caption, "TODAY")
        XCTAssertEqual(s.title, "Rest day")
        XCTAssertEqual(s.statusLine, "Next: Fri")
        XCTAssertEqual(s.inlineLine, "Rest day · 1 of 3")
    }

    // MARK: - A day-old message with set days (C8, Dec 6): never "Rest day" or "Training day" by the calendar

    /// What every day-old set-days message shows: "Training", the week, the streak, no next day or workout name.
    func assertDayOld(_ s: TodayStatus, done: Int, of planned: Int, streak: String?, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(s.hasData, file: file, line: line)
        XCTAssertFalse(s.fresh, file: file, line: line)
        XCTAssertEqual(s.day, .unknown, file: file, line: line)
        XCTAssertEqual(s.title, "Training", file: file, line: line)
        XCTAssertFalse(s.done, file: file, line: line)
        XCTAssertNil(s.minutes, file: file, line: line)
        XCTAssertNil(s.next, "a day-old message names no next day", file: file, line: line)
        XCTAssertEqual(s.weekDone, done, file: file, line: line)
        XCTAssertEqual(s.weekPlanned, planned, file: file, line: line)
        XCTAssertEqual(s.streakLine, streak, file: file, line: line)
        XCTAssertEqual(s.statusLine, "\(done) of \(planned) this week", file: file, line: line)
        XCTAssertEqual(s.footLine, "Mon, Wed and Fri", file: file, line: line)
        XCTAssertEqual(s.inlineLine, "Training · \(done) of \(planned)", file: file, line: line)
        XCTAssertEqual(s.nextLines.caption, "THIS WEEK", file: file, line: line)
        XCTAssertEqual(s.nextLines.title, "\(done) of \(planned) done", file: file, line: line)
        XCTAssertEqual(s.nextLines.detail, streak ?? "Training", file: file, line: line)
        XCTAssertEqual(s.weekDetail, streak ?? "Training", file: file, line: line)
        for l in lines(s) {
            XCTAssertFalse(l.contains("Rest day") || l.contains("Training day") || l.contains("Legs A") || l.contains("of 0")
                           || l.contains("Next") || l.contains("Tomorrow") || l.contains("No workout") || l.contains("Open Virt"),
                           l, file: file, line: line)
        }
    }

    func testADayOldMessageOnACalendarRestDay() {
        // Wednesday's message, read Thursday (not one of Mon, Wed, Fri): not a rest day, just the week
        assertDayOld(wed().status(now: at(19, 9), calendar: cal), done: 1, of: 3, streak: "3-week streak")
        assertDayOld(wed { $0.streakWeeks = nil }.status(now: at(19, 9), calendar: cal), done: 1, of: 3, streak: nil)
        // and Saturday, Sunday: the same
        assertDayOld(wed().status(now: at(21, 9), calendar: cal), done: 1, of: 3, streak: "3-week streak")
        assertDayOld(wed().status(now: at(22, 20), calendar: cal), done: 1, of: 3, streak: "3-week streak")
    }

    func testADayOldMessageOnACalendarTrainingDay() {
        // read Friday (a set day): no "Training day" claim, no "Legs A" (it may be done or skipped by now)
        let f = wed().status(now: at(20, 9), calendar: cal)
        assertDayOld(f, done: 1, of: 3, streak: "3-week streak")
        // a message from a rest day the page reported, read the next (set) day: the page's rest isn't carried over
        let restWed = wed { $0.kind = "rest"; $0.title = "Rest"; $0.minutes = nil }
        assertDayOld(restWed.status(now: at(20, 9), calendar: cal), done: 1, of: 3, streak: "3-week streak")
        // the ordered week's number can differ from the count of days: the page's number is kept
        let five = wed { $0.weekPlanned = 5; $0.weekDone = 2 }.status(now: at(20, 9), calendar: cal)
        XCTAssertEqual(five.weekLine, "2 of 5 this week")
    }

    func testAFreshRestDayFromThePageIsUnchanged() {
        // a rest day the page itself reports, today: shown exactly as the page says
        let s = wed { $0.kind = "rest"; $0.title = "Rest day"; $0.minutes = nil }.status(now: wedNoon, calendar: cal)
        XCTAssertTrue(s.fresh)
        XCTAssertEqual(s.day, .rest)
        XCTAssertEqual(s.title, "Rest day")
        XCTAssertEqual(s.statusLine, "Next: Fri")
        XCTAssertEqual(s.footLine, "Next: Friday · 6:30 PM")
        XCTAssertEqual(s.weekDetail, "3-week streak")
        XCTAssertEqual(wed { $0.kind = "rest"; $0.streakWeeks = nil }.status(now: wedNoon, calendar: cal).weekDetail, "Rest day")
        XCTAssertEqual(s.inlineLine, "Rest day · 1 of 3")
        // a fresh message with no kind (an older page) still fills in from the calendar, as before
        XCTAssertEqual(wed { $0.kind = nil }.status(now: wedNoon, calendar: cal).day, .workout)
        XCTAssertEqual(TodayInfo(date: "2026-11-19", trainingDays: [1, 3, 5]).status(now: at(19, 9), calendar: cal).day, .rest)
    }

    func testANewWeekStartsAtZero() {
        let mon = at(23, 8)
        let s = wed { $0.done = true; $0.weekDone = 3 }.status(now: mon, calendar: cal)
        // Monday is a set day: still no "Training day" claim, a new week's 0 of the same number
        assertDayOld(s, done: 0, of: 3, streak: "3-week streak")
        XCTAssertEqual(s.ring, 0)
        let four = wed { $0.weekPlanned = 4 }.status(now: mon, calendar: cal)
        XCTAssertEqual(four.weekLine, "0 of 4 this week", "the last number the page sent, not the count of days")
        XCTAssertEqual(wed { $0.weekPlanned = nil }.status(now: mon, calendar: cal).weekLine, "0 of 3 this week",
                       "no number sent: the count of days")
        let later = wed().status(now: at(30, 8), calendar: cal)
        XCTAssertNil(later.streakWeeks, "two weeks on, the streak is unknown")
        XCTAssertEqual(later.weekDetail, "Training")
    }

    func testDayOldRemindersStillGoByTheSetDays() {
        // the widgets say nothing about today, but Friday's reminder (a set day) is still set from Wednesday's copy
        let r = ReminderPlan.plan(wed(), now: at(20, 9), calendar: cal)
        XCTAssertEqual(r.first?.fireAt, at(20, 18, 30))
        XCTAssertEqual(r.first?.title, "Today: training day")
        XCTAssertEqual(ReminderPlan.plan(wed(), now: at(19, 9), calendar: cal).first?.fireAt, at(20, 18, 30), "none on Thursday")
    }

    func testNoDateUsesWhenItArrived() {
        let s = TodayInfo(title: "Legs A", kind: "workout", receivedAt: at(18, 7)).status(now: wedNoon, calendar: cal)
        XCTAssertTrue(s.fresh)
        XCTAssertEqual(s.title, "Legs A")
        XCTAssertNil(s.next?.time, "no usual time")
        XCTAssertEqual(s.nextLines.caption, "TODAY")
    }

    // MARK: - Reminders

    func testRemindersOnTrainingDaysAtTheUsualTime() {
        let r = ReminderPlan.plan(wed(), now: wedNoon, calendar: cal)
        XCTAssertEqual(r.map(\.fireAt), [at(18, 18, 30), at(20, 18, 30), at(23, 18, 30)], "Wed, Fri, Mon")
        XCTAssertEqual(r.first?.identifier, "virt.reminder.2026-11-18")
        XCTAssertEqual(r.first?.title, "Today: Legs A")
        XCTAssertEqual(r.first?.body, "About 45 min. Tap to open it.")
        XCTAssertEqual(r.last?.title, "Today: training day")
    }

    func testTodaysIsSkippedOnceDoneOrWhileGoingOrPast() {
        XCTAssertEqual(ReminderPlan.plan(wed { $0.done = true }, now: wedNoon, calendar: cal).first?.fireAt, at(20, 18, 30))
        XCTAssertEqual(ReminderPlan.plan(wed(), now: wedNoon, calendar: cal, workoutGoing: true).first?.fireAt, at(20, 18, 30))
        XCTAssertEqual(ReminderPlan.plan(wed(), now: at(18, 19), calendar: cal).first?.fireAt, at(20, 18, 30))
        XCTAssertEqual(ReminderPlan.plan(wed { $0.kind = "rest" }, now: wedNoon, calendar: cal).first?.fireAt, at(20, 18, 30))
    }

    func testMoveItPushesTodaysAnHour() {
        let moved = ReminderPlan.moved(from: at(18, 18, 30), now: at(18, 18, 31))
        XCTAssertEqual(moved, at(18, 19, 31))
        XCTAssertEqual(ReminderPlan.moved(from: at(18, 18, 30), now: at(18, 10)), at(18, 19, 30))
        let r = ReminderPlan.plan(wed(), now: at(18, 18, 31), calendar: cal, movedTo: moved)
        XCTAssertEqual(r.first?.fireAt, moved)
        XCTAssertEqual(r.first?.identifier, "virt.reminder.2026-11-18")
        let tomorrow = ReminderPlan.plan(wed(), now: at(19, 8), calendar: cal, movedTo: moved)
        XCTAssertEqual(tomorrow.first?.fireAt, at(20, 18, 30), "yesterday's move doesn't carry over")
    }

    func testNothingWithoutDaysOrTime() {
        XCTAssertTrue(ReminderPlan.plan(nil, now: wedNoon, calendar: cal).isEmpty)
        XCTAssertTrue(ReminderPlan.plan(wed { $0.usualTime = nil }, now: wedNoon, calendar: cal).isEmpty)
        XCTAssertTrue(ReminderPlan.plan(wed { $0.trainingDays = [] }, now: wedNoon, calendar: cal).isEmpty)
        XCTAssertTrue(ReminderPlan.plan(wed { $0.trainingDays = [9] }, now: wedNoon, calendar: cal).isEmpty)
    }

    func testTheStreakNudgeComesInTheMorning() {
        let early = at(18, 7)
        let risk = wed { $0.streak = 12; $0.streakAtRisk = true }
        let r = ReminderPlan.streakPlan(risk, now: early, calendar: cal)
        XCTAssertEqual(r.map(\.fireAt), [at(18, 9)], "9:00, not right before the day ends")
        XCTAssertEqual(r.first?.identifier, "virt.reminder.streak.2026-11-18")
        XCTAssertEqual(r.first?.title, "Keep your 12-day streak")
        XCTAssertTrue(ReminderPlan.streakPlan(risk, now: wedNoon, calendar: cal).isEmpty, "past 9: nothing late in the day")
        XCTAssertTrue(ReminderPlan.streakPlan(wed { $0.streak = 12; $0.streakAtRisk = true; $0.done = true }, now: early, calendar: cal).isEmpty)
        XCTAssertTrue(ReminderPlan.streakPlan(risk, now: early, calendar: cal, workoutGoing: true).isEmpty)
        XCTAssertTrue(ReminderPlan.streakPlan(wed { $0.streak = 0; $0.streakAtRisk = true }, now: early, calendar: cal).isEmpty, "no streak, no nudge")
        XCTAssertTrue(ReminderPlan.streakPlan(wed { $0.streak = 12 }, now: early, calendar: cal).isEmpty, "rest left this week: nothing")
        XCTAssertTrue(ReminderPlan.streakPlan(wed(), now: early, calendar: cal).isEmpty, "an older page that doesn't say: nothing")
    }

    func testTheStreakNudgeIsSetTheNightBefore() {
        let tonight = wed { $0.streak = 5; $0.done = true; $0.streakAtRiskTomorrow = true }
        XCTAssertEqual(ReminderPlan.streakPlan(tonight, now: at(18, 21), calendar: cal).map(\.fireAt), [at(19, 9)])
        XCTAssertEqual(ReminderPlan.streakPlan(tonight, now: at(19, 7), calendar: cal).map(\.fireAt), [at(19, 9)],
                       "the next morning, before the page has opened, it's still there")
        XCTAssertTrue(ReminderPlan.streakPlan(tonight, now: at(20, 7), calendar: cal).isEmpty, "two days on: too old to trust")
    }

    func testRemindersAndTimerAlertsFitIOSsLimit() {
        XCTAssertLessThanOrEqual(TimerBoard.alertLimit + ReminderPlan.daysAhead + 1, 64, "the streak nudge is one at a time")
        let both = wed { $0.streak = 3; $0.streakAtRisk = true; $0.streakAtRiskTomorrow = true }
        XCTAssertEqual(ReminderPlan.streakPlan(both, now: at(18, 7), calendar: cal).count, 1)
    }

    // MARK: - Any days (Dec 4: `trainingDays: []`, a number of workouts a week on whichever days suit)

    /// Four a week, any days; one done, a 2-week streak, usually 6:30 PM.
    func anyWed(_ change: (inout TodayInfo) -> Void = { _ in }) -> TodayInfo {
        var t = TodayInfo(date: "2026-11-18", title: "Legs A", kind: "workout", done: false, minutes: 45, weekDone: 1,
                          weekPlanned: 4, streakWeeks: 2, trainingDays: [], usualTime: "18:30")
        change(&t)
        return t
    }

    /// Every line a widget can show, to check none says what it mustn't.
    func lines(_ s: TodayStatus) -> [String] {
        [s.title, s.statusLine, s.weekLine, s.countLine, s.footLine, s.weekDetail, s.inlineLine,
         s.nextLines.caption, s.nextLines.title, s.nextLines.detail] + [s.streakLine].compactMap { $0 }
    }

    func testAnyDaysIsAnEmptyList() throws {
        XCTAssertTrue(anyWed().anyDays)
        XCTAssertFalse(wed().anyDays, "set days")
        XCTAssertFalse(TodayInfo(title: "Legs A").anyDays, "an older page that didn't say: as before")
        XCTAssertFalse(TodayInfo(trainingDays: [9]).anyDays, "a list with nothing usable isn't any days")
        // the message: [] stays [], a list of only bad days is skipped (not read as any days)
        XCTAssertEqual(BridgeMessage.decode(Data(#"{"type":"today","trainingDays":[]}"#.utf8)), .today(TodayInfo(trainingDays: [])))
        XCTAssertEqual(BridgeMessage.decode(Data(#"{"type":"today","trainingDays":[9,-1]}"#.utf8)), .today(TodayInfo()))
        XCTAssertEqual(BridgeMessage.decode(Data(#"{"type":"today","trainingDays":[9,1]}"#.utf8)), .today(TodayInfo(trainingDays: [1])))
        // the stored copy: no new field (anyDays is worked out), and older copies read as before
        var t = anyWed()
        t.receivedAt = wedNoon
        let data = try XCTUnwrap(t.encoded())
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("anyDays"))
        XCTAssertEqual(TodayInfo.decodeStored(data), t)
        XCTAssertEqual(TodayInfo.decodeStored(Data(#"{"trainingDays":[]}"#.utf8))?.anyDays, true)
        XCTAssertEqual(TodayInfo.decodeStored(Data(#"{"title":"Legs A"}"#.utf8))?.anyDays, false)
    }

    func testAnyDaysFreshWorkout() {
        let s = anyWed().status(now: wedNoon, calendar: cal)
        XCTAssertTrue(s.anyDays)
        XCTAssertEqual(s.day, .workout)
        XCTAssertEqual(s.title, "Legs A")
        XCTAssertEqual(s.statusLine, "About 45 min")
        XCTAssertEqual(s.weekLine, "1 of 4 this week")
        XCTAssertEqual(s.weekPlanned, 4)
        XCTAssertEqual(s.next?.inDays, 0)
        XCTAssertEqual(s.inlineLine, "Legs A · 6:30 PM")
        XCTAssertEqual(s.footLine, "1 of 4 this week")
        XCTAssertEqual(s.ring, 0.25, accuracy: 0.0001)
    }

    func testAnyDaysDoneTodayNamesNoNextDay() {
        let s = anyWed { $0.done = true; $0.weekDone = 2 }.status(now: wedNoon, calendar: cal)
        XCTAssertEqual(s.statusLine, "Done")
        XCTAssertNil(s.next, "no set days: no day to name")
        XCTAssertEqual(s.nextLines.caption, "THIS WEEK")
        XCTAssertEqual(s.nextLines.title, "2 of 4 done")
        XCTAssertEqual(s.nextLines.detail, "2-week streak")
        XCTAssertEqual(s.inlineLine, "Done today · 2 of 4")
        XCTAssertEqual(s.footLine, "2 of 4 this week")
        XCTAssertEqual(s.weekDetail, "2-week streak")
    }

    func testAnyDaysNeverARestDayByTheCalendar() {
        // a fresh message with no kind: neither a rest day nor "0 of 0"
        let noKind = anyWed { $0.kind = nil }.status(now: wedNoon, calendar: cal)
        XCTAssertEqual(noKind.day, .unknown)
        XCTAssertEqual(noKind.title, "Legs A")
        XCTAssertEqual(noKind.statusLine, "1 of 4 this week")
        // a rest the page itself called today: the count, never "No workout today" or a next day
        let rest = anyWed { $0.kind = "rest"; $0.title = "Rest"; $0.minutes = nil }.status(now: wedNoon, calendar: cal)
        XCTAssertEqual(rest.day, .rest)
        XCTAssertEqual(rest.statusLine, "1 of 4 this week")
        XCTAssertEqual(rest.inlineLine, "Rest · 1 of 4")
        for s in [noKind, rest] {
            for l in lines(s) {
                XCTAssertFalse(l.contains("Rest day") || l.contains("of 0") || l.contains("No workout"), l)
            }
        }
    }

    func testAnyDaysWithAnOlderMessageThisWeek() {
        // Wednesday's message, every later day of the same week: "Training" and the week's count
        for day in 19...22 {
            let s = anyWed().status(now: at(day, 9), calendar: cal)
            XCTAssertFalse(s.fresh)
            XCTAssertEqual(s.day, .unknown, "Nov \(day)")
            XCTAssertEqual(s.title, "Training")
            XCTAssertFalse(s.done)
            XCTAssertNil(s.next)
            XCTAssertEqual(s.weekDone, 1, "same week: the count carries over")
            XCTAssertEqual(s.weekPlanned, 4, "the last number the page sent")
            XCTAssertEqual(s.statusLine, "1 of 4 this week")
            XCTAssertEqual(s.footLine, "Any days")
            XCTAssertEqual(s.inlineLine, "Training · 1 of 4")
            XCTAssertEqual(s.nextLines.title, "1 of 4 done")
            XCTAssertEqual(s.weekDetail, "2-week streak")
            for l in lines(s) { XCTAssertFalse(l.contains("Rest day") || l.contains("of 0") || l.contains("Open Virt"), l) }
        }
        XCTAssertEqual(anyWed { $0.streakWeeks = 0 }.status(now: at(19, 9), calendar: cal).weekDetail, "Training")
    }

    func testAnyDaysANewWeekStartsAtZeroOfTheSameNumber() {
        let s = anyWed { $0.done = true; $0.weekDone = 4 }.status(now: at(23, 8), calendar: cal)
        XCTAssertEqual(s.weekDone, 0)
        XCTAssertEqual(s.weekPlanned, 4, "the plan's number, not 0 of 0")
        XCTAssertEqual(s.statusLine, "0 of 4 this week")
        XCTAssertEqual(s.ring, 0)
        XCTAssertEqual(s.streakWeeks, 2, "last week's streak still shows")
        let later = anyWed().status(now: at(30, 8), calendar: cal)
        XCTAssertEqual(later.weekLine, "0 of 4 this week")
        XCTAssertNil(later.streakWeeks)
    }

    func testAnyDaysWithNoNumberNeverSaysOfZero() {
        let s = anyWed { $0.weekPlanned = nil }.status(now: at(19, 9), calendar: cal)
        XCTAssertEqual(s.weekPlanned, 0)
        XCTAssertEqual(s.countLine, "1")
        XCTAssertEqual(s.weekLine, "1 this week")
        XCTAssertEqual(s.statusLine, "Open Virt to load today")
        for l in lines(s) { XCTAssertFalse(l.contains("of 0") || l.contains("Rest day"), l) }
    }

    func testOlderCopiesWithoutDaysReadAsBefore() {
        // no trainingDays at all (an older page): a day-old message is unknown, as before
        let s = wed { $0.trainingDays = nil }.status(now: at(19, 9), calendar: cal)
        XCTAssertFalse(s.anyDays)
        XCTAssertEqual(s.day, .unknown)
        XCTAssertEqual(s.statusLine, "Open Virt to load today")
        XCTAssertEqual(s.weekLine, "1 of 3 this week")
        XCTAssertEqual(s.title, "Training")
        XCTAssertEqual(s.footLine, "1 of 3 this week")
    }

    func testTheWeekStreakWords() {
        func streak(_ n: Int?) -> String? { anyWed { $0.streakWeeks = n }.status(now: wedNoon, calendar: cal).streakLine }
        XCTAssertNil(streak(nil))
        XCTAssertNil(streak(0), "no streak, no line")
        XCTAssertEqual(streak(1), "1-week streak")
        XCTAssertEqual(streak(2), "2-week streak")
        XCTAssertEqual(streak(12), "12-week streak")
    }

    func testAnyDaysHasNoDayRemindersButKeepsTheStreakNudge() {
        XCTAssertTrue(ReminderPlan.plan(anyWed(), now: at(18, 7), calendar: cal).isEmpty, "no days to remind on")
        let risk = anyWed { $0.streak = 9; $0.streakAtRisk = true }
        XCTAssertEqual(ReminderPlan.streakPlan(risk, now: at(18, 7), calendar: cal).map(\.fireAt), [at(18, 9)])
        let tonight = anyWed { $0.streak = 9; $0.done = true; $0.streakAtRiskTomorrow = true }
        XCTAssertEqual(ReminderPlan.streakPlan(tonight, now: at(18, 21), calendar: cal).map(\.fireAt), [at(19, 9)])
    }
}
