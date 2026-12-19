import XCTest
@testable import VirtCore

/// Push notifications for Friends (Tyler, Dec 18, 2026; docs/push-2026-12.md): a friend invite arrives with Virt closed.
/// The path a tapped push may open, when Virt registers and sends the token, what leaving clears, what shows with Virt
/// open, and the app's side read from its sources.
final class PushTests: XCTestCase {
    // MARK: - A tapped push's path

    func testATappedPushOpensOnlyFriendsOrAFriendsLink() {
        func path(_ p: Any?) -> String? {
            var info: [AnyHashable: Any] = ["aps": ["alert": "Sam wants to be friends", "thread-id": "virt.friends"]]
            if let p { info["p"] = p }
            return PushPlan.path(fromPush: info)
        }
        XCTAssertEqual(path("/friends"), "/friends")
        XCTAssertEqual(path("/f/Ab12-cd"), "/f/Ab12-cd", "a friend's link path, as FriendLink makes it")
        XCTAssertEqual(path("/f/Ab12-cd?s=x_Y-9"), "/f/Ab12-cd?s=x_Y-9")
        for bad: Any? in [nil, 7, true, ["path": "/friends"], "", "/", "/friends/", "/friends?x=1", "/friends#add", "/Friends",
                          " /friends", "/friends ", "/profile", "/f/abc", "/f/abcd/", "/f/abcd?s=x&t=y",
                          "https://app.virtstrength.com/friends", "https://app.virtstrength.com/f/abcd", "//evil.example/friends",
                          "javascript:alert(1)", "/f/abcd');alert(1);//", "/friends');alert(1);//",
                          "/f/" + String(repeating: "a", count: 200)] {
            XCTAssertNil(path(bad), String(describing: bad))
        }
        XCTAssertEqual(PushPlan.pathKey, "p")
        XCTAssertEqual(PushPlan.thread, "virt.friends")
    }

    func testThePageHearsItAsALink() {
        XCTAssertEqual(PageLink.eventScript(path: "/friends"),
                       "window.dispatchEvent(new CustomEvent('kinetic:link', { detail: { path: '/friends' } }));")
        XCTAssertEqual(PageLink.eventScript(path: "/f/Ab12-cd?s=x_Y-9"), FriendLink.eventScript(path: "/f/Ab12-cd?s=x_Y-9"),
                       "a friend's link exactly as before")
        XCTAssertNil(PageLink.eventScript(path: "/friends');alert(1);//"))
        XCTAssertNil(PageLink.eventScript(path: "/friends/"))
        XCTAssertNil(PageLink.eventScript(path: ""))
        XCTAssertTrue(PageLink.asksToSignIn("/f/abcd"), "the first screen asks to sign in for a friend's link")
        XCTAssertFalse(PageLink.asksToSignIn("/friends"), "never for a push's own Friends")
    }

