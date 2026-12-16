import ActivityKit
import AppIntents
import SwiftUI
import VirtCore
import WidgetKit

@main
struct VirtWidgets: WidgetBundle {
    var body: some Widget {
        TimerLiveActivity()
        TodayWidget()
        WeekWidget()
        // fasting (Dec 15, 2026): a widget, never a Live Activity (iOS ends those after 8 hours)
        FastingWidget()
        if #available(iOS 18.0, *) { LogSetControl() }
    }
}

/// Log set in Control Center, on the Lock Screen's controls or the Action button (iOS 18, #573): the same intent as the
/// Live Activity's Log set, which the system runs in the app, so it logs the open exercise's next set and starts its
/// rest. With no workout open it does nothing.
@available(iOS 18.0, *)
struct LogSetControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.tyleralocke.virt.log-set") {
            ControlWidgetButton(action: TimerCommandIntent(.log)) {
                Label("Log set", systemImage: "checkmark.circle.fill")
            }
        }
        .displayName("Log set")
        .description("Logs the next set of the workout that's open in Virt, and starts its rest.")
    }
}

/// In the extension the buttons' intent never runs (the system runs it in the app); this only lets it compile here.
enum CommandSink {
    static func run(_ c: TimerCommand) async {}
}

/// The same for a walk's buttons (WalkCommandIntent).
enum WalkSink {
    static func run(_ c: WalkCommand) async {}
}

/// The timer on the lock screen and in the Dynamic Island. It counts by itself (the system's timer text), so it stays
/// right while the app and the page are asleep.
struct TimerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VirtTimerAttributes.self) { context in
            LockScreenTimer(title: context.attributes.title, d: context.state.current(at: Date()))
                // the lock screen's card is at most 160 points tall: the largest text sizes would clip it
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .activityBackgroundTint(Color.virtPage)
                .activitySystemActionForegroundColor(.virtGold)
        } dynamicIsland: { context in
            let d = context.state.current(at: Date())
            let between = d.betweenSets == true
            let walk = d.walk
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if walk != nil {
                        Label("Walk", systemImage: "figure.walk").font(.headline).foregroundStyle(Color.virtGold).lineLimit(1)
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    } else if between {
                        Label(d.setExercise ?? d.label, systemImage: "dumbbell.fill")
                            .font(.headline).foregroundStyle(Color.virtGold).lineLimit(1).minimumScaleFactor(0.8)
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    } else {
                        // "Next exercise" where it fits beside the camera, "Next" where it doesn't (Nov 28)
                        TimerName(d: d).font(.headline).foregroundStyle(Color.virtGold)
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !between {
                        ClockText(d: d).font(.title2.weight(.semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let w = walk {
                        VStack(spacing: 8) {
                            WalkStats(w: w)
                            WalkButtons(paused: w.paused)
                        }
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    } else if between {
                        // between sets: the next set and Log set (#573)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(d.setDetail ?? "").font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.8))
                                .lineLimit(1).minimumScaleFactor(0.8)
                            if let words = d.logButton { LogButton(words: words, big: true) }
                        }
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    } else {
                        VStack(spacing: 8) {
                            Bar(d: d)
                            Buttons(d: d)
                            NextLine(d: d, full: true)
                        }
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    }
                }
            } compactLeading: {
                Image(systemName: walk != nil ? "figure.walk" : between ? "dumbbell.fill" : symbol(d.kind)).foregroundStyle(Color.virtGold)
            } compactTrailing: {
                if let w = walk {
                    Text(WalkFormat.distance(w.meters, miles: walkMiles)).font(.caption.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(Color.virtGold).lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: 64)
                } else if between {
                    // the set Log set would log is the next tap (gold); with none, plain words ("Next", never a
                    // gold "Done": done is green and has its check)
                    Text(d.logButton.map { $0.replacingOccurrences(of: "Log set", with: "Set") } ?? "Next").font(.caption.weight(.semibold))
                        .foregroundStyle(d.logButton == nil ? Color.white : Color.virtGold).lineLimit(1).minimumScaleFactor(0.7)
                } else {
                    ClockText(d: d).foregroundStyle(Color.virtGold).frame(maxWidth: 52)
                }
            } minimal: {
                if walk != nil {
                    Image(systemName: "figure.walk").foregroundStyle(Color.virtGold)
                } else if between {
                    Image(systemName: "dumbbell.fill").foregroundStyle(Color.virtGold)
                } else {
                    ClockText(d: d).font(.caption2).foregroundStyle(Color.virtGold)
                }
            }
            .keylineTint(.virtGold)
        }
    }
}
