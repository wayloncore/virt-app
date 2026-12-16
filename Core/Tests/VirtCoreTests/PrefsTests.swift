import XCTest
@testable import VirtCore

/// Virt's settings through the bridge (the You tab): the object the page sees, the event, the page's requests, who may
/// send them, and what sign out and Delete account do. Plus `today`'s optional `screen`.
final class PrefsTests: XCTestCase {
    func json(_ s: String) -> Data { s.data(using: .utf8)! }

    let standard = AppPrefs(sounds: true, soundStyle: .chime, reminders: true, reminderLine: "6:00 PM on Mon, Tue and Thu",
                            notifications: true)

    // MARK: - The object

    func testThePrefsObject() {
        XCTAssertEqual(standard.json,
                       #"{"sounds":true,"soundStyle":"chime","reminders":true,"reminderLine":"6:00 PM on Mon, Tue and Thu","notifications":"on","soundStyles":"# + SoundStyle.listJSON + "}",
                       "before iOS has been read, notificationsAsked is left out (the page says nothing)")
        let off = AppPrefs(sounds: false, soundStyle: .classic, reminders: false, reminderLine: "6:00 PM every day",
                           notifications: false)
        XCTAssertEqual(off.json,
                       #"{"sounds":false,"soundStyle":"classic","reminders":false,"reminderLine":"","notifications":"off","soundStyles":"# + SoundStyle.listJSON + "}",
                       "the line is empty while reminders are off")
        // it's real JSON, with exactly the contract's keys and value types
        let o = try! JSONSerialization.jsonObject(with: json(standard.json)) as! [String: Any]
        XCTAssertEqual(Set(o.keys), ["sounds", "soundStyle", "reminders", "reminderLine", "notifications", "soundStyles"])
        XCTAssertEqual(o["sounds"] as? Bool, true)
        var read = standard
        read.notificationsAsked = true
        XCTAssertEqual(read.json, #"{"sounds":true,"soundStyle":"chime","reminders":true,"reminderLine":"6:00 PM on Mon, Tue and Thu","notifications":"on","soundStyles":"# + SoundStyle.listJSON + #","notificationsAsked":true}"#,
                       "once iOS has been read: last")
        // no lock since Nov 28: no lockAfter, which the website reads as "this app has no lock" (no Lock and privacy row)
        XCTAssertNil(o["lockAfter"])
        XCTAssertFalse(standard.json.contains("lockAfter"))
        XCTAssertFalse(standard.eventScript.contains("lockAfter"), "nor in the kinetic:prefs event")
        let ids = SoundStyle.allCases.map(\.rawValue)
        for old in ["chime", "digital", "classic"] { XCTAssertTrue(ids.contains(old), "stored values from before still read: \(old)") }
        // the full list, in display order, with names and groups
        let list = o["soundStyles"] as! [[String: String]]
        XCTAssertEqual(list.map { $0["id"]! }, ids)
        XCTAssertEqual(list.map { Set($0.keys) }, Array(repeating: ["id", "name", "group"], count: ids.count))
        XCTAssertEqual(list[0], ["id": "chime", "name": "Chime", "group": ""])
        XCTAssertNil(list.first { $0["id"] == "buzzer-horn" }, "the tone styles are gone (Nov 27)")
    }

