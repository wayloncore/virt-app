import XCTest
@testable import VirtCore

/// Adding a friend inside Virt (Tyler, Dec 17, 2026; docs/friends-2026-12.md): a friend's link (a universal link) or a
/// scanned code is checked here, held on the phone until the page can take it, and handed over as `kinetic:link` or
/// answered as `kinetic:scan`. Only `/f/` and a code, and an optional `s`, ever reach the page.
final class FriendLinkTests: XCTestCase {
    func path(_ s: String) -> String? { URL(string: s).flatMap(FriendLink.path(from:)) }

    // MARK: - The check

    func testAFriendsLinkKeepsOnlyItsPathAndS() {
        XCTAssertEqual(path("https://app.virtstrength.com/f/Ab12-cd"), "/f/Ab12-cd")
        XCTAssertEqual(path("https://virtstrength.com/f/Ab12-cd"), "/f/Ab12-cd", "the website's own address too")
        XCTAssertEqual(path("https://app.virtstrength.com/f/Ab12-cd?s=x_Y-9"), "/f/Ab12-cd?s=x_Y-9")
        XCTAssertEqual(path("https://app.virtstrength.com/f/Ab12-cd/"), "/f/Ab12-cd", "one trailing slash")
        XCTAssertEqual(path("https://APP.VirtStrength.com/f/abcd"), "/f/abcd", "a host in capitals is the same host")
        XCTAssertEqual(path("HTTPS://virtstrength.com/f/abcd"), "/f/abcd")
        // everything else about the link is dropped
        XCTAssertEqual(path("https://virtstrength.com/f/Ab12-cd?s=x_Y-9&utm_source=qr#top"), "/f/Ab12-cd?s=x_Y-9")
        XCTAssertEqual(path("https://virtstrength.com/f/Ab12-cd?utm_source=qr&s=abc"), "/f/Ab12-cd?s=abc", "s anywhere in the query")
        XCTAssertEqual(path("https://virtstrength.com/f/Ab12-cd?ref=1"), "/f/Ab12-cd")
        XCTAssertEqual(path("https://virtstrength.com/f/Ab12-cd#s=abc"), "/f/Ab12-cd", "a fragment is never read")
        // the code's length: 4 to 16
        XCTAssertEqual(path("https://virtstrength.com/f/abcd"), "/f/abcd")
        XCTAssertEqual(path("https://virtstrength.com/f/" + String(repeating: "a", count: 16)), "/f/" + String(repeating: "a", count: 16))
        XCTAssertNil(path("https://virtstrength.com/f/abc"))
        XCTAssertNil(path("https://virtstrength.com/f/" + String(repeating: "a", count: 17)))
    }

    func testAnythingElseIsNotAFriendsLink() {
        for bad in [
            "http://app.virtstrength.com/f/abcd",            // https only
            "https://www.virtstrength.com/f/abcd",           // not one of the two hosts
            "https://train.time2play.live/f/abcd",
            "https://app.virtstrength.com.example.com/f/abcd",
            "https://example.com/f/abcd",
            "https://virtstrength.com./f/abcd",
            "https://app.virtstrength.com:443/f/abcd",       // no port
            "https://me:pw@app.virtstrength.com/f/abcd",     // no name and password
            "https://app.virtstrength.com/",                 // not /f/
            "https://app.virtstrength.com/f",
            "https://app.virtstrength.com/f/",
            "https://app.virtstrength.com/F/abcd",
            "https://app.virtstrength.com/g/abcd",
            "https://app.virtstrength.com/x/f/abcd",
            "https://app.virtstrength.com/f/abcd/more",      // one segment only
            "https://app.virtstrength.com/f//abcd",
            "https://app.virtstrength.com/f/ab_cd",          // the code: letters, digits and "-" only
            "https://app.virtstrength.com/f/ab.cd",
            "https://app.virtstrength.com/f/ab%41cd",        // nothing percent-encoded
            "https://app.virtstrength.com/f/ab%2Fcd",
            "https://app.virtstrength.com/f/caf%C3%A9",
            "virt://f/abcd",
            "mailto:abcd@virtstrength.com",
        ] {
            XCTAssertNil(path(bad), bad)
        }
    }

