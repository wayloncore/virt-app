import MapKit
import SwiftUI
import UIKit
import VirtCore

/// What the live map shows, from the Engine (Engine.swift, "Walks"): the board and the route on this phone (never
/// sent anywhere: it only feeds the map).
@MainActor final class WalkLive: ObservableObject {
    static let shared = WalkLive()

    @Published private(set) var board: WalkBoard?
    @Published private(set) var points: [CLLocationCoordinate2D] = []
    /// Finish: the whole route on screen for a moment before the summary.
    @Published var whole = false

    private var walkID: String?

    /// A new state of the walk. The route is only ever added to while a walk runs, so only the new points are copied.
    func update(board: WalkBoard?, route: [[Double]]) {
        guard let b = board else { return clear() }
        if b.id != walkID || route.count < points.count {
            walkID = b.id
            points = []
        }
        if route.count > points.count {
            points.append(contentsOf: route[points.count...].compactMap { e in
                e.count >= 2 ? CLLocationCoordinate2D(latitude: e[0], longitude: e[1]) : nil
            })
        }
        self.board = b
    }

    func clear() {
        board = nil
        points = []
        walkID = nil
        whole = false
    }
}

/// The two tones of the walk screens (Tyler, Dec 18: black and light, following the phone; no gray), from the
/// designer's contrast table (every word 4.5:1 or better).
struct WalkTheme {
    let dark: Bool
    var card: Color { dark ? Color(virtHex: 0x0F0F10) : Color(virtHex: 0xFAF9F6) }
    var cardEdge: Color { dark ? .white.opacity(0.08) : .black.opacity(0.08) }
    var numbers: Color { dark ? Color.virtText : Color(virtHex: 0x17150F) }
    var units: Color { dark ? Color.virtMuted : Color(virtHex: 0x5F5B53) }
    var labels: Color { dark ? Color(virtHex: 0x9A9A9A) : Color(virtHex: 0x625D55) }
    var goldWords: Color { dark ? Color(virtHex: 0xF2CE8E) : Color(virtHex: 0x7A4F10) }
    var goldLine: Color { dark ? Color.virtGold : Color(virtHex: RouteStyle.darkGold) }
    var outline: Color { dark ? Color.virtGold.opacity(0.55) : Color(virtHex: RouteStyle.darkGold).opacity(0.6) }
    var chrome: Color { dark ? Color(virtHex: 0x141414).opacity(0.9) : Color.white.opacity(0.92) }
    var chromeEdge: Color { dark ? .white.opacity(0.12) : .black.opacity(0.1) }
    var divider: Color { dark ? .white.opacity(0.08) : .black.opacity(0.08) }
}

/// The live walk or run (Tyler, Dec 18, 2026: "the map as the screen", "just simple ... incredibly intuitive"): Apple's
/// own map, zoomed in on a few hundred meters around you and following you, with one route line, a small plain dot
/// where you started and your position dot, nothing else; a small "Paused" while paused; the way back to you only
/// after you've moved the map. The numbers are a sheet over the map with three resting heights (1:40 and 1:46 PM):
/// small (one slim row), middle (where it opens: Time and Distance, the average mile, Pause and Finish) and full
/// (also the splits so far, steps and when it started; it covers the map, and everything keeps going). A swipe down or
/// its Close condenses it. Ticking numbers never move: tabular digits in fixed-width slots, units as small fixed
/// labels, no animation on a tick. On Finish the map zooms out to the whole route for a moment. Follows the phone's
/// Light or Dark setting.
struct WalkMapScreen: View {
    @ObservedObject var live: WalkLive
    let minimize: () -> Void
    let pause: () -> Void
    let resume: () -> Void
    let finish: () -> Void

    enum Height: Int, CaseIterable { case small, middle, full
        var name: String { ["small", "middle", "full"][rawValue] }
    }

    /// A few blocks across: a small area around you, never the whole route, while it's live.
    static let liveDistance: Double = 550

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var following = true
    @State private var confirmFinish = false
    @State private var height: Height = .middle
    @State private var drag: CGFloat = 0

