#if DEBUG
import SwiftUI
import VirtCore

/// The test build's widget gallery (`-uitest-widgets`): the widgets' own views at their real iPhone sizes, so the Mac
/// run can screenshot them (a UI test can't place a widget on the Home Screen). Sizes are Apple's for a 6.1-6.3 inch
/// iPhone: small 158 × 158, medium 338 × 158, Lock Screen circular 76 × 76, rectangular 172 × 76.
struct WidgetGallery: View {
    enum Page: String, CaseIterable {
        case home = "Home", lock = "Lock", standBy = "StandBy", activity = "Activity", anyDays = "Any days",
             dayOld = "Day old", fasting = "Fasting"
    }
    @State private var page = Page.home

    let now = Date()

    func info(_ change: (inout TodayInfo) -> Void = { _ in }) -> TodayInfo {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let wd = Calendar.current.component(.weekday, from: now) - 1
        var t = TodayInfo(date: f.string(from: now), title: "Legs A", kind: "workout", done: false, minutes: 45, weekDone: 2,
                          weekPlanned: 4, streakWeeks: 3, trainingDays: [wd, (wd + 2) % 7, (wd + 4) % 7, (wd + 5) % 7],
                          usualTime: "18:30", receivedAt: now)
        change(&t)
        return t
    }
    var workout: TodayStatus { info().status(now: now) }
    var done: TodayStatus { info { $0.done = true; $0.weekDone = 3 }.status(now: now) }
    var rest: TodayStatus { info { $0.kind = "rest"; $0.title = "Rest day"; $0.minutes = nil }.status(now: now) }
    var empty: TodayStatus { Optional<TodayInfo>.none.status(now: now) }

