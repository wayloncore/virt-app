import XCTest
@testable import VirtCore

/// A sent walk's map (docs/walk-send-map.md). Every route here is invented, around 0, 0 in the ocean.
final class RouteShareTests: XCTestCase {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    func source(_ path: String) -> String { (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? "" }

    /// Blocks of an invented grid, a point every 2 m, with a wobble.
    func grid(blocks: Int) -> [[Double]] {
        let m = 1 / 111_195.0
        var out: [[Double]] = [], n = 0.0, e = 0.0
        for b in 0..<blocks {
            for i in 0..<60 {
                if b % 2 == 0 { n += 2 } else { e += b % 4 == 1 ? 2 : -2 }
                out.append([(n + sin(Double(i)) * 1.5) * m, (e + cos(Double(i) * 1.7) * 1.5) * m])
            }
        }
        return out
    }
    func kept(_ p: [[Double]], received: Bool? = nil) -> KeptRoute { KeptRoute(id: "walk-1234567890", finishedAt: 1, points: p, received: received) }
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testTheEncodingIsGooglesOwn() {
        // the example in Google's description of the format
        let p = [[38.5, -120.2], [40.7, -120.95], [43.252, -126.453]]
        XCTAssertEqual(Polyline.encode(p), "_p~iF~ps|U_ulLnnqC_mqNvxq`@")
        XCTAssertEqual(Polyline.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@", most: 10), p)
    }

    func testTheEndsOfTheEarthGoThereAndBack() {
        let p = [[90.0, 180.0], [-90.0, -180.0], [90.0, 180.0], [0.0, 0.0]]
        XCTAssertEqual(Polyline.decode(Polyline.encode(p), most: 10), p)
    }

    func testWhatIsntALineIsRefused() {
        for bad in ["", "_p~iF", "_p~iF~ps|U_", " ", "é", "~~~~~~~~~~~~~~", String(repeating: "~", count: 200)] {
            XCTAssertNil(Polyline.decode(bad, most: 10), bad)
        }
        XCTAssertNil(Polyline.decode(Polyline.encode([[0, 0], [1, 1], [2, 2]]), most: 2), "too many points")
    }

    func testTheLineSentDrawsTheSameAndIsSmall() throws {
        let r = kept(grid(blocks: 40))  // about 5 km
        let s = try XCTUnwrap(RouteShare.line(of: r))
        let got = try XCTUnwrap(Polyline.decode(s, most: RouteShare.maxPoints))
        XCTAssertLessThan(s.utf8.count, 4_000)
        XCTAssertLessThan(got.count, r.points.count / 4)
        for p in r.line { XCTAssertLessThan(RouteGeometry.distance(from: p, toLine: got), 2, "within 2 m of the line Virt draws") }
        XCTAssertLessThan(RouteGeometry.meters(got.first!, r.points.first!), 2)
        XCTAssertLessThan(RouteGeometry.meters(got.last!, r.points.last!), 2)
    }

    func testTheLongestWalkFitsTheCaps() throws {
        let s = try XCTUnwrap(RouteShare.line(of: kept(grid(blocks: 330))))
        XCTAssertLessThanOrEqual(s.utf8.count, RouteShare.maxCharacters)
        XCTAssertLessThanOrEqual(try XCTUnwrap(Polyline.decode(s, most: 100_000)).count, RouteShare.maxPoints)
    }

    func testNothingToDrawAndAFriendsRouteAreNeverSent() {
        XCTAssertNil(RouteShare.line(of: kept([])))
        XCTAssertNil(RouteShare.line(of: kept([[0, 0], [0, 0]])))
        XCTAssertNil(RouteShare.line(of: kept(grid(blocks: 4), received: true)), "theirs to keep, never to send on")
    }

    func testTheBodyHasTheLineAndNothingElse() throws {
        let line = try XCTUnwrap(RouteShare.line(of: kept(grid(blocks: 4))))
        let j = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(RouteShare.body(item: "abcdefgh2345", line: line))) as? [String: Any])
        XCTAssertEqual(Set(j.keys), ["v", "item", "line"])
        XCTAssertEqual(RouteShare.url.absoluteString, "https://app.virtstrength.com/live/train/friends/walk-map")
        XCTAssertEqual(RouteShare.getURL(item: "abcdefgh2345").absoluteString, "https://app.virtstrength.com/live/train/friends/walk-map?item=abcdefgh2345")
    }

