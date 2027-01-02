import MapKit
import SwiftUI
import UIKit
import VirtCore

/// What the live map shows, from the Engine (Engine.swift, "Walks"): the board and the route on this phone (never
/// sent anywhere: it only feeds the map).
@MainActor final class WalkLive: ObservableObject {
    static let shared = WalkLive()

    @Published private(set) var board: WalkBoard?
    /// The route so far, smoothed for drawing (VirtCore's RouteLine).
    @Published private(set) var line: [CLLocationCoordinate2D] = []
    /// The same line as its passes, as it's drawn (RouteLine.passes).
    @Published private(set) var passes: [[CLLocationCoordinate2D]] = []
    /// Goes up with each update from a fix (the map follows on it).
    @Published private(set) var tick = 0
    /// The live map is on the screen (the shell says). Without it nothing here is worked out on a fix.
    var shown = false
    private var updatedAt: Date?
    /// Finish: the whole route on screen for a moment before the summary.
    @Published var whole = false
    /// The sheet's state (Small or Open), kept for the walk across minimizing.
    @Published var sheetOpen = false
    /// The friend this walk is with, live (Jan 1, 2027; VirtCore's WalkTogether), or nil: then the sheet is as it always was.
    @Published var with: WalkTogether?
    /// Precise Location is off for Virt (Engine.walkPrecise).
    @Published var rough = false
    /// Where you are: the latest good fix as it came (the dot), while the line is the smoothed path the distance was
    /// measured on. Smoothing is for distance only.
    @Published private(set) var here: CLLocationCoordinate2D?

    /// A fix came: the map hears it at most every 2 seconds, and only while it's up.
    func moved(board: WalkBoard, route: [[Double]], now: Date) {
        guard shown, updatedAt.map({ abs(now.timeIntervalSince($0)) >= 2 }) ?? true else { return }
        update(board: board, route: route)
    }

    /// A new state of the walk.
    func update(board: WalkBoard?, route: [[Double]]) {
        guard let b = board else { return clear() }
        updatedAt = Date()
        let drawn = RouteLine.drawn(route)
        line = drawn.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
        passes = RouteLine.passes(drawn).coordinates
        self.board = b
        here = (b.lastRaw ?? b.anchor).map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        tick += 1
    }

