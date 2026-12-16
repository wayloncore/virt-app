import SwiftUI
import WidgetKit
import VirtCore

// The Fasting widget's views (Dec 15, 2026; docs/fasting-2026-12.md), compiled into both the widget extension and the
// app (the test build's widget gallery draws them at real size). Only times and fixed words: "Fasting", "Next fast",
// "No fast running", "ends", "left". The time left and the bar are the system's own timer text and progress, so they
// keep counting with Virt closed; the timeline draws it again only when a fast begins or ends, and at midnight (the
// day's name in "ends Tue 8:30 AM" changes). Gold is for the caption and the bar ("now"), never a fill.

/// The time left, counted down by the system: "6:59:12", "41:58:02" on a long fast (its hours go past 24).
struct FastingClock: View {
    let d: FastingDisplay

    var body: some View {
        Group {
            if let r = d.range {
                Text(timerInterval: r, countsDown: true)
            } else {
                Text("0:00")
            }
        }
        .monospacedDigit()
    }
}

/// How far into the fast, a gold line the system moves along by itself.
struct FastingBar: View {
    let d: FastingDisplay

    var body: some View {
        if let r = d.range, r.lowerBound < r.upperBound {
            ProgressView(timerInterval: r, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                .progressViewStyle(.linear)
                .tint(.virtGold)  // "now": a gold line
        }
    }
}

// MARK: - Home Screen

/// Small: while fasting, the time left (big), the bar and when it ends; between fasts, when the next one starts and
/// ends; with nothing kept, a quiet "No fast running".
struct FastingSmall: View {
    let d: FastingDisplay

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(d.caption).font(.caption2.weight(.bold)).foregroundStyle(Color.virtGold).kerning(0.6).lineLimit(1)
            switch d.state {
            case .fasting:
                FastingClock(d: d).font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .multilineTextAlignment(.leading).lineLimit(1).minimumScaleFactor(0.5)
                Text("left").font(.footnote).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                Spacer(minLength: 2)
                FastingBar(d: d)
                Text(d.endLine).font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                    .minimumScaleFactor(0.7)
            case .next:
                Text(d.startWhen).font(.system(size: 24, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                    .lineLimit(2).minimumScaleFactor(0.6)
                Spacer(minLength: 2)
                Text(d.endLine).font(.footnote).foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.7)
            case .none:
                Spacer(minLength: 2)
                Text(d.title).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Lock Screen

/// Rectangular: the caption, then the time left with the bar and when it ends; or when the next fast starts.
struct FastingRectangular: View {
    let d: FastingDisplay

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(d.caption).font(.system(size: 11, weight: .bold)).kerning(0.4).widgetAccentable().lineLimit(1)
            switch d.state {
            case .fasting:
                FastingClock(d: d).font(.system(size: 19, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.leading).lineLimit(1).minimumScaleFactor(0.7)
                FastingBar(d: d).padding(.vertical, 1)
                Text(d.endLine).font(.system(size: 13)).opacity(0.8).lineLimit(1).minimumScaleFactor(0.8)
            case .next:
                Text(d.startWhen).font(.system(size: 19, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
                Text(d.endLine).font(.system(size: 13)).opacity(0.8).lineLimit(1).minimumScaleFactor(0.8)
            case .none:
                Text(d.title).font(.system(size: 15, weight: .medium)).opacity(0.7).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Circular: the hourglass and the time left; "NEXT" and the start; or the hourglass alone, quiet.
struct FastingCircular: View {
    let d: FastingDisplay
    /// The system's round backing (AccessoryWidgetBackground) in a real widget; the gallery draws its own.
    var background: AnyView

    var body: some View {
        ZStack {
            background
            VStack(spacing: 0) {
                switch d.state {
                case .fasting:
                    Image(systemName: "hourglass").font(.system(size: 12, weight: .semibold)).widgetAccentable()
                    FastingClock(d: d).font(.system(size: 14, weight: .bold, design: .rounded))
                        .multilineTextAlignment(.center).lineLimit(1).minimumScaleFactor(0.5)
                case .next:
                    Text("NEXT").font(.system(size: 10, weight: .bold)).widgetAccentable()
                    Text(d.startTime).font(.system(size: 14, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
                    if !d.startDay.isEmpty {
                        Text(d.startDay.uppercased()).font(.system(size: 9, weight: .semibold)).opacity(0.8).lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                case .none:
                    Image(systemName: "hourglass").font(.title3.weight(.semibold)).opacity(0.6)
                }
            }
            .padding(6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityWords)
    }

    private var accessibilityWords: String {
        switch d.state {
        case .fasting: return "\(d.title), \(d.endLine)"
        case .next: return "\(d.title), \(d.startLine)"
        case .none: return d.title
        }
    }
}

/// Inline, above the Lock Screen's clock: "Fasting · 6:59:12", "Next fast · Tue 8:00 PM", "No fast running".
struct FastingInline: View {
    let d: FastingDisplay

    var body: some View {
        switch d.state {
        case .fasting:
            if let r = d.range {
                Label {
                    Text("Fasting · ") + Text(timerInterval: r, countsDown: true)
                } icon: {
                    Image(systemName: "hourglass")
                }
            } else {
                Label(d.title, systemImage: "hourglass")
            }
        case .next:
            Label(d.title + " · " + d.startWhen, systemImage: "hourglass")
        case .none:
            Label(d.title, systemImage: "hourglass")
        }
    }
}
