import SwiftUI
import VirtCore
import WidgetKit

/// One moment of the Fasting widget.
struct FastingEntry: TimelineEntry {
    let date: Date
    let display: FastingDisplay
}

/// Reads the last `fasting` message the page sent (SharedStore) and lays out every moment the widget changes by itself
/// (VirtCore's FastingPlan.entries): a fast beginning or ending in `now`, `next` and `later`, midnight, and the small
/// circle's words changing (hourly, and each minute in the last hour). The time left elsewhere is the system's relative
/// text, which counts itself in between. It always asks for a fresh timeline by the next midnight, and in 15 minutes when the copy
/// couldn't be read (before the phone's first unlock); never "no more". The app asks for one too at launch, each time it
/// comes forward, when the clock or time zone changes, and when a `fasting` message changes the fasts.
struct FastingProvider: TimelineProvider {
    func placeholder(in context: Context) -> FastingEntry { FastingEntry(date: Date(), display: .sample(now: Date())) }

    func getSnapshot(in context: Context, completion: @escaping (FastingEntry) -> Void) {
        let now = Date()
        let read = SharedStore.readFasting()
        completion(FastingEntry(date: now, display: context.isPreview ? .sample(now: now)
                                    : FastingPlan.shown(read.info, at: now, readable: read.readable)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FastingEntry>) -> Void) {
        let now = Date()
        let read = SharedStore.readFasting()
        // unreadable (before the first unlock): a neutral entry that claims nothing, and again in 15 minutes
        let plan = FastingPlan.entries(read.info, from: now, readable: read.readable)
        let entries = plan.dates.map { FastingEntry(date: $0, display: FastingPlan.shown(read.info, at: $0, readable: read.readable)) }
        completion(Timeline(entries: entries, policy: .after(plan.reloadAt)))
    }
}

/// The Fasting widget (Dec 15, 2026): Home Screen small, and the Lock Screen's circular, rectangular and inline. While
/// fasting, the time left and when the fast ends; between fasts, when the next one starts; otherwise a quiet "No fast
/// running". No Live Activity for fasting: iOS ends one after 8 hours. A tap opens Virt (to Today, where the page shows
/// the fast; a workout going is never left).
struct FastingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: FastingPlan.widgetKind, provider: FastingProvider()) { entry in
            FastingWidgetView(entry: entry)
                // the largest text sizes would clip a widget's fixed box: capped, as the other widgets are
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .containerBackground(for: .widget) { Color.virtPage }
                .widgetURL(AppLink.today.url)
        }
        .configurationDisplayName("Fasting")
        .description("Time left in your fast and when it ends, or when your next fast starts.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct FastingWidgetView: View {
    let entry: FastingEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular: FastingCircular(d: entry.display, background: AnyView(AccessoryWidgetBackground()))
        case .accessoryRectangular: FastingRectangular(d: entry.display)
        case .accessoryInline: FastingInline(d: entry.display)
        default: FastingSmall(d: entry.display)
        }
    }
}
