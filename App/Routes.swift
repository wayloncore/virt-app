import MapKit
import SwiftUI
import UIKit
import VirtCore

/// Walk or run's kept routes on this phone (Tyler, Dec 18, 2026; the rules are VirtCore's KeptRoutes.swift):
/// Application Support/Walks/finished/<account mark>/ until the page says Save walk or Discard (or 24 hours pass),
/// then kept/<account mark>/ until the walk is deleted in History or the account is deleted. Each route's pictures sit
/// beside it and go with it. Written "until first unlock"; never logged, never sent, never in UserDefaults. Only the
/// signed-in account's mark is ever read (`owner`), so another account on this phone never sees them; a sign-out keeps
/// them under their mark.
@MainActor final class RouteStore {
    static let shared = RouteStore()

    /// Whoever is signed in now (ShellController keeps it current: VirtCore's `RouteOwner.mark`); nil with nobody
    /// signed in, or a guest. Nothing is kept or served without it.
    var owner: String?
    private let fm = FileManager.default
    private var lastCleanup: Date?
    /// For the test build's status line: what the last answer to the page did.
    private(set) var note = "none"

    private var root: URL? {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Walks", isDirectory: true)
    }

    private func folder(_ f: RoutePlan.Folder, _ mark: String) -> URL? {
        guard RouteOwner.isMark(mark) else { return nil }
        return root?.appendingPathComponent(f.rawValue, isDirectory: true).appendingPathComponent(mark, isDirectory: true)
    }

    private func names(in dir: URL) -> [String] { (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] }

    private func write(_ data: Data, to url: URL) -> Bool {
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }

    // MARK: - A walk that just ended

    /// The finished walk's route, waiting for the page's answer. True when it's on the phone.
    func writeFinished(_ r: KeptRoute, mark: String) -> Bool {
        guard let dir = folder(.finished, mark), let data = r.encoded() else { return false }
        // a picture made for an earlier copy of this id is out of date
        for n in RoutePlan.files(of: r.id, in: names(in: dir)) where n.hasSuffix(".png") { try? fm.removeItem(at: dir.appendingPathComponent(n)) }
        let ok = write(data, to: dir.appendingPathComponent(RoutePlan.fileName(id: r.id)))
        note = ok ? "finished" : "finish failed"
        return ok
    }

    // MARK: - The page's answers (the signed-in account's routes only)

    /// Save walk: finished moves to kept, its pictures with it.
    func keep(id: String) {
        guard let mark = owner, let from = folder(.finished, mark), let to = folder(.kept, mark) else { note = "keep: nobody"; return }
        let inFinished = fm.fileExists(atPath: from.appendingPathComponent(RoutePlan.fileName(id: id)).path)
        let inKept = fm.fileExists(atPath: to.appendingPathComponent(RoutePlan.fileName(id: id)).path)
        switch RoutePlan.keep(inFinished: inFinished, inKept: inKept) {
        case .missing: note = "keep: none"
        case .already: note = "kept"
        case .move:
            try? fm.createDirectory(at: to, withIntermediateDirectories: true)
            for n in RoutePlan.files(of: id, in: names(in: to)) { try? fm.removeItem(at: to.appendingPathComponent(n)) }
            for n in RoutePlan.files(of: id, in: names(in: from)) {
                try? fm.moveItem(at: from.appendingPathComponent(n), to: to.appendingPathComponent(n))
            }
            note = fm.fileExists(atPath: to.appendingPathComponent(RoutePlan.fileName(id: id)).path) ? "kept" : "keep failed"
        }
    }

    /// Discard (finished or kept) and History's delete: the route and its pictures go.
    func remove(id: String) {
        guard let mark = owner else { note = "remove: nobody"; return }
        for f in RoutePlan.Folder.allCases {
            guard let dir = folder(f, mark) else { continue }
            for n in RoutePlan.files(of: id, in: names(in: dir)) { try? fm.removeItem(at: dir.appendingPathComponent(n)) }
        }
        note = "removed"
    }