    /// An `s` that fails its check is dropped and the code still counts; only the first `s` is read.
    func testABadSIsDropped() {
        XCTAssertEqual(path("https://virtstrength.com/f/abcd?s="), "/f/abcd")
        XCTAssertEqual(path("https://virtstrength.com/f/abcd?s"), "/f/abcd")
        XCTAssertEqual(path("https://virtstrength.com/f/abcd?s=a.b"), "/f/abcd")
        XCTAssertEqual(path("https://virtstrength.com/f/abcd?s=a%27b"), "/f/abcd", "a quote, encoded")
        XCTAssertEqual(path("https://virtstrength.com/f/abcd?s=" + String(repeating: "x", count: 64)), "/f/abcd?s=" + String(repeating: "x", count: 64))
        XCTAssertEqual(path("https://virtstrength.com/f/abcd?s=" + String(repeating: "x", count: 65)), "/f/abcd")
        XCTAssertEqual(path("https://virtstrength.com/f/abcd?s=one&s=two"), "/f/abcd?s=one", "the first only")
        XCTAssertEqual(path("https://virtstrength.com/f/abcd?s=b.d&s=two"), "/f/abcd", "the first only, even when it fails")
        XCTAssertEqual(path("https://virtstrength.com/f/abcd?ss=one"), "/f/abcd", "only s itself")
    }

    /// A QR code's text: the same check, trimmed; plain text, a link without https, and anything huge are nothing.
    func testAScannedCodeIsCheckedTheSameWay() {
        XCTAssertEqual(FriendLink.path(fromScan: "https://app.virtstrength.com/f/TEST-1234?s=uitest_1&utm_source=qr"), "/f/TEST-1234?s=uitest_1")
        XCTAssertEqual(FriendLink.path(fromScan: "  https://virtstrength.com/f/abcd\n"), "/f/abcd")
        XCTAssertNil(FriendLink.path(fromScan: "app.virtstrength.com/f/abcd"), "no scheme")
        XCTAssertNil(FriendLink.path(fromScan: "abcd"))
        XCTAssertNil(FriendLink.path(fromScan: ""))
        XCTAssertNil(FriendLink.path(fromScan: "WIFI:S:home;T:WPA;P:secret;;"))
        XCTAssertNil(FriendLink.path(fromScan: "https://virtstrength.com/f/abcd?s=x&pad=" + String(repeating: "a", count: 2100)))
        XCTAssertNil(FriendLink.path(fromScan: "https://example.com/f/abcd"))
    }

    func testTheEventCanNeverCarryAnythingElse() {
        XCTAssertEqual(FriendLink.eventScript(path: "/f/Ab12-cd?s=x_Y-9"),
                       "window.dispatchEvent(new CustomEvent('kinetic:link', { detail: { path: '/f/Ab12-cd?s=x_Y-9' } }));")
        XCTAssertNil(FriendLink.eventScript(path: "/f/abcd');alert(1);//"))
        XCTAssertNil(FriendLink.eventScript(path: "/f/abcd?s=x&t=y"), "only the shape the check makes")
        XCTAssertNil(FriendLink.eventScript(path: "https://app.virtstrength.com/f/abcd"))
        XCTAssertNil(FriendLink.eventScript(path: ""))
        XCTAssertTrue(FriendLink.isPath("/f/abcd"))
        XCTAssertTrue(FriendLink.isPath("/f/abcd?s=x"))
        XCTAssertFalse(FriendLink.isPath("/f/abcd/"), "the trailing slash is dropped when it's made")
        XCTAssertFalse(FriendLink.isPath("/f/abc"))
    }

    // MARK: - Held on the phone

    func testAHeldLinkIsKeptForADay() throws {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        let held = PendingLink(path: "/f/abcd?s=x", at: now)
        XCTAssertEqual(PendingLink.key, "virt.pending.link", "a new key")
        XCTAssertTrue(held.usable(now: now))
        XCTAssertTrue(held.usable(now: now.addingTimeInterval(23 * 3600)))
        XCTAssertFalse(held.usable(now: now.addingTimeInterval(24 * 3600)), "a day old: dropped")
        XCTAssertTrue(held.usable(now: now.addingTimeInterval(-30)), "a clock a little behind")
        XCTAssertFalse(held.usable(now: now.addingTimeInterval(-120)), "from the future: a clock that moved")
        XCTAssertFalse(PendingLink(path: "/f/abc", at: now).usable(now: now), "a damaged copy is never handed over")
        let back = try XCTUnwrap(PendingLink.decode(held.encoded()))
        XCTAssertEqual(back, held)
        XCTAssertNil(PendingLink.decode(Data("nonsense".utf8)))
        XCTAssertNil(PendingLink.decode(nil))
    }