    func clear() {
        board = nil
        here = nil
        line = []
        passes = []
        updatedAt = nil
        whole = false
        sheetOpen = false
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
/// own map, about 550 m across around you and following you, with one route line, a small plain dot where you started
/// and your position dot, nothing else; a small "Paused" while paused; the way back to you only after you've moved the
/// map. At the top, always: back to the rest of Virt (the walk keeps going) and Finish (it asks once).
/// The numbers are a sheet with exactly two states (1:49 and 1:52 PM, "make boundaries"): Small, about the bottom 15
/// percent (time, distance, Pause), and Open, 80 percent (everything: Time and Distance, the average mile, the splits
/// so far, this mile's pace, steps, when it started, Pause). One toggle at its top right says "Open" or "Close"; a
/// drag follows the finger and settles to one of the two. It opens Small (the map is the screen) and remembers the
/// last state for the walk. Ticking numbers never move: tabular digits in fixed-width slots, units as small fixed
/// labels, no animation on a tick. On Finish the map zooms out to the whole route for a moment. Light or Dark as the
/// phone is.
struct WalkMapScreen: View {
    @ObservedObject var live: WalkLive
    let minimize: () -> Void
    let pause: () -> Void
    let resume: () -> Void
    let finish: () -> Void
    /// "Stop sharing with Sam" (walking together): the walk goes on.
    var stopSharing: () -> Void = {}

    /// A few blocks across: a small area around you, never the whole route, while it's live.
    static let liveDistance: Double = 550
    /// The sheet's two heights, as shares of the screen.
    static let smallShare: CGFloat = 0.15
    /// Small with a friend's line under it (Jan 1, 2027; pending Tyler's approval with the website's switch): still one of
    /// exactly two states. Only on a walk with a friend, for as long as the line is there.
    static let friendShare: CGFloat = 0.20
    static let openShare: CGFloat = 0.80

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var following = true
    /// Where the camera was last put. It moves again only once you're `followStep` away: a camera gliding after every fix
    /// kept the map drawing the whole walk.
    @State private var centered: CLLocationCoordinate2D?
    static let followStep: Double = 15
    @State private var confirmFinish = false
    @State private var drag: CGFloat = 0

    private var dark: Bool { scheme == .dark }
    private var theme: WalkTheme { WalkTheme(dark: dark) }
    private var paused: Bool { live.board?.state == .paused }
    private var unit: WalkUnit { live.board?.unit ?? .mi }
    private var open: Bool { live.sheetOpen }
    /// The friend's line is there (it goes ten seconds after "Can't this time", and at once when it's over).
    private var friendLine: Bool {
        guard let t = live.with else { return false }
        return t.phase != .over && !(t.phase == .declined && lineGone)
    }
    @State private var lineGone = false
    private var settle: Animation? { reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.88) }

    var body: some View {
        GeometryReader { g in
            let full = g.size.height + g.safeAreaInsets.bottom
            let small = friendLine ? max(150, full * Self.friendShare) : max(96, full * Self.smallShare)
            let tall = full * Self.openShare
            let shown = min(tall, max(small, (open ? tall : small) - drag))
            ZStack(alignment: .bottom) {
                map.ignoresSafeArea()
                VStack(spacing: 10) {
                    topBar
                    if live.rough && !live.whole { roughNotice }
                    Spacer(minLength: 0)
                    if !following && !open && !live.whole {
                        HStack {
                            Spacer()
                            recenter
                        }
                        .padding(.horizontal, 10)
                        .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: following)
                .padding(.bottom, shown)
                sheet(small: small, tall: tall)
                    .frame(height: shown, alignment: .top)
                    .offset(y: g.safeAreaInsets.bottom)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .onChange(of: live.tick) { _, _ in follow(animated: true) }
        .onChange(of: position) { _, p in if p.positionedByUser { following = false } }
        .onChange(of: live.whole) { _, whole in if whole { showWhole() } }
        .task(id: live.with?.phase) {
            lineGone = false
            guard live.with?.phase == .declined else { return }
            try? await Task.sleep(for: .seconds(WalkTogether.declinedFor))
            if !Task.isCancelled { withAnimation(settle) { lineGone = true } }
        }
        .onAppear { follow(animated: false) }
        // Finish asks once, in a plain alert in the middle of the screen (Tyler, Dec 19: "When I hit finish another
        // thing popped up": the confirmation dialog on this whole screen was drawn by iOS 26 as a glass "Finish" pill
        // at the top left, over the back arrow, with no "Keep going" in sight). An alert has both answers and one place.
        .alert("Finish this walk?", isPresented: $confirmFinish) {
            Button("Finish") { finish() }.accessibilityIdentifier("walk-finish-confirm")
            Button("Keep going", role: .cancel) {}
        }
    }

    // MARK: - The map: one line, a dot where you started, and you

    private var map: some View {
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            RouteLines(passes: live.passes, dark: dark)
            if let s = live.line.first, live.line.count >= 2 {
                Annotation("Start", coordinate: s, anchor: .center) { EndDot(dark: dark) }
                    .annotationTitles(.hidden)
            }
            if let you = live.whole ? live.line.last : (live.here ?? live.line.last) {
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
        guard following, !live.whole, let last = live.here ?? live.line.last else { return }
        if animated, let c = centered,
           RouteGeometry.meters([c.latitude, c.longitude], [last.latitude, last.longitude]) < Self.followStep { return }
        centered = last
        let cam = MapCameraPosition.camera(MapCamera(centerCoordinate: last, distance: Self.liveDistance, heading: 0, pitch: 0))
        if animated && !reduceMotion {
            withAnimation(.easeInOut(duration: 0.6)) { position = cam }
        } else {
            position = cam
        }
    }

    /// Finish: the whole route, zoomed out to smoothly (with Reduce Motion, just shown).
    private func showWhole() {
        let pts = live.line.map { [$0.latitude, $0.longitude] }
        guard !pts.isEmpty else { return }
        let rect = RoutePictures.frame(pts, size: CGSize(width: 390, height: 520))
        withAnimation(settle) { live.sheetOpen = false }
        if reduceMotion { position = .rect(rect) } else { withAnimation(.easeInOut(duration: 0.8)) { position = .rect(rect) } }
    }

    // MARK: - Top: back to Virt, "Paused", Finish

    private var topBar: some View {
        ZStack {
            HStack {
                Button(action: minimize) {
                    Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(theme.chrome))
                        .overlay(Circle().stroke(theme.chromeEdge, lineWidth: 1))
                        .foregroundStyle(theme.numbers)
                        .contentShape(Circle())
                }
                .accessibilityLabel("Back to Virt")
                .accessibilityHint("The walk keeps going")
                .accessibilityIdentifier("walk-minimize")
                Spacer()
                Button { confirmFinish = true } label: {
                    Text("Finish").font(.system(size: 16, weight: .semibold))
                        .padding(.horizontal, 18).frame(height: 44)
                        .background(Capsule().fill(theme.chrome))
                        .overlay(Capsule().stroke(theme.outline, lineWidth: 1.2))
                        .foregroundStyle(theme.goldWords)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(live.whole)
                .accessibilityIdentifier("walk-finish")
            }
            if paused {
                Text("Paused").font(.system(size: 15, weight: .semibold)).foregroundStyle(theme.numbers)
                    .padding(.horizontal, 14).frame(height: 32)
                    .background(Capsule().fill(theme.chrome))
                    .accessibilityIdentifier("walk-paused")
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
    }

    /// Precise Location off: said plainly, with the way to Settings. The walk keeps going; the time still counts.
    private var roughNotice: some View {
        HStack(spacing: 10) {
            Text("Precise Location is off, so distance can't be measured.")
                .font(.system(size: 14, weight: .medium)).foregroundStyle(theme.numbers)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Settings") {
                if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
            }
            .font(.system(size: 15, weight: .semibold)).foregroundStyle(theme.goldWords)
            .accessibilityIdentifier("walk-precise-settings")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.chrome))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(theme.chromeEdge, lineWidth: 1))
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("walk-rough")
    }

    /// Back to you: only once you've moved the map away (Tyler, Dec 18).
    private var recenter: some View {
        Button {
            following = true
            centered = nil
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
        .padding(.bottom, 8)
    }

    // MARK: - The sheet: Small or Open, nothing between

    private func sheet(small: CGFloat, tall: CGFloat) -> some View {
        VStack(spacing: 0) {
            toggleRow
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Group {
                    if open {
                        openLayout(at: ctx.date)
                    } else {
                        VStack(spacing: 10) {
                            smallLayout(at: ctx.date)
                            if friendLine, let t = live.with { FriendLine(with: t, now: ctx.date, unit: unit, theme: theme) }
                        }
                    }
                }
                // a tick changes digits only: nothing animates on it (the sheet animates on its state alone)
                .transaction { $0.animation = nil }
            }
            .padding(.horizontal, 18)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .background(UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous).fill(theme.card))
        .overlay(UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous).stroke(theme.cardEdge, lineWidth: 1))
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(dark ? 0.5 : 0.12), radius: 16, y: -2)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 10)
            .onChanged { v in drag = v.translation.height }
            .onEnded { v in
                // past halfway, or a quick flick, goes to the other state; otherwise back
                let half = (tall - small) / 2
                let end = v.predictedEndTranslation.height
                let toOpen = open ? !(v.translation.height > half || end > tall) : (-v.translation.height > half || -end > tall)
                withAnimation(settle) {
                    live.sheetOpen = toOpen
                    drag = 0
                }
            })
    }