    /// The signed-in account's route with this id, and the folder it's in (kept first).
    func find(_ id: String) -> (route: KeptRoute, folder: URL)? {
        guard let mark = owner else { return nil }
        for f in [RoutePlan.Folder.kept, .finished] {
            guard let dir = folder(f, mark) else { continue }
            if let r = KeptRoute.decode(try? Data(contentsOf: dir.appendingPathComponent(RoutePlan.fileName(id: id)))), r.id == id {
                return (r, dir)
            }
        }
        return nil
    }

    /// Delete account: every route kept or waiting under the account's marks.
    func deleteAccount(marks: [String]) {
        for m in marks {
            for f in RoutePlan.Folder.allCases { if let dir = folder(f, m) { try? fm.removeItem(at: dir) } }
        }
        note = "account deleted"
    }

    /// The test build's reset: every route on the phone.
    func forgetAll() {
        guard let root else { return }
        for f in RoutePlan.Folder.allCases { try? fm.removeItem(at: root.appendingPathComponent(f.rawValue)) }
    }

    // MARK: - Cleaning up

    /// At launch and when Virt comes forward (at most hourly): finished routes nobody answered for 24 hours, damaged
    /// files, pictures with no route, and anything that isn't Virt's go (VirtCore's `RoutePlan.cleanup`). Every
    /// account's, since a finished route waits for nobody once its day is up. Kept routes stay, however old.
    func cleanUp(now: Date = Date(), force: Bool = false) {
        if !force, let l = lastCleanup, now.timeIntervalSince(l) < 3_600 { return }
        lastCleanup = now
        guard let root else { return }
        for f in RoutePlan.Folder.allCases {
            let base = root.appendingPathComponent(f.rawValue, isDirectory: true)
            for mark in names(in: base) {
                let dir = base.appendingPathComponent(mark, isDirectory: true)
                guard RouteOwner.isMark(mark) else { try? fm.removeItem(at: dir); continue }
                let list = names(in: dir)
                let gone = RoutePlan.cleanup(folder: f, names: list, finishedAt: { id in
                    KeptRoute.decode(try? Data(contentsOf: dir.appendingPathComponent(RoutePlan.fileName(id: id))))
                        .map { Date(timeIntervalSince1970: $0.finishedAt / 1000) }
                }, now: now)
                for n in gone { try? fm.removeItem(at: dir.appendingPathComponent(n)) }
                if gone.count == list.count { try? fm.removeItem(at: dir) }
            }
        }
    }

    /// For the test build's status line: the signed-in account's routes, kept and waiting.
    var status: String {
        guard let mark = owner else { return "routes nobody" }
        let count: (RoutePlan.Folder) -> Int = { f in
            self.folder(f, mark).map { self.names(in: $0).filter { $0.hasSuffix(".json") }.count } ?? 0
        }
        return "routes kept \(count(.kept)) finished \(count(.finished)) (\(note))"
    }
}

/// The route's picture for the page (VirtCore's `RoutePicture`): Apple's map (MKMapSnapshotter, in the theme asked
/// for) with the route, the start marker, the numbered markers and the checkered flag drawn on top, made on the phone.
/// Cached beside the route and deleted with it. Offline (no map tiles), the route alone on the theme's plain
/// background, never cached, so the next ask with a signal gets the map.
@MainActor final class RoutePictures {
    static let shared = RoutePictures()
    /// For the test build's status line.
    private(set) var served = 0
    private(set) var refused = 0