    /// Only someone signed in on the friends' door gets it (a friend, or Tyler's owner session there), only once the
    /// page has spoken since it started loading, and never under the first screen. A guest's page and a signed-out
    /// phone keep it for after sign-in.
    func testWhoGetsTheLinkAndWhen() {
        XCTAssertTrue(LinkPlan.handsOver(door: .friend, hasSession: true, guest: false, pageSpoke: true, firstScreenUp: false))
        XCTAssertFalse(LinkPlan.handsOver(door: .friend, hasSession: true, guest: false, pageSpoke: false, firstScreenUp: false),
                       "the page hasn't said anything yet: held")
        XCTAssertFalse(LinkPlan.handsOver(door: .friend, hasSession: true, guest: false, pageSpoke: true, firstScreenUp: true))
        XCTAssertFalse(LinkPlan.handsOver(door: .friend, hasSession: false, guest: true, pageSpoke: true, firstScreenUp: false), "a guest")
        XCTAssertFalse(LinkPlan.handsOver(door: .friend, hasSession: false, guest: false, pageSpoke: true, firstScreenUp: false))
        XCTAssertFalse(LinkPlan.handsOver(door: nil, hasSession: false, guest: false, pageSpoke: false, firstScreenUp: true), "signed out")
        XCTAssertFalse(LinkPlan.handsOver(door: .tyler, hasSession: false, guest: false, pageSpoke: true, firstScreenUp: false),
                       "the test build's studio door")
        XCTAssertTrue(LinkPlan.asksGuestToSignIn(guest: true, firstScreenUp: false))
        XCTAssertFalse(LinkPlan.asksGuestToSignIn(guest: true, firstScreenUp: true))
        XCTAssertFalse(LinkPlan.asksGuestToSignIn(guest: false, firstScreenUp: false))
        XCTAssertEqual(LinkPlan.signInNote, "Sign in to add your friend.")
    }

    // MARK: - The scanner

    func testWhatAScanAnswers() {
        XCTAssertEqual(ScanAnswer.path("/f/TEST-1234?s=uitest_1").script,
                       "window.dispatchEvent(new CustomEvent('kinetic:scan', { detail: { path: '/f/TEST-1234?s=uitest_1' } }));")
        XCTAssertEqual(ScanAnswer.cancelled.script, "window.dispatchEvent(new CustomEvent('kinetic:scan', { detail: { cancelled: true } }));")
        XCTAssertEqual(ScanAnswer.cameraOff.script, "window.dispatchEvent(new CustomEvent('kinetic:scan', { detail: { error: 'camera-off' } }));")
        XCTAssertEqual(ScanAnswer.path("/f/x'); alert(1); //").detail, "{ cancelled: true }", "never a path that fails the check")
        XCTAssertEqual(ScanAnswer.path("/f/abcd").note, "/f/abcd")
        XCTAssertEqual(ScanAnswer.cameraOff.note, "camera-off")
    }

    func testWhatTheScanAskDoes() {
        func step(door: Door? = .friend, session: Bool = true, guest: Bool = false, up: Bool = false, sheet: Bool = false,
                  can: Bool = true, camera: ScanPlan.Camera = .allowed) -> ScanPlan.Step {
            ScanPlan.step(door: door, hasSession: session, guest: guest, scannerUp: up, sheetUp: sheet, canScan: can, camera: camera)
        }
        XCTAssertEqual(step(), .open)
        XCTAssertEqual(step(camera: .notAsked), .ask, "iOS asks the first time")
        XCTAssertEqual(step(camera: .denied), .cameraOff)
        XCTAssertEqual(step(up: true), .ignore, "one scanner at a time: its own answer comes")
        XCTAssertEqual(step(sheet: true), .cancelled)
        XCTAssertEqual(step(can: false), .cancelled, "a phone that can't scan: never sent to Settings for it")
        XCTAssertEqual(step(can: false, camera: .denied), .cancelled)
        XCTAssertEqual(step(session: false, guest: true), .ignore, "a guest has no account to add a friend to")
        XCTAssertEqual(step(door: nil, session: false), .ignore)
        XCTAssertEqual(step(door: .tyler, session: false), .ignore)
        XCTAssertEqual(ScanPlan.afterAsk(granted: true), .open)
        XCTAssertEqual(ScanPlan.afterAsk(granted: false), .cameraOff)
        XCTAssertEqual(ScanWords.line, "Point at a friend's Virt code")
    }

