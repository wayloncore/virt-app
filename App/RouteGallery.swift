#if DEBUG
import SwiftUI
import VirtCore

/// The test build's route gallery (`-uitest-routes`): made-up routes that pass the same stretch more than once (Jan 1,
/// 2027), on the full-screen map, the live map and the page's pictures (History's 320 pixels, the summary's 780), dark
/// then light, for the Mac run's screenshots. "Next" goes to the next page. The routes are invented, in empty desert.
struct RouteGallery: View {
    static let names = ["street", "block", "pond", "eight"]
    static let pages: [(dark: Bool, name: String)] = [true, false].flatMap { d in (names + ["live", "pictures"]).map { (d, $0) } }

    @State private var at = 0

    var body: some View {
        let p = Self.pages[at]
        ZStack(alignment: .bottomLeading) {
            Group {
                switch p.name {
                case "live": LiveRoute(points: Self.points("block"))
                case "pictures": RoutePictureList(dark: p.dark)
                default: RouteMapScreen(route: Self.route(p.name), done: {})
                }
            }
            .id(at)
            Button("Next") { at = min(at + 1, Self.pages.count - 1) }
                .font(.system(size: 12)).padding(8)
                .accessibilityIdentifier("route-next")
        }
        .preferredColorScheme(p.dark ? .dark : .light)
    }

    static func route(_ name: String) -> KeptRoute {
        KeptRoute(id: "walk_gallery_\(name)", finishedAt: 1_798_800_000_000, points: points(name))
    }

    /// The route in meters, walked with the slow sideways drift GPS has, a kept point every 3 m.
    static func points(_ name: String) -> [[Double]] {
        let circle: (Double, Double, Double, Double) -> [(Double, Double)] = { r, x, from, turns in
            (0...Int(abs(turns) * 48)).map { i in
                let a = from + (turns < 0 ? -1 : 1) * Double(i) * .pi / 24
                return (x + r * cos(a), r * sin(a))
            }
        }
        var way: [(Double, Double)]
        switch name {
        case "street": way = [(0, 0), (200, 30), (0, 0), (200, 30)]
        case "block":
            let lap: [(Double, Double)] = [(0, 0), (110, 0), (110, 75), (0, 75)]
            way = lap + lap + lap + [(0, 0)]
        case "pond": way = circle(32, 0, 0, 2)
        default: way = circle(35, -35, 0, 1) + circle(35, 35, .pi, -1) + circle(35, -35, 0, 1)
        }
        let lat0 = 23.5, lon0 = 12.0, k = 111_195.0, kx = k * cos(lat0 * .pi / 180)
        var out: [[Double]] = [], s = 0.0
        for (a, b) in zip(way, way.dropFirst()) {
            let d = hypot(b.0 - a.0, b.1 - a.1), n = max(1, Int((d / 3).rounded()))
            for i in 0..<n {
                let f = Double(i) / Double(n), t = s + d * f
                let dx = 1.8 * sin(t / 37 + 1) + 1.1 * sin(t / 13.7), dy = 1.8 * sin(t / 31 + 2.2) + 1.1 * sin(t / 11.3 + 0.5)
                out.append([lat0 + (a.1 + (b.1 - a.1) * f + dy) / k, lon0 + (a.0 + (b.0 - a.0) * f + dx) / kx])
            }
            s += d
        }
        return out
    }
}

/// The live map with the route growing under it, as a walk does, stopping part way round the third lap.
private struct LiveRoute: View {
    let points: [[Double]]
    @StateObject private var live = WalkLive()

    var body: some View {
        WalkMapScreen(live: live, minimize: {}, pause: {}, resume: {}, finish: {})
            .task {
                let board = WalkBoard(id: "walk_gallery_live", title: "Walk", now: Date(), options: WalkStartOptions(unit: .mi))
                for n in stride(from: 10, through: points.count * 17 / 20, by: 12) {
                    live.update(board: board, route: Array(points.prefix(n)))
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
    }
}

/// The page's pictures at the size they show: 320 pixels (History's rows), then 780.
private struct RoutePictureList: View {
    let dark: Bool
    @State private var images: [String: UIImage] = [:]

    var body: some View {
        VStack(spacing: 8) {
            LazyVGrid(columns: [GridItem(), GridItem()], spacing: 8) { ForEach(RouteGallery.names, id: \.self) { picture($0, 320) } }
            ForEach(["street", "block"], id: \.self) { picture($0, 780) }
        }
        .padding(.top, 50)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(uiColor: dark ? UIColor(virtHex: Brand.page) : .white))
        .ignoresSafeArea()
    }

    private func picture(_ name: String, _ w: Int) -> some View {
        let key = "\(name)\(w)"
        return Group {
            if let i = images[key] { Image(uiImage: i) } else { Color.clear.frame(width: 100, height: 70) }
        }
        .task {
            guard let r = RoutePicture.request(URL(string: "virt-app://route/walk_gallery_\(name).png?theme=\(dark ? "dark" : "light")&w=\(w)")) else { return }
            RoutePictures.shared.render(RouteGallery.route(name), r) { data, _ in
                images[key] = data.flatMap { UIImage(data: $0, scale: max(2, UIScreen.main.scale)) }
            }
        }
    }
}
#endif
