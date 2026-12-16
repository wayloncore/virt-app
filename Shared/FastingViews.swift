import SwiftUI
import WidgetKit
import VirtCore

// The Fasting widget's views (Dec 15, 2026; docs/fasting-2026-12.md), compiled into both the widget extension and the
// app (the test build's widget gallery draws them at real size). Only times and fixed words: "Fasting", "Next fast",
// "No fast running", "ends", "left". A time that reads like a clock always carries its units (Tyler's rule for the
// fasting dial): the time left is the system's relative date text ("6 hr, 29 min", "1 day, 17 hr"), which counts by
// itself with Virt closed (WidgetKit, "Displaying dynamic dates in widgets"), and the small circle, where that doesn't
// fit, shows coarse words its timeline changes ("6 hr", "29 min"). Gold is for the caption and the bar ("now"), never a
// fill. Before the phone's first unlock the copy can't be read, and the widget claims nothing (`.unknown`).

/// The time left, with its units, counted by the system: "6 hr, 29 min", "1 day, 17 hr", "6 min, 9 sec" in the last
/// minutes. Never a bare clock.
struct FastingLeft: View {
    let d: FastingDisplay

    var body: some View { text }

    /// As a Text, so it can be joined to other words (" left", "Fasting · ").
    var text: Text {
        if let end = d.end { return Text(end, style: .relative) }
        return Text("")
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

/// Small: while fasting, the time left (big, with its units), "left", the bar and when it ends; between fasts, the
/// next start (its day as a small line above, so the time never wraps) and when it ends; with nothing kept, a quiet
/// "No fast running"; before the first unlock, the caption and the hourglass only.
struct FastingSmall: View {
    let d: FastingDisplay

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(d.caption).font(.caption2.weight(.bold)).foregroundStyle(Color.virtGold).kerning(0.6).lineLimit(1)
            switch d.state {
            case .fasting:
                FastingLeft(d: d).font(.system(size: 21, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .multilineTextAlignment(.leading).lineLimit(1).minimumScaleFactor(0.6)
                Text("left").font(.footnote).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                Spacer(minLength: 2)
                FastingBar(d: d)
                Text(d.endLine).font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                    .minimumScaleFactor(0.7)
            case .next:
                if !d.startDay.isEmpty {
                    Text(d.startDay).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                }
                Text(d.startTime).font(.system(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 2)
                Text(d.endLine).font(.footnote).foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.7)
            case .none:
                Spacer(minLength: 2)
                Text(d.title).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 2)
            case .unknown:
                Spacer(minLength: 2)
                Image(systemName: "hourglass").font(.title2.weight(.semibold)).foregroundStyle(.white.opacity(0.45))
                Spacer(minLength: 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Lock Screen

/// Rectangular: the caption, then the time left with its units ("6 hr, 29 min left"), the bar and when it ends; or when
/// the next fast starts; before the first unlock, the caption and the hourglass only.
struct FastingRectangular: View {
    let d: FastingDisplay

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(d.caption).font(.system(size: 11, weight: .bold)).kerning(0.4).widgetAccentable().lineLimit(1)
            switch d.state {
            case .fasting:
                (FastingLeft(d: d).text + Text(" left")).font(.system(size: 17, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.leading).lineLimit(1).minimumScaleFactor(0.7)
                FastingBar(d: d).padding(.vertical, 1)
                Text(d.endLine).font(.system(size: 13)).opacity(0.8).lineLimit(1).minimumScaleFactor(0.8)
            case .next:
                Text(d.startWhen).font(.system(size: 19, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
                Text(d.endLine).font(.system(size: 13)).opacity(0.8).lineLimit(1).minimumScaleFactor(0.8)
            case .none:
                Text(d.title).font(.system(size: 15, weight: .medium)).opacity(0.7).lineLimit(1).minimumScaleFactor(0.8)
            case .unknown:
                Image(systemName: "hourglass").font(.system(size: 15, weight: .semibold)).opacity(0.6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Circular: the hourglass and the time left in words its timeline changes ("6 hr"; "1 day" over "17 hr"; "29 min" in
/// the last hour); "NEXT" and the start; or the hourglass alone, quiet.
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
                    Image(systemName: "hourglass").font(.system(size: 11, weight: .semibold)).widgetAccentable()
                    ForEach(Array(d.circle.enumerated()), id: \.offset) { i, line in
                        Text(line).font(.system(size: i == 0 ? 15 : 12, weight: i == 0 ? .bold : .semibold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                case .next:
                    Text("NEXT").font(.system(size: 10, weight: .bold)).widgetAccentable()
                    Text(d.startTime).font(.system(size: 14, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
                    if !d.startDay.isEmpty {
                        Text(d.startDay.uppercased()).font(.system(size: 9, weight: .semibold)).opacity(0.8).lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                case .none, .unknown:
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
        case .fasting: return "\(d.title), \(d.circle.joined(separator: " ")) left, \(d.endLine)"
        case .next: return "\(d.title), \(d.startLine)"
        case .none: return d.title
        case .unknown: return "Fasting"
        }
    }
}

/// Inline, above the Lock Screen's clock: "Fasting · 6 hr, 29 min", "Next fast · Tue 8:00 PM", "No fast running"; the
/// hourglass alone before the first unlock.
struct FastingInline: View {
    let d: FastingDisplay

    var body: some View {
        switch d.state {
        case .fasting:
            Label {
                Text("Fasting · ") + FastingLeft(d: d).text
            } icon: {
                Image(systemName: "hourglass")
            }
        case .next:
            Label(d.title + " · " + d.startWhen, systemImage: "hourglass")
        case .none:
            Label(d.title, systemImage: "hourglass")
        case .unknown:
            Image(systemName: "hourglass")
        }
    }
}