    /// A tapped push's path is held with the held link's rules (a day, the newest only); the build before reads the same
    /// JSON and drops a held "/friends" as not usable.
    func testItIsHeldLikeAFriendsLink() throws {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        XCTAssertTrue(PendingLink(path: "/friends", at: now).usable(now: now))
        XCTAssertFalse(PendingLink(path: "/friends", at: now).usable(now: now.addingTimeInterval(24 * 3600)))
        XCTAssertFalse(PendingLink(path: "/friendsx", at: now).usable(now: now))
        XCTAssertFalse(PendingLink(path: "/friends/", at: now).usable(now: now))
        let json = try XCTUnwrap(PendingLink(path: "/friends", at: now).encoded())
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any]).keys.sorted()
        XCTAssertEqual(keys, ["at", "path"], "the same shape as before: nothing added")
    }

    func testWhatATapDoes() {
        XCTAssertEqual(PushPlan.tapStep(path: "/friends", signedIn: true), .hold("/friends"))
        XCTAssertEqual(PushPlan.tapStep(path: "/f/abcd", signedIn: true), .hold("/f/abcd"))
        XCTAssertEqual(PushPlan.tapStep(path: "/friends", signedIn: false), .ignore, "for someone who left: never the next person's")
        XCTAssertEqual(PushPlan.tapStep(path: nil, signedIn: true), .ignore)
        XCTAssertEqual(PushPlan.tapStep(path: "/profile", signedIn: true), .ignore)
        XCTAssertTrue(PushPlan.isFriendsPush(thread: "virt.friends", remote: false))
        XCTAssertTrue(PushPlan.isFriendsPush(thread: "", remote: true), "any remote one: Friends' are the only ones")
        XCTAssertFalse(PushPlan.isFriendsPush(thread: "virt.fasting", remote: false))
        XCTAssertFalse(PushPlan.isFriendsPush(thread: "virt.reminder", remote: false))
    }

    // MARK: - Who, asking and registering

    func testThePageIsToldOnlyOnTheFriendsDoor() {
        XCTAssertTrue(PushPlan.tellsPage(door: .friend, guest: false))
        XCTAssertFalse(PushPlan.tellsPage(door: .friend, guest: true), "a guest")
        XCTAssertFalse(PushPlan.tellsPage(door: .tyler, guest: false), "the test build's studio door")
        XCTAssertFalse(PushPlan.tellsPage(door: nil, guest: false))
        XCTAssertTrue(PageStart.script(build: 130, push: true).contains("app.push = true;"))
        XCTAssertFalse(PageStart.script(build: 130).contains("app.push"), "left out otherwise")
        XCTAssertTrue(PageStart.script(build: 130, scan: true, push: true).contains("app.scan = true;\n    app.push = true;"))
    }

    func testTheAskAsksOnlyIfIOSNeverHas() {
        XCTAssertEqual(PushPlan.askStep(permission: .notAsked, door: .friend, guest: false), .ask)
        XCTAssertEqual(PushPlan.askStep(permission: .allowed, door: .friend, guest: false), .register, "the reminders or fasting asked")
        XCTAssertEqual(PushPlan.askStep(permission: .denied, door: .friend, guest: false), .answer, "off in Settings: no question")
        XCTAssertEqual(PushPlan.askStep(permission: .other, door: .friend, guest: false), .answer)
        XCTAssertEqual(PushPlan.askStep(permission: .notAsked, door: .friend, guest: true), .ignore, "a guest")
        XCTAssertEqual(PushPlan.askStep(permission: .notAsked, door: .tyler, guest: false), .ignore)
        XCTAssertEqual(PushPlan.askStep(permission: .notAsked, door: nil, guest: false), .ignore)
        XCTAssertEqual(AppRequest.decode(object: ["type": "pushAsk"]), .pushAsk)
        XCTAssertTrue(AppRequest.isRequest(object: ["type": "pushAsk"]), "never an Engine message")
        XCTAssertEqual(BridgeMessage.decode(object: ["type": "pushAsk"]), .unknown(type: "pushAsk"))
    }

    func testWhenVirtRegisters() {
        XCTAssertTrue(PushPlan.registers(permission: .allowed, door: .friend, hasSession: true, guest: false))
        for p: NotificationPermission? in [nil, .notAsked, .denied, .other] {
            XCTAssertFalse(PushPlan.registers(permission: p, door: .friend, hasSession: true, guest: false), "never asks: \(String(describing: p))")
        }
        XCTAssertFalse(PushPlan.registers(permission: .allowed, door: .friend, hasSession: false, guest: true), "a guest")
        XCTAssertFalse(PushPlan.registers(permission: .allowed, door: .friend, hasSession: false, guest: false))
        XCTAssertFalse(PushPlan.registers(permission: .allowed, door: .tyler, hasSession: false, guest: false))
        XCTAssertFalse(PushPlan.registers(permission: .allowed, door: nil, hasSession: false, guest: false))
    }

    func testPushAllowedForThePage() {
        func allowed(_ p: NotificationPermission?, door: Door? = .friend, guest: Bool = false) -> Bool? {
            PushPlan.pageAllowed(door: door, guest: guest, permission: p)
        }
        // whether iOS lets Virt show notifications (the website's reading, tyleralocke #1061); notificationsAsked tells
        // never asked from turned off
        XCTAssertEqual(allowed(.allowed), true, "the token follows by itself: the page never waits on it")
        XCTAssertEqual(allowed(.notAsked), false)
        XCTAssertEqual(allowed(.denied), false)
        XCTAssertEqual(allowed(.other), false)
        XCTAssertNil(allowed(nil), "iOS not read yet this launch")
        XCTAssertNil(allowed(.allowed, guest: true), "a guest's page isn't told push")
        XCTAssertNil(allowed(.allowed, door: .tyler))
        XCTAssertNil(allowed(.allowed, door: nil))

        let base = AppPrefs(sounds: true, soundStyle: .chime, reminders: false, reminderLine: "", notifications: true,
                            notificationsAsked: true)
        XCTAssertFalse(base.json.contains("pushAllowed"), "left out when nil")
        var on = base
        on.pushAllowed = true
        XCTAssertTrue(on.json.hasSuffix(#""notificationsAsked":true,"pushAllowed":true}"#), "last, after notificationsAsked")
        on.pushAllowed = false
        XCTAssertTrue(on.json.hasSuffix(#","pushAllowed":false}"#))
        XCTAssertTrue(on.eventScript.contains(#""pushAllowed":false"#), "in kinetic:prefs")
        XCTAssertNotEqual(on, base, "a change the page hears")
    }

    // MARK: - The token

    func testTheEnvironmentComesFromTheBuild() {
        XCTAssertEqual(PushPlan.env(aps: "production"), "production")
        XCTAssertEqual(PushPlan.env(aps: "development"), "sandbox")
        XCTAssertNil(PushPlan.env(aps: nil), "never a guess")
        XCTAssertNil(PushPlan.env(aps: "$(VIRT_APS_ENVIRONMENT)"), "a setting that wasn't filled in")
        XCTAssertNil(PushPlan.env(aps: ""))
        XCTAssertEqual(PushPlan.environmentKey, "VirtPushEnvironment")
    }

    func testTheTokenAndWhatIsSent() throws {
        let bytes: [UInt8] = (0..<32).map { UInt8($0 * 9 & 0xff) }
        let hex = PushPlan.hex(bytes)
        XCTAssertEqual(hex.count, 64)
        XCTAssertTrue(hex.hasPrefix("0009121b"))
        XCTAssertTrue(PushPlan.isToken(hex))
        XCTAssertTrue(PushPlan.isToken(String(repeating: "ab", count: 100)), "a longer token: Apple says not to count on a size")
        XCTAssertFalse(PushPlan.isToken(String(repeating: "ab", count: 101)))
        XCTAssertFalse(PushPlan.isToken(String(repeating: "ab", count: 15)))
        XCTAssertFalse(PushPlan.isToken(hex.uppercased()))
        XCTAssertFalse(PushPlan.isToken(String(hex.dropLast())), "whole bytes")
        XCTAssertFalse(PushPlan.isToken(String(hex.dropLast()) + "g"))
        XCTAssertFalse(PushPlan.isToken(""))

        XCTAssertEqual(PushPlan.tokenURL.absoluteString, "https://app.virtstrength.com/live/train/push-token")
        let body = try XCTUnwrap(String(data: PushPlan.body(token: hex, env: "production", build: 123), encoding: .utf8))
        XCTAssertEqual(body, #"{"build":123,"env":"production","token":"\#(hex)"}"#)
        XCTAssertEqual(String(data: PushPlan.deleteBody(token: hex), encoding: .utf8), #"{"token":"\#(hex)"}"#)
        XCTAssertFalse(body.contains("session"), "the session goes in the Authorization header only")
    }

    /// The mark: one salted hash of what was sent, never the session. Sent again only when the token, the session or the
    /// build changed.
    func testSentAgainOnlyWhenSomethingChanged() throws {
        let t = String(repeating: "ab", count: 32)
        let session = "Vacct" + String(repeating: "0", count: 64)
        let m = PushPlan.mark(token: t, session: session, env: "production", build: 123)
        XCTAssertEqual(m.count, 64)
        XCTAssertFalse(m.contains(session) || m.contains(t))
        XCTAssertEqual(m, PushPlan.mark(token: t, session: session, env: "production", build: 123), "the same every time")
        XCTAssertNotEqual(m, PushPlan.mark(token: String(repeating: "cd", count: 32), session: session, env: "production", build: 123))
        XCTAssertNotEqual(m, PushPlan.mark(token: t, session: "Vacct" + String(repeating: "1", count: 64), env: "production", build: 123))
        XCTAssertNotEqual(m, PushPlan.mark(token: t, session: session, env: "production", build: 124))
        XCTAssertNotEqual(m, PushPlan.mark(token: t, session: session, env: "sandbox", build: 123))
        XCTAssertNotEqual(m, SessionItems.swapMark(of: session), "never the account's other marks")

        let kept = PushSent(mark: m, token: t)
        XCTAssertTrue(PushPlan.sends(signedIn: true, token: t, env: "production", mark: m, kept: nil), "never sent")
        XCTAssertFalse(PushPlan.sends(signedIn: true, token: t, env: "production", mark: m, kept: kept), "sent already")
        XCTAssertTrue(PushPlan.sends(signedIn: true, token: t, env: "production", mark: "other", kept: kept), "something changed")
        XCTAssertFalse(PushPlan.sends(signedIn: false, token: t, env: "production", mark: m, kept: nil), "nobody signed in")
        XCTAssertFalse(PushPlan.sends(signedIn: true, token: nil, env: "production", mark: m, kept: nil))
        XCTAssertFalse(PushPlan.sends(signedIn: true, token: "xyz", env: "production", mark: m, kept: nil))
        XCTAssertFalse(PushPlan.sends(signedIn: true, token: t, env: nil, mark: m, kept: nil), "an unknown environment")
        XCTAssertFalse(PushPlan.sends(signedIn: true, token: t, env: "production", mark: m, kept: nil, gaveUp: true),
                       "the server said no to this mark this launch: quiet until the next")

        XCTAssertTrue(PushPlan.kept(status: 200))
        XCTAssertTrue(PushPlan.kept(status: 204))
        for s in [0, 301, 302, 400, 401, 404, 429, 500, 503] { XCTAssertFalse(PushPlan.kept(status: s), "\(s): not kept") }
        XCTAssertTrue(PushPlan.triesAgainThisLaunch(status: 0), "no answer (no signal): again when Virt comes forward")
        for s in [301, 401, 404, 429, 500, 503] {
            XCTAssertFalse(PushPlan.triesAgainThisLaunch(status: s), "\(s): the next launch (404: Friends isn't open to that account)")
        }

        XCTAssertEqual(PushPlan.sentKey, "virt.push.sent", "a new key")
        let back = try XCTUnwrap(PushSent.decode(kept.encoded()))
        XCTAssertEqual(back, kept)
        XCTAssertNil(PushSent.decode(Data("nonsense".utf8)))
        XCTAssertNil(PushSent.decode(nil))
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(kept.encoded())) as? [String: Any]).keys.sorted()
        XCTAssertEqual(keys, ["mark", "token"], "never the session")
    }

    func testWhatLeavingClears() {
        XCTAssertTrue(PushPlan.deletesToken(after: .signOut))
        XCTAssertTrue(PushPlan.deletesToken(after: .deleted))
        XCTAssertTrue(PushPlan.deletesToken(after: .ranOut))
        XCTAssertFalse(PushPlan.deletesToken(after: .signInAgain), "the same person, asked to sign in again")
        XCTAssertFalse(PushPlan.deletesToken(after: .signInToDelete))
        let t = String(repeating: "ab", count: 32)
        XCTAssertEqual(PushPlan.tokensToDelete(kept: PushSent(mark: "m", token: t), posting: nil), [t])
        XCTAssertEqual(PushPlan.tokensToDelete(kept: nil, posting: nil), [], "nothing sent or on its way: nothing to delete")
        XCTAssertEqual(PushPlan.tokensToDelete(kept: PushSent(mark: "m", token: "bad"), posting: nil), [])
        XCTAssertEqual(PushPlan.leaveTimeout, 3, "best effort, short, in the background")
    }

    /// Review of #42: a sign-out while a session's first POST is on its way. The server may take it, and the phone has
    /// nothing kept yet: leaving still deletes the token it was posting, and the POST that lands after it is never
    /// remembered, so nothing is left on the server for the person who left and nothing is sent again under them.
    func testLeavingWhileAPostIsOnItsWay() {
        let t = String(repeating: "ab", count: 32)
        let u = String(repeating: "cd", count: 32)
        XCTAssertEqual(PushPlan.tokensToDelete(kept: nil, posting: t), [t], "the first POST, nothing kept yet: its token")
        XCTAssertEqual(PushPlan.tokensToDelete(kept: PushSent(mark: "m", token: t), posting: t), [t], "the same token once")
        XCTAssertEqual(PushPlan.tokensToDelete(kept: PushSent(mark: "m", token: t), posting: u), [u, t],
                       "a new token on its way and the one the server took last: both")
        XCTAssertEqual(PushPlan.tokensToDelete(kept: nil, posting: "bad"), [], "never a token that isn't one")
        XCTAssertTrue(PushPlan.remembers(status: 200, cancelled: false, sameSession: true))
        XCTAssertTrue(PushPlan.remembers(status: 204, cancelled: false, sameSession: true))
        XCTAssertFalse(PushPlan.remembers(status: 200, cancelled: true, sameSession: true), "cancelled by someone leaving")
        XCTAssertFalse(PushPlan.remembers(status: 200, cancelled: false, sameSession: false), "they left while it was on its way")
        XCTAssertFalse(PushPlan.remembers(status: 404, cancelled: false, sameSession: true))
        XCTAssertFalse(PushPlan.remembers(status: 0, cancelled: false, sameSession: true), "no answer")
    }

    // MARK: - Showing and clearing

    func testWithVirtOpenOnlyFastingShows() {
        XCTAssertTrue(ForegroundShow.shows(identifier: FastingPlan.identifier("a1"), thread: FastingPlan.thread, remote: false),
                      "fasting's, as before")
        XCTAssertFalse(ForegroundShow.shows(identifier: TimerAlerts.prefix + "x", thread: TimerAlerts.thread, remote: false))
        XCTAssertFalse(ForegroundShow.shows(identifier: ReminderPlan.prefix + "2026-12-18", thread: "virt.reminder", remote: false))
        XCTAssertFalse(ForegroundShow.shows(identifier: "5B2E", thread: "virt.friends", remote: true),
                       "a Friends push: the page has its own live banner")
        XCTAssertFalse(ForegroundShow.shows(identifier: "5B2E", thread: "", remote: true))
    }

    func testFriendsDeliveredGoWhenThePageIsOnFriends() {
        let on = URL(string: "https://app.virtstrength.com/#friends")
        XCTAssertTrue(PushPlan.isFriendsScreen(on))
        XCTAssertTrue(PushPlan.isFriendsScreen(URL(string: "virt-app://train/#friends/add")), "the bundle's page too")
        XCTAssertFalse(PushPlan.isFriendsScreen(URL(string: "https://app.virtstrength.com/#friendship")))
        XCTAssertFalse(PushPlan.isFriendsScreen(URL(string: "https://app.virtstrength.com/#profile")))
        XCTAssertFalse(PushPlan.isFriendsScreen(URL(string: "https://app.virtstrength.com/")))
        XCTAssertFalse(PushPlan.isFriendsScreen(nil))
        XCTAssertTrue(PushPlan.clearsDelivered(active: true, signedIn: true, url: on))
        XCTAssertFalse(PushPlan.clearsDelivered(active: false, signedIn: true, url: on), "Virt in the background")
        XCTAssertFalse(PushPlan.clearsDelivered(active: true, signedIn: false, url: on))
    }

    func testTheStatusLine() {
        XCTAssertEqual(PushPlan.statusLine(permission: .allowed, token: String(repeating: "ab", count: 32), posts: 1,
                                           lastPost: "sandbox build 1", deletes: 0, cleared: 2),
                       "push allowed · token abababab · posts 1 sandbox build 1 · deletes 0 · cleared 2")
        XCTAssertEqual(PushPlan.statusLine(permission: nil, token: nil, posts: 0, lastPost: "", deletes: 0, cleared: 0),
                       "push unread · token none · posts 0 · deletes 0 · cleared 0")
    }

    // MARK: - The app's side (read from the source, so this runs on Linux too)

    var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func source(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }

    func sources(_ folders: [String]) -> [(name: String, text: String)] {
        var out: [(String, String)] = []
        for f in folders {
            let dir = root.appendingPathComponent(f)
            for n in ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() where n.hasSuffix(".swift") {
                if let t = try? String(contentsOf: dir.appendingPathComponent(n), encoding: .utf8) { out.append(("\(f)/\(n)", t)) }
            }
        }
        return out
    }

    /// The text from `marker` to the next line that closes at four spaces in.
    func body(_ marker: String, in src: String) -> String? {
        guard let start = src.range(of: marker),
              let end = src.range(of: "\n    }\n", range: start.upperBound..<src.endIndex) else { return nil }
        return String(src[start.lowerBound..<end.upperBound])
    }

    /// The entitlement on the app only (development in Debug, production in Release), the build's environment in its
    /// Info.plist, no remote-notification background mode, and the App ID's capability turned on by asc.py's `ready`.
    func testTheCapabilityOnTheAppOnly() throws {
        let yml = try XCTUnwrap(source("project.yml"), "project.yml isn't next to the package")
        XCTAssertEqual(yml.components(separatedBy: "aps-environment:").count - 1, 1, "once, on one target")
        let app = try XCTUnwrap(yml.range(of: "  Virt:\n"))
        let timer = try XCTUnwrap(yml.range(of: "  VirtTimer:\n"))
        let at = try XCTUnwrap(yml.range(of: "aps-environment: $(VIRT_APS_ENVIRONMENT)\n"))
        XCTAssertTrue(app.upperBound < at.lowerBound && at.lowerBound < timer.lowerBound, "the app's entitlements, not the widget's")
        XCTAssertTrue(yml.contains("        VirtPushEnvironment: $(VIRT_APS_ENVIRONMENT)\n"))
        XCTAssertTrue(yml.contains("        VIRT_APS_ENVIRONMENT: development\n"), "Debug")
        XCTAssertTrue(yml.contains("        Release:\n          VIRT_APS_ENVIRONMENT: production\n"), "the signed TestFlight and App Store build")
        XCTAssertTrue(yml.contains("UIBackgroundModes: [audio, location]"), "no remote-notification mode: no silent pushes")
        for line in yml.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
            XCTAssertFalse(line.contains("remote-notification"), line)
        }
        let asc = try XCTUnwrap(source("scripts/asc.py"))
        XCTAssertTrue(asc.contains(#""capabilityType": "PUSH_NOTIFICATIONS""#))
        XCTAssertTrue(asc.contains("b\"aps-environment\""), "a profile without it is made again")
        XCTAssertTrue(asc.contains("    push_notifications()\n"), "ready turns it on")
        let tf = try XCTUnwrap(source(".github/workflows/testflight.yml"))
        XCTAssertTrue(tf.contains(#"[ "$APS" = "production" ] && [ "$PENV" = "production" ]"#), "the signed build is checked")
    }

    /// Asking only on the page's pushAsk (alert and sound, no badge), registering only by the rule, the token sent and
    /// deleted on Virt's own address with no redirect, nothing logged, no silent pushes anywhere.
    func testThePushHubsRules() throws {
        let hub = try XCTUnwrap(source("App/Push.swift"), "the app's sources aren't next to the package")
        XCTAssertEqual(hub.components(separatedBy: "requestAuthorization").count - 1, 1, "asks in one place")
        let ask = try XCTUnwrap(body("    func ask() {", in: hub))
        XCTAssertTrue(ask.contains("requestAuthorization(options: [.alert, .sound])"), "alert and sound, no badge")
        XCTAssertTrue(ask.contains("PushPlan.askStep("))
        XCTAssertTrue(ask.range(of: "requestAuthorization")!.lowerBound < ask.range(of: "answerPushAsk")!.lowerBound,
                      "the page hears its answer after iOS's question has closed")
        XCTAssertFalse(hub.contains(".badge"))
        XCTAssertEqual(hub.components(separatedBy: "registerForRemoteNotifications()").count - 1, 1)
        let register = try XCTUnwrap(body("    private func registerIfAllowed() -> Bool {", in: hub))
        XCTAssertTrue(register.contains("PushPlan.registers(permission: permission"), "only by the rule")
        let send = try XCTUnwrap(body("    private func sendIfNeeded() async {", in: hub))
        XCTAssertTrue(send.contains("PushPlan.sends(signedIn: signedIn"))
        XCTAssertTrue(send.contains("gaveUp: gaveUp.contains(mark)"))
        XCTAssertTrue(send.contains("if !PushPlan.kept(status: status), !PushPlan.triesAgainThisLaunch(status: status) { gaveUp.insert(mark) }"))
        XCTAssertTrue(send.contains("FriendAPI.send(PushPlan.tokenURL, body: PushPlan.body(token: token, env: env, build: build), token: s.token)"),
                      "the session as a Bearer token, no redirect (FriendAPI.send's NoRedirects)")
        XCTAssertTrue(send.contains("if testing {"), "the test build never touches the network")
        // the POST's token is kept before it goes out, and its mark only remembered by the rule (review of #42)
        let kept = try XCTUnwrap(send.range(of: "posting = (id, token, task)"))
        let sent = try XCTUnwrap(send.range(of: "await task.value"))
        XCTAssertTrue(kept.upperBound < sent.lowerBound, "leaving can cancel it and still delete its token")
        XCTAssertTrue(send.contains("if PushPlan.remembers(status: status, cancelled: cancelled, sameSession: doors?.pushSession?.token == s.token) {"))
        // leaving never waits on anything: it cancels the POST, forgets at once, and deletes in the background
        let leave = try XCTUnwrap(body("    func leave(_ session: FriendSession?, why: AccountPlan.Leave) -> Task<Void, Never>? {", in: hub),
                                  "leave isn't async: a sign-out and Delete account never wait on it")
        XCTAssertTrue(leave.contains("PushPlan.tokensToDelete(kept: SentMemory.last, posting: posting?.token)"))
        XCTAssertTrue(leave.contains("posting?.task.cancel()"), "the POST on its way is cancelled, never waited on")
        XCTAssertFalse(leave.contains("work"), "never behind the steps")
        XCTAssertTrue(leave.contains(#"method: "DELETE", body: PushPlan.deleteBody(token: t), token: s.token"#))
        XCTAssertTrue(leave.contains("timeout: PushPlan.leaveTimeout"))
        XCTAssertTrue(leave.contains(#"beginBackgroundTask(withName: "virt.push.leave")"#) && leave.contains("endBackgroundTask(background)"),
                      "it can finish if Virt is sent away")
        let firstWait = try XCTUnwrap(leave.range(of: "await "))
        let inTheBackground = try XCTUnwrap(leave.range(of: "Task { @MainActor in"))
        XCTAssertTrue(inTheBackground.upperBound < firstWait.lowerBound, "the only wait is the DELETE's own, in its task")
        XCTAssertTrue(leave.range(of: "SentMemory.last = nil")!.lowerBound < inTheBackground.lowerBound, "forgotten at once")
        let after = try XCTUnwrap(body("    private func after(", in: hub))
        XCTAssertTrue(after.contains("await self.deleting?.value"), "a token sent again never lands before the DELETE")
        for never in ["print(", "NSLog", "os_log", "Logger(", "URLSession"] {
            XCTAssertFalse(hub.contains(never), "Push.swift uses \(never)")
        }
        let account = try XCTUnwrap(source("App/Account.swift"))
        XCTAssertTrue(account.contains("URLSession.shared.data(for: req, delegate: NoRedirects.shared)"))
        for f in sources(["App", "Shared", "Widget"]) {
            XCTAssertFalse(f.text.contains("didReceiveRemoteNotification"), "\(f.name): no silent pushes")
            if f.name != "App/Push.swift" { XCTAssertFalse(f.text.contains("registerForRemoteNotifications()"), f.name) }
        }
        let main = try XCTUnwrap(source("App/AppMain.swift"))
        XCTAssertTrue(main.contains("didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {\n        PushHub.shared.tokenArrived(deviceToken)"))
        XCTAssertTrue(main.contains("didFailToRegisterForRemoteNotificationsWithError error: Error) {\n        PushHub.shared.registrationFailed()"))
    }

    /// The shell: told `push` by the rule, the ask from the page only, the token deleted before the sessions are ended
    /// and before the account goes, a tap through the held link for someone signed in, clearing as the page moves.
    func testTheShellsSide() throws {
        let shell = try XCTUnwrap(source("App/ShellController.swift"), "the app's sources aren't next to the package")
        XCTAssertTrue(shell.contains("push: PushPlan.tellsPage(door: door, guest: guest)),"), "the start script")
        XCTAssertTrue(shell.contains("case .pushAsk:\n            // the person turned Friends' invites on: the one moment push may ask iOS (the friends' door, never a guest)\n            if PushPlan.tellsPage(door: door, guest: guest) { PushHub.shared.ask() }"))
        let leave = try XCTUnwrap(body("    func leaveDoor(", in: shell))
        let push = try XCTUnwrap(leave.range(of: "let deleting = PushHub.shared.leave(session, why: why)"))
        let wait = try XCTUnwrap(leave.range(of: "await deleting?.value"))
        let out = try XCTUnwrap(leave.range(of: "for s in each { await FriendAPI.signOut(s) }"))
        XCTAssertTrue(push.upperBound < wait.lowerBound && wait.upperBound < out.lowerBound,
                      "the token goes with the leaving session before the sessions are ended on the server")
        XCTAssertFalse(leave.contains("await PushHub"), "the sign-out itself never waits on push")
        let delete = try XCTUnwrap(body("    func deleteFriendAccount() async -> DeleteAnswer {", in: shell))
        let first = try XCTUnwrap(delete.range(of: "        PushHub.shared.leave(page, why: .deleted)\n"))
        let gone = try XCTUnwrap(delete.range(of: "await FriendAPI.delete(session, authorizationCode: code)"))
        XCTAssertTrue(first.upperBound < gone.lowerBound, "asked before the account goes")
        XCTAssertFalse(delete.contains("await PushHub"), "Delete account never waits on push")
        XCTAssertTrue(delete.contains("if answer != .deleted { PushHub.shared.doorChanged() }"), "a delete that didn't go through sends it again")
        let tap = try XCTUnwrap(body("    func openFromPush(_ path: String) {", in: shell))
        XCTAssertTrue(tap.contains("guard LinkPlan.signedIn(door: door, hasSession: friendSession != nil, guest: guest) else { return }"))
        XCTAssertTrue(tap.contains("LinkInbox.hold(path)") && tap.contains("handOverLink()"), "the held link's path and rules")
        XCTAssertTrue(shell.contains("let script = PageLink.eventScript(path: held.path) else { return }"))
        XCTAssertTrue(shell.contains("PushHub.shared.pageMoved()"), "clearing as the page moves to Friends")
        for name in ["private func openDoor(", "private func openGuest(", "private func useSession("] {
            XCTAssertTrue(try XCTUnwrap(body(name, in: shell), name).contains("PushHub.shared.doorChanged()"), name)
        }
        let engine = try XCTUnwrap(source("App/Engine.swift"))
        XCTAssertTrue(engine.contains("let shows = ForegroundShow.shows(identifier: request.identifier, thread: request.content.threadIdentifier,"))
        XCTAssertTrue(engine.contains("if response.actionIdentifier == UNNotificationDefaultActionIdentifier {\n                tapped(userInfo:"),
                      "only a tap opens it")
        XCTAssertTrue(engine.contains("PushHub.shared.cameForward()"))
        let prefs = try XCTUnwrap(source("App/Prefs.swift"))
        XCTAssertTrue(prefs.contains("pushAllowed: PushHub.shared.pageAllowed)"))
    }
}