    func testAReceivedRouteDrawsAsSentAndReadsBack() throws {
        let line = try XCTUnwrap(RouteShare.line(of: kept(grid(blocks: 6))))
        let body = try XCTUnwrap(RouteShare.body(item: "abcdefgh2345", line: line))
        let r = try XCTUnwrap(RouteShare.route(from: body, id: "walk-from-abcdefgh2345", now: now))
        XCTAssertEqual(r.line, Polyline.decode(line, most: 2_000), "not smoothed a second time")
        XCTAssertEqual(KeptRoute.decode(r.encoded()), r)
        XCTAssertNil(r.startedAt)
        // the build before: the same file without the field it doesn't know
        struct Before: Decodable { var v: Int; var id: String; var finishedAt: Double; var points: [[Double]]; var unit: String? }
        XCTAssertEqual(try JSONDecoder().decode(Before.self, from: XCTUnwrap(r.encoded())).points, r.points)
        // and a route it kept reads here as the person's own
        XCTAssertNil(KeptRoute.decode(kept(grid(blocks: 2)).encoded())?.received)
    }

    func testAHostileAnswerIsNothing() {
        func read(_ o: [String: Any]) -> KeptRoute? {
            RouteShare.route(from: try! JSONSerialization.data(withJSONObject: o), id: "walk-from-abcdefgh2345", now: now)
        }
        let good = Polyline.encode([[0, 0], [0.01, 0.01]])
        XCTAssertNotNil(read(["v": 1, "line": good]))
        XCTAssertNil(read(["v": 2, "line": good]))
        XCTAssertNil(read(["line": good]))
        XCTAssertNil(read(["v": 1, "line": Polyline.encode([[0, 0], [0, 0]])]), "nothing to draw")
        XCTAssertNil(read(["v": 1, "line": [1, 2]]))
        XCTAssertNil(read(["v": 1, "line": String(repeating: "??", count: 20_000)]))
        XCTAssertNil(RouteShare.route(from: Data("not json".utf8), id: "walk-from-abcdefgh2345", now: now))
        XCTAssertNil(RouteShare.route(from: Data("{\"v\":1,\"line\":\"\(good)\"}".utf8), id: "../x", now: now))
    }

    func testThePagesMessages() {
        let ok: [String: Any] = ["type": "walk.route.send", "id": "walk-1234567890", "item": "abcdefgh2345"]
        XCTAssertEqual(RouteShareMessage.decode(object: ok), .send(id: "walk-1234567890", item: "abcdefgh2345"))
        XCTAssertEqual(RouteShareMessage.decode(object: ok.merging(["type": "walk.route.get"]) { $1 }), .get(id: "walk-1234567890", item: "abcdefgh2345"))
        for bad in ["", "ABCDEFGH", "short", "abcdefgh'); x(", String(repeating: "a", count: 25)] {
            XCTAssertNil(RouteShareMessage.decode(object: ok.merging(["item": bad]) { $1 }), bad)
        }
        XCTAssertNil(RouteShareMessage.decode(object: ok.merging(["id": "a/../b12345"]) { $1 }))
        XCTAssertTrue(RouteShareMessage.isMessage(object: ["type": "walk.route.get"]), "a bad one never goes on to the walk's messages")
        XCTAssertFalse(RouteShareMessage.isMessage(object: ["type": "walk.keep"]))
        // an older build reads these as no walk message it knows
        XCTAssertNil(WalkMessage.decode(object: ok))
    }