    private var dark: Bool { scheme == .dark }
    private var theme: WalkTheme { WalkTheme(dark: dark) }
    private var paused: Bool { live.board?.state == .paused }
    private var unit: WalkUnit { live.board?.unit ?? .mi }
    private var settle: Animation? { reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.86) }

    var body: some View {
        ZStack(alignment: .bottom) {
            map.ignoresSafeArea()
            VStack(spacing: 10) {
                if height != .full { topBar }
                Spacer(minLength: 0)
                if !following && height != .full && !live.whole {
                    HStack {
                        Spacer()
                        recenter
                    }
                    .transition(.opacity)
                }
                sheet
                    .offset(y: max(-40, drag))
            }
            .padding(.horizontal, height == .full ? 0 : 10)
            .padding(.bottom, height == .full ? 0 : 6)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: following)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .onChange(of: live.points.count) { _, _ in follow(animated: true) }
        .onChange(of: position) { _, p in if p.positionedByUser { following = false } }
        .onChange(of: live.whole) { _, whole in if whole { showWhole() } }
        .onAppear { follow(animated: false) }
    }

    // MARK: - The map: one line, a dot where you started, and you

    private var map: some View {
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            if live.points.count >= 2 {
                MapPolyline(coordinates: live.points)
                    .stroke(RouteStyle.line(dark: dark), style: StrokeStyle(lineWidth: RouteStyle.lineWidth, lineCap: .round, lineJoin: .round))
            }
            if let s = live.points.first, live.points.count >= 2 {
                Annotation("Start", coordinate: s, anchor: .center) { EndDot(dark: dark) }
                    .annotationTitles(.hidden)
            }
            if let you = live.points.last {
                if live.whole {
                    Annotation("Finish", coordinate: you, anchor: .center) { EndDot(dark: dark) }
                        .annotationTitles(.hidden)
                } else {
                    Annotation("You", coordinate: you, anchor: .center) { PositionDot(dark: dark, paused: paused) }
                        .annotationTitles(.hidden)
                }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .accessibilityLabel("Map of your route")
    }

    private func follow(animated: Bool) {
        guard following, !live.whole, let last = live.points.last else { return }
        let cam = MapCameraPosition.camera(MapCamera(centerCoordinate: last, distance: Self.liveDistance, heading: 0, pitch: 0))
        if animated && !reduceMotion {
            withAnimation(.easeInOut(duration: 0.6)) { position = cam }
        } else {
            position = cam
        }
    }

    /// Finish: the whole route, zoomed out to smoothly (with Reduce Motion, just shown).
    private func showWhole() {
        let pts = live.points.map { [$0.latitude, $0.longitude] }
        guard !pts.isEmpty else { return }
        let rect = RoutePictures.frame(pts, size: CGSize(width: 390, height: 520))
        withAnimation(settle) { height = .small }
        if reduceMotion { position = .rect(rect) } else { withAnimation(.easeInOut(duration: 0.8)) { position = .rect(rect) } }
    }

    // MARK: - Top: minimize, and "Paused" while paused

    private var topBar: some View {
        ZStack {
            HStack {
                Button(action: minimize) {
                    Image(systemName: "chevron.down").font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(theme.chrome))
                        .overlay(Circle().stroke(theme.chromeEdge, lineWidth: 1))
                        .foregroundStyle(theme.numbers)
                }
                .accessibilityLabel("Minimize map")
                .accessibilityHint("The walk keeps going")
                .accessibilityIdentifier("walk-minimize")
                Spacer()
            }
            if paused {
                Text("Paused").font(.system(size: 15, weight: .semibold)).foregroundStyle(theme.numbers)
                    .padding(.horizontal, 14).frame(height: 32)
                    .background(Capsule().fill(theme.chrome))
                    .accessibilityIdentifier("walk-paused")
            }
        }
        .padding(.top, 4)
    }

    /// Back to you: only once you've moved the map away (Tyler, Dec 18).
    private var recenter: some View {
        Button {
            following = true
            follow(animated: true)
        } label: {
            Image(systemName: "location.fill").font(.system(size: 16, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(Circle().fill(theme.chrome))
                .overlay(Circle().stroke(theme.chromeEdge, lineWidth: 1))
                .foregroundStyle(theme.numbers)
        }
        .accessibilityLabel("Back to you")
        .accessibilityIdentifier("walk-recenter")
        .padding(.bottom, 2)
    }

    // MARK: - The sheet: three heights

    private var sheet: some View {
        VStack(spacing: 0) {
            handle
            if height == .full {
                ScrollView { numbers }
                Spacer(minLength: 0)
            } else {
                numbers
            }
            if height != .small {
                buttons
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .transition(.opacity)
            }
        }
        .padding(.bottom, height == .small ? 14 : 16)
        .frame(maxHeight: height == .full ? .infinity : nil)
        .background(RoundedRectangle(cornerRadius: height == .full ? 0 : 30, style: .continuous).fill(theme.card).ignoresSafeArea())
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(theme.cardEdge, lineWidth: height == .full ? 0 : 1))
        .shadow(color: .black.opacity(dark ? 0.5 : 0.12), radius: 16, y: 4)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 12)
            .onChanged { v in if abs(v.translation.height) > abs(v.translation.width) { drag = v.translation.height } }
            .onEnded { v in
                let moved = v.predictedEndTranslation.height
                var next = height.rawValue
                if moved < -60 { next += moved < -320 ? 2 : 1 }
                if moved > 60 { next -= moved > 320 ? 2 : 1 }
                to(Height(rawValue: min(2, max(0, next))) ?? height)
            })
    }

    private func to(_ h: Height) {
        withAnimation(settle) {
            height = h
            drag = 0
        }
    }

    private var numbers: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            content(at: ctx.date)
                // a tick changes digits only: nothing animates on it (the sheet animates on its height alone)
                .transaction { $0.animation = nil }
        }
        .padding(.horizontal, 18)
    }

    /// The grabber (drag it, or tap it to open further), and Close at the top right once it's open.
    private var handle: some View {
        ZStack(alignment: .trailing) {
            Capsule().fill(theme.units.opacity(0.45)).frame(width: 38, height: 5)
                .frame(maxWidth: .infinity, minHeight: 24)
                .contentShape(Rectangle())
                .onTapGesture { to(height == .small ? .middle : .full) }
                .accessibilityElement()
                .accessibilityLabel("Walk details")
                .accessibilityValue(height.name)
                .accessibilityAdjustableAction { dir in
                    switch dir {
                    case .increment: to(Height(rawValue: min(2, height.rawValue + 1)) ?? height)
                    case .decrement: to(Height(rawValue: max(0, height.rawValue - 1)) ?? height)
                    @unknown default: break
                    }
                }
                .accessibilityIdentifier("walk-sheet")
            if height != .small {
                Button("Close") { to(height == .full ? .middle : .small) }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.goldWords)
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .accessibilityHint("Makes the numbers smaller")
                    .accessibilityIdentifier("walk-sheet-close")
            }
        }
        .padding(.top, height == .full ? 8 : 2)
        .padding(.bottom, height == .small ? 2 : 6)
    }

    @ViewBuilder private func content(at now: Date) -> some View {
        let b = live.board
        let secs = Int((b?.moving(at: now) ?? 0).rounded())
        let meters = b?.meters ?? 0
        let dist = WalkWords.distance(meters, unit: unit)
        let spokenDistance = "\(dist) \(unit == .mi ? "miles" : "kilometers")"
        switch height {
        case .small:
            HStack(spacing: 14) {
                ClockReadout(seconds: secs, size: 30, theme: theme)
                    .accessibilityElement(children: .ignore).accessibilityLabel("Time, \(WalkWords.spoken(secs))")
                    .accessibilityIdentifier("walk-time")
                Spacer(minLength: 4)
                Readout(value: dist, widest: "00.00", unit: unit.short, size: 30, theme: theme)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Distance, \(spokenDistance)")
                    .accessibilityIdentifier("walk-distance")
                Button(action: paused ? resume : pause) {
                    Image(systemName: paused ? "play.fill" : "pause.fill").font(.system(size: 17, weight: .semibold))
                        .frame(width: 46, height: 46)
                        .foregroundStyle(paused ? Color.virtOnGold : theme.goldWords)
                        .background(Circle().fill(paused ? Color.virtGold : Color.clear))
                        .overlay(Circle().stroke(theme.outline, lineWidth: paused ? 0 : 1.2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(paused ? "Resume" : "Pause")
                .accessibilityIdentifier(paused ? "walk-resume" : "walk-pause")
            }
        case .middle, .full:
            VStack(spacing: 14) {
                HStack(alignment: .top, spacing: 0) {
                    stat("Time", spoken: WalkWords.spoken(secs), id: "walk-time") {
                        ClockReadout(seconds: secs, size: 50, theme: theme)
                    }
                    Rectangle().fill(theme.divider).frame(width: 1, height: 84)
                    stat("Distance", spoken: spokenDistance, id: "walk-distance") {
                        Readout(value: dist, widest: "00.00", unit: unit.short, size: 50, theme: theme)
                    }
                }
                pace(b?.averagePace(now: now))
                if height == .full, let b { details(b, now: now) }
            }
        }
    }

    private func pace(_ p: Int?) -> some View {
        VStack(spacing: 2) {
            Text(WalkWords.averageLabel(unit).uppercased()).font(.system(size: 12, weight: .semibold)).tracking(1.4)
                .foregroundStyle(theme.labels)
            Readout(value: WalkWords.paceClock(p), widest: "00:00", unit: "min/\(unit.short)", size: 30, theme: theme)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(p.map { "\(WalkWords.averageLabel(unit)), \(WalkWords.spoken($0)) per \(unit.name.lowercased())" }
                            ?? "\(WalkWords.averageLabel(unit)), not yet")
        .accessibilityIdentifier("walk-pace")
    }

    /// Full height: each full unit's time, this one's pace so far, steps, and when it started.
    private func details(_ b: WalkBoard, now: Date) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(theme.divider).frame(height: 1).padding(.bottom, 8)
            ForEach(b.splits, id: \.n) { sp in
                row("\(unit.name) \(sp.n)", WalkWords.duration(sp.seconds))
            }
            if let l = b.last(now: now) {
                row("This \(unit.name.lowercased())", "\(WalkWords.paceClock(l.paceSecPerUnit)) min/\(unit.short)")
            }
            if let st = b.steps { row("Steps", st.formatted()) }
            row("Started", b.startedAt.formatted(date: .omitted, time: .shortened))
        }
        .accessibilityIdentifier("walk-details")
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).foregroundStyle(theme.units)
            Spacer()
            Text(value).monospacedDigit().fontWeight(.semibold).foregroundStyle(theme.numbers)
        }
        .font(.system(size: 15))
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    private func stat<V: View>(_ label: String, spoken: String, id: String, @ViewBuilder value: () -> V) -> some View {
        VStack(spacing: 4) {
            Text(label.uppercased()).font(.system(size: 12, weight: .semibold)).tracking(1.4).foregroundStyle(theme.labels)
            value().lineLimit(1).minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(spoken)")
        .accessibilityIdentifier(id)
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            if paused {
                Button(action: resume) {
                    Label("Resume", systemImage: "play.fill").font(.system(size: 18, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .foregroundStyle(Color.virtOnGold)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.virtGold))
                }
                .accessibilityIdentifier("walk-resume")
            } else {
                Button(action: pause) {
                    Label("Pause", systemImage: "pause.fill").font(.system(size: 18, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .foregroundStyle(theme.goldWords)
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(theme.outline, lineWidth: 1.2))
                }
                .accessibilityIdentifier("walk-pause")
            }
            Button { confirmFinish = true } label: {
                Text("Finish").font(.system(size: 18, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .foregroundStyle(theme.goldWords)
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(theme.outline, lineWidth: 1.2))
            }
            .accessibilityIdentifier("walk-finish")
            .confirmationDialog("Finish this walk?", isPresented: $confirmFinish, titleVisibility: .hidden) {
                Button("Finish") { finish() }.accessibilityIdentifier("walk-finish-confirm")
                Button("Keep going", role: .cancel) {}
            }
        }
        .buttonStyle(.plain)
    }
}

/// A number that never moves while it ticks (1:40 PM): tabular digits in a slot as wide as `widest`, right-aligned,
/// with its unit as a small fixed label after the slot.
struct Readout: View {
    let value: String
    let widest: String
    let unit: String
    let size: CGFloat
    let theme: WalkTheme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            ZStack(alignment: .trailing) {
                Text(widest).hidden()
                Text(value)
            }
            .font(.system(size: size, weight: .semibold).monospacedDigit())
            .foregroundStyle(theme.numbers)
            Text(unit).font(.system(size: size * 0.3, weight: .medium)).foregroundStyle(theme.units)
                .accessibilityIdentifier("readout-unit-\(unit)")
        }
        .fixedSize()
    }
}