    /// Dec 16 (fasting, H1): `notificationsAsked` is false only while iOS has never asked on this phone, so the page can
    /// offer a "Turn on" that asks; `notifications` keeps its meaning (off only when iOS has them off; a state a later iOS
    /// adds reads on, as it always has). Until iOS has been read this launch, the field is left out.
    func testTheNeverAskedState() throws {
        for (p, on, asked) in [(NotificationPermission.notAsked, true, false), (.denied, false, true), (.allowed, true, true),
                               (.other, true, true)] {
            XCTAssertEqual(p.pageSaysOn, on, p.rawValue)
            XCTAssertEqual(p.asked, asked, p.rawValue)
            var prefs = standard
            prefs.notifications = p.pageSaysOn
            prefs.notificationsAsked = p.asked
            let o = try XCTUnwrap(try JSONSerialization.jsonObject(with: json(prefs.json)) as? [String: Any])
            XCTAssertEqual(o["notifications"] as? String, on ? "on" : "off", p.rawValue)
            XCTAssertEqual(o["notificationsAsked"] as? Bool, asked, p.rawValue)
            XCTAssertTrue(prefs.eventScript.contains(#""notificationsAsked":\#(asked)"#), "in every kinetic:prefs event after the read")
            XCTAssertTrue(PageStart.script(build: 121, prefs: prefs).contains(#""notificationsAsked":\#(asked)"#), "and the next load's start")
        }
        XCTAssertEqual(FastingPlan.pending(FastingInfo(alerts: [FastingAlert(id: "a", at: Date().addingTimeInterval(600), title: "x", body: "")]),
                                           now: Date(), permission: .other), [], "only allowed schedules")
        // not read yet: left out of the start script and of any event, so a "Turn on" never flashes after an update
        XCTAssertNil(standard.notificationsAsked)
        XCTAssertFalse(PageStart.script(build: 121, prefs: standard).contains("notificationsAsked"))
        XCTAssertFalse(standard.eventScript.contains("notificationsAsked"))
        // the read itself is a change (the page is told, and the next load's start script carries it)
        var never = standard
        never.notificationsAsked = false
        XCTAssertNotEqual(never, standard)
    }

    func testTheLineCanNeverBreakOutOfItsQuotes() {
        var p = standard
        p.reminderLine = "a\"b\\c\nd</script><b>\u{2028}e\u{0}"
        let o = try! JSONSerialization.jsonObject(with: json(p.json)) as! [String: Any]
        XCTAssertEqual(o["reminderLine"] as? String, p.reminderLine, "the same text comes back out")
        XCTAssertFalse(p.json.contains("</script>"))
        XCTAssertFalse(p.json.contains("\u{2028}"))
        XCTAssertFalse(p.json.contains("\n"))
        XCTAssertEqual(AppPrefs.quote("6:00 PM on Mon"), "\"6:00 PM on Mon\"")
    }

    func testTheEventAndThePageStart() {
        let e = standard.eventScript
        XCTAssertTrue(e.contains("new CustomEvent('kinetic:prefs', { detail: p })"))
        XCTAssertTrue(e.contains("const p = \(standard.json);"))
        XCTAssertTrue(e.contains("Object.assign(k.prefs, p)"), "kineticApp.prefs is brought up to date in place")

        let start = PageStart.script(build: 90, prefs: standard)
        XCTAssertTrue(start.contains("app.prefs = \(standard.json);"))
        XCTAssertTrue(start.contains("window.kineticApp = Object.freeze(app)"))
        XCTAssertTrue(start.range(of: "app.prefs =")!.lowerBound < start.range(of: "Object.freeze(app)")!.lowerBound,
                      "prefs are on the object before it's frozen")
        XCTAssertFalse(start.contains("Object.freeze(app.prefs)"), "the prefs object itself can be updated by the event")
        XCTAssertTrue(start.contains("app: 'virt', version: 2, sounds: ['lead-in', 'zero', 'set', 'finish'], settings: true, build: 90"),
                      "nothing an older page reads changes")
        XCTAssertFalse(PageStart.script(build: 90).contains("prefs"), "without prefs, exactly as before")
    }

    func testTheRemindersLine() {
        XCTAssertEqual(ReminderLine.short(TodayInfo(trainingDays: [1, 2, 4], usualTime: "18:00")), "6:00 PM on Mon, Tue and Thu")
        XCTAssertEqual(ReminderLine.short(TodayInfo(trainingDays: [0, 1, 2, 3, 4, 5, 6], usualTime: "07:05")), "7:05 AM every day")
        XCTAssertEqual(ReminderLine.short(TodayInfo(trainingDays: [3], usualTime: "12:30")), "12:30 PM on Wed")
        XCTAssertEqual(ReminderLine.short(TodayInfo(trainingDays: [1, 3])), "", "no time yet")
        XCTAssertEqual(ReminderLine.short(TodayInfo(usualTime: "18:00")), "", "no days yet")
        XCTAssertEqual(ReminderLine.short(TodayInfo(trainingDays: [9], usualTime: "18:00")), "", "no real days")
        XCTAssertEqual(ReminderLine.short(nil), "")
    }

    /// "Any days" (`trainingDays: []`, Dec 4): no day reminders, only the streak's morning nudge, said plainly.
    func testTheRemindersLineWithAnyDays() {
        let any = TodayInfo(trainingDays: [], usualTime: "18:00", streak: 4)
        XCTAssertEqual(ReminderLine.streakTime, "9:00 AM")
        XCTAssertEqual(ReminderLine.short(any), "Any days · 9:00 AM nudge when your streak needs it")
        XCTAssertEqual(ReminderLine.short(TodayInfo(trainingDays: [])), "Any days · 9:00 AM nudge when your streak needs it",
                       "no usual time needed: the nudge has its own")
        XCTAssertLessThanOrEqual(ReminderLine.short(any).count, Limits.text, "the page keeps 120 characters")
        XCTAssertEqual(ReminderLine.long(any),
                       "Any days, so no day reminders. With this on, one nudge at 9:00 AM on a day your streak needs a workout.")
        for line in [ReminderLine.short(any), ReminderLine.long(any), ReminderLine.toggleTitle(any), ReminderLine.askTitle(any)] {
            XCTAssertFalse(line.contains("Mon") || line.contains("training days") || line.contains("Training-day"),
                           "nothing implies days were picked: \(line)")
        }
        XCTAssertEqual(ReminderLine.toggleTitle(any), "Streak reminder")
        XCTAssertEqual(ReminderLine.askTitle(any), "A nudge to keep your streak?")
        // set days read as before
        let set = TodayInfo(trainingDays: [1, 3, 5], usualTime: "18:30")
        XCTAssertEqual(ReminderLine.long(set),
                       "One nudge at 6:30 PM on Mon, Wed and Fri, with the day's workout. It's skipped once you've trained, and Move it pushes it an hour.")
        XCTAssertEqual(ReminderLine.long(nil),
                       "One nudge on your training days, at your usual time once Virt knows it, with the day's workout. It's skipped once you've trained, and Move it pushes it an hour.")
        XCTAssertEqual(ReminderLine.toggleTitle(set), "Training-day reminders")
        XCTAssertEqual(ReminderLine.askTitle(nil), "A nudge on training days?")
    }

    func testWhenTheFirstRemindersAskComes() {
        XCTAssertFalse(ReminderLine.readyToAsk(nil))
        XCTAssertTrue(ReminderLine.readyToAsk(TodayInfo(trainingDays: [1, 3], usualTime: "18:00")), "set days and a time")
        XCTAssertFalse(ReminderLine.readyToAsk(TodayInfo(trainingDays: [1, 3])), "set days, no time yet")
        XCTAssertFalse(ReminderLine.readyToAsk(TodayInfo(usualTime: "18:00")), "an older page that didn't say its days")
        XCTAssertTrue(ReminderLine.readyToAsk(TodayInfo(trainingDays: [], streak: 0)), "any days: the streak's nudge, no time needed")
        XCTAssertFalse(ReminderLine.readyToAsk(TodayInfo(trainingDays: [], usualTime: "18:00")),
                       "any days from a page that doesn't keep the streak: nothing to offer")
    }

    // MARK: - The page's requests

    func testThePagesRequests() {
        XCTAssertEqual(AppRequest.decode(json(#"{"type":"pref","key":"sounds","value":false}"#)), .setSounds(false))
        XCTAssertEqual(AppRequest.decode(json(#"{"type":"pref","key":"sounds","value":true}"#)), .setSounds(true))
        XCTAssertEqual(AppRequest.decode(json(#"{"type":"pref","key":"soundStyle","value":"digital"}"#)), .setSoundStyle(.digital))
        for s in SoundStyle.allCases {
            XCTAssertEqual(AppRequest.decode(json(#"{"type":"pref","key":"soundStyle","value":""# + s.rawValue + #""}"#)),
                           .setSoundStyle(s), "any id in soundStyles: \(s.rawValue)")
        }
        XCTAssertEqual(AppRequest.decode(json(#"{"type":"pref","key":"reminders","value":true}"#)), .setReminders(true))
        XCTAssertEqual(AppRequest.decode(json(#"{"type":"openNotificationSettings"}"#)), .openNotificationSettings)
        XCTAssertEqual(AppRequest.decode(json(#"{"type":"deleteAccount"}"#)), .deleteAccount)
        XCTAssertEqual(AppRequest.decode(json(#"{"type":"signOut","extra":1}"#)), .signOut, "more fields still read")
        XCTAssertEqual(AppRequest.decode(json(#"{"type":"fastingAlertsAsk"}"#)), .fastingAlertsAsk, "fasting's one ask (Dec 15)")
        XCTAssertEqual(AppRequest.decode(object: ["type": "pref", "key": "sounds", "value": false]), .setSounds(false),
                       "as WebKit hands it over")
    }

    func testUnknownKeysAndOutOfRangeValuesAreIgnored() {
        let ignored = [
            #"{"type":"pref","key":"volume","value":true}"#,
            #"{"type":"pref","key":"lockAfter","value":"5m"}"#,
            #"{"type":"pref","key":"lockAfter","value":"Never"}"#,
            #"{"type":"pref","key":"lockAfter","value":15}"#,
            #"{"type":"pref","key":"soundStyle","value":"loud"}"#,
            #"{"type":"pref","key":"sounds","value":"false"}"#,
            #"{"type":"pref","key":"sounds","value":0}"#,
            #"{"type":"pref","key":"sounds","value":null}"#,
            #"{"type":"pref","key":"reminders"}"#,
            #"{"type":"pref","value":true}"#,
            #"{"type":"pref","key":["sounds"],"value":true}"#,
            #"{"type":"pref","key":"sounds","value":{"on":true}}"#,
            #"{"type":"settings"}"#,
            #"{"type":"timer.start","id":"x"}"#,
            #"{"key":"sounds","value":true}"#,
            #"[1,2]"#,
            #"nope"#,
        ]
        for m in ignored { XCTAssertNil(AppRequest.decode(json(m)), m) }
        XCTAssertNil(AppRequest.decode(object: "pref"))
        XCTAssertTrue(AppRequest.isRequest(object: ["type": "pref", "key": "nope"]), "a bad pref is still a pref: never an Engine message")
        XCTAssertTrue(AppRequest.isRequest(object: ["type": "signOut"]))
        XCTAssertFalse(AppRequest.isRequest(object: ["type": "settings"]), "the sheet's own message stays as it was")
        XCTAssertFalse(AppRequest.isRequest(object: ["type": "today"]))
        XCTAssertFalse(AppRequest.isRequest(object: "signOut"))
    }

    /// An older page (before the website's no-lock change) can still post Lock after. Virt has no lock: every value is
    /// ignored quietly, and it's still a pref, so it never reaches the Engine either.
    func testAnOlderPagesLockAfterIsIgnored() {
        for v in ["now", "15m", "1h", "never"] {
            let m = #"{"type":"pref","key":"lockAfter","value":""# + v + #""}"#
            XCTAssertNil(AppRequest.decode(json(m)), m)
            XCTAssertNil(AppRequest.decode(object: ["type": "pref", "key": "lockAfter", "value": v]), "as WebKit hands it over: \(v)")
            XCTAssertTrue(AppRequest.isRequest(object: ["type": "pref", "key": "lockAfter", "value": v]), "never an Engine message")
        }
    }

    func testOnlyTrainingsOwnMainFrameMayAsk() {
        XCTAssertTrue(AppRequest.allowed(isMainFrame: true, scheme: "https", host: "app.virtstrength.com", bundled: false))
        XCTAssertFalse(AppRequest.allowed(isMainFrame: true, scheme: "https", host: "train.time2play.live", bundled: false), "not the old address")
        XCTAssertTrue(AppRequest.allowed(isMainFrame: true, scheme: "https", host: "studio.tyleralocke.com", bundled: false))
        XCTAssertTrue(AppRequest.allowed(isMainFrame: true, scheme: "virt-app", host: "train", bundled: true))
        XCTAssertFalse(AppRequest.allowed(isMainFrame: true, scheme: "virt-app", host: "train", bundled: false), "the bundle's origin only in bundled mode")
        XCTAssertFalse(AppRequest.allowed(isMainFrame: false, scheme: "https", host: "app.virtstrength.com", bundled: false), "never an embedded frame")
        XCTAssertFalse(AppRequest.allowed(isMainFrame: false, scheme: "https", host: "studio.tyleralocke.com", bundled: false))
        XCTAssertFalse(AppRequest.allowed(isMainFrame: true, scheme: "http", host: "studio.tyleralocke.com", bundled: false))
        XCTAssertFalse(AppRequest.allowed(isMainFrame: true, scheme: "https", host: "tyleralocke.com", bundled: false))
        XCTAssertFalse(AppRequest.allowed(isMainFrame: true, scheme: "https", host: "www.youtube.com", bundled: true))
        XCTAssertFalse(AppRequest.allowed(isMainFrame: true, scheme: "https", host: "studio.tyleralocke.com.evil.example", bundled: false))
    }

    /// Ask once (Dec 5): the page has already confirmed, so the page's sign out and Delete account act with no second
    /// alert from Virt. A workout still comes first, and the doors that can't do it still ignore it.
    func testSignOutAndDeleteFromThePageAskOnce() {
        let d = AccountAsk.decide
        XCTAssertEqual(d(.signOut, .friend, false, false, false), .signOutNow, "the page asked: no second alert")
        XCTAssertEqual(d(.signOut, .tyler, false, false, false), .signOutNow)
        XCTAssertEqual(d(.signOut, .friend, true, false, false), .signOutNow, "Tyler's own Training with Apple: Sign out")
        XCTAssertEqual(d(.signOut, .friend, false, false, true), .finishFirst, "waits during a workout")
        XCTAssertEqual(d(.signOut, .friend, false, true, false), .ignore, "never for a guest")
        XCTAssertEqual(d(.signOut, nil, false, false, false), .ignore, "no one signed in")

        XCTAssertEqual(d(.deleteAccount, .friend, false, false, false), .deleteNow, "the page asked: Apple's sheet next, no second alert")
        XCTAssertEqual(d(.deleteAccount, .friend, false, false, true), .finishFirst)
        XCTAssertEqual(d(.deleteAccount, .friend, false, true, false), .ignore, "never for a guest")
        XCTAssertEqual(d(.deleteAccount, .friend, true, false, false), .ignore, "not Tyler's own account: the sheet doesn't offer it")
        XCTAssertEqual(d(.deleteAccount, .tyler, false, false, false), .ignore, "not on the studio's door: the sheet doesn't offer it")
        XCTAssertEqual(d(.deleteAccount, nil, false, false, false), .ignore)

        XCTAssertEqual(d(.setSounds(true), .friend, false, false, false), .ignore, "settings aren't account asks")
        XCTAssertEqual(AccountAsk.finishFirstLine, "Finish the workout first, then you can sign out.")
        for r: AppRequest in [.signOut, .deleteAccount] {
            for door: Door? in [.friend, .tyler, nil] {
                for owner in [false, true] {
                    for guest in [false, true] {
                        for mid in [false, true] {
                            let a = d(r, door, owner, guest, mid)
                            XCTAssertTrue(a != .deleteNow || (door == .friend && !owner && !guest && !mid),
                                          "Delete starts only for a friend's own account, out of a workout")
                            XCTAssertTrue(!mid || a == .finishFirst || a == .ignore, "never mid-workout")
                        }
                    }
                }
            }
        }
    }

    // MARK: - today's screen

    func testTodaysScreen() {
        guard case .today(let w)? = BridgeMessage.decode(json(#"{"type":"today","title":"Legs A","live":true,"screen":"workout"}"#)) else {
            return XCTFail("today")
        }
        XCTAssertEqual(w.workoutScreen, .workout)
        guard case .today(let o)? = BridgeMessage.decode(json(#"{"type":"today","screen":"other"}"#)) else { return XCTFail("today") }
        XCTAssertEqual(o.workoutScreen, .other)
        guard case .today(let n)? = BridgeMessage.decode(json(#"{"type":"today","title":"Legs A"}"#)) else { return XCTFail("today") }
        XCTAssertNil(n.workoutScreen, "an older page doesn't say")
        guard case .today(let odd)? = BridgeMessage.decode(json(#"{"type":"today","title":"Legs A","screen":"settings"}"#)),
              case .today(let bad)? = BridgeMessage.decode(json(#"{"type":"today","title":"Legs A","screen":3}"#)) else { return XCTFail("today") }
        XCTAssertNil(odd.workoutScreen, "a screen this Virt doesn't know")
        XCTAssertNil(bad.workoutScreen)
        XCTAssertEqual(bad.title, "Legs A", "a wrong type is skipped, not the message")

        var a = w; a.screen = "other"
        XCTAssertTrue(a.samePlan(as: w), "moving between screens isn't a new plan for the widgets")

        // saved with the field, read back; and a copy saved by an older Virt reads
        XCTAssertEqual(TodayInfo.decodeStored(w.encoded()!), w)
        XCTAssertNil(TodayInfo.decodeStored(json(#"{"title":"Legs A"}"#))?.screen)
    }
}
