import XCTest
@testable import VirtCore

/// Fasting (Dec 15, 2026; docs/fasting-2026-12.md): the page's `fasting` message, the notifications Virt keeps pending
/// for it, what the Fasting widget shows and when it draws again, and the app's wiring (read from its sources). The
/// message's limits are in SafetyTests; the UI tests (`testFastingAlertsFollowThePagesList`, `testSigningOutClearsFasting`,
/// the widget gallery's Fasting page) check the same in the simulator.
final class FastingTests: XCTestCase {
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
    func ms(_ d: Date) -> Int { Int((d.timeIntervalSince1970 * 1000).rounded()) }
    func read(_ json: String) -> BridgeMessage? { BridgeMessage.decode(Data(json.utf8)) }
    func fasting(_ json: String) -> FastingInfo? {
        if case .fasting(let f)? = read(json) { return f }
        return nil
    }
    func span(_ a: Date, _ b: Date) -> String { #"{"start":\#(ms(a)),"end":\#(ms(b))}"# }

    // MARK: - The message

    /// A 16:8 day: fasting since 4:30 AM until 8:30 PM, the next one tomorrow 8:30 PM, and the page's two alerts.
    func testReadsTheMessageAsPlanned() {
        let json = #"{"type":"fasting","now":\#(span(at(18, 4, 30), at(18, 20, 30))),"next":\#(span(at(19, 20, 30), at(20, 12, 30))),"alerts":[{"id":"end:1795051800000","at":\#(ms(at(18, 20, 30))),"title":"Fast complete","body":"16 hours done."},{"id":"start:1795138200000","at":\#(ms(at(19, 20, 30))),"title":"Fast started","body":"Ends Friday at 12:30 PM."}],"later":"ignored"}"#
        XCTAssertEqual(read(json), .fasting(FastingInfo(
            now: FastingSpan(start: at(18, 4, 30), end: at(18, 20, 30)),
            next: FastingSpan(start: at(19, 20, 30), end: at(20, 12, 30)),
            alerts: [FastingAlert(id: "end:1795051800000", at: at(18, 20, 30), title: "Fast complete", body: "16 hours done."),
                     FastingAlert(id: "start:1795138200000", at: at(19, 20, 30), title: "Fast started", body: "Ends Friday at 12:30 PM.")])))
    }

    func testNullAndAnEmptyListAreAMessage() {
        XCTAssertEqual(fasting(#"{"type":"fasting","now":null,"next":null,"alerts":[]}"#), FastingInfo(), "an empty list clears them")
        XCTAssertEqual(fasting(#"{"type":"fasting","alerts":[]}"#), FastingInfo(), "no now or next: none")
        XCTAssertEqual(fasting(#"{"type":"fasting","now":\#(span(at(18, 8), at(19, 0))),"next":null,"alerts":[]}"#),
                       FastingInfo(now: FastingSpan(start: at(18, 8), end: at(19, 0))))
        XCTAssertEqual(BridgeMessage.decode(object: ["type": "fasting", "now": NSNull(), "next": NSNull(), "alerts": [Any]()]),
                       .fasting(FastingInfo()), "as WebKit hands it over")
    }

    func testTheAlertsAsSent() throws {
        let t = ms(wedNoon) + 3_600_000
        func one(_ fields: String) -> [FastingAlert]? { fasting(#"{"type":"fasting","now":null,"next":null,"alerts":[\#(fields)]}"#)?.alerts }
        // ids: 1 to 40 of letters, digits, ":", "_" and "-"; anything else drops that alert only
        XCTAssertEqual(one(#"{"id":"end:1_a-B","at":\#(t),"title":"x","body":"y"}"#)?.map(\.id), ["end:1_a-B"])
        XCTAssertEqual(one(#"{"id":"\#(String(repeating: "a", count: 40))","at":\#(t),"title":"x"}"#)?.count, 1)
        for bad in ["", String(repeating: "a", count: 41), "a b", "a/b", "é", "a.b", "<a>"] {
            XCTAssertEqual(one(#"{"id":"\#(bad)","at":\#(t),"title":"x"},{"id":"ok","at":\#(t),"title":"x"}"#)?.map(\.id), ["ok"], bad)
        }
        XCTAssertEqual(one(#"{"id":7,"at":\#(t),"title":"x"},{"at":\#(t),"title":"x"}"#), [], "no id, or not a string: dropped")
        // no time, or not a number: dropped
        XCTAssertEqual(one(#"{"id":"a","title":"x"},{"id":"b","at":"soon","title":"x"},{"id":"c","at":null,"title":"x"}"#), [])
        // not an object: dropped, the rest read
        XCTAssertEqual(one(#""x",null,3,[1],{"id":"ok","at":\#(t),"title":"x"}"#)?.map(\.id), ["ok"])
        // the same id twice: the first
        XCTAssertEqual(one(#"{"id":"a","at":\#(t),"title":"first"},{"id":"a","at":\#(t + 1000),"title":"second"}"#)?.map(\.title), ["first"])
        // words: cut, never made up. Nothing to show at all: dropped
        let long = String(repeating: "w", count: 500)
        let cut = one(#"{"id":"a","at":\#(t),"title":"\#(long)","body":"\#(long)"}"#)?.first
        XCTAssertEqual(cut?.title.count, Limits.fastingTitle)
        XCTAssertEqual(cut?.body.count, Limits.fastingBody)
        XCTAssertEqual(one(#"{"id":"a","at":\#(t)},{"id":"b","at":\#(t),"title":"  ","body":"\n"}"#), [], "no words: dropped")
        XCTAssertEqual(one(#"{"id":"a","at":\#(t),"title":"Only a title"}"#)?.first?.body, "")
        XCTAssertEqual(one(#"{"id":"a","at":\#(t),"body":"Only a body"}"#)?.first?.title, "")
        XCTAssertEqual(one(#"{"id":"a","at":\#(t),"title":5,"body":"Body"}"#)?.first?.title, "", "a title that isn't a string reads as none")
    }

    func testOnlyTheFirstFortyAreRead() throws {
        let t = ms(wedNoon)
        let list = (1...50).map { #"{"id":"a\#($0)","at":\#(t + $0 * 60_000),"title":"T\#($0)"}"# }.joined(separator: ",")
        let f = try XCTUnwrap(fasting(#"{"type":"fasting","now":null,"next":null,"alerts":[\#(list)]}"#))
        XCTAssertEqual(f.alerts.count, Limits.fastingAlerts)
        XCTAssertEqual(f.alerts.last?.id, "a40", "the first 40 as listed")
        // a bad one among the first 40 is dropped, and the 41st doesn't take its place
        let some = (1...50).map { #"{"id":"\#($0 == 3 ? "bad id" : "a\($0)")","at":\#(t + $0 * 60_000),"title":"T"}"# }.joined(separator: ",")
        XCTAssertEqual(fasting(#"{"type":"fasting","now":null,"next":null,"alerts":[\#(some)]}"#)?.alerts.count, Limits.fastingAlerts - 1)
    }

    /// Kept from the moment it arrived: past ones, and ones more than 8 days away, are gone.
    func testPastAndFarAlertsAreDroppedWhenItArrives() {
        let a = { (id: String, d: Date) in FastingAlert(id: id, at: d, title: "x", body: "") }
        let f = FastingInfo(alerts: [a("past", wedNoon.addingTimeInterval(-1)), a("now", wedNoon), a("soon", wedNoon.addingTimeInterval(1)),
                                     a("eight", wedNoon.addingTimeInterval(Limits.fastingAhead)),
                                     a("far", wedNoon.addingTimeInterval(Limits.fastingAhead + 1))])
        let kept = f.received(at: wedNoon)
        XCTAssertEqual(kept.alerts.map(\.id), ["soon", "eight"])
        XCTAssertEqual(kept.receivedAt, wedNoon)
    }

    // MARK: - The notifications

    func info(_ alerts: [(String, Date)]) -> FastingInfo {
        FastingInfo(now: FastingSpan(start: at(18, 4, 30), end: at(18, 20, 30)),
                    alerts: alerts.map { FastingAlert(id: $0.0, at: $0.1, title: "Title \($0.0)", body: "Body") })
    }

    func testThePendingListIsThePagesList() {
        let f = info([("end:1", at(18, 20, 30)), ("start:2", at(19, 20, 30))])
        let p = FastingPlan.pending(f, now: wedNoon, permission: .allowed)
        XCTAssertEqual(p.map(\.identifier), ["virt.fasting.end:1", "virt.fasting.start:2"])
        XCTAssertEqual(p.map(\.fireAt), [at(18, 20, 30), at(19, 20, 30)])
        XCTAssertEqual(p.first?.title, "Title end:1", "the page's words, as they are")
        XCTAssertEqual(p.first?.body, "Body")
        // later, one has passed: only the one still ahead
        XCTAssertEqual(FastingPlan.pending(f, now: at(18, 21), permission: .allowed).map(\.identifier), ["virt.fasting.start:2"])
        // iOS off, or never asked: nothing (and no asking: that's the page's fastingAlertsAsk only)
        XCTAssertEqual(FastingPlan.pending(f, now: wedNoon, permission: .denied), [])
        XCTAssertEqual(FastingPlan.pending(f, now: wedNoon, permission: .notAsked), [])
        XCTAssertEqual(FastingPlan.pending(nil, now: wedNoon, permission: .allowed), [])
        XCTAssertEqual(FastingPlan.pending(FastingInfo(), now: wedNoon, permission: .allowed), [], "an empty list: none")
    }

    /// Each message replaces every pending fasting notification: the ones not on the list go, the ones on it are added
    /// again (the same identifier replaces in place). The reminders and anything else are never touched.
    func testReplacingNeverTouchesTheReminders() {
        let keep = FastingPlan.pending(info([("a", at(18, 20))]), now: wedNoon, permission: .allowed)
        let pending = ["virt.fasting.a", "virt.fasting.b", "virt.reminder.2026-11-18", "virt.reminder.streak.2026-11-19", "virt.timer.rest:1", "other"]
        XCTAssertEqual(FastingPlan.toRemove(pending: pending, keep: keep), ["virt.fasting.b"])
        XCTAssertEqual(FastingPlan.toRemove(pending: pending, keep: []), ["virt.fasting.a", "virt.fasting.b"], "an empty list clears them all")
        XCTAssertEqual(FastingPlan.all(pending), ["virt.fasting.a", "virt.fasting.b"], "a sign-out takes only fasting's")
        // the prefixes never overlap, so neither side's clean-up reaches the other's
        XCTAssertFalse(FastingPlan.isFasting(ReminderPlan.prefix + "2026-11-18"))
        XCTAssertFalse(FastingPlan.isFasting(TimerAlerts.prefix + "rest:1"))
        XCTAssertFalse(TimerAlerts.isTimer(FastingPlan.identifier("a")))
        XCTAssertFalse(FastingPlan.identifier("a").hasPrefix(ReminderPlan.prefix))
        XCTAssertEqual(TimerAlerts.pendingToRemove(["virt.fasting.a", "virt.timer.x"]), ["virt.timer.x"], "the old timer clean-up leaves fasting's")
        XCTAssertEqual(FastingPlan.category, "virt.fasting")
        XCTAssertEqual(FastingPlan.thread, "virt.fasting")
        XCTAssertNotEqual(FastingPlan.category, TimerAlerts.category)
    }

    /// iOS keeps 64 pending notifications for Virt: fasting's 40 and the reminders' 8 fit (the workout timer schedules
    /// none since Nov 27).
    func testFastingAndTheRemindersFitIOSsLimit() {
        XCTAssertLessThanOrEqual(Limits.fastingAlerts + ReminderPlan.daysAhead + 1, 64)
        let many = info((1...60).map { ("a\($0)", wedNoon.addingTimeInterval(Double($0) * 600)) })
        XCTAssertEqual(FastingPlan.pending(many, now: wedNoon, permission: .allowed).count, Limits.fastingAlerts)
    }

    func testTheStatusLine() {
        let d = info([]).display(at: wedNoon, calendar: cal)
        XCTAssertEqual(FastingPlan.statusLine(scheduled: 2, display: d, permission: .allowed), "fasting 2 alerts · widget fasting · notify allowed")
        XCTAssertEqual(FastingPlan.statusLine(scheduled: 0, display: .empty, permission: .notAsked), "fasting 0 alerts · widget none · notify not asked")
    }

    // MARK: - The widget

    func testWhileFasting() {
        let d = info([]).display(at: wedNoon, calendar: cal)
        XCTAssertEqual(d.state, .fasting)
        XCTAssertEqual(d.title, "Fasting")
        XCTAssertEqual(d.caption, "FASTING")
        XCTAssertEqual(d.endLine, "ends 8:30 PM", "today: the time alone")
        XCTAssertEqual(d.range, at(18, 4, 30)...at(18, 20, 30), "the system's timer text counts down to the end")
        // a 3-day fast on day 2: the day's name with the time
        let long = FastingInfo(now: FastingSpan(start: at(17, 8), end: at(20, 8))).display(at: wedNoon, calendar: cal)
        XCTAssertEqual(long.state, .fasting)
        XCTAssertEqual(long.endLine, "ends Fri 8:00 AM")
        // exactly at the start it's going; exactly at the end it isn't
        let f = FastingInfo(now: FastingSpan(start: wedNoon, end: at(18, 20)))
        XCTAssertEqual(f.display(at: wedNoon, calendar: cal).state, .fasting)
        XCTAssertEqual(f.display(at: at(18, 20), calendar: cal).state, .none)
    }

    func testBetweenFasts() {
        let tonight = FastingInfo(next: FastingSpan(start: at(18, 20), end: at(19, 12))).display(at: wedNoon, calendar: cal)
        XCTAssertEqual(tonight.state, .next)
        XCTAssertEqual(tonight.title, "Next fast")
        XCTAssertEqual(tonight.caption, "NEXT FAST")
        XCTAssertEqual(tonight.startWhen, "8:00 PM")
        XCTAssertEqual(tonight.startLine, "starts 8:00 PM")
        XCTAssertEqual(tonight.startDay, "")
        XCTAssertEqual(tonight.startTime, "8:00 PM")
        XCTAssertEqual(tonight.endLine, "ends Thu 12:00 PM")
        let tomorrow = FastingInfo(next: FastingSpan(start: at(19, 20), end: at(20, 12))).display(at: wedNoon, calendar: cal)
        XCTAssertEqual(tomorrow.startWhen, "Thu 8:00 PM")
        XCTAssertEqual(tomorrow.startDay, "Thu")
        XCTAssertEqual(tomorrow.startTime, "8:00 PM")
        // further than six days: the date, so the day's name is never a week out
        let later = FastingInfo(next: FastingSpan(start: at(30, 20), end: at(30, 23))).display(at: wedNoon, calendar: cal)
        XCTAssertEqual(later.startWhen, "Nov 30, 8:00 PM")
        XCTAssertEqual(later.startDay, "Nov 30")
    }

    func testNothingKnown() {
        let d = Optional<FastingInfo>.none.display(at: wedNoon, calendar: cal)
        XCTAssertEqual(d, .empty)
        XCTAssertEqual(d.state, .none)
        XCTAssertEqual(d.title, "No fast running")
        XCTAssertEqual(d.endLine, "")
        XCTAssertNil(d.range)
        XCTAssertEqual(FastingInfo().display(at: wedNoon, calendar: cal), .empty)
    }

    /// A copy kept from yesterday never claims a fast is running: a `now` that has ended falls to `next`, or nothing. A
    /// scheduled `next` whose start has come is going (a scheduled fast starts by itself), until its own end.
    func testAStaleCopyNeverClaimsAFast() {
        let ended = FastingSpan(start: at(17, 20), end: at(18, 10))
        XCTAssertEqual(FastingInfo(now: ended).display(at: wedNoon, calendar: cal).state, .none)
        let withNext = FastingInfo(now: ended, next: FastingSpan(start: at(18, 20), end: at(19, 12)))
        XCTAssertEqual(withNext.display(at: wedNoon, calendar: cal).state, .next)
        let started = withNext.display(at: at(18, 21), calendar: cal)
        XCTAssertEqual(started.state, .fasting, "the scheduled fast has begun")
        XCTAssertEqual(started.endLine, "ends Thu 12:00 PM")
        XCTAssertEqual(withNext.display(at: at(19, 12), calendar: cal).state, .none, "and once it has ended, nothing")
        // a fast that can't be one (a damaged copy) is never shown
        let odd = FastingInfo(now: FastingSpan(start: at(18, 20), end: at(18, 8)))
        XCTAssertEqual(odd.display(at: wedNoon, calendar: cal), .empty)
        let tooLong = FastingInfo(now: FastingSpan(start: at(17, 0), end: at(17, 0).addingTimeInterval(Limits.longestFast + 1)))
        XCTAssertEqual(tooLong.display(at: wedNoon, calendar: cal), .empty)
    }

    // MARK: - The widget's timeline

    /// Fasting until 8:30 PM, the next one Thursday noon to Friday 4 AM: drawn again at each start and end, and at
    /// each midnight between (where "Thu 12:00 PM" becomes "12:00 PM"); nothing to redraw after the last end.
    func testTheTimelineFlipsWithoutTheApp() {
        let f = FastingInfo(now: FastingSpan(start: at(18, 4, 30), end: at(18, 20, 30)), next: FastingSpan(start: at(19, 12), end: at(20, 4)))
        let plan = FastingPlan.timeline(f, from: wedNoon, calendar: cal)
        XCTAssertEqual(plan.dates, [wedNoon, at(18, 20, 30), at(19, 0), at(19, 12), at(20, 0), at(20, 4)])
        XCTAssertNil(plan.reloadAt, "nothing changes after the last end")
        let shown = plan.dates.map { f.display(at: $0, calendar: cal) }
        XCTAssertEqual(shown.map(\.state), [.fasting, .next, .next, .fasting, .fasting, .none])
        XCTAssertEqual(shown[1].startWhen, "Thu 12:00 PM")
        XCTAssertEqual(shown[2].startWhen, "12:00 PM", "after midnight it's today")
        XCTAssertEqual(shown[3].endLine, "ends Fri 4:00 AM")
        XCTAssertEqual(shown[4].endLine, "ends 4:00 AM")
    }

    func testTheTimelineWithNothingAhead() {
        XCTAssertTrue(FastingPlan.timeline(nil, from: wedNoon, calendar: cal) == ([wedNoon], nil))
        let ended = FastingInfo(now: FastingSpan(start: at(17, 20), end: at(18, 10)))
        XCTAssertTrue(FastingPlan.timeline(ended, from: wedNoon, calendar: cal) == ([wedNoon], nil), "a stale copy: one entry, none")
    }

    /// A next fast weeks away: at most 8 days of entries, then ask again then.
    func testTheTimelineIsBounded() {
        let far = FastingInfo(next: FastingSpan(start: wedNoon.addingTimeInterval(30 * 86_400), end: wedNoon.addingTimeInterval(31 * 86_400)))
        let plan = FastingPlan.timeline(far, from: wedNoon, calendar: cal)
        XCTAssertEqual(plan.reloadAt, wedNoon.addingTimeInterval(Limits.fastingAhead))
        XCTAssertLessThanOrEqual(plan.dates.count, 10)
        XCTAssertTrue(plan.dates.allSatisfy { $0 >= wedNoon && $0 <= wedNoon.addingTimeInterval(Limits.fastingAhead) })
        XCTAssertEqual(plan.dates.first, wedNoon)
        XCTAssertEqual(plan.dates, plan.dates.sorted())
        // a 3-day fast: three midnights, and the end
        let long = FastingInfo(now: FastingSpan(start: at(18, 8), end: at(21, 8)))
        XCTAssertEqual(FastingPlan.timeline(long, from: wedNoon, calendar: cal).dates, [wedNoon, at(19, 0), at(20, 0), at(21, 0), at(21, 8)])
    }

    // MARK: - The copy kept on the phone (SharedStore, for the widget)

    func testTheStoredCopy() throws {
        let f = info([("end:1", at(18, 20, 30))]).received(at: wedNoon)
        let data = try XCTUnwrap(f.encoded())
        XCTAssertEqual(FastingInfo.decodeStored(data), f)
        // a copy with less in it (or from a later build with more) still reads
        XCTAssertEqual(FastingInfo.decodeStored(Data("{}".utf8)), FastingInfo())
        XCTAssertEqual(FastingInfo.decodeStored(Data(#"{"alerts":"odd","later":true}"#.utf8)), FastingInfo())
        XCTAssertNil(FastingInfo.decodeStored(Data("not json".utf8)))
        // a damaged fast is dropped, the rest kept
        var damaged = f
        damaged.next = FastingSpan(start: at(20, 0), end: at(19, 0))
        damaged.alerts.append(FastingAlert(id: "bad id", at: at(19, 0), title: "x", body: ""))
        let back = try XCTUnwrap(FastingInfo.decodeStored(try XCTUnwrap(damaged.encoded())))
        XCTAssertNil(back.next)
        XCTAssertEqual(back.now, f.now)
        XCTAssertEqual(back.alerts.map(\.id), ["end:1"])
        // only the fasts decide whether the widget draws again
        var later = f
        later.alerts = []
        later.receivedAt = at(18, 13)
        XCTAssertTrue(later.sameFasts(as: f))
        later.next = FastingSpan(start: at(19, 20), end: at(20, 12))
        XCTAssertFalse(later.sameFasts(as: f))
        XCTAssertFalse(f.sameFasts(as: nil))
    }

    // MARK: - The bridge and the board

    func testThePageIsToldAndMayAsk() {
        let start = PageStart.script(build: 121)
        XCTAssertTrue(start.contains("app.fasting = true;"))
        XCTAssertTrue(start.range(of: "app.fasting = true;")!.lowerBound < start.range(of: "Object.freeze(app)")!.lowerBound)
        XCTAssertTrue(start.contains("app.walks = true;"), "nothing an older page reads changes")
        XCTAssertEqual(AppRequest.decode(Data(#"{"type":"fastingAlertsAsk"}"#.utf8)), .fastingAlertsAsk)
        XCTAssertEqual(AppRequest.decode(object: ["type": "fastingAlertsAsk"]), .fastingAlertsAsk)
        XCTAssertTrue(AppRequest.isRequest(object: ["type": "fastingAlertsAsk"]), "never an Engine message")
        XCTAssertFalse(AppRequest.isRequest(object: ["type": "fasting"]), "the message itself is a BridgeMessage")
        // the page's own messages are unchanged
        XCTAssertEqual(AppRequest.decode(Data(#"{"type":"openNotificationSettings"}"#.utf8)), .openNotificationSettings)
    }

    /// Fasting says nothing about a workout: it never starts one, never counts as a sign of one, and never stops a walk
    /// from starting or a timer during one. A valid message does prove a bundle works.
    func testFastingIsNeverASignOfAWorkout() {
        let m = BridgeMessage.fasting(info([("a", at(18, 20))]))
        var b = TimerBoard()
        b.apply(m, now: wedNoon)
        XCTAssertEqual(b, TimerBoard())
        XCTAssertNil(b.lastMessageAt)
        b.apply(.workoutStart(title: "Legs A"), now: wedNoon)
        b.apply(m, now: wedNoon.addingTimeInterval(600))
        XCTAssertEqual(b.lastMessageAt, wedNoon, "not a sign of the workout")
        XCTAssertTrue(BundleCheck.healthy(m))
        XCTAssertTrue(WalkRule.acceptsTimer(m, walk: nil))
    }

    // MARK: - The app's wiring (read from its sources, so this runs on Linux too)

    /// The repo's root (Core/Tests/VirtCoreTests/this file).
    var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func source(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }

    func sources(_ folders: [String]) -> [(name: String, text: String)] {
        var out: [(String, String)] = []
        for f in folders {
            let dir = root.appendingPathComponent(f)
            for n in ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() where n.hasSuffix(".swift") {
                if let t = try? String(contentsOf: dir.appendingPathComponent(n), encoding: .utf8) { out.append(("\(f)/\(n)", t)) }
            }
        }
        return out
    }

    /// A function's body, from its declaration to the next line that closes at its own indent.
    func body(of declaration: String, in text: String, indent: String = "    ") -> String? {
        guard let start = text.range(of: declaration) else { return nil }
        let rest = text[start.upperBound...]
        return String(rest[..<(rest.range(of: "\n\(indent)}\n")?.lowerBound ?? rest.endIndex)])
    }

    func testTheNotificationsAreFastingsOwn() throws {
        let hub = try XCTUnwrap(source("App/Fasting.swift"), "the app's sources aren't next to the package")
        // plain alerts with iOS's sound, the page's words, their own category and thread
        for line in ["content.title = p.title", "content.body = p.body", "content.sound = .default",
                     "content.categoryIdentifier = FastingPlan.category", "content.threadIdentifier = FastingPlan.thread",
                     "UNTimeIntervalNotificationTrigger(timeInterval: max(1, p.fireAt.timeIntervalSinceNow), repeats: false)",
                     "FastingPlan.toRemove(pending: pending, keep: plan)", "FastingPlan.pending(info, now: Date(), permission: allowed)"] {
            XCTAssertTrue(hub.contains(line), line)
        }
        // asks iOS only in `ask` (the page's fastingAlertsAsk), and only when it never has
        XCTAssertEqual(hub.components(separatedBy: "requestAuthorization").count - 1, 1)
        let ask = try XCTUnwrap(body(of: "func ask()", in: hub))
        XCTAssertTrue(ask.contains("authorizationStatus == .notDetermined"))
        XCTAssertTrue(ask.contains("requestAuthorization(options: [.alert, .sound])"), "what the reminders' Remind me asks for")
        XCTAssertTrue(ask.contains("PrefsHub.shared.notificationsAsked()"), "the page hears kinetic:prefs")
        // a clear takes pending and delivered, and the widget's copy
        let clear = try XCTUnwrap(body(of: "func clear()", in: hub))
        for line in ["SharedStore.clearFasting()", "removePendingNotificationRequests", "removeDeliveredNotifications",
                     "reloadTimelines(ofKind: FastingPlan.widgetKind)"] {
            XCTAssertTrue(clear.contains(line), line)
        }
        // nothing else in the app asks iOS for notifications but the reminders and this
        for f in sources(["App", "Shared", "Widget"]) where !["App/Reminders.swift", "App/Fasting.swift"].contains(f.name) {
            XCTAssertFalse(f.text.contains("requestAuthorization("), f.name)
        }
        // the category is registered with the others (that call sets them all at once)
        let reminders = try XCTUnwrap(source("App/Reminders.swift"))
        XCTAssertTrue(reminders.contains("setNotificationCategories([cat, timer, fasting])"))
        XCTAssertTrue(reminders.contains("let old = reqs.map(\\.identifier).filter { $0.hasPrefix(ReminderPlan.prefix) }"),
                      "the reminders replace only their own")
    }

    func testTheShellRoutesAndClears() throws {
        let shell = try XCTUnwrap(source("App/ShellController.swift"), "the app's sources aren't next to the package")
        // the bridge: fasting to its own side, never the Engine's
        XCTAssertTrue(shell.contains("if case .fasting(let f) = m { shell.fastingFromPage(f) } else { Engine.shared.receive(m) }"))
        let from = try XCTUnwrap(body(of: "func fastingFromPage(_ f: FastingInfo)", in: shell))
        XCTAssertTrue(from.contains("guard door != nil, !guest, doorsHost == nil else { return }"), "never a guest's")
        // the ask: only from the page's own message, never for a guest
        XCTAssertTrue(shell.contains("case .fastingAlertsAsk:\n            // the person turned fasting notifications on: the one moment fasting may ask iOS (never for a guest)\n            if !guest { FastingHub.shared.ask() }"))
        // a sign-out, a delete or a session that ran out (AccountPlan.Leave.clearsFasting), and a guest
        let leave = try XCTUnwrap(body(of: "func leaveDoor(why: AccountPlan.Leave = .signOut)", in: shell))
        XCTAssertTrue(leave.contains("if why.clearsFasting { FastingHub.shared.clear() }"))
        let guest = try XCTUnwrap(body(of: "private func openGuest()", in: shell))
        XCTAssertTrue(guest.contains("FastingHub.shared.clear()"))
    }

    func testTheWidgetsCopyAndNoLiveActivity() throws {
        let store = try XCTUnwrap(source("Shared/SharedStore.swift"), "the app's sources aren't next to the package")
        XCTAssertTrue(store.contains(#"static let fastingKey = "fasting""#))
        XCTAssertTrue(store.contains(#"static let todayKey = "today""#), "today's item is as it was: the build before reads it")
        XCTAssertTrue(store.contains("add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly"),
                      "after first unlock, this phone only")
        let locked = try XCTUnwrap(source("App/LockedRead.swift"))
        XCTAssertTrue(locked.contains("service: SharedStore.service, account: SharedStore.fastingKey, group: SharedStore.group"))
        let bundle = try XCTUnwrap(source("Widget/TimerLiveActivity.swift"))
        XCTAssertTrue(bundle.contains("        FastingWidget()\n"))
        let widget = try XCTUnwrap(source("Widget/FastingWidget.swift"))
        XCTAssertTrue(widget.contains("StaticConfiguration(kind: FastingPlan.widgetKind"))
        XCTAssertTrue(widget.contains(".dynamicTypeSize(...DynamicTypeSize.xxLarge)"), "capped as the other widgets are")
        // never a Live Activity for fasting (iOS ends those after 8 hours)
        for name in ["App/Fasting.swift", "Widget/FastingWidget.swift", "Shared/FastingViews.swift"] {
            let text = try XCTUnwrap(source(name), name)
            for word in ["ActivityConfiguration", "ActivityAttributes", "Activity.request", "Activity<"] {
                XCTAssertFalse(text.contains(word), "\(name): \(word)")
            }
        }
    }
}
