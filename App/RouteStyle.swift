import MapKit
import SwiftUI
import UIKit
import VirtCore

/// How a route is drawn, in one place, for the live map, the full-screen map and the route's picture. Tyler, Dec 18,
/// 2026, 12:40 PM: "i want a simple map no extr bubbles, no checkered flag and no start button. just simple"; "i like
/// the single lines". So: Apple's own standard map, one route line (gold on dark, a darker gold on light), a small
/// plain dot at each end, and while live the position dot. Nothing else on the map. Each time over the same stretch is drawn
/// over the last with a thin edge, so two times round look like two (Jan 1, 2027; VirtCore's `RouteLine.passes`).
/// `lineColor(unit:dark:)` is still the one place to change if miles are ever told apart.
enum RouteStyle {
    /// The line's width in points on the live and full-screen maps.
    /// 3 since Jan 1, 2027 (Tyler: a thinner line is fine; passes side by side read apart more easily); 4 before, 5 at first.
    static let lineWidth: CGFloat = 3
    /// The thin edge on each side of the line, in the dots' ring color, as a share of the line's width.
    static let edge: CGFloat = 0.2
    static func edgedWidth(_ line: CGFloat) -> CGFloat { line * (1 + 2 * edge) }
    /// The end dots' and the position dot's size, in points.
    static let endDot: CGFloat = 12
    static let positionDot: CGFloat = 18

    /// The route's color for the given full unit (1, 2, ...): one color.
    static func lineColor(unit n: Int, dark: Bool) -> UIColor {
        _ = n
        return dark ? UIColor(virtHex: Brand.gold) : UIColor(virtHex: darkGold)
    }

    static func line(dark: Bool) -> Color { Color(lineColor(unit: 1, dark: dark)) }

    /// The ring around a dot, so it reads on any tile.
    static func ring(dark: Bool) -> UIColor { dark ? UIColor(virtHex: Brand.page) : .white }

    /// The picture's line: thinner for a small picture (History's rows ask for 320 pixels), up to the maps' own width.
    static func lineWidth(forPictureWidth points: CGFloat) -> CGFloat { min(lineWidth, max(2, points / 75)) }

    /// The light tone's dark gold (3.8:1 on the light map; the designer's contrast table).
    static let darkGold: UInt32 = 0xA8691A
    /// The light tone's page, for a picture drawn with no map (offline).
    static let lightPage: UInt32 = 0xEFEDE8
}

/// The route on a map: each pass over the ones before it, its edge under its line. Square ends, so a pass's edge never
/// shows across the line where it goes on from the one before.
struct RouteLines: MapContent {
    let passes: [[CLLocationCoordinate2D]]
    let dark: Bool

    var body: some MapContent {
        ForEach(passes.indices, id: \.self) { i in
            MapPolyline(coordinates: passes[i])
                .stroke(Color(RouteStyle.ring(dark: dark)), style: StrokeStyle(lineWidth: RouteStyle.edgedWidth(RouteStyle.lineWidth), lineCap: .butt, lineJoin: .round))
            MapPolyline(coordinates: passes[i])
                .stroke(RouteStyle.line(dark: dark), style: StrokeStyle(lineWidth: RouteStyle.lineWidth, lineCap: .round, lineJoin: .round))
        }
    }
}

extension [[[Double]]] {
    /// VirtCore's passes as the map takes them.
    var coordinates: [[CLLocationCoordinate2D]] { map { $0.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) } } }
}

/// A small plain dot: each end of the route, in the line's color with a thin ring. No icon.
struct EndDot: View {
    let dark: Bool
    var size: CGFloat = RouteStyle.endDot

    var body: some View {
        Circle().fill(RouteStyle.line(dark: dark))
            .overlay(Circle().stroke(Color(RouteStyle.ring(dark: dark)), lineWidth: size / 5))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Where you are while it's live: a plain dot in the line's color with a white (or black) ring; gray while paused.
struct PositionDot: View {
    let dark: Bool
    let paused: Bool

    var body: some View {
        Circle().fill(paused ? Color(white: dark ? 0.55 : 0.5) : RouteStyle.line(dark: dark))
            .overlay(Circle().stroke(Color(RouteStyle.ring(dark: dark)), lineWidth: 3))
            .frame(width: RouteStyle.positionDot, height: RouteStyle.positionDot)
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .accessibilityHidden(true)
    }
}