    // "Any days" (Dec 4, `trainingDays: []`): four a week on whichever days suit. On fixed dates, so the cases are
    // the same whatever day the run is on: the page's message on Wednesday, Nov 18 2026, read that day, the next
    // day (Virt not opened since) and the next Monday (a new week).
    func anyDaysInfo(_ change: (inout TodayInfo) -> Void = { _ in }) -> TodayInfo {
        var t = TodayInfo(date: "2026-11-18", title: "Legs A", kind: "workout", done: false, minutes: 45, weekDone: 2,
                          weekPlanned: 4, streakWeeks: 3, trainingDays: [], usualTime: "18:30")
        change(&t)
        return t
    }
    func nov(_ day: Int, _ hour: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour)) ?? now
    }
    var anyFresh: TodayStatus { anyDaysInfo().status(now: nov(18, 12)) }
    var anyDone: TodayStatus { anyDaysInfo { $0.done = true; $0.weekDone = 3 }.status(now: nov(18, 20)) }
    var anyLater: TodayStatus { anyDaysInfo().status(now: nov(19, 9)) }
    var anyLaterNoStreak: TodayStatus { anyDaysInfo { $0.streakWeeks = 0 }.status(now: nov(19, 9)) }
    var anyNewWeek: TodayStatus { anyDaysInfo { $0.streakWeeks = 1 }.status(now: nov(23, 8)) }

    // "Day old, set days" (Dec 6, C8): Mon, Wed and Fri, the page's message on Wednesday, Nov 18, read Thursday (a
    // calendar rest day), Friday (a calendar training day) and the next Monday (a new week). Never "Rest day" or
    // "Training day" by the calendar: "Training", the week and the streak.
    func setDaysInfo(_ change: (inout TodayInfo) -> Void = { _ in }) -> TodayInfo {
        var t = TodayInfo(date: "2026-11-18", title: "Legs A", kind: "workout", done: false, minutes: 45, weekDone: 1,
                          weekPlanned: 3, streakWeeks: 3, trainingDays: [1, 3, 5], usualTime: "18:30")
        change(&t)
        return t
    }
    var oldThu: TodayStatus { setDaysInfo().status(now: nov(19, 9)) }
    var oldFri: TodayStatus { setDaysInfo().status(now: nov(20, 9)) }
    var oldFriNoStreak: TodayStatus { setDaysInfo { $0.streakWeeks = 0 }.status(now: nov(20, 9)) }
    var oldNewWeek: TodayStatus { setDaysInfo { $0.done = true; $0.weekDone = 3 }.status(now: nov(23, 8)) }

    // Fasting (Dec 15): the widget's six cases. The fasts going are set from the real clock, since the system's timer
    // text counts them; the ones ahead are on fixed dates (the page's message read on Wednesday, Nov 18 2026 at noon),
    // so their words are the same whatever day the run is on.
    func fast(startedAgo: TimeInterval, hours: Double) -> FastingDisplay {
        let start = now.addingTimeInterval(-startedAgo)
        return FastingInfo(now: FastingSpan(start: start, end: start.addingTimeInterval(hours * 3600))).display(at: now)
    }
    func nextFast(day: Int, hour: Int) -> FastingDisplay {
        let start = nov(day, hour)
        return FastingInfo(next: FastingSpan(start: start, end: start.addingTimeInterval(16 * 3600))).display(at: nov(18, 12))
    }
    /// 16 hours, 6.5 left.
    var hoursLeft: FastingDisplay { fast(startedAgo: 9.5 * 3600, hours: 16) }
    /// 16 hours, 7 minutes left.
    var lastMinutes: FastingDisplay { fast(startedAgo: 16 * 3600 - 7 * 60, hours: 16) }
    /// 72 hours, 30 in.
    var dayTwo: FastingDisplay { fast(startedAgo: 30 * 3600, hours: 72) }
    var laterToday: FastingDisplay { nextFast(day: 18, hour: 20) }
    var tomorrow: FastingDisplay { nextFast(day: 19, hour: 20) }
    var noFast: FastingDisplay { Optional<FastingInfo>.none.display(at: now) }

    var body: some View {
        VStack(spacing: 10) {
            Picker("Page", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0).accessibilityIdentifier("gallery-\($0.rawValue)") }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            ScrollView {
                switch page {
                case .home: home
                case .lock: lock
                case .standBy: standBy
                case .activity: activity
                case .anyDays: anyDaysPage
                case .dayOld: dayOldPage
                case .fasting: fastingPage
                }
            }
        }
        .padding(.top, 8)
        .background(LinearGradient(colors: [Color(red: 0.16, green: 0.2, blue: 0.3), Color(red: 0.32, green: 0.22, blue: 0.3)],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    func homeTile<V: View>(_ v: V, w: CGFloat, h: CGFloat = 158, _ name: String) -> some View {
        VStack(spacing: 4) {
            v.padding(16).frame(width: w, height: h).background(Color.virtPage)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            Text(name).font(.caption2).foregroundStyle(.white.opacity(0.7))
        }
    }

    var home: some View {
        VStack(spacing: 14) {
            HStack(spacing: 20) {
                homeTile(TodaySmall(s: workout), w: 158, "Small: workout to do")
                homeTile(TodaySmall(s: done), w: 158, "Small: done")
            }
            HStack(spacing: 20) {
                homeTile(TodaySmall(s: rest), w: 158, "Small: rest day")
                homeTile(TodaySmall(s: empty), w: 158, "Small: before any data")
            }
            homeTile(TodayMedium(s: workout), w: 338, "Medium: workout to do")
            homeTile(TodayMedium(s: done), w: 338, "Medium: done")
        }
        .padding(.vertical, 8)
    }

    func lockTile<V: View>(_ v: V, w: CGFloat, h: CGFloat, _ name: String) -> some View {
        VStack(spacing: 4) {
            v.frame(width: w, height: h).foregroundStyle(.white)
            Text(name).font(.caption2).foregroundStyle(.white.opacity(0.7))
        }
    }

    var circleBack: AnyView { AnyView(Circle().fill(.white.opacity(0.18))) }

    var lock: some View {
        VStack(spacing: 16) {
            Text("9:41").font(.system(size: 88, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.9))
            HStack(spacing: 14) {
                lockTile(WeekCircular(s: workout), w: 76, h: 76, "Week")
                lockTile(NextCircular(s: workout, background: circleBack), w: 76, h: 76, "Next: today")
                lockTile(NextCircular(s: done, background: circleBack), w: 76, h: 76, "Next: later")
            }
            HStack(spacing: 12) {
                lockTile(NextRectangular(s: workout), w: 172, h: 76, "Next workout: today")
                lockTile(NextRectangular(s: done), w: 172, h: 76, "Next workout: done today")
            }
            HStack(spacing: 12) {
                lockTile(WeekRectangular(s: workout), w: 172, h: 76, "This week")
                lockTile(NextRectangular(s: empty), w: 172, h: 76, "Before any data")
            }
            lockTile(TodayInline(s: workout).font(.system(size: 17, weight: .semibold)), w: 300, h: 26, "Inline")
        }
        .padding(.vertical, 8)
    }

    /// "Any days": no set days, so never "Rest day" or "0 of 0"; a day-old message shows "Training" and the week.
    var anyDaysPage: some View {
        VStack(spacing: 14) {
            HStack(spacing: 20) {
                homeTile(TodaySmall(s: anyFresh), w: 158, "Small: any days, today")
                homeTile(TodaySmall(s: anyLater), w: 158, "Small: any days, next day")
            }
            homeTile(TodayMedium(s: anyLater), w: 338, "Medium: any days, next day")
            homeTile(TodayMedium(s: anyNewWeek), w: 338, "Medium: any days, a new week")
            HStack(spacing: 14) {
                lockTile(WeekCircular(s: anyNewWeek), w: 76, h: 76, "Week: new week")
                lockTile(NextCircular(s: anyLater, background: circleBack), w: 76, h: 76, "Next: next day")
                lockTile(NextCircular(s: anyDone, background: circleBack), w: 76, h: 76, "Next: done")
            }
            HStack(spacing: 12) {
                lockTile(NextRectangular(s: anyLater), w: 172, h: 76, "Next workout: next day")
                lockTile(WeekRectangular(s: anyLaterNoStreak), w: 172, h: 76, "This week: no streak")
            }
            HStack(spacing: 12) {
                lockTile(NextRectangular(s: anyDone), w: 172, h: 76, "Next workout: done today")
                lockTile(WeekRectangular(s: anyNewWeek), w: 172, h: 76, "This week: a new week")
            }
            lockTile(TodayInline(s: anyLater).font(.system(size: 17, weight: .semibold)), w: 300, h: 26, "Inline: next day")
        }
        .padding(.vertical, 8)
    }

    /// "Day old, set days": a message from another day never says "Rest day" or "Training day" by the calendar.
    var dayOldPage: some View {
        VStack(spacing: 14) {
            HStack(spacing: 20) {
                homeTile(TodaySmall(s: oldThu), w: 158, "Small: day old, a calendar rest day")
                homeTile(TodaySmall(s: oldFri), w: 158, "Small: day old, a calendar training day")
            }
            homeTile(TodayMedium(s: oldThu), w: 338, "Medium: day old, a calendar rest day")
            homeTile(TodayMedium(s: oldNewWeek), w: 338, "Medium: day old, a new week")
            HStack(spacing: 14) {
                lockTile(WeekCircular(s: oldNewWeek), w: 76, h: 76, "Week: new week")
                lockTile(NextCircular(s: oldThu, background: circleBack), w: 76, h: 76, "Next: rest by calendar")
                lockTile(NextCircular(s: oldFri, background: circleBack), w: 76, h: 76, "Next: set day")
            }
            HStack(spacing: 12) {
                lockTile(NextRectangular(s: oldThu), w: 172, h: 76, "Next workout: rest by calendar")
                lockTile(NextRectangular(s: oldFriNoStreak), w: 172, h: 76, "Next workout: set day, no streak")
            }
            HStack(spacing: 12) {
                lockTile(WeekRectangular(s: oldThu), w: 172, h: 76, "This week: day old")
                lockTile(WeekRectangular(s: oldNewWeek), w: 172, h: 76, "This week: a new week")
            }
            lockTile(TodayInline(s: oldThu).font(.system(size: 17, weight: .semibold)), w: 300, h: 26, "Inline: rest by calendar")
            lockTile(TodayInline(s: oldFri).font(.system(size: 17, weight: .semibold)), w: 300, h: 26, "Inline: set day")
        }
        .padding(.vertical, 8)
    }

    /// Fasting (Dec 15): each case at every size, the time left with its units (Dec 16). Never a Live Activity (iOS ends
    /// those after 8 hours).
    var fastingPage: some View {
        VStack(spacing: 18) {
            fastingRow(hoursLeft, "Fasting, hours left")
            fastingRow(lastMinutes, "Fasting, the last minutes")
            fastingRow(dayTwo, "A 3-day fast on day 2")
            fastingRow(laterToday, "Next fast later today")
            fastingRow(tomorrow, "Next fast tomorrow")
            fastingRow(noFast, "Nothing known")
            fastingRow(.unreadable, "Before the first unlock")
        }
        .padding(.vertical, 8)
    }

    func fastingRow(_ d: FastingDisplay, _ name: String) -> some View {
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 14) {
                homeTile(FastingSmall(d: d), w: 158, "Small: \(name)")
                VStack(spacing: 6) {
                    lockTile(FastingRectangular(d: d), w: 172, h: 76, "Rectangular")
                    lockTile(FastingCircular(d: d, background: circleBack), w: 76, h: 76, "Circular")
                }
            }
            lockTile(FastingInline(d: d).font(.system(size: 17, weight: .semibold)), w: 300, h: 26, "Inline: \(name)")
        }
    }

    /// StandBy shows widgets with no background, scaled up on the charging phone turned sideways; the Live Activity
    /// is its Lock Screen view, scaled up and dimmed at night.
    var standBy: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                lockTile(TodaySmall(s: workout, standBy: true).padding(16), w: 170, h: 170, "StandBy small")
                lockTile(TodaySmall(s: done, standBy: true).padding(16), w: 170, h: 170, "StandBy small: done")
            }
            .background(Color.black)
            let d = TimerDisplay(id: "rest:1", kind: .rest, label: "Rest", next: "set 2 of Squat", endsAt: now.addingTimeInterval(83),
                                 progressFrom: now.addingTimeInterval(-7))
            lockTile(LockScreenTimer(title: "Legs A", d: d).background(Color.virtPage)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)), w: 370, h: 168, "Live Activity, Lock Screen")
            lockTile(LockScreenTimer(title: "Legs A", d: d).environment(\.isLuminanceReduced, true).background(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)), w: 370, h: 130, "Live Activity, StandBy at night (dimmed)")
        }
        .padding(.vertical, 8)
    }

    /// The Live Activity's Lock Screen view with Log set (#573): resting with the next set under the clock, between
    /// sets (the next set and Log set), and just after logging the last set of an exercise.
    var activity: some View {
        let press = NextSet(exercise: "Chest press machine", set: 3, of: 4, weight: 105, reps: 10,
                            label: "Chest press machine · set 3 of 4 · 105 × 10", rest: 90)
        var resting = TimerDisplay(id: "rest:1", kind: .rest, label: "Rest", next: "set 3 of Chest press machine",
                                   endsAt: now.addingTimeInterval(64), progressFrom: now.addingTimeInterval(-26))
        resting.nextSet = press.label; resting.logButton = "Log set 3"
        resting.setExercise = press.exercise; resting.setDetail = press.detail
        var between = TimerDisplay(id: "set:x:3", kind: .other, label: press.exercise, next: "")
        between.nextSet = press.label; between.logButton = "Log set 3"; between.betweenSets = true
        between.setExercise = press.exercise; between.setDetail = press.detail
        var logged = between
        logged.logButton = nil; logged.setDetail = "Logged · set 4 of 4 · 105 × 10"
        func tile(_ d: TimerDisplay, _ name: String, w: CGFloat = 370) -> some View {
            lockTile(LockScreenTimer(title: "Upper A", d: d).background(Color.virtPage)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)), w: w, h: 160, name)
        }
        var paused = resting
        paused.paused = true; paused.endsAt = nil; paused.remaining = 64; paused.fraction = 0.3
        paused.setDetail = "set 10 of 12 · 102.5 × 12"; paused.nextSet = "Chest press machine · set 10 of 12 · 102.5 × 12"
        // a rest before a different exercise (Nov 28, RestWords): "Next exercise", the next exercise's name over it
        let row = NextSet(exercise: "Seated row machine", set: 1, of: 3, weight: 90, reps: 12,
                          label: "Seated row machine · set 1 of 3 · 90 × 12", rest: 90)
        var nextUp = TimerDisplay(id: "rest:2", kind: .rest, label: RestWords.nextExercise, next: row.exercise,
                                  endsAt: now.addingTimeInterval(84), progressFrom: now.addingTimeInterval(-6))
        nextUp.nextSet = row.label; nextUp.logButton = "Log set 1"
        nextUp.setExercise = row.exercise; nextUp.setDetail = row.detail
        return VStack(spacing: 14) {
            Group {
                tile(resting, "Resting: the next set under the clock")
                tile(nextUp, "Resting before the next exercise")
                tile(between, "Between sets: the next set and Log set")
                tile(logged, "Logged the last set, waiting for the page")
                // the smallest iPhone (iPhone SE, 375 points wide): the card is about 343 wide there
                tile(resting, "Resting, iPhone SE width", w: 343)
                tile(nextUp, "Before the next exercise, iPhone SE width", w: 343)
                tile(paused, "Paused, a long set, iPhone SE width", w: 343)
            }
            lockTile(islandBottom(resting), w: 362, h: 130, "Dynamic Island, expanded (bottom), 393-point iPhone")
            lockTile(islandBottom(nextUp), w: 362, h: 130, "Dynamic Island, expanded, before the next exercise")
            // the corner beside the camera is narrow: there the name falls back to its short form
            lockTile(TimerName(d: nextUp).font(.headline).foregroundStyle(Color.virtGold)
                        .frame(width: 100, alignment: .leading).padding(8).background(Color.black),
                     w: 140, h: 44, "Beside the camera, about 100 points: the short form")
            lockTile(islandBottom(paused), w: 362, h: 130, "Dynamic Island, expanded, paused and long")
            // a walk (Dec 2026): running and paused, at the iPhone SE's width too
            Group {
                lockTile(LockScreenTimer(title: "Walk or run", d: walkSample(paused: false)).background(Color.virtPage)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)), w: 370, h: 160, "A walk or run: the name once")
                lockTile(LockScreenTimer(title: "Walk or run", d: walkSample(paused: true)).background(Color.virtPage)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)), w: 343, h: 160, "A walk or run, paused, iPhone SE width")
                // the compact Dynamic Island (a test can't draw the island itself): the time beside the figure, the
                // distance on the right, the camera's gap between them
                lockTile(islandCompact(walkSample(paused: false)), w: 250, h: 37, "Dynamic Island, compact, a walk")
                lockTile(islandCompact(walkSample(paused: true)), w: 250, h: 37, "Dynamic Island, compact, a walk paused")
                lockTile(VStack(spacing: 8) {
                             WalkStats(w: walkSample(paused: false).walk ?? WalkInfo(meters: 0))
                             WalkButtons(paused: false)
                         }
                         .padding(12).background(Color.black),
                         w: 362, h: 110, "Dynamic Island, expanded, a walk")
            }
        }
        .padding(.vertical, 8)
    }

    /// The compact Dynamic Island for a walk, the same views as the extension's, about its real size (the camera's
    /// gap is about 126 points; each side gets what its words need).
    func islandCompact(_ d: TimerDisplay) -> some View {
        HStack(spacing: 0) {
            WalkCompactTime(d: d).padding(.leading, 10)
            Spacer(minLength: 126)
            WalkCompactDistance(w: d.walk ?? WalkInfo(meters: 0)).padding(.trailing, 10)
        }
        .frame(height: 37)
        .background(Color.black, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
    }

    /// A made-up walk: 25 minutes, 2.1 km, 11:54 per km, 2,840 steps.
    func walkSample(paused: Bool) -> TimerDisplay {
        var d = TimerDisplay(id: "walk:sample", kind: .other, label: "Walk", next: "", paused: paused)
        if paused {
            d.countsUpFrom = now.addingTimeInterval(-1_500)
            d.elapsed = 1_500
        } else {
            d.countsUpFrom = now.addingTimeInterval(-1_500)
        }
        d.walk = WalkInfo(meters: 2_104, paceSecPerKm: 714, steps: 2_840, paused: paused)
        return d
    }

    /// The expanded Dynamic Island's bottom region, the same views as the extension's, at about its real width (a
    /// test can't draw the island itself).
    func islandBottom(_ d: TimerDisplay) -> some View {
        VStack(spacing: 8) {
            HStack {
                TimerName(d: d).font(.headline).foregroundStyle(Color.virtGold)
                Spacer()
                ClockText(d: d).font(.title2.weight(.semibold)).foregroundStyle(.white)
            }
            Bar(d: d)
            Buttons(d: d)
            NextLine(d: d, full: true)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
    }
}
#endif