    /// The grabber, and the one toggle at the top right: "Open" on Small, "Close" on Open.
    private var toggleRow: some View {
        ZStack(alignment: .trailing) {
            Capsule().fill(theme.units.opacity(0.45)).frame(width: 38, height: 5)
                .frame(maxWidth: .infinity, minHeight: 20)
                .accessibilityHidden(true)
            // the whole padded box takes the tap, not just the word
            Button { withAnimation(settle) { live.sheetOpen.toggle() } } label: {
                Text(open ? "Close" : "Open").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.goldWords)
                    .padding(.horizontal, 16).frame(minHeight: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
                .accessibilityLabel(open ? "Close the numbers" : "Open the numbers")
                .accessibilityValue(open ? "open" : "small")
                .accessibilityIdentifier("walk-sheet")
        }
        .padding(.top, 4)
    }

    private func distanceText(_ meters: Double) -> (String, String) {
        // Precise Location off: never a 0.00 that looks measured
        if live.rough && meters < 1 { return ("--", "not measured, Precise Location is off") }
        let d = WalkWords.distance(meters, unit: unit)
        return (d, "\(d) \(unit == .mi ? "miles" : "kilometers")")
    }

    /// Small: one row, time and distance, and Pause.
    private func smallLayout(at now: Date) -> some View {
        let b = live.board
        let secs = Int((b?.moving(at: now) ?? 0).rounded())
        let (d, spoken) = distanceText(b?.meters ?? 0)
        return HStack(spacing: 14) {
            smallStat("Time") { ClockReadout(seconds: secs, size: 30, theme: theme) }
                .accessibilityElement(children: .ignore).accessibilityLabel("Time, \(WalkWords.spoken(secs))")
                .accessibilityIdentifier("walk-time")
            Spacer(minLength: 4)
            smallStat("Distance") { Readout(value: d, widest: "00.00", unit: unit.short, size: 30, theme: theme) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Distance, \(spoken)")
                .accessibilityIdentifier("walk-distance")
            Button(action: paused ? resume : pause) {
                Image(systemName: paused ? "play.fill" : "pause.fill").font(.system(size: 17, weight: .semibold))
                    .frame(width: 46, height: 46)
                    .foregroundStyle(paused ? Color.virtOnGold : theme.goldWords)
                    .background(Circle().fill(paused ? Color.virtGold : Color.clear))
                    .overlay(Circle().stroke(theme.outline, lineWidth: paused ? 0 : 1.2))
                    // the whole circle takes the tap: an outline with a clear middle only took it on the icon
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(paused ? "Resume" : "Pause")
            .accessibilityIdentifier(paused ? "walk-resume" : "walk-pause")
        }
    }

    /// Open: everything.
    private func openLayout(at now: Date) -> some View {
        let b = live.board
        let secs = Int((b?.moving(at: now) ?? 0).rounded())
        let (d, spoken) = distanceText(b?.meters ?? 0)
        return VStack(spacing: 16) {
            HStack(alignment: .top, spacing: 0) {
                stat("Time", spoken: WalkWords.spoken(secs), id: "walk-time") {
                    ClockReadout(seconds: secs, size: 50, theme: theme)
                }
                Rectangle().fill(theme.divider).frame(width: 1, height: 84)
                stat("Distance", spoken: spoken, id: "walk-distance") {
                    Readout(value: d, widest: "00.00", unit: unit.short, size: 50, theme: theme)
                }
            }
            pace(b?.averagePace(now: now))
            pauseButton
            if friendLine, let t = live.with { FriendNumbers(with: t, now: now, unit: unit, theme: theme) }
            if let b { details(b, now: now) }
            // (not once they've finished: nothing is shared any more)
            if friendLine, let t = live.with, t.going(ended: false) || !t.ready {
                Button(action: stopSharing) {
                    Text("Stop sharing with \(t.name)").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(theme.units)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Your walk keeps going")
                .accessibilityIdentifier("walk-stop-sharing")
            }
        }
        .padding(.top, 6)
    }

    private var pauseButton: some View {
        Group {
            if paused {
                Button(action: resume) {
                    Label("Resume", systemImage: "play.fill").font(.system(size: 18, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .foregroundStyle(Color.virtOnGold)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.virtGold))
                        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .accessibilityIdentifier("walk-resume")
            } else {
                Button(action: pause) {
                    Label("Pause", systemImage: "pause.fill").font(.system(size: 18, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .foregroundStyle(theme.goldWords)
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(theme.outline, lineWidth: 1.2))
                        // the whole button takes the tap (Tyler, Dec 19: "I have to hit the word pause"): an outline
                        // with nothing filled behind it only took it on the word
                        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .accessibilityIdentifier("walk-pause")
            }
        }
        .buttonStyle(.plain)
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

    /// Each full unit's time, this one's pace so far, steps, and when it started.
    private func details(_ b: WalkBoard, now: Date) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(theme.divider).frame(height: 1).padding(.bottom, 8)
            // the latest six (the sheet has one fixed height; the summary lists them all)
            // (three with a friend's numbers above them)
            ForEach(b.splits.suffix(friendLine ? 3 : 6), id: \.n) { sp in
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

    /// Small's label over its number, the same words as Open's, smaller.
    private func smallStat<V: View>(_ label: String, @ViewBuilder value: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.2).foregroundStyle(theme.labels)
            value()
        }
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
}

/// The friend's first letter in a thin gold ring, as Friends draws it.
private struct FriendRing: View {
    let name: String
    let size: CGFloat
    let theme: WalkTheme

    var body: some View {
        Text(String(name.prefix(1)).uppercased()).font(.system(size: size * 0.42, weight: .bold, design: .serif))
            .foregroundStyle(theme.goldWords)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(theme.outline, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// Small's one line for the friend (Tyler, Jan 1, 2027: "Just time and distance"): the name, a word when there's one to
/// say ("Paused", "3 min ago"), and how far. Never where they are, never ahead or behind.
struct FriendLine: View {
    let with: WalkTogether
    let now: Date
    let unit: WalkUnit
    let theme: WalkTheme

    var body: some View {
        let l = with.line(now: now)
        VStack(spacing: 8) {
            Rectangle().fill(theme.divider).frame(height: 1)
            HStack(spacing: 10) {
                FriendRing(name: with.name, size: 26, theme: theme)
                Text(with.name).font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(l?.dim == true ? theme.units : theme.numbers).lineLimit(1)
                if let w = l?.word, !w.isEmpty {
                    Text(w).font(.system(size: 15)).foregroundStyle(theme.units).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let m = l?.meters {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(WalkWords.distance(Double(m), unit: unit)).font(.system(size: 18, weight: .semibold).monospacedDigit())
                            .foregroundStyle(l?.dim == true ? theme.units : theme.numbers)
                        Text(unit.short).font(.system(size: 12, weight: .medium)).foregroundStyle(theme.units)
                    }
                    .fixedSize()
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FriendWords.spoken(with, line: l, unit: unit))
        .accessibilityIdentifier("walk-friend")
    }
}

/// Open's part for the friend: the same line's words, then their time, distance and average.
struct FriendNumbers: View {
    let with: WalkTogether
    let now: Date
    let unit: WalkUnit
    let theme: WalkTheme

    var body: some View {
        let l = with.line(now: now)
        let quiet = l?.dim == true
        VStack(spacing: 12) {
            Rectangle().fill(theme.divider).frame(height: 1)
            HStack(spacing: 10) {
                FriendRing(name: with.name, size: 32, theme: theme)
                Text(with.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(quiet ? theme.units : theme.numbers).lineLimit(1)
                Spacer(minLength: 4)
                Text(aside(l)).font(.system(size: 14)).foregroundStyle(theme.units).lineLimit(1)
            }
            if let s = l?.seconds, let m = l?.meters {
                HStack(alignment: .top, spacing: 0) {
                    small("Time", WalkWords.clock(s), "")
                    small("Distance", WalkWords.distance(Double(m), unit: unit), unit.short)
                    small(WalkWords.averageLabel(unit), WalkWords.paceClock(with.averagePace(unit)), "min/\(unit.short)")
                }
                .opacity(quiet ? 0.6 : 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FriendWords.spoken(with, line: l, unit: unit))
        .accessibilityIdentifier("walk-friend-numbers")
    }

    private func aside(_ l: WalkTogether.Line?) -> String {
        if let w = l?.word, !w.isEmpty { return w }
        guard let at = with.startedAt else { return "" }
        return "Started \(Date(timeIntervalSince1970: at / 1_000).formatted(date: .omitted, time: .shortened))"
    }

    private func small(_ label: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.1).foregroundStyle(theme.labels)
                .lineLimit(1).minimumScaleFactor(0.7)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: 21, weight: .semibold).monospacedDigit()).foregroundStyle(theme.numbers)
                if !unit.isEmpty { Text(unit).font(.system(size: 11, weight: .medium)).foregroundStyle(theme.units) }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum FriendWords {
    /// For VoiceOver: "Sam, paused, 22 minutes 6 seconds, 1.14 miles".
    static func spoken(_ t: WalkTogether, line: WalkTogether.Line?, unit: WalkUnit) -> String {
        var out = [t.name]
        if let w = line?.word, !w.isEmpty { out.append(w) }
        if let s = line?.seconds { out.append(WalkWords.spoken(s)) }
        if let m = line?.meters { out.append("\(WalkWords.distance(Double(m), unit: unit)) \(unit == .mi ? "miles" : "kilometers")") }
        return out.joined(separator: ", ")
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

/// Time as a steady clock, "24:18" ("1:04:18" from an hour on), each pair in its own fixed slot so nothing shifts as it
/// ticks (9:59 to 10:00 included). No "min" or "sec" under it (Tyler, Dec 18: "that is common knowledge"); the
/// "TIME" label above it says what it is, and VoiceOver reads it in words.
struct ClockReadout: View {
    let seconds: Int
    let size: CGFloat
    let theme: WalkTheme

    var body: some View {
        let parts = WalkWords.timeParts(seconds)
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                if i > 0 {
                    Text(":").foregroundStyle(theme.units)
                }
                ZStack(alignment: i == 0 ? .trailing : .center) {
                    Text("00").hidden()
                    Text(p.value)
                }
                .foregroundStyle(theme.numbers)
            }
        }
        .font(.system(size: size, weight: .semibold).monospacedDigit())
        .fixedSize()
    }
}

/// A kept route on a full-screen map, read-only (the page's `walk.map`): Apple's map, the route's one line and a small
/// plain dot at each end, with Done. Follows the phone's Light or Dark setting.
struct RouteMapScreen: View {
    let route: KeptRoute
    let done: () -> Void
    private let pts: [CLLocationCoordinate2D]
    private let passes: [[CLLocationCoordinate2D]]
    @Environment(\.colorScheme) private var scheme
    @State private var position: MapCameraPosition = .automatic

    init(route: KeptRoute, done: @escaping () -> Void) {
        self.route = route
        self.done = done
        let line = route.line
        pts = line.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
        passes = RouteLine.passes(line).coordinates
    }

    private var dark: Bool { scheme == .dark }

    var body: some View {
        let theme = WalkTheme(dark: dark)
        ZStack(alignment: .topTrailing) {
            Map(position: $position, interactionModes: [.pan, .zoom]) {
                RouteLines(passes: passes, dark: dark)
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