    // MARK: - The bridge

    func testThePageAsksToScanAndForSettings() {
        XCTAssertEqual(AppRequest.decode(object: ["type": "scanCode"]), .scanCode)
        XCTAssertEqual(AppRequest.decode(object: ["type": "openAppSettings"]), .openAppSettings)
        XCTAssertTrue(AppRequest.isRequest(object: ["type": "scanCode"]), "never an Engine message")
        XCTAssertTrue(AppRequest.isRequest(object: ["type": "openAppSettings"]))
        XCTAssertEqual(BridgeMessage.decode(object: ["type": "scanCode"]), .unknown(type: "scanCode"), "not a workout message")
    }

    func testThePageIsToldItCanTakeLinksAndScan() {
        let plain = PageStart.script(build: 130)
        XCTAssertTrue(plain.contains("app.links = true;"), "every load")
        XCTAssertFalse(plain.contains("app.scan"), "left out when the phone can't scan")
        XCTAssertTrue(PageStart.script(build: 130, scan: true).contains("app.scan = true;"))
        XCTAssertTrue(PageStart.script(build: 130, scan: true).contains("window.kineticApp = Object.freeze(app)"))
    }

    // MARK: - The app's side (read from the source, so this runs on Linux too)

    var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func source(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }

    /// Universal links on the app only (never the widget extension), for both hosts; the App ID's capability is turned
    /// on by asc.py's `ready`, and the App Store profile must carry it.
    func testAssociatedDomainsOnTheAppOnly() throws {
        let yml = try XCTUnwrap(source("project.yml"), "project.yml isn't next to the package")
        let key = "com.apple.developer.associated-domains"
        XCTAssertEqual(yml.components(separatedBy: key).count - 1, 1, "once, on one target")
        let app = try XCTUnwrap(yml.range(of: "  Virt:\n"))
        let timer = try XCTUnwrap(yml.range(of: "  VirtTimer:\n"))
        let at = try XCTUnwrap(yml.range(of: key))
        XCTAssertTrue(app.upperBound < at.lowerBound && at.lowerBound < timer.lowerBound, "in the app's entitlements, not the widget's")
        XCTAssertTrue(yml.contains("- applinks:app.virtstrength.com\n"))
        XCTAssertTrue(yml.contains("- applinks:virtstrength.com\n"))
        let asc = try XCTUnwrap(source("scripts/asc.py"))
        XCTAssertTrue(asc.contains(#""capabilityType": "ASSOCIATED_DOMAINS""#))
        XCTAssertTrue(asc.contains("b\"com.apple.developer.associated-domains\""), "a profile without it is made again")
        XCTAssertTrue(asc.contains("    associated_domains()\n"), "ready turns it on")
    }

    /// The camera's words cover scanning a friend's code, plainly.
    func testTheCameraSaysWhatItsFor() throws {
        let yml = try XCTUnwrap(source("project.yml"), "project.yml isn't next to the package")
        let line = try XCTUnwrap(yml.components(separatedBy: "\n").first { $0.contains("NSCameraUsageDescription:") })
        XCTAssertTrue(line.contains("scan a friend's Virt code"), line)
    }

    /// Nothing from the camera is kept or sent: the scanner reads a QR code's text, checks it, and hands only the path on.
    func testTheScannerKeepsAndSendsNothing() throws {
        let scanner = try XCTUnwrap(source("App/Scanner.swift"), "the app's sources aren't next to the package")
        for never in ["URLSession", "UserDefaults", "FileManager", "write(to", "AVCapturePhotoOutput", "AVCaptureMovieFileOutput",
                      "AVCaptureVideoDataOutput", "UIImageWriteToSavedPhotosAlbum", "PHPhotoLibrary", "capturePhoto"] {
            XCTAssertFalse(scanner.contains(never), "the scanner uses \(never)")
        }
        XCTAssertTrue(scanner.contains("FriendLink.path(fromScan:"), "every code goes through the check")
        XCTAssertTrue(scanner.contains("metadataObjectTypes = [.qr]"), "QR codes only")
        XCTAssertTrue(scanner.contains("[.barcode(symbologies: [.qr])]"), "QR codes only")
        let scene = try XCTUnwrap(source("App/AppMain.swift"))
        XCTAssertTrue(scene.contains("func scene(_ scene: UIScene, continue userActivity: NSUserActivity)"), "a warm launch")
        XCTAssertTrue(scene.contains("options.userActivities"), "a cold launch")
    }
}