/// Time as a steady clock, "24:18", each pair in its own fixed slot with its unit small underneath ("min", "sec"; "hr"
/// from an hour on), so nothing shifts as it ticks (9:59 to 10:00 included).
struct ClockReadout: View {
    let seconds: Int
    let size: CGFloat
    let theme: WalkTheme

    var body: some View {
        let parts = WalkWords.timeParts(seconds)
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                if i > 0 {
                    Text(":").font(.system(size: size, weight: .semibold)).foregroundStyle(theme.units)
                }
                VStack(spacing: 0) {
                    ZStack(alignment: i == 0 ? .trailing : .center) {
                        Text("00").hidden()
                        Text(p.value)
                    }
                    .font(.system(size: size, weight: .semibold).monospacedDigit())
                    .foregroundStyle(theme.numbers)
                    Text(p.unit).font(.system(size: max(10, size * 0.22), weight: .medium)).foregroundStyle(theme.units)
                        .accessibilityIdentifier("clock-unit-\(p.unit)")
                }
            }
        }
        .fixedSize()
    }
}

/// A kept route on a full-screen map, read-only (the page's `walk.map`): Apple's map, the route's one line and a small
/// plain dot at each end, with Done. Follows the phone's Light or Dark setting.
struct RouteMapScreen: View {
    let route: KeptRoute
    let done: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var position: MapCameraPosition = .automatic

