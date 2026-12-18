import SwiftUI
import UIKit
import VirtCore

/// How a route is drawn, in one place, for the live map, the full-screen map and the route's picture (Tyler, Dec 18,
/// 2026: one route color, gold on dark and a darker gold on light, a start marker, numbered mile markers and a
/// checkered flag; "the gold vs white is too much", so no alternating mile colors). How miles are told apart beyond
/// the numbered markers is still undecided: `lineColor(unit:dark:)` is the one place to change it.
enum RouteStyle {
    /// The line, its thin edge (so it reads on any map tile) and its width, in points.
    static let lineWidth: CGFloat = 5
    static let edgeWidth: CGFloat = 8
    /// Markers, in points.
    static let markerSize: CGFloat = 24
    static let startSize: CGFloat = 26
    static let flagSize: CGFloat = 30

    /// The route's color for the given full unit (1, 2, ...): one color today.
    static func lineColor(unit n: Int, dark: Bool) -> UIColor {
        _ = n
        return dark ? UIColor(virtHex: Brand.gold) : UIColor(virtHex: darkGold)
    }

    static func edgeColor(dark: Bool) -> UIColor {
        dark ? UIColor.black.withAlphaComponent(0.45) : UIColor.white.withAlphaComponent(0.85)
    }

    /// The light tone's dark gold (3.8:1 on the light map; the designer's contrast table).
    static let darkGold: UInt32 = 0xA8691A
    /// The light tone's ink, and its page.
    static let ink: UInt32 = 0x34312B
    static let lightPage: UInt32 = 0xEFEDE8

    /// The numbered marker: filled in the route's color, its number on it.
    static func markerFill(dark: Bool) -> Color { Color(lineColor(unit: 1, dark: dark)) }
    static func markerText(dark: Bool) -> Color { dark ? Color.virtOnGold : .white }
    /// The start: a cream disc with a black play triangle (light: an ink disc with a white triangle).
    static func startFill(dark: Bool) -> Color { dark ? Color.virtText : Color(virtHex: ink) }
    static func startGlyph(dark: Bool) -> Color { dark ? .black : .white }
    /// The finish flag's two squares.
    static func flagLight(dark: Bool) -> Color { dark ? Color.virtText : .white }
    static func flagDark(dark: Bool) -> Color { dark ? .black : Color(virtHex: ink) }
    /// You: the route's color, gray while paused.
    static func you(dark: Bool, paused: Bool) -> Color {
        paused ? Color(white: dark ? 0.55 : 0.5) : Color(lineColor(unit: 1, dark: dark))
    }
}

/// The start: a disc with a play triangle.
struct StartMarker: View {
    let dark: Bool

    var body: some View {
        ZStack {
            Circle().fill(RouteStyle.startFill(dark: dark))
            Image(systemName: "play.fill").font(.system(size: RouteStyle.startSize * 0.42, weight: .bold))
                .foregroundStyle(RouteStyle.startGlyph(dark: dark)).offset(x: 1)
        }
        .frame(width: RouteStyle.startSize, height: RouteStyle.startSize)
        .overlay(Circle().stroke(Color.black.opacity(dark ? 0.5 : 0.15), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
        .accessibilityHidden(true)
    }
}

/// A full mile's (or kilometer's) marker: its number on a round badge in the route's color.
struct UnitMarker: View {
    let n: Int
    let dark: Bool

    var body: some View {
        Text("\(n)")
            .font(.system(size: n < 10 ? 13 : 11, weight: .bold, design: .rounded))
            .foregroundStyle(RouteStyle.markerText(dark: dark))
            .frame(width: RouteStyle.markerSize, height: RouteStyle.markerSize)
            .background(Circle().fill(RouteStyle.markerFill(dark: dark)))
            .overlay(Circle().stroke(dark ? Color.black.opacity(0.55) : Color.white, lineWidth: 1.5))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .dynamicTypeSize(.large)
            .accessibilityHidden(true)
    }
}

/// The finish: a checkered flag standing on the last point (its pole's foot is the bottom-left corner).
struct FinishFlag: View {
    let dark: Bool

    var body: some View {
        let s = RouteStyle.flagSize
        ZStack(alignment: .bottomLeading) {
            Rectangle().fill(RouteStyle.flagDark(dark: dark)).frame(width: 2, height: s)
                .overlay(Rectangle().stroke(RouteStyle.flagLight(dark: dark).opacity(0.6), lineWidth: 0.5))
            Checker(light: RouteStyle.flagLight(dark: dark), dark: RouteStyle.flagDark(dark: dark))
                .frame(width: s * 0.62, height: s * 0.42)
                .overlay(Rectangle().stroke(RouteStyle.flagDark(dark: dark), lineWidth: 0.75))
                .offset(x: 2, y: -s * 0.56)
        }
        .frame(width: s, height: s, alignment: .bottomLeading)
        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
        .accessibilityHidden(true)
    }

    private struct Checker: View {
        let light: Color
        let dark: Color

        var body: some View {
            Canvas { ctx, size in
                let cols = 4, rows = 3
                let w = size.width / CGFloat(cols), h = size.height / CGFloat(rows)
                for r in 0..<rows {
                    for c in 0..<cols {
                        let rect = CGRect(x: CGFloat(c) * w, y: CGFloat(r) * h, width: w, height: h)
                        ctx.fill(Path(rect), with: .color((r + c) % 2 == 0 ? light : dark))
                    }
                }
            }
        }
    }
}

/// You, on the live map: a dot in the route's color with a soft light, and a cone the way you're going (course, from
/// the fixes; none when standing still). Gray while paused.
struct YouDot: View {
    let dark: Bool
    let paused: Bool
    /// Degrees clockwise from north (the map stays north up).
    let heading: Double?

    var body: some View {
        let c = RouteStyle.you(dark: dark, paused: paused)
        ZStack {
            Circle().fill(c.opacity(0.22)).frame(width: 46, height: 46)
            if let h = heading, !paused {
                Cone().fill(LinearGradient(colors: [c.opacity(0.55), c.opacity(0)], startPoint: .bottom, endPoint: .top))
                    .frame(width: 34, height: 30)
                    .offset(y: -15)
                    .rotationEffect(.degrees(h))
            }
            Circle().fill(c).frame(width: 18, height: 18)
                .overlay(Circle().stroke(dark ? Color.black.opacity(0.6) : .white, lineWidth: 2.5))
        }
        .frame(width: 60, height: 60)
        .accessibilityHidden(true)
    }

    private struct Cone: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.midX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.midX, y: r.minY - r.height * 0.25))
            p.closeSubpath()
            return p
        }
    }
}