    func testThePageHearsOneWordAndNoPlace() {
        let s = RouteShareAnswer(to: .get(id: "walk-from-abcdefgh2345", item: "abcdefgh2345"), state: .stored).script
        XCTAssertEqual(s, "window.dispatchEvent(new CustomEvent('kinetic:walk-route', { detail: { op: 'get', id: 'walk-from-abcdefgh2345', item: 'abcdefgh2345', state: 'stored' } }));")
        XCTAssertEqual(RouteShareAnswer.State.noRoute.rawValue, "none")
    }

    func testWhatAnAnswerMeans() {
        XCTAssertNil(RouteShare.refusal(status: 200))
        for s in [400, 403, 404, 409, 410, 413] { XCTAssertEqual(RouteShare.refusal(status: s), .gone, "\(s)") }
        for s in [0, 302, 401, 408, 429, 500, 503] { XCTAssertEqual(RouteShare.refusal(status: s), .failed, "\(s)") }
    }

    func testAPhoneThatChangedHandsKeepsNothing() {
        XCTAssertTrue(RouteShare.stillTheirs(tokenThen: "a", tokenNow: "a", markThen: "m", markNow: "m"))
        XCTAssertFalse(RouteShare.stillTheirs(tokenThen: "a", tokenNow: nil, markThen: "m", markNow: "m"))
        XCTAssertFalse(RouteShare.stillTheirs(tokenThen: "a", tokenNow: "b", markThen: "m", markNow: "m"))
        XCTAssertFalse(RouteShare.stillTheirs(tokenThen: "a", tokenNow: "a", markThen: "m", markNow: "n"))
    }

    func testThePageIsToldOnlyForSomeoneSignedIn() {
        XCTAssertTrue(RouteShare.tellsPage(door: .friend, guest: false))
        XCTAssertFalse(RouteShare.tellsPage(door: .friend, guest: true))
        XCTAssertFalse(RouteShare.tellsPage(door: .tyler, guest: false))
        XCTAssertFalse(RouteShare.tellsPage(door: nil, guest: false))
        XCTAssertTrue(PageStart.script(build: 127, sendMap: true).contains("app.walkSendMap = true;"))
        XCTAssertFalse(PageStart.script(build: 127).contains("walkSendMap"))
    }

    /// One file sends or takes in a route, it logs nothing, and the privacy manifest says precise location is collected.
    func testOneFileSendsARouteAndTheManifestSaysSo() throws {
        let app = root.appendingPathComponent("App")
        for n in try FileManager.default.contentsOfDirectory(atPath: app.path).filter({ $0.hasSuffix(".swift") }) {
            let t = source("App/" + n)
            let sends = t.contains("RouteShare.url") || t.contains("RouteShare.line") || t.contains("Polyline.")
            XCTAssertEqual(sends, n == "RouteShare.swift", n)
        }
        let courier = source("App/RouteShare.swift")
        for w in ["print(", "NSLog", "os_log", "Logger", "UserDefaults", "URLSession", "evaluateJavaScript"] { XCTAssertFalse(courier.contains(w), w) }
        let manifest = source("Privacy/App/PrivacyInfo.xcprivacy")
        let parts = manifest.components(separatedBy: "NSPrivacyCollectedDataTypePreciseLocation")
        XCTAssertEqual(parts.count, 2)
        let entry = parts[1].components(separatedBy: "</dict>")[0]
        XCTAssertTrue(entry.contains("<key>NSPrivacyCollectedDataTypeLinked</key>\n\t\t\t<true/>"))
        XCTAssertTrue(entry.contains("<key>NSPrivacyCollectedDataTypeTracking</key>\n\t\t\t<false/>"))
        XCTAssertTrue(entry.contains("PurposeAppFunctionality"))
        XCTAssertFalse(source("Privacy/Widget/PrivacyInfo.xcprivacy").contains("Location"))
    }
}
