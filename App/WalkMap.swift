import MapKit
import SwiftUI
import UIKit
import VirtCore

/// What the live map shows, from the Engine (Engine.swift, "Walks"): the board, the route on this phone (never sent
/// anywhere: it only feeds the map), the markers, which way you're going, and the banner for each full unit.
@MainActor final class WalkLive: ObservableObject {
    static let shared = WalkLive()

    @Published private(set) var board: WalkBoard?
    @Published private(set) var points: [CLLocationCoordinate2D] = []
    @Published private(set) var markers: [CLLocationCoordinate2D] = []
    @Published private(set) var heading: Double?
    @Published private(set) var banner: Banner?

    struct Banner: Equatable {
        let n: Int
        let title: String
        let detail: String?
    }

    private var walkID: String?
    private var units = 0
    private var bannerTimer: Timer?

    /// A new state of the walk. The route is only ever added to while a walk runs, so only the new points are copied.
    func update(board: WalkBoard?, route: [[Double]], heading: Double?) {
        guard let b = board else { return clear() }
        if b.id != walkID || route.count < points.count {
            walkID = b.id
            points = []
            markers = []
            units = b.fullUnits  // a walk restored mid-way: no banner for the units it already had
        }
        if route.count > points.count {
            points.append(contentsOf: route[points.count...].compactMap { e in
                e.count >= 2 ? CLLocationCoordinate2D(latitude: e[0], longitude: e[1]) : nil
            })
        }
        if let u = b.unit, b.fullUnits != markers.count {
            markers = RouteGeometry.markers(route, unit: u, count: b.fullUnits).map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
        }
        if let u = b.unit, b.fullUnits > units {
            units = b.fullUnits
            let s = b.splits
            if let last = s.last {
                let w = WalkWords.banner(last, previous: s.count >= 2 ? s[s.count - 2] : nil, unit: u)
                showBanner(Banner(n: last.n, title: w.title, detail: w.detail))
            }
        }
        self.heading = heading
        self.board = b
    }

    func clear() {
        board = nil
        points = []
        markers = []
        heading = nil
        walkID = nil
        units = 0
        banner = nil
        bannerTimer?.invalidate()
    }

    private func showBanner(_ b: Banner) {
        banner = b
        bannerTimer?.invalidate()
        bannerTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.banner = nil }
        }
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

/// The live walk or run (Tyler, Dec 18, 2026; the designer's black-2/light-2/black-4/light-4 pictures): Apple's map
/// following you, the route in one color with its start marker and numbered markers, the pill, and the card: time
/// and distance side by side and large, the average mile centered under them, steps small, the page's week line, and
/// Pause (Resume, gold, when paused) and Finish. The chevron minimizes it; the page's `walk.show` brings it back.
/// It follows the phone's Light or Dark setting (this screen only). Shown over Training by ShellController.
struct WalkMapScreen: View {
    @ObservedObject var live: WalkLive
    let minimize: () -> Void
    let pause: () -> Void
    let resume: () -> Void
    let finish: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var following = true
    @State private var confirmFinish = false

    private var dark: Bool { scheme == .dark }
    private var theme: WalkTheme { WalkTheme(dark: dark) }
    private var paused: Bool { live.board?.state == .paused }
    private var unit: WalkUnit { live.board?.unit ?? .mi }