    private var dark: Bool { scheme == .dark }

    var body: some View {
        let pts = route.points.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
        let theme = WalkTheme(dark: dark)
        ZStack(alignment: .topTrailing) {
            Map(position: $position, interactionModes: [.pan, .zoom]) {
                if pts.count >= 2 {
                    MapPolyline(coordinates: pts)
                        .stroke(RouteStyle.line(dark: dark), style: StrokeStyle(lineWidth: RouteStyle.lineWidth, lineCap: .round, lineJoin: .round))
                }
                if let s = pts.first {
                    Annotation("Start", coordinate: s, anchor: .center) { EndDot(dark: dark) }.annotationTitles(.hidden)
                }
                if let e = pts.last, pts.count >= 2 {
                    Annotation("Finish", coordinate: e, anchor: .center) { EndDot(dark: dark) }.annotationTitles(.hidden)
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .ignoresSafeArea()
            .accessibilityLabel("Map of your route")

            Button(action: done) {
                Text("Done").font(.system(size: 17, weight: .semibold)).padding(.horizontal, 18).frame(height: 40)
                    .background(Capsule().fill(theme.chrome))
                    .overlay(Capsule().stroke(theme.chromeEdge, lineWidth: 1))
                    .foregroundStyle(theme.numbers)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 14).padding(.top, 8)
            .accessibilityIdentifier("route-map-done")
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .onAppear { position = .rect(RoutePictures.frame(route.points, size: CGSize(width: 390, height: 700))) }
    }
}
