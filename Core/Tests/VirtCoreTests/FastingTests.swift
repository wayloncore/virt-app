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

    /// An example with every field (Dec 16: `later`, the scheduled fasts after `next`): an intermittent week as the page
    /// sends it. A `later` entry that isn't a fast is dropped, not the whole message.
    func testReadsAnExampleWithEveryField() {
        let json = #"""
        {"type":"fasting",
         "now":\#(span(at(18, 4, 30), at(18, 20, 30))),
         "next":\#(span(at(19, 4, 30), at(19, 20, 30))),
         "later":[\#(span(at(20, 4, 30), at(20, 20, 30))),{"start":\#(ms(at(21, 9))),"end":\#(ms(at(21, 8)))},"odd",{"start":"x","end":1},
                  \#(span(at(21, 4, 30), at(21, 20, 30)))],
         "alerts":[{"id":"end:1","at":\#(ms(at(18, 20, 30))),"title":"Fast complete","body":"Eat well."},
                   {"id":"start:2","at":\#(ms(at(19, 4, 30))),"title":"Fast started","body":""}],
         "sentBy":"a newer page"}
        """#
        XCTAssertEqual(read(json), .fasting(FastingInfo(
            now: FastingSpan(start: at(18, 4, 30), end: at(18, 20, 30)),
            next: FastingSpan(start: at(19, 4, 30), end: at(19, 20, 30)),
            alerts: [FastingAlert(id: "end:1", at: at(18, 20, 30), title: "Fast complete", body: "Eat well."),
                     FastingAlert(id: "start:2", at: at(19, 4, 30), title: "Fast started", body: "")],
            later: [FastingSpan(start: at(20, 4, 30), end: at(20, 20, 30)), FastingSpan(start: at(21, 4, 30), end: at(21, 20, 30))])))
    }

    /// `later`: optional (missing, null or not a list reads as none), the first 14 as listed, and an entry that isn't a
    /// fast (no moment, the end not after the start, over 73 hours, not an object) dropped on its own. A number out of
    /// range in it still makes the whole message invalid, as anywhere else.
    func testLaterCapsAndBadEntries() throws {
        let base = #"{"type":"fasting","now":null,"next":null,"alerts":[]"#
        for none in ["", #","later":null"#, #","later":"soon""#, #","later":{"start":1,"end":2}"#, #","later":[]"#] {
            XCTAssertEqual(fasting(base + none + "}")?.later, [], none)
        }
        let day: TimeInterval = 86_400
        let twenty = (0..<20).map { span(wedNoon.addingTimeInterval(Double($0) * day / 2), wedNoon.addingTimeInterval(Double($0) * day / 2 + 3600)) }
        let capped = try XCTUnwrap(fasting(base + #","later":[\#(twenty.joined(separator: ","))]}"#))
        XCTAssertEqual(capped.later.count, Limits.laterFasts)
        XCTAssertEqual(Limits.laterFasts, 14)
        XCTAssertEqual(capped.later.last?.start, wedNoon.addingTimeInterval(13 * day / 2), "the first 14 as listed")
        let s0 = ms(wedNoon)
        let bad = [#"{"start":\#(s0)}"#, #"{"end":\#(s0)}"#, #"{"start":\#(s0),"end":\#(s0)}"#, #"{"start":\#(s0 + 1),"end":\#(s0)}"#,
                   #"{"start":\#(s0),"end":\#(s0 + Int(Limits.longestFast * 1000) + 1)}"#, #"{"start":"8 PM","end":\#(s0)}"#,
                   #"[\#(s0),\#(s0 + 1000)]"#, "true", "null"]
        let ok = span(at(19, 20), at(20, 12))
        let mixed = try XCTUnwrap(fasting(base + #","later":[\#(bad.joined(separator: ",")),\#(ok)]}"#), "bad entries never sink the message")
        XCTAssertEqual(mixed.later, [FastingSpan(start: at(19, 20), end: at(20, 12))])
        XCTAssertNil(fasting(base + #","later":[{"start":1e300,"end":1}]}"#), "a number out of range: the whole message, as anywhere")
        XCTAssertNil(fasting(base + #","later":[{"start":-1,"end":5}]}"#))
        // the kept copy: older copies have none; a damaged entry is dropped; the cap holds
        XCTAssertEqual(FastingInfo.decodeStored(Data(#"{"alerts":[]}"#.utf8))?.later, [])
        var kept = FastingInfo(later: Array(repeating: FastingSpan(start: at(20, 4), end: at(20, 20)), count: 20)
                               + [FastingSpan(start: at(21, 0), end: at(20, 0))])
        kept = try XCTUnwrap(FastingInfo.decodeStored(try XCTUnwrap(kept.encoded())))
        XCTAssertEqual(kept.later.count, Limits.laterFasts)
        XCTAssertTrue(kept.later.allSatisfy(\.usable))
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

    func scheduled(_ id: String, _ d: Date?) -> FastingPlan.Scheduled { FastingPlan.Scheduled(identifier: id, fireAt: d) }

    /// Each message replaces every pending fasting notification, in order: first the ones not on the list go, then each
    /// one on it is added again in the page's order (the same identifier replaces in place). The reminders and anything
    /// else are never touched.
    func testTheReplacementInOrder() {
        let f = info([("a", at(18, 20)), ("d", wedNoon.addingTimeInterval(0.5)), ("e", at(19, 8))])
        let pending = [scheduled("virt.fasting.a", at(18, 20)), scheduled("virt.fasting.b", at(18, 22)),
                       scheduled("virt.fasting.c", wedNoon.addingTimeInterval(1.5)), scheduled("virt.fasting.old", nil),
                       scheduled("virt.reminder.2026-11-18", at(18, 18)), scheduled("virt.reminder.streak.2026-11-19", nil),
                       scheduled("virt.timer.rest:1", nil), scheduled("other", nil)]
        let r = FastingPlan.replacement(f, pending: pending, now: wedNoon, permission: .allowed, signedIn: true)
        XCTAssertEqual(r.remove, ["virt.fasting.b", "virt.fasting.old"],
                       "not on the list: gone; c is due within 2 s (about to show), so it stays; the reminders are never touched")
        XCTAssertEqual(r.add.map(\.identifier), ["virt.fasting.a", "virt.fasting.e"], "the page's order; d is due within a second: not added")
        // an empty list clears them all (but one about to show)
        let none = FastingPlan.replacement(FastingInfo(), pending: pending, now: wedNoon, permission: .allowed, signedIn: true)
        XCTAssertEqual(none.remove, ["virt.fasting.a", "virt.fasting.b", "virt.fasting.old"])
        XCTAssertEqual(none.add, [])
        XCTAssertEqual(FastingPlan.all(pending.map(\.identifier)), ["virt.fasting.a", "virt.fasting.b", "virt.fasting.c", "virt.fasting.old"],
                       "a sign-out takes only fasting's, all of them")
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

    /// Never clamped up to a second: an alert due within a second isn't scheduled (a clamp would show one that just came
    /// due a second time); one due later gets exactly its wait.
    func testTheClamp() {
        XCTAssertNil(FastingPlan.wait(until: wedNoon.addingTimeInterval(1), now: wedNoon))
        XCTAssertNil(FastingPlan.wait(until: wedNoon.addingTimeInterval(0.2), now: wedNoon))
        XCTAssertNil(FastingPlan.wait(until: wedNoon.addingTimeInterval(-5), now: wedNoon))
        XCTAssertEqual(FastingPlan.wait(until: wedNoon.addingTimeInterval(1.5), now: wedNoon), 1.5)
        XCTAssertEqual(FastingPlan.wait(until: at(18, 20), now: wedNoon), 8 * 3600)
        let soon = info([("x", wedNoon.addingTimeInterval(0.9))])
        XCTAssertEqual(FastingPlan.pending(soon, now: wedNoon, permission: .allowed), [])
        // it came due while the list was being replaced: still pending, it stays and shows once
        let r = FastingPlan.replacement(soon, pending: [scheduled("virt.fasting.x", wedNoon.addingTimeInterval(0.9))], now: wedNoon,
                                        permission: .allowed, signedIn: true)
        XCTAssertEqual(r, FastingPlan.Replacement(remove: [], add: []))
        XCTAssertEqual(FastingPlan.tooSoon, 1)
        XCTAssertEqual(FastingPlan.aboutToShow, 2)
    }

    /// With no one signed in (signed out, a guest, or a list the page didn't send since this launch), nothing is added
    /// and every fasting notification goes (but one about to show).
    func testApplyingWithNoOneSignedIn() {
        let f = info([("a", at(18, 20))])
        let pending = [scheduled("virt.fasting.a", at(18, 20)), scheduled("virt.reminder.2026-11-18", at(18, 18))]
        let r = FastingPlan.replacement(f, pending: pending, now: wedNoon, permission: .allowed, signedIn: false)
        XCTAssertEqual(r, FastingPlan.Replacement(remove: ["virt.fasting.a"], add: []))
        XCTAssertTrue(FastingPlan.reapplies(door: .friend, guest: false, sentThisLaunch: true))
        XCTAssertTrue(FastingPlan.reapplies(door: .tyler, guest: false, sentThisLaunch: true))
        XCTAssertFalse(FastingPlan.reapplies(door: nil, guest: false, sentThisLaunch: true), "signed out")
        XCTAssertFalse(FastingPlan.reapplies(door: .friend, guest: true, sentThisLaunch: true), "a guest")
        XCTAssertFalse(FastingPlan.reapplies(door: .friend, guest: false, sentThisLaunch: false), "a copy kept by an earlier launch")
    }

    /// Leftovers (L1). 121, then 120 (whose sign-out leaves fasting's notifications and the widget's copy), then 121 again:
    /// nobody signed in means the launch clean-up takes them; someone else signed in on 120 means the kept copy was never
    /// sent by their page this launch, so it's never put back (their page's own list replaces whatever is pending). A
    /// reinstall mid-fast (no door saved; the keychain copy outlives the app) is cleaned up too, so the widget never shows
    /// that fast while signed out. Never before the phone's first unlock.
    func testLeftoversNeverComeBack() {
        XCTAssertTrue(AccountPlan.clearsLeftoversAtLaunch(savedDoor: Door.none, protectedDataAvailable: true), "120 signed out")
        XCTAssertTrue(AccountPlan.clearsLeftoversAtLaunch(savedDoor: nil, protectedDataAvailable: true), "a reinstall")
        XCTAssertFalse(AccountPlan.clearsLeftoversAtLaunch(savedDoor: nil, protectedDataAvailable: false), "before the first unlock")
        XCTAssertFalse(AccountPlan.clearsLeftoversAtLaunch(savedDoor: Door.friend.rawValue, protectedDataAvailable: true))
        XCTAssertFalse(FastingPlan.reapplies(door: .friend, guest: false, sentThisLaunch: false), "someone else on 120: never brought back")
        let theirs = info([("a", at(18, 20))])
        XCTAssertEqual(FastingPlan.replacement(theirs, pending: [scheduled("virt.fasting.a", at(18, 20))], now: wedNoon,
                                               permission: .allowed, signedIn: false).add, [])
        // the shell's clean-up with no door saved clears fasting too (read from the app's source)
        if let shell = source("App/ShellController.swift") {
            let leftovers = body(of: "private func clearLeftoversIfSignedOut()", in: shell) ?? ""
            XCTAssertTrue(leftovers.contains("guard AccountPlan.clearsLeftoversAtLaunch("))
            XCTAssertTrue(leftovers.contains("FastingHub.shared.clear()"))
        }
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
        XCTAssertEqual(plan.reloadAt, at(19, 0), "a fresh timeline by the next midnight, always")
        let shown = plan.dates.map { f.display(at: $0, calendar: cal) }
        XCTAssertEqual(shown.map(\.state), [.fasting, .next, .next, .fasting, .fasting, .none])
        XCTAssertEqual(shown[1].startWhen, "Thu 12:00 PM")
        XCTAssertEqual(shown[2].startWhen, "12:00 PM", "after midnight it's today")
        XCTAssertEqual(shown[3].endLine, "ends Fri 4:00 AM")
        XCTAssertEqual(shown[4].endLine, "ends 4:00 AM")
    }

    func testTheTimelineWithNothingAhead() {
        XCTAssertTrue(FastingPlan.timeline(nil, from: wedNoon, calendar: cal) == ([wedNoon], at(19, 0)), "never 'no more': midnight")
        let ended = FastingInfo(now: FastingSpan(start: at(17, 20), end: at(18, 10)))
        XCTAssertTrue(FastingPlan.timeline(ended, from: wedNoon, calendar: cal) == ([wedNoon], at(19, 0)), "a stale copy: one entry, none")
    }

    /// A next fast weeks away: at most 8 days of entries, and a fresh timeline by the next midnight.
    func testTheTimelineIsBounded() {
        let far = FastingInfo(next: FastingSpan(start: wedNoon.addingTimeInterval(30 * 86_400), end: wedNoon.addingTimeInterval(31 * 86_400)))
        let plan = FastingPlan.timeline(far, from: wedNoon, calendar: cal)
        XCTAssertEqual(plan.reloadAt, at(19, 0))
        XCTAssertLessThanOrEqual(plan.dates.count, 10)
        XCTAssertTrue(plan.dates.allSatisfy { $0 >= wedNoon && $0 <= wedNoon.addingTimeInterval(Limits.fastingAhead) })
        XCTAssertEqual(plan.dates.first, wedNoon)
        XCTAssertEqual(plan.dates, plan.dates.sorted())
        // a 3-day fast: three midnights, and the end
        let long = FastingInfo(now: FastingSpan(start: at(18, 8), end: at(21, 8)))
        XCTAssertEqual(FastingPlan.timeline(long, from: wedNoon, calendar: cal).dates, [wedNoon, at(19, 0), at(20, 0), at(21, 0), at(21, 8)])
    }

    /// An intermittent schedule (16:8, 4:30 AM to 8:30 PM) days ahead in `later`: the widget stays right with Virt closed:
    /// "Fasting" during each fast, "Next fast <time>" between, an entry at every start and end, and nothing after the last.
    func testTheWidgetWalksLater() {
        func fast(_ d: Int) -> FastingSpan { FastingSpan(start: at(d, 4, 30), end: at(d, 20, 30)) }
        let f = FastingInfo(now: fast(18), next: fast(19), later: [fast(20), fast(21), fast(22)])
        XCTAssertEqual(f.fasts, [fast(18), fast(19), fast(20), fast(21), fast(22)])
        XCTAssertEqual(f.display(at: wedNoon, calendar: cal).endLine, "ends 8:30 PM")
        let between = f.display(at: at(20, 21), calendar: cal)
        XCTAssertEqual(between.state, .next, "Friday evening, after a fast from later")
        XCTAssertEqual(between.startWhen, "Sat 4:30 AM")
        let saturday = f.display(at: at(21, 10), calendar: cal)
        XCTAssertEqual(saturday.state, .fasting)
        XCTAssertEqual(saturday.range, fast(21).start...fast(21).end)
        XCTAssertEqual(f.display(at: at(22, 20, 30), calendar: cal), .empty, "after the last known fast: nothing")
        let plan = FastingPlan.timeline(f, from: wedNoon, calendar: cal)
        for d in 19...22 {
            XCTAssertTrue(plan.dates.contains(fast(d).start) && plan.dates.contains(fast(d).end), "an entry at every start and end: \(d)")
            XCTAssertTrue(plan.dates.contains(at(d, 0)), "and each midnight: \(d)")
        }
        XCTAssertTrue(plan.dates.contains(fast(18).end))
        XCTAssertEqual(plan.dates.last, fast(22).end)
        XCTAssertEqual(plan.reloadAt, at(19, 0))
        // the fasts the page lists out of order still show the soonest next
        let shuffled = FastingInfo(next: fast(21), later: [fast(19), fast(20)])
        XCTAssertEqual(shuffled.display(at: wedNoon, calendar: cal).startWhen, "Thu 4:30 AM")
        // a change in later alone redraws the widget
        XCTAssertFalse(FastingInfo(now: fast(18), next: fast(19)).sameFasts(as: f))
    }

    /// Before the phone's first unlock the copy can't be read: the widget shows nothing known and asks again in 15
    /// minutes, never "no more".
    func testTheWidgetWithAnUnreadableStore() {
        let plan = FastingPlan.timeline(nil, from: wedNoon, calendar: cal, readable: false)
        XCTAssertEqual(plan.dates, [wedNoon])
        XCTAssertEqual(plan.reloadAt, wedNoon.addingTimeInterval(15 * 60))
        XCTAssertEqual(FastingPlan.unreadableRetry, 15 * 60)
        XCTAssertEqual(Optional<FastingInfo>.none.display(at: wedNoon, calendar: cal), .empty)
        // readable but nothing kept: midnight, as with anything else
        XCTAssertEqual(FastingPlan.timeline(nil, from: wedNoon, calendar: cal, readable: true).reloadAt, at(19, 0))
    }

    /// When the widget draws again: by the next local midnight whatever it shows (and sooner at each change), and
    /// whenever the app asks (at launch, coming forward, a clock or time-zone change, new fasts, a clear).
    func testWhenTheWidgetRedraws() throws {
        let cases: [FastingInfo?] = [nil, info([]), FastingInfo(next: FastingSpan(start: at(25, 8), end: at(25, 20))),
                                     FastingInfo(now: FastingSpan(start: at(17, 8), end: at(20, 8)))]
        for f in cases {
            for now in [wedNoon, at(18, 23, 59), at(19, 0)] {
                let next = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
                XCTAssertEqual(FastingPlan.timeline(f, from: now, calendar: cal).reloadAt, next)
            }
        }
        let hub = try XCTUnwrap(source("App/Fasting.swift"), "the app's sources aren't next to the package")
        XCTAssertTrue(hub.contains("private func redrawWidget() { WidgetCenter.shared.reloadTimelines(ofKind: FastingPlan.widgetKind) }"))
        for fn in ["func launched()", "func cameForward()", "func clear()"] {
            XCTAssertTrue(try XCTUnwrap(body(of: fn, in: hub), fn).contains("redrawWidget()"), fn)
        }
        XCTAssertTrue(try XCTUnwrap(body(of: "func receive(_ f: FastingInfo)", in: hub)).contains("if redraw { redrawWidget() }"))
        XCTAssertTrue(hub.contains("[UIApplication.significantTimeChangeNotification, .NSSystemTimeZoneDidChange]"))
        XCTAssertTrue(hub.contains("func timeChanged() { redrawWidget() }"))
        let widget = try XCTUnwrap(source("Widget/FastingWidget.swift"))
        XCTAssertTrue(widget.contains("FastingPlan.entries(read.info, from: now, readable: read.readable)"))
        XCTAssertTrue(widget.contains("FastingPlan.shown(read.info, at: $0, readable: read.readable)"), "unreadable: claims nothing")
        XCTAssertTrue(widget.contains("policy: .after(plan.reloadAt)"))
        XCTAssertFalse(widget.contains(".never"), "never 'no more'")
        let store = try XCTUnwrap(source("Shared/SharedStore.swift"))
        XCTAssertTrue(store.contains("return (nil, status == errSecItemNotFound)"), "only 'no item' counts as known nothing")
    }

    /// Across the clock change (New York, Sunday Nov 1 2026, 2:00 AM back to 1:00 AM): a fast from Saturday 8 PM to
    /// Monday 8 AM is 37 hours; its midnights are 25 hours apart; the words follow the local clock.
    func testTheTimelineAcrossTheClockChange() throws {
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        func local(_ m: Int, _ d: Int, _ h: Int) -> Date { ny.date(from: DateComponents(year: 2026, month: m, day: d, hour: h))! }
        let start = local(10, 31, 20), end = local(11, 2, 8), now = local(10, 31, 12)
        XCTAssertEqual(end.timeIntervalSince(start), 37 * 3600, "an hour longer than the clock says")
        let f = FastingInfo(next: FastingSpan(start: start, end: end))
        let plan = FastingPlan.timeline(f, from: now, calendar: ny)
        XCTAssertEqual(plan.dates, [now, start, local(11, 1, 0), local(11, 2, 0), end])
        XCTAssertEqual(local(11, 2, 0).timeIntervalSince(local(11, 1, 0)), 25 * 3600)
        XCTAssertEqual(plan.reloadAt, local(11, 1, 0))
        XCTAssertEqual(f.display(at: now, calendar: ny).startWhen, "8:00 PM")
        XCTAssertEqual(f.display(at: local(11, 1, 0), calendar: ny).endLine, "ends Mon 8:00 AM")
        XCTAssertEqual(f.display(at: local(11, 2, 0), calendar: ny).endLine, "ends 8:00 AM")
        XCTAssertEqual(f.display(at: local(11, 1, 0), calendar: ny).state, .fasting)
    }

    // MARK: - The time left carries its units (Tyler's rule for the fasting dial, Dec 16)

    /// The small circle's words: the largest units that change at most hourly, minutes in the last hour. Never a clock.
    func testTheCirclesTimeLeft() {
        let h: TimeInterval = 3600
        XCTAssertEqual(FastingPlan.circleLeft(6 * h + 29 * 60 + 9), ["6 hr"])
        XCTAssertEqual(FastingPlan.circleLeft(41 * h + 59 * 60 + 9), ["1 day", "17 hr"], "a 3-day fast on day 2")
        XCTAssertEqual(FastingPlan.circleLeft(48 * h), ["2 days"])
        XCTAssertEqual(FastingPlan.circleLeft(50 * h + 30 * 60), ["2 days", "2 hr"])
        XCTAssertEqual(FastingPlan.circleLeft(72 * h), ["3 days"])
        XCTAssertEqual(FastingPlan.circleLeft(h), ["1 hr"])
        XCTAssertEqual(FastingPlan.circleLeft(h - 1), ["59 min"])
        XCTAssertEqual(FastingPlan.circleLeft(6 * 60 + 9), ["6 min"], "the last minutes")
        XCTAssertEqual(FastingPlan.circleLeft(59), ["<1 min"])
        for odd in [0, -5, .nan, .infinity] as [TimeInterval] { XCTAssertEqual(FastingPlan.circleLeft(odd), ["<1 min"], "\(odd)") }
        for t in stride(from: 0.0, through: 73 * h, by: 97) {
            XCTAssertFalse(FastingPlan.circleLeft(t).joined().contains(":"), "never a bare clock: \(t)")
        }
        // what the widget shows carries them while fasting, and nothing otherwise
        XCTAssertEqual(info([]).display(at: wedNoon, calendar: cal).circle, ["8 hr"], "fasting until 8:30 PM, at noon")
        XCTAssertEqual(info([]).display(at: at(18, 20), calendar: cal).circle, ["29 min"],
                       "exactly 30 minutes left: the words from this moment on (29 min and some seconds)")
        XCTAssertEqual(info([]).display(at: at(18, 19, 59), calendar: cal).circle, ["30 min"])
        XCTAssertEqual(FastingInfo(next: FastingSpan(start: at(18, 20), end: at(19, 12))).display(at: wedNoon, calendar: cal).circle, [])
    }

    /// The circle's words change on the timeline by themselves: at each whole hour left, and each minute in the last
    /// hour, only during the fast and no later than the timeline's refresh.
    func testTheCircleChangesOnTheTimeline() {
        let f = FastingSpan(start: at(18, 4, 30), end: at(18, 20, 30))
        let moments = FastingPlan.circleMoments(f, after: wedNoon, through: at(19, 0))
        XCTAssertEqual(moments.filter { $0 < at(18, 19, 30) }.sorted(),
                       [at(18, 12, 30), at(18, 13, 30), at(18, 14, 30), at(18, 15, 30), at(18, 16, 30), at(18, 17, 30), at(18, 18, 30)],
                       "each whole hour left")
        XCTAssertEqual(moments.filter { $0 >= at(18, 19, 30) }.count, 60, "the last hour: 19:30, then each minute to 20:29")
        XCTAssertTrue(moments.allSatisfy { $0 > wedNoon && $0 <= at(19, 0) && $0 >= f.start && $0 < f.end })
        // a second before each moment and at it, the widget's words differ: each entry shows the new value
        let fi = FastingInfo(now: f)
        for m in moments {
            XCTAssertNotEqual(fi.display(at: m.addingTimeInterval(-1), calendar: cal).circle, fi.display(at: m, calendar: cal).circle, "\(m)")
        }
        XCTAssertEqual(fi.display(at: at(18, 19, 30), calendar: cal).circle, ["59 min"], "an hour left: minutes from here")
        XCTAssertEqual(fi.display(at: at(18, 18, 30), calendar: cal).circle, ["1 hr"])
        XCTAssertEqual(FastingPlan.circleMoments(f, after: wedNoon, through: at(18, 15)).count, 3, "never past the refresh")
        XCTAssertEqual(FastingPlan.circleMoments(FastingSpan(start: at(18, 20), end: at(18, 8)), after: wedNoon, through: at(19, 0)), [])
        // the widget's entries: the timeline's moments and the circle's, sorted, capped, refreshed by midnight
        let plan = FastingPlan.entries(info([]), from: wedNoon, calendar: cal)
        XCTAssertEqual(plan.reloadAt, at(19, 0))
        XCTAssertEqual(plan.dates.first, wedNoon)
        XCTAssertEqual(plan.dates, plan.dates.sorted())
        XCTAssertTrue(Set(FastingPlan.timeline(info([]), from: wedNoon, calendar: cal).dates).isSubset(of: Set(plan.dates)))
        XCTAssertTrue(Set(moments).isSubset(of: Set(plan.dates)))
        XCTAssertLessThanOrEqual(plan.dates.count, FastingPlan.maxEntries)
        // a 3-day fast on day 2: hourly until noon the day after (12 hours past the midnight refresh; the refresh does the
        // rest)
        let long = FastingPlan.entries(FastingInfo(now: FastingSpan(start: at(17, 8), end: at(20, 8))), from: wedNoon, calendar: cal)
        XCTAssertEqual(long.reloadAt, at(19, 0))
        XCTAssertEqual(long.dates.count, 27, "now, each whole hour left 1 PM through noon Thursday (24, midnight among them), Friday's midnight, the end")
        XCTAssertTrue(long.dates.contains(at(18, 13)) && long.dates.contains(at(19, 12)) && !long.dates.contains(at(19, 13)))
    }

    /// If iOS runs the midnight refresh late, the circle still has its words through the morning (Dec 16 review): an
    /// 8 PM to noon fast, its timeline built at 9 PM, has an entry at every whole hour left until noon and each minute of
    /// the last hour, so with no refresh at all the word in effect at 7 AM is the word for 7 AM.
    func testTheCircleLastsThroughTheMorningWithoutARefresh() {
        let f = FastingInfo(now: FastingSpan(start: at(18, 20), end: at(19, 12)))
        let plan = FastingPlan.entries(f, from: at(18, 21), calendar: cal)
        XCTAssertEqual(plan.reloadAt, at(19, 0), "the refresh is still asked for at midnight")
        for h in [22, 23] { XCTAssertTrue(plan.dates.contains(at(18, h)), "\(h):00") }
        for h in 0...11 { XCTAssertTrue(plan.dates.contains(at(19, h)), "\(h):00, every whole hour left through the morning") }
        XCTAssertEqual(plan.dates.filter { $0 > at(19, 11) && $0 < at(19, 12) }.count, 59, "each minute of the last hour")
        XCTAssertEqual(plan.dates.last, at(19, 12), "the end")
        // with no refresh, the entry in effect (the last one at or before the moment) says what a fresh reading would
        func inEffect(_ t: Date) -> FastingDisplay {
            f.display(at: plan.dates.last { $0 <= t } ?? plan.dates[0], calendar: cal)
        }
        for t in [at(18, 23, 30), at(19, 2, 10), at(19, 6, 59), at(19, 7), at(19, 7, 30), at(19, 9, 45), at(19, 11, 30)] {
            XCTAssertEqual(inEffect(t).circle, f.display(at: t, calendar: cal).circle, "\(t)")
        }
        XCTAssertEqual(inEffect(at(19, 6, 59)).circle, ["5 hr"], "6:59 AM, 5 hr 1 min left")
        XCTAssertEqual(inEffect(at(19, 7)).circle, ["4 hr"], "7 AM, 5 hours left: the words from this moment on")
        XCTAssertEqual(inEffect(at(19, 7, 30)).circle, ["4 hr"], "7:30 AM, 4 hr 30 min left")
        XCTAssertEqual(inEffect(at(19, 11, 30)).circle, ["29 min"])
        // built only to the midnight refresh, the morning would have kept midnight's word
        XCTAssertEqual(f.display(at: at(19, 0), calendar: cal).circle, ["11 hr"])
    }

    /// When the 240 cap applies (six one-hour fasts, each with a minute-by-minute last hour), every start, end and
    /// midnight entry is kept first, then the circle's, soonest first.
    func testTheCapKeepsTheTimelinesOwnMomentsFirst() {
        func fast(_ h: Int, _ m: Int) -> FastingSpan { FastingSpan(start: at(18, h, m), end: at(18, h + 1, m)) }
        let f = FastingInfo(next: fast(12, 30), later: [fast(14, 0), fast(15, 30), fast(17, 0), fast(18, 30), fast(20, 0)])
        let base = FastingPlan.timeline(f, from: wedNoon, calendar: cal)
        let plan = FastingPlan.entries(f, from: wedNoon, calendar: cal)
        XCTAssertEqual(plan.dates.count, FastingPlan.maxEntries)
        XCTAssertEqual(base.dates.count, 13, "now, six starts and six ends")
        XCTAssertTrue(Set(base.dates).isSubset(of: Set(plan.dates)), "every start, end and midnight kept")
        XCTAssertTrue(plan.dates.contains(at(18, 21)), "the last fast's end, past where the circle's were cut")
        XCTAssertEqual(plan.dates, plan.dates.sorted())
        XCTAssertEqual(plan.reloadAt, base.reloadAt)
        // the circle's, soonest first: the fourth fast's last hour is cut partway, the fifth's and sixth's are gone
        XCTAssertTrue(plan.dates.contains(at(18, 17, 50)))
        XCTAssertFalse(plan.dates.contains(at(18, 17, 51)))
        XCTAssertFalse(plan.dates.contains(at(18, 19, 0)))
        XCTAssertFalse(plan.dates.contains(at(18, 20, 30)))
    }

    /// Before the phone's first unlock: a neutral state that claims nothing, never "No fast running".
    func testTheUnreadableStateClaimsNothing() {
        let d = FastingPlan.shown(info([]), at: wedNoon, readable: false, calendar: cal)
        XCTAssertEqual(d, .unreadable)
        XCTAssertEqual(d.state, .unknown)
        XCTAssertEqual(d.title, "", "no words")
        XCTAssertEqual(d.caption, "FASTING")
        XCTAssertNotEqual(d.title, FastingDisplay.empty.title)
        XCTAssertEqual(FastingPlan.shown(info([]), at: wedNoon, readable: true, calendar: cal).state, .fasting)
        let plan = FastingPlan.entries(info([]), from: wedNoon, calendar: cal, readable: false)
        XCTAssertEqual(plan.dates, [wedNoon])
        XCTAssertEqual(plan.reloadAt, wedNoon.addingTimeInterval(FastingPlan.unreadableRetry))
    }

    /// The views read from the source: the time left is the system's relative text (it writes its units and counts by
    /// itself), never a bare clock; the next start's day is its own line; the unreadable state has no words.
    func testTheViewsShowUnits() throws {
        let views = try XCTUnwrap(source("Shared/FastingViews.swift"), "the app's sources aren't next to the package")
        XCTAssertTrue(views.contains("Text(end, style: .relative)"))
        XCTAssertFalse(views.contains("Text(timerInterval:"), "no bare clock")
        XCTAssertFalse(views.contains("style: .timer"), "no bare clock")
        XCTAssertTrue(views.contains("ForEach(Array(d.circle.enumerated())"), "the circle's words")
        XCTAssertTrue(views.contains("Text(d.startDay)"), "the day above the time in the small widget")
        XCTAssertTrue(views.contains("case .unknown:"))
        let widget = try XCTUnwrap(source("Widget/FastingWidget.swift"))
        XCTAssertFalse(widget.contains(".display(at:"), "never the copy's own reading when it couldn't be read: shown(...)")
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
                     "guard let wait = FastingPlan.wait(until: p.fireAt, now: Date()) else { continue }",
                     "UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)",
                     "content.userInfo = [FastingPlan.userInfoKey: p.fireAt.timeIntervalSince1970]",
                     "FastingPlan.replacement(info, pending: scheduledNow, now: Date(), permission: allowed, signedIn: mayApply)",
                     "FastingPlan.reapplies(door: doors?.door, guest: doors?.isGuest ?? true, sentThisLaunch: sentThisLaunch)"] {
            XCTAssertTrue(hub.contains(line), line)
        }
        // asks iOS only in `ask` (the page's fastingAlertsAsk), and only when it never has
        XCTAssertEqual(hub.components(separatedBy: "requestAuthorization").count - 1, 1)
        let ask = try XCTUnwrap(body(of: "func ask()", in: hub))
        XCTAssertTrue(ask.contains("authorizationStatus == .notDetermined"))
        XCTAssertTrue(ask.contains("requestAuthorization(options: [.alert, .sound])"), "what the reminders' Remind me asks for")
        XCTAssertTrue(ask.contains("await PrefsHub.shared.answerFastingAsk()"), "the page's answer: kinetic:prefs")
        XCTAssertTrue(ask.range(of: "requestAuthorization")!.lowerBound < ask.range(of: "answerFastingAsk")!.lowerBound
                      && ask.range(of: "answerFastingAsk")!.lowerBound < ask.range(of: "applyNow")!.lowerBound,
                      "after iOS's question has closed, before the list goes in place")
        // coming forward puts the list back only for someone signed in (mayApply)
        let forward = try XCTUnwrap(body(of: "func cameForward()", in: hub))
        XCTAssertTrue(forward.contains("guard mayApply else { return after { await self.readPhone() } }"))
        // a clear takes pending and delivered, and the widget's copy
        let clear = try XCTUnwrap(body(of: "func clear()", in: hub))
        for line in ["SharedStore.clearFasting()", "removePendingNotificationRequests", "removeDeliveredNotifications",
                     "redrawWidget()"] {
            XCTAssertTrue(clear.contains(line), line)
        }
        // nothing else in the app asks iOS for notifications but the reminders, this, and Friends' push on the page's own
        // pushAsk (Dec 18, 2026; PushTests checks that one)
        for f in sources(["App", "Shared", "Widget"]) where !["App/Reminders.swift", "App/Fasting.swift", "App/Push.swift"].contains(f.name) {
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