    var body: some View {
        ZStack(alignment: .top) {
            map.ignoresSafeArea()
            VStack(spacing: 10) {
                topBar
                if let b = live.banner { banner(b).transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)) }
                Spacer(minLength: 0)
                HStack {
                    Spacer()
                    recenter
                }
                card
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: live.banner)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .onChange(of: live.points.count) { _, _ in follow(animated: true) }
        .onChange(of: position) { _, p in if p.positionedByUser { following = false } }
        .onAppear { follow(animated: false) }
        .accessibilityIdentifier("walk-map")
    }

    // MARK: - The map

    private var map: some View {
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            if live.points.count >= 2 {
                MapPolyline(coordinates: live.points)
                    .stroke(Color(RouteStyle.edgeColor(dark: dark)), style: StrokeStyle(lineWidth: RouteStyle.edgeWidth, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: live.points)
                    .stroke(Color(RouteStyle.lineColor(unit: 1, dark: dark)), style: StrokeStyle(lineWidth: RouteStyle.lineWidth, lineCap: .round, lineJoin: .round))
            }
            if let s = live.points.first {
                Annotation("Start", coordinate: s, anchor: .center) { StartMarker(dark: dark) }
                    .annotationTitles(.hidden)
            }
            ForEach(Array(live.markers.enumerated()), id: \.offset) { i, c in
                Annotation("\(unit.name) \(i + 1)", coordinate: c, anchor: .center) { UnitMarker(n: i + 1, dark: dark) }
                    .annotationTitles(.hidden)
            }
            if let you = live.points.last {
                Annotation("You", coordinate: you, anchor: .center) { YouDot(dark: dark, paused: paused, heading: live.heading) }
                    .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll, showsTraffic: false))
        .accessibilityLabel("Map of your route")
    }

    private func follow(animated: Bool) {
        guard following, let last = live.points.last else { return }
        let cam = MapCameraPosition.camera(MapCamera(centerCoordinate: last, distance: 900, heading: 0, pitch: 0))
        if animated && !reduceMotion {
            withAnimation(.easeInOut(duration: 0.6)) { position = cam }
        } else {
            position = cam
        }
    }

    // MARK: - Top: minimize, the pill, the banner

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
            pill
        }
        .padding(.top, 4)
    }

    private var pill: some View {
        let words = WalkWords.pill(paused: paused, part: live.board?.part)
        return HStack(spacing: 8) {
            if paused {
                Image(systemName: "pause.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(theme.units)
            } else {
                Circle().fill(theme.goldLine).frame(width: 8, height: 8)
            }
            Text(words.uppercased()).font(.system(size: 13, weight: .bold)).tracking(1.4).foregroundStyle(theme.numbers)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 14).frame(height: 34)
        .background(Capsule().fill(theme.chrome))
        .overlay(Capsule().stroke(theme.chromeEdge, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words)
        .accessibilityIdentifier("walk-pill")
        .frame(maxWidth: 220)
    }

    private func banner(_ b: WalkLive.Banner) -> some View {
        HStack(spacing: 12) {
            Text("\(b.n)").font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(dark ? Color.black : .white)
                .frame(width: 32, height: 32).background(Circle().fill(theme.numbers))
            VStack(alignment: .leading, spacing: 2) {
                Text(b.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(theme.numbers)
                if let d = b.detail { Text(d).font(.system(size: 14)).foregroundStyle(theme.units) }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16).fill(theme.chrome))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.goldLine.opacity(0.5), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("walk-banner")
    }

    private var recenter: some View {
        Button {
            following = true
            follow(animated: true)
        } label: {
            Image(systemName: following ? "location.fill" : "location").font(.system(size: 16, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(Circle().fill(theme.chrome))
                .overlay(Circle().stroke(theme.chromeEdge, lineWidth: 1))
                .foregroundStyle(following ? theme.goldLine : theme.numbers)
        }
        .accessibilityLabel("Center on you")
        .accessibilityIdentifier("walk-recenter")
        .padding(.bottom, 2)
    }

    // MARK: - The card

    private var card: some View {
        VStack(spacing: 0) {
            weekLine
            TimelineView(.periodic(from: .now, by: 1)) { ctx in numbers(at: ctx.date) }
                .padding(.horizontal, 18)
                .padding(.top, 18)
            buttons
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 16)
        }
        .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(theme.card))
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(theme.cardEdge, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .shadow(color: .black.opacity(dark ? 0.5 : 0.12), radius: 16, y: 4)
    }

    /// The gold line on the card's top edge: the page's weekFraction.
    private var weekLine: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(theme.divider)
                Rectangle().fill(theme.goldLine).frame(width: g.size.width * CGFloat(live.board?.weekFraction ?? 0))
            }
        }
        .frame(height: live.board?.weekFraction == nil ? 0 : 3)
        .padding(.horizontal, 40)
        .accessibilityHidden(true)
    }

    private func numbers(at now: Date) -> some View {
        let b = live.board
        let secs = Int((b?.moving(at: now) ?? 0).rounded())
        let meters = b?.meters ?? 0
        let pace = b?.averagePace(now: now)
        return VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 0) {
                stat(label: "Time", spoken: WalkWords.spoken(secs), id: "walk-time") {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        ForEach(Array(WalkWords.timeParts(secs).enumerated()), id: \.offset) { _, p in
                            Text(p.value).font(.system(size: 50, weight: .semibold)).monospacedDigit().foregroundStyle(theme.numbers)
                            Text(p.unit).font(.system(size: 15, weight: .medium)).foregroundStyle(theme.units).padding(.trailing, 4)
                        }
                    }
                }
                Rectangle().fill(theme.divider).frame(width: 1, height: 74).padding(.top, 4)
                stat(label: "Distance", spoken: "\(WalkWords.distance(meters, unit: unit)) \(unit == .mi ? "miles" : "kilometers")", id: "walk-distance") {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(WalkWords.distance(meters, unit: unit)).font(.system(size: 50, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(theme.numbers)
                        Text(unit.short).font(.system(size: 15, weight: .medium)).foregroundStyle(theme.units)
                    }
                }
            }
            Rectangle().fill(theme.divider).frame(height: 1)
            VStack(spacing: 2) {
                Text(WalkWords.averageLabel(unit).uppercased()).font(.system(size: 12, weight: .semibold)).tracking(1.4)
                    .foregroundStyle(theme.labels)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(WalkWords.paceClock(pace)).font(.system(size: 34, weight: .semibold)).monospacedDigit().foregroundStyle(theme.numbers)
                    Text("min/\(unit.short)").font(.system(size: 15, weight: .medium)).foregroundStyle(theme.units)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(pace.map { "\(WalkWords.averageLabel(unit)), \(WalkWords.spoken($0)) per \(unit.name.lowercased())" }
                                ?? "\(WalkWords.averageLabel(unit)), not yet")
            .accessibilityIdentifier("walk-pace")
            HStack(alignment: .firstTextBaseline) {
                if let st = b?.steps {
                    (Text(st.formatted()).fontWeight(.semibold).foregroundStyle(theme.numbers) + Text(" steps").foregroundStyle(theme.units))
                        .font(.system(size: 14))
                        .accessibilityIdentifier("walk-steps")
                }
                Spacer(minLength: 8)
                if let w = b?.weekLine {
                    Text(w).font(.system(size: 14)).foregroundStyle(theme.units).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
        }
    }

    private func stat<V: View>(label: String, spoken: String, id: String, @ViewBuilder value: () -> V) -> some View {
        VStack(spacing: 4) {
            Text(label.uppercased()).font(.system(size: 12, weight: .semibold)).tracking(1.4).foregroundStyle(theme.labels)
            value().lineLimit(1).minimumScaleFactor(0.45)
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

/// A kept route on a full-screen map, read-only (the page's `walk.map`): the route, its start, its numbered markers and
/// the flag, with Done. Follows the phone's Light or Dark setting.
struct RouteMapScreen: View {
    let route: KeptRoute
    let done: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var position: MapCameraPosition = .automatic

    private var dark: Bool { scheme == .dark }
    private var points: [CLLocationCoordinate2D] { route.points.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) } }
    private var unit: WalkUnit { route.unit.flatMap(WalkUnit.init(rawValue:)) ?? .mi }

    var body: some View {
        let pts = points
        ZStack(alignment: .topTrailing) {
            Map(position: $position, interactionModes: [.pan, .zoom]) {
                if pts.count >= 2 {
                    MapPolyline(coordinates: pts)
                        .stroke(Color(RouteStyle.edgeColor(dark: dark)), style: StrokeStyle(lineWidth: RouteStyle.edgeWidth, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: pts)
                        .stroke(Color(RouteStyle.lineColor(unit: 1, dark: dark)), style: StrokeStyle(lineWidth: RouteStyle.lineWidth, lineCap: .round, lineJoin: .round))
                }
                if let s = pts.first {
                    Annotation("Start", coordinate: s, anchor: .center) { StartMarker(dark: dark) }.annotationTitles(.hidden)
                }
                ForEach(Array((route.markers ?? []).enumerated()), id: \.offset) { i, m in
                    Annotation("\(unit.name) \(i + 1)", coordinate: CLLocationCoordinate2D(latitude: m[0], longitude: m[1]), anchor: .center) {
                        UnitMarker(n: i + 1, dark: dark)
                    }
                    .annotationTitles(.hidden)
                }
                if let e = pts.last {
                    Annotation("Finish", coordinate: e, anchor: UnitPoint(x: 0.04, y: 1)) { FinishFlag(dark: dark) }.annotationTitles(.hidden)
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll, showsTraffic: false))
            .ignoresSafeArea()
            .accessibilityLabel("Map of your route")

            Button(action: done) {
                Text("Done").font(.system(size: 17, weight: .semibold)).padding(.horizontal, 18).frame(height: 40)
                    .background(Capsule().fill(WalkTheme(dark: dark).chrome))
                    .overlay(Capsule().stroke(WalkTheme(dark: dark).chromeEdge, lineWidth: 1))
                    .foregroundStyle(WalkTheme(dark: dark).numbers)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 14).padding(.top, 8)
            .accessibilityIdentifier("route-map-done")
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .onAppear {
            let rect = RoutePictures.frame(route.points, size: CGSize(width: 390, height: 700))
            position = .rect(rect)
        }
        .accessibilityIdentifier("route-map")
    }
}