    func png(for r: RoutePicture.Request, done: @escaping @MainActor (Data?) -> Void) {
        guard let found = RouteStore.shared.find(r.id), found.route.drawable else {
            refused += 1
            return done(nil)
        }
        let cache = found.folder.appendingPathComponent(RoutePlan.pictureName(r))
        if let d = try? Data(contentsOf: cache) {
            served += 1
            return done(d)
        }
        render(found.route, r) { [weak self] data, real in
            if let data, real {
                try? data.write(to: cache, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
            if data != nil { self?.served += 1 } else { self?.refused += 1 }
            done(data)
        }
    }

    /// The picture as PNG, and whether it has Apple's map under it (false: drawn offline on a plain background).
    func render(_ route: KeptRoute, _ r: RoutePicture.Request, done: @escaping @MainActor (Data?, Bool) -> Void) {
        let dark = r.theme == .dark
        let scale = max(2, UIScreen.main.scale)
        let size = CGSize(width: CGFloat(r.width) / scale, height: CGFloat(r.height) / scale)
        let options = MKMapSnapshotter.Options()
        options.mapRect = Self.frame(route.points, size: size)
        options.size = size
        options.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        options.pointOfInterestFilter = .excludingAll
        options.traitCollection = UITraitCollection { t in
            t.userInterfaceStyle = dark ? .dark : .light
            t.displayScale = scale
        }
        let snapshotter = MKMapSnapshotter(options: options)
        snapshotter.start(with: .main) { snap, _ in
            MainActor.assumeIsolated {
                let rect = options.mapRect
                let point: (CLLocationCoordinate2D) -> CGPoint = { c in
                    if let snap { return snap.point(for: c) }
                    // offline: the same frame, by hand (MKMapPoint is a flat projection)
                    let p = MKMapPoint(c)
                    return CGPoint(x: (p.x - rect.minX) / rect.width * size.width, y: (p.y - rect.minY) / rect.height * size.height)
                }
                let image = Self.draw(route, size: size, scale: scale, dark: dark, base: snap?.image, point: point)
                done(image.pngData(), snap != nil)
                _ = snapshotter  // held until its answer
            }
        }
    }

    /// The map's frame: the route with room around it (a fifth on each side, at least about 250 m across), shaped to
    /// the picture.
    static func frame(_ points: [[Double]], size: CGSize) -> MKMapRect {
        let mp = points.map { MKMapPoint(CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1])) }
        guard let first = mp.first else { return MKMapRect.world }
        var rect = MKMapRect(origin: first, size: MKMapSize(width: 0, height: 0))
        for p in mp.dropFirst() { rect = rect.union(MKMapRect(origin: p, size: MKMapSize(width: 0, height: 0))) }
        let least = 250 * MKMapPointsPerMeterAtLatitude(points[0][0])
        var w = max(rect.width * 1.4, least), h = max(rect.height * 1.4, least)
        let aspect = Double(size.width / max(1, size.height))
        if w / h > aspect { h = w / aspect } else { w = h * aspect }
        return MKMapRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }

    /// The route and its markers over the map (or the theme's plain background).
    static func draw(_ route: KeptRoute, size: CGSize, scale: CGFloat, dark: Bool, base: UIImage?,
                     point: @escaping (CLLocationCoordinate2D) -> CGPoint) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let coords = route.points.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
        let markers = (route.markers ?? []).map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
        let stamp: (AnyView) -> UIImage? = { view in
            let r = ImageRenderer(content: view.environment(\.colorScheme, dark ? .dark : .light))
            r.scale = scale
            return r.uiImage
        }
        // the markers are SwiftUI's (RouteStyle.swift), drawn once each before the picture
        let start = stamp(AnyView(StartMarker(dark: dark)))
        let flag = stamp(AnyView(FinishFlag(dark: dark)))
        let numbered = markers.indices.map { stamp(AnyView(UnitMarker(n: $0 + 1, dark: dark))) }
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            if let base {
                base.draw(in: CGRect(origin: .zero, size: size))
            } else {
                UIColor(virtHex: dark ? Brand.surface : RouteStyle.lightPage).setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
            }
            let path = UIBezierPath()
            for (i, c) in coords.enumerated() {
                let p = point(c)
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            RouteStyle.edgeColor(dark: dark).setStroke()
            path.lineWidth = RouteStyle.edgeWidth
            path.stroke()
            RouteStyle.lineColor(unit: 1, dark: dark).setStroke()
            path.lineWidth = RouteStyle.lineWidth
            path.stroke()
            func put(_ img: UIImage?, at c: CLLocationCoordinate2D, anchor: CGPoint = CGPoint(x: 0.5, y: 0.5)) {
                guard let img else { return }
                let p = point(c)
                img.draw(at: CGPoint(x: p.x - img.size.width * anchor.x, y: p.y - img.size.height * anchor.y))
            }
            if let s = coords.first { put(start, at: s) }
            for (i, c) in markers.enumerated() { put(numbered[i], at: c) }
            // the flag's pole stands on the last point
            if let e = coords.last { put(flag, at: e, anchor: CGPoint(x: 0.04, y: 1)) }
        }
    }
}
