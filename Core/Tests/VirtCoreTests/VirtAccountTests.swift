import XCTest
@testable import VirtCore

/// Build 120: Virt's own address (app.virtstrength.com) and Virt's own accounts (the website's
/// docs/virt-separation-plan.md, Stages 1 and 2; its src/lib/server/training-friends/accounts.js is the other side).
final class VirtAccountTests: XCTestCase {
    let virtToken = "Vacct" + String(repeating: "0a", count: 32)
    let oldToken = String(repeating: "f0", count: 32)
    let ownerToken = "TLowner" + String(repeating: "a", count: 48)

    func body(_ s: String) -> Data { Data(s.utf8) }

    /// What `apple` and `exchange` answer with a Virt session (accounts.js `publicVirtAccount` and the store's reply).
    var swapped: String {
        #"{"ok":true,"account":{"id":"a_0123456789abcdef01234567","name":"Sam","created":1},"token":"\#(virtToken)","expires":1800000000000}"#
    }

    // MARK: - The address

    func testVirtsOwnAddress() {
        XCTAssertEqual(Navigation.friendHost, "app.virtstrength.com")
        XCTAssertEqual(Navigation.oldFriendHost, "train.time2play.live")
        XCTAssertEqual(Navigation.friendHome.absoluteString, "https://app.virtstrength.com/")
        XCTAssertEqual(Navigation.guestHome.absoluteString, "https://app.virtstrength.com/try")
        XCTAssertEqual(Door.friend.home.absoluteString, "https://app.virtstrength.com/")
        XCTAssertEqual(BundleManifest.url.absoluteString, "https://app.virtstrength.com/app/manifest.json")
        XCTAssertEqual(PageStart.apiBase, "https://app.virtstrength.com")
        XCTAssertEqual(OwnerSignIn.base.absoluteString, "https://app.virtstrength.com/live/train/", "Tyler's owner paths answer on either address")
        for p in ["apple", "me", "signout", "delete", "exchange"] {
            XCTAssertEqual(VirtAccount.url(p).absoluteString, "https://app.virtstrength.com/live/train/account/\(p)")
        }
        XCTAssertEqual(VirtAccount.serverInfo.absoluteString, "https://app.virtstrength.com/live/train/app")
        XCTAssertEqual(FriendSignIn.url("apple").absoluteString, "https://tyleralocke.com/live/players/apple",
                       "the old path, for a session made there and a server without Virt's accounts")
        XCTAssertEqual(HostMove.oldHome.absoluteString, "https://train.time2play.live/")
    }

    func testBoundDomainsHaveBothAddressesInThisBuild() {
        XCTAssertEqual(Navigation.appBoundDomains, ["tyleralocke.com", "studio.tyleralocke.com", "appleid.apple.com",
                                                    "app.virtstrength.com", "train.time2play.live", "virt-app:"])
        XCTAssertLessThanOrEqual(Navigation.appBoundDomains.count, 10, "iOS allows ten")
        // bound, but never inside the main web view: only the hidden one-time load opens the old address
        XCTAssertEqual(Navigation.choose(URL(string: "https://train.time2play.live/"), mainFrame: true, door: .friend), .openOutside)
        XCTAssertEqual(Navigation.choose(URL(string: "https://train.time2play.live/"), mainFrame: true, door: .friend, bundled: true), .openOutside)
        XCTAssertEqual(Navigation.choose(URL(string: "https://app.virtstrength.com/"), mainFrame: true, door: .friend), .load)
    }

    // MARK: - The hand-over

    func testTheSessionIsHandedOverUnderBothNames() throws {
        for token in [virtToken, oldToken, ownerToken] {
            for bundled in [false, true] {
                let s = try XCTUnwrap(FriendSignIn.handoverScript(token: token, bundled: bundled))
                XCTAssertTrue(s.contains("window.VIRT_SESSION = '\(token)'"), "Virt's own name, read first by the page")
                XCTAssertTrue(s.contains("window.T2P_SESSION = '\(token)'"), "the old name, for a page from before the website's Stage 1")
                XCTAssertTrue(s.contains("location.protocol === 'https:' && location.hostname === 'app.virtstrength.com'"))
                XCTAssertFalse(s.contains("time2play"))
                XCTAssertEqual(s.contains("location.protocol === 'virt-app:' && location.host === 'train'"), bundled)
            }
        }
        // the old address's own page, for the hidden load only: never the bundle's page, never the new address
        let old = try XCTUnwrap(HostMove.handoverScript(token: virtToken))
        XCTAssertTrue(old.contains("location.protocol === 'https:' && location.hostname === 'train.time2play.live'"))
        XCTAssertTrue(old.contains("window.VIRT_SESSION = '\(virtToken)'") && old.contains("window.T2P_SESSION = '\(virtToken)'"))
        XCTAssertFalse(old.contains("virt-app"))
        XCTAssertFalse(old.contains("app.virtstrength.com"))
        XCTAssertEqual(FriendSignIn.handoverScript(token: virtToken, host: "app.virtstrength.com"), FriendSignIn.handoverScript(token: virtToken))
        XCTAssertNil(FriendSignIn.handoverScript(token: virtToken, host: "example.com"), "only Training's two addresses")
        XCTAssertNil(FriendSignIn.handoverScript(token: virtToken, host: "virtstrength.com"))
        XCTAssertNil(FriendSignIn.handoverScript(token: virtToken, host: "train.time2play.live'; alert(1); '"))
        XCTAssertNil(HostMove.handoverScript(token: "abcdefghijklmnop'+x+'"), "letters and digits only")
        // the sign-out watch is on the new address
        XCTAssertTrue(FriendSignIn.signOutWatchScript.contains("location.hostname !== 'app.virtstrength.com'"))
        XCTAssertFalse(FriendSignIn.signOutWatch(bundled: true).contains("time2play"))
    }

    func testTheBundledPageIsToldVirtsOwnAPIUnderBothNames() {
        let s = PageStart.apiBaseScript
        XCTAssertTrue(s.contains("window.VIRT_API_BASE = 'https://app.virtstrength.com'"))
        XCTAssertTrue(s.contains("window.T2P_API_BASE = 'https://app.virtstrength.com'"))
        XCTAssertTrue(s.contains("location.protocol === 'virt-app:' && location.host === 'train'"), "only on the bundled page")
        XCTAssertFalse(s.contains("time2play"))
    }

    // MARK: - Sessions

    func testAVirtSessionsShape() throws {
        XCTAssertTrue(VirtAccount.isVirtToken(virtToken))
        XCTAssertTrue(FriendSession.tokenOk(virtToken), "letters and digits: every check before takes it, the hand-over too")
        let s = FriendSession(token: virtToken, name: "Sam")
        XCTAssertTrue(s.isVirt)
        XCTAssertTrue(s.usable(now: Date()))
        XCTAssertFalse(FriendSession(token: oldToken, name: "Sam").isVirt, "an old-path session")
        XCTAssertFalse(FriendSession(token: ownerToken, name: "Tyler", owner: true).isVirt, "Tyler's owner session")
        XCTAssertFalse(VirtAccount.isVirtToken("Vacct" + String(repeating: "0a", count: 31) + "0"), "63 hex")
        XCTAssertFalse(VirtAccount.isVirtToken(virtToken + "0"), "65 hex")
        XCTAssertFalse(VirtAccount.isVirtToken("Vacct" + String(repeating: "0A", count: 32)), "lowercase hex only")
        XCTAssertFalse(VirtAccount.isVirtToken("vacct" + String(repeating: "0a", count: 32)))
        XCTAssertFalse(VirtAccount.isVirtToken("Vacct" + String(repeating: "g0", count: 32)))
        XCTAssertFalse(VirtAccount.isVirtToken(oldToken))
        XCTAssertFalse(VirtAccount.isVirtToken(""))
        // the saved JSON is the same shape as ever: `isVirt` is worked out from the token, never saved
        let j = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(FriendSession(token: virtToken, name: "Sam", expires: 5).encoded())) as? [String: Any])
        XCTAssertEqual(Set(j.keys), ["token", "name", "expires"])
    }

    func testSignInOnVirtsOwnPath() throws {
        let b = try XCTUnwrap(JSONSerialization.jsonObject(with: VirtAccount.appleBody(identityToken: "a.b.c", name: "Sam", over13: true, app: "virt 1.1")) as? [String: Any])
        XCTAssertEqual(b["identityToken"] as? String, "a.b.c")
        XCTAssertEqual(b["name"] as? String, "Sam")
        XCTAssertEqual(b["over13"] as? Bool, true)
        XCTAssertEqual(b["app"] as? String, "virt 1.1")
        XCTAssertNil(b["face"], "Virt's accounts have no face")
        XCTAssertEqual(VirtAccount.outcome(status: 200, body: body(swapped)),
                       .signedIn(FriendSession(token: virtToken, name: "Sam", expires: 1_800_000_000_000,
                                                   accountMark: RouteOwner.idMark("a_0123456789abcdef01234567", path: "virt"))))
        let notVirt = #"{"ok":true,"account":{"name":"Sam"},"token":"\#(oldToken)","expires":1}"#
        XCTAssertEqual(VirtAccount.outcome(status: 200, body: body(notVirt)), .failed("Couldn't sign in. Try again."),
                       "only a Virt session is ever kept from Virt's path")
        XCTAssertEqual(VirtAccount.outcome(status: 400, body: body(#"{"ok":false,"error":"Pick a name of at least two characters.","code":"name"}"#)), .needsName)
        XCTAssertEqual(VirtAccount.outcome(status: 403, body: body(#"{"ok":false,"error":"Accounts are for 13 and up.","code":"age"}"#)), .tooYoung)
        let retry = "That didn’t go through just now, so nothing changed. Try again in a moment."
        XCTAssertEqual(VirtAccount.outcome(status: 503, body: body(#"{"ok":false,"error":"\#(retry)","code":"retry"}"#)), .failed(retry),
                       "an outage is a retry in the server's words, never signed out")
        XCTAssertEqual(VirtAccount.outcome(status: 0, body: Data()), .failed("No connection. Check your signal and try again."))
        XCTAssertEqual(String(data: VirtAccount.exchangeBody, encoding: .utf8), "{}")
    }

    // MARK: - Which accounts the server has

    func testTheServerSaysWhetherItHasVirtsAccounts() {
        XCTAssertEqual(AccountsServer.read(status: 200, body: body(#"{"ok":true,"minApp":100,"latestApp":119,"store":"","accounts":true}"#)), .virt)
        XCTAssertEqual(AccountsServer.read(status: 200, body: body(#"{"ok":true,"minApp":100,"latestApp":119,"store":""}"#)), .old,
                       "no field: a server from before Virt's accounts")
        XCTAssertEqual(AccountsServer.read(status: 200, body: body(#"{"ok":true,"accounts":false}"#)), .old)
        let nothing: [(Int, String)] = [(0, ""), (503, #"{"ok":false}"#), (404, "Not found"), (429, ""), (200, "<html>"),
                                        (200, #"{"ok":false,"accounts":true}"#), (500, #"{"ok":true,"accounts":true}"#)]
        for (s, b) in nothing { XCTAssertNil(AccountsServer.read(status: s, body: body(b)), "\(s) \(b): nothing to decide by") }
        XCTAssertEqual(AccountsServer.key, "virt.accounts.server")
        XCTAssertEqual(AccountsServer(rawValue: "virt"), .virt)
        XCTAssertEqual(AccountsServer(rawValue: "old"), .old)
        XCTAssertNil(AccountsServer(rawValue: "something newer"), "a value from a newer build reads as never asked")
    }

    // MARK: - Which session, and what happens at launch

    func testWhichSessionThePageGets() {
        let p = AccountPlan.pick
        XCTAssertEqual(p(true, true, false, .virt), .virt)
        XCTAssertEqual(p(true, true, false, nil), .virt, "never asked: Virt's own")
        XCTAssertEqual(p(true, true, false, .old), .old, "a server without Virt's accounts: the old one, while there is one")
        XCTAssertEqual(p(true, false, false, .old), .virt, "and with no old one, nobody is signed out for it")
        XCTAssertEqual(p(false, true, false, .virt), .old, "not swapped yet")
        XCTAssertEqual(p(false, true, true, .virt), .old)
        XCTAssertEqual(p(true, true, true, .virt), .old, "Tyler's owner session is never swapped")
        XCTAssertEqual(p(false, false, false, .virt), .neither)
        XCTAssertEqual(p(false, false, false, .old), .neither)
        XCTAssertEqual(AccountPlan.signInPath(server: .virt), .virt)
        XCTAssertEqual(AccountPlan.signInPath(server: nil), .virt, "no answer and never asked: Virt's own")
        XCTAssertEqual(AccountPlan.signInPath(server: .old), .old)
    }

    /// A phone signed in on build 119 or earlier (an old-path session only), at launch.
    func launchWithAnOldSession(server: AccountsServer?, exchange: (Int, String), busy: Bool)
        -> (use: AccountPlan.Use, step: AccountPlan.Step, after: AccountPlan.AfterSwap?) {
        let use = AccountPlan.launchPick(virt: false, old: true, oldIsOwner: false, server: server, lastHanded: .old, online: true, busy: busy)
        let step = AccountPlan.afterProbe(using: use, oldIsOwner: false, hasVirt: false, hasOld: true, server: server, busy: busy)
        guard step == .exchange else { return (use, step, nil) }
        let answer = AccountPlan.readExchange(status: exchange.0, body: body(exchange.1))
        return (use, step, AccountPlan.afterLaunchSwap(answer, stillTheirs: true, busy: busy))
    }

    /// The accounts flag there, missing (a rolled-back server) or unread (no answer), times what `exchange` answers,
    /// times a workout going or not.
    func testTheFallbackMatrix() {
        let answers: [(String, (Int, String))] = [
            ("200", (200, swapped)),
            ("401", (401, #"{"ok":false,"error":"Sign in again.","code":"session"}"#)),
            ("503", (503, #"{"ok":false,"error":"That didn’t go through just now, so nothing changed. Try again in a moment.","code":"retry"}"#)),
            ("no answer", (0, "")),
        ]
        for server in [AccountsServer.virt, .old, nil] as [AccountsServer?] {
            for busy in [false, true] {
                for (name, a) in answers {
                    let r = launchWithAnOldSession(server: server, exchange: a, busy: busy)
                    let label = "accounts \(server?.rawValue ?? "unread"), exchange \(name), busy \(busy)"
                    XCTAssertEqual(r.use, .old, "\(label): the page gets the old session, which works on any server")
                    if server == .virt && !busy {
                        XCTAssertEqual(r.step, .exchange, label)
                        switch name {
                        case "200": XCTAssertEqual(r.after, .useNow(FriendSession(token: virtToken, name: "Sam", expires: 1_800_000_000_000,
                                                   accountMark: RouteOwner.idMark("a_0123456789abcdef01234567", path: "virt"))),
                                                   "\(label): kept, and the page moves to it now, while online")
                        case "401": XCTAssertEqual(r.after, .signInAgain, "\(label): Sign in with Apple, once")
                        default: XCTAssertEqual(r.after, .nothing, "\(label): the old session and path, and again next launch")
                        }
                    } else {
                        XCTAssertEqual(r.step, .check, "\(label): the old session on the old path, as before; never swapped")
                        XCTAssertNil(r.after, label)
                    }
                }
            }
        }
    }

    func testOnlyTheServersOwnSignInAgainAsksForApple() {
        let x = { (s: Int, b: String) in AccountPlan.readExchange(status: s, body: Data(b.utf8)) }
        XCTAssertEqual(x(401, #"{"code":"session"}"#), .signInAgain)
        XCTAssertEqual(x(401, ""), .signInAgain, "a plain 401")
        XCTAssertEqual(x(401, #"{"code":"apple"}"#), .later, "only the server's own sign-in-again")
        XCTAssertEqual(x(429, ""), .later)
        XCTAssertEqual(x(400, #"{"code":"exchange"}"#), .later)
        XCTAssertEqual(x(404, ""), .later)
        XCTAssertEqual(x(500, ""), .later)
        XCTAssertEqual(x(200, #"{"ok":true,"token":"\#(oldToken)"}"#), .later, "a session that isn't a Virt one is never kept")
        XCTAssertEqual(x(200, "{}"), .later)
        XCTAssertEqual(AccountPlan.afterLaunchSwap(.signInAgain, stillTheirs: true, busy: true), .nothing,
                       "a workout that started meanwhile: never taken out of it")
        XCTAssertEqual(AccountPlan.afterLaunchSwap(.signInAgain, stillTheirs: false, busy: false), .nothing, "the person left already")
    }

    /// M1: a swap that answers after the person signed out or deleted is never kept, and is ended on the server; H1:
    /// one that answers while they're still here moves the page to it now, unless a workout or walk is going.
    func testASwapIsKeptOnlyWhileThePersonIsStillHere() {
        let v = FriendSession(token: virtToken, name: "Sam")
        let old = FriendSession(token: oldToken, name: "Sam")
        XCTAssertEqual(AccountPlan.afterLaunchSwap(.swapped(v), stillTheirs: true, busy: false), .useNow(v))
        XCTAssertEqual(AccountPlan.afterLaunchSwap(.swapped(v), stillTheirs: true, busy: true), .keepForNext(v))
        XCTAssertEqual(AccountPlan.afterLaunchSwap(.swapped(v), stillTheirs: false, busy: false), .discard(v))
        XCTAssertEqual(AccountPlan.afterLaunchSwap(.swapped(v), stillTheirs: false, busy: true), .discard(v))
        XCTAssertEqual(AccountPlan.afterLaunchSwap(.later, stillTheirs: true, busy: false), .nothing)
        XCTAssertTrue(AccountPlan.stillTheirs(doorIsFriend: true, oldNow: old, swappedFrom: old))
        XCTAssertFalse(AccountPlan.stillTheirs(doorIsFriend: false, oldNow: old, swappedFrom: old), "signed out: the door closed")
        XCTAssertFalse(AccountPlan.stillTheirs(doorIsFriend: true, oldNow: nil, swappedFrom: old), "signed out or deleted: the old item is empty")
        XCTAssertFalse(AccountPlan.stillTheirs(doorIsFriend: true, oldNow: FriendSession(token: String(repeating: "e1", count: 32), name: "B"), swappedFrom: old),
                       "someone else's session now")
        XCTAssertTrue(AccountPlan.stillTheirs(doorIsFriend: true, oldNow: FriendSession(token: oldToken, name: "Sam", expires: 5), swappedFrom: old),
                      "the same session, whatever else changed")
    }

    func testAVirtSessionAtLaunch() {
        let s = AccountPlan.afterProbe
        // using, oldIsOwner, hasVirt, hasOld, server, busy
        XCTAssertEqual(s(.virt, false, true, true, .virt, false), .check, "Virt's own `me`")
        XCTAssertEqual(s(.virt, false, true, false, .virt, true), .check)
        XCTAssertEqual(s(.virt, false, true, true, nil, false), .nothing, "no answer: Virt's path isn't asked")
        XCTAssertEqual(s(.virt, false, true, true, .old, false), .useOld, "a rolled-back server: the old session, now")
        XCTAssertEqual(s(.virt, false, true, true, .old, true), .useOld,
                       "M4: mid-workout too: the page can't work with a Virt session there, and the workout is in its storage")
        XCTAssertEqual(s(.virt, false, true, false, .old, false), .nothing, "no old session: nobody is signed out")
        XCTAssertEqual(s(.old, true, false, true, .virt, false), .check, "Tyler's owner session: checked, never swapped")
        XCTAssertEqual(s(.old, false, true, true, .virt, false), .useVirt, "H1: a Virt session is kept already: the page moves to it")
        XCTAssertEqual(s(.old, false, true, true, .virt, true), .check, "but not with a workout or walk going")
        XCTAssertEqual(s(.old, false, false, true, .virt, true), .check, "and nothing is swapped then")
        XCTAssertEqual(s(.neither, false, false, false, .virt, false), .nothing)
        // the next launch after a rolled-back server starts with the old session; once it's back, with Virt's
        XCTAssertEqual(AccountPlan.pick(virt: true, old: true, oldIsOwner: false, server: .old), .old)
        XCTAssertEqual(AccountPlan.pick(virt: true, old: true, oldIsOwner: false, server: .virt), .virt)
    }

    // MARK: - H1: the page keeps its offline copy for the session it had

    func testTheLaunchHandsThePageTheSessionItHadWhenOfflineOrMidWorkout() {
        let p = AccountPlan.launchPick
        // virt, old, oldIsOwner, server, lastHanded, online, busy
        XCTAssertEqual(p(true, true, false, .virt, .old, false, false), .old, "no signal: the session its copy is for")
        XCTAssertEqual(p(true, true, false, .virt, .old, true, true), .old, "a workout going: the same, so it stays reachable")
        XCTAssertEqual(p(true, true, false, .virt, .old, true, false), .virt, "online, nothing going: Virt's own")
        XCTAssertEqual(p(true, true, false, .virt, .virt, false, false), .virt)
        XCTAssertEqual(p(true, false, false, .virt, .old, false, false), .virt, "the one it had is gone: what there is")
        XCTAssertEqual(p(false, true, false, .virt, .virt, false, true), .old)
        XCTAssertEqual(p(true, true, false, .old, .virt, false, false), .virt, "offline on a rolled-back server: still its copy's session")
        XCTAssertEqual(p(true, true, false, .old, .virt, true, false), .old, "online: the old one works there")
        XCTAssertEqual(p(true, true, false, .virt, nil, false, false), .virt, "never handed before: the usual pick")
        XCTAssertEqual(p(true, true, true, .virt, .virt, false, false), .old, "Tyler's owner session always")
        XCTAssertEqual(p(false, false, false, .virt, .old, false, false), .neither)
        XCTAssertEqual(SessionItems.handedKey, "virt.account.handed")
        XCTAssertEqual(AccountPlan.Use(rawValue: "virt"), .virt, "only which item is kept, never a token")
        XCTAssertEqual(AccountPlan.Use(rawValue: "old"), .old)
        XCTAssertNil(AccountPlan.Use(rawValue: "something newer"))
    }

    // MARK: - M3: a Virt item an older build has made someone else's

    func testSwapMarkIsSHA256WithVirtsSalt() {
        // the standard's own examples (FIPS 180-4), and a message longer than one block
        XCTAssertEqual(SHA256Hex.of(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(SHA256Hex.of("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(SHA256Hex.of("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
                       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        XCTAssertEqual(SHA256Hex.of(String(repeating: "a", count: 1000)), "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
        XCTAssertEqual(SessionItems.swapMark(of: oldToken), "3cd9e31dcd88868955dac1b1049175e65416863b3820eff9e06d5a814e44d39a")
        XCTAssertFalse(SessionItems.swapMark(of: oldToken).contains(oldToken), "never the token")
        XCTAssertNotEqual(SessionItems.swapMark(of: oldToken), SHA256Hex.of(oldToken), "not the hash the server keeps")
    }

    func testAVirtItemIsDroppedWhenAnOlderBuildWroteTheOldItemSince() throws {
        let a = FriendSession(token: oldToken, name: "A")
        let b = FriendSession(token: String(repeating: "e1", count: 32), name: "B")
        let swappedFromA = FriendSession(token: virtToken, name: "A", from: SessionItems.swapMark(of: a.token))
        let fresh = FriendSession(token: virtToken, name: "A")
        XCTAssertFalse(AccountPlan.dropsVirt(virt: swappedFromA, old: a), "the old item still holds the session it came from")
        XCTAssertTrue(AccountPlan.dropsVirt(virt: swappedFromA, old: b), "120 swapped A, 119 signed A out and B in, 120 again")
        XCTAssertFalse(AccountPlan.dropsVirt(virt: swappedFromA, old: nil), "the old item empty: nothing newer")
        XCTAssertFalse(AccountPlan.dropsVirt(virt: fresh, old: nil), "a fresh Virt sign-in empties the old item")
        XCTAssertTrue(AccountPlan.dropsVirt(virt: fresh, old: b), "any session there since a fresh Virt sign-in came from an older build")
        XCTAssertTrue(AccountPlan.dropsVirt(virt: swappedFromA, old: FriendSession(token: ownerToken, name: "Tyler", owner: true)))
        XCTAssertFalse(AccountPlan.dropsVirt(virt: nil, old: b))
        // the mark is an added, optional field: the old item's JSON is as before, and an older copy reads
        let oldJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(a.encoded())) as? [String: Any])
        XCTAssertNil(oldJSON["from"], "the old item's sessions never carry it")
        let back = try XCTUnwrap(FriendSession.decode(try XCTUnwrap(swappedFromA.encoded())))
        XCTAssertEqual(back.from, SessionItems.swapMark(of: a.token))
        XCTAssertNil(try XCTUnwrap(FriendSession.decode(Data(#"{"token":"\#(virtToken)","name":"A"}"#.utf8))).from)
    }

    // MARK: - L3: a Virt 401 tries the old session first

    func testAVirt401TriesTheOldSessionBeforeSigningOut() {
        let c = AccountPlan.afterCheck
        // using, answer, hasOld, oldIsOwner
        XCTAssertEqual(c(.virt, true, true, false), .fine)
        XCTAssertEqual(c(.virt, nil, true, false), .fine, "no answer: nobody is signed out")
        XCTAssertEqual(c(.virt, false, true, false), .tryOld)
        XCTAssertEqual(c(.virt, false, false, false), .ranOut, "no old session to try")
        XCTAssertEqual(c(.old, false, true, false), .ranOut, "the old session itself is gone")
        XCTAssertEqual(c(.old, false, true, true), .ranOut, "Tyler's owner session")
        XCTAssertEqual(AccountPlan.afterOldCheck(true), .dropVirtUseOld)
        XCTAssertEqual(AccountPlan.afterOldCheck(nil), .dropVirtUseOld, "the Virt one is gone for sure; the old one may work")
        XCTAssertEqual(AccountPlan.afterOldCheck(false), .ranOut)
    }

    // MARK: - M2: Delete account deletes only Virt

    func testDeleteGoesOnlyWhereItDeletesOnlyVirt() {
        let d = AccountPlan.deletePlan
        // hasVirt, hasOld, oldIsOwner, server (a fresh answer)
        XCTAssertEqual(d(true, true, false, .virt), .virt)
        XCTAssertEqual(d(true, false, false, .virt), .virt)
        XCTAssertEqual(d(false, true, false, .virt), .swapThenVirt, "only an old session: swapped first, never the old path")
        XCTAssertEqual(d(false, true, false, nil), .cannotTell, "no answer: nothing is sent")
        XCTAssertEqual(d(true, true, false, nil), .virt)
        XCTAssertEqual(d(false, true, false, .old), .old, "only a server with no Virt accounts gets the old path")
        XCTAssertEqual(d(true, true, false, .old), .old)
        XCTAssertEqual(d(true, false, false, .old), .virt)
        XCTAssertEqual(d(false, true, true, .virt), .notHere, "Tyler's owner session")
        XCTAssertEqual(d(false, false, false, .virt), .notHere)
        let v = FriendSession(token: virtToken, name: "Sam")
        XCTAssertEqual(AccountPlan.afterDeleteSwap(.swapped(v)), .deleteWith(v))
        XCTAssertEqual(AccountPlan.afterDeleteSwap(.signInAgain), .signInFirst, "nothing deleted; Sign in with Apple, then delete")
        XCTAssertEqual(AccountPlan.afterDeleteSwap(.later), .notDeleted, "a swap that didn't go through: not deleted, Try again")
        XCTAssertTrue(DeleteAnswer.notDeleted.canRetry)
        // the matrix: never the old path unless the server said it has no Virt accounts
        for hasVirt in [false, true] {
            for hasOld in [false, true] {
                for server in [AccountsServer.virt, .old, nil] as [AccountsServer?] {
                    if d(hasVirt, hasOld, false, server) == .old { XCTAssertEqual(server, .old, "\(hasVirt) \(hasOld)") }
                }
            }
        }
    }

    // MARK: - L4: a friend's sign-out leaves only the studio's records

    func testASignOutRemovesEveryRecordButTheStudios() {
        for gone in ["virtstrength.com", "app.virtstrength.com", "time2play.live", "train", "virt-app://train", "", "apple.com"] {
            XCTAssertTrue(AccountPlan.removesRecord(displayName: gone), gone)
        }
        for kept in ["tyleralocke.com", "studio.tyleralocke.com", "cloudflareaccess.com", "TylerALocke.com"] {
            XCTAssertFalse(AccountPlan.removesRecord(displayName: kept), kept)
        }
        XCTAssertTrue(AccountPlan.removesRecord(displayName: "nottyleralocke.com"), "a look-alike isn't the studio")
    }

    // MARK: - The app's orchestration (read from the source)

    func testLeavingStopsTheFlushFirstAndUsesTheRules() throws {
        let shell = try XCTUnwrap(source("App/ShellController.swift"), "the app's sources aren't next to the package")
        let leave = try XCTUnwrap(shell.range(of: "func leaveDoor(why: AccountPlan.Leave = .signOut) {"))
        let body = String(shell[leave.upperBound...].prefix(400))
        XCTAssertTrue(body.contains("mover?.cancel()"), "L2: the hidden page stops before anything is wiped")
        let cancel = try XCTUnwrap(body.range(of: "mover?.cancel()"))
        XCTAssertNil(body[..<cancel.lowerBound].range(of: "FriendKeeper"), "L2: before the sessions go")
        XCTAssertTrue(shell.contains("records.filter { AccountPlan.removesRecord(displayName: $0.displayName) }"), "L4")
        XCTAssertTrue(shell.contains("AccountPlan.launchPick("), "H1")
        XCTAssertTrue(shell.contains("AccountPlan.afterLaunchSwap(answer, stillTheirs: theirs"), "M1")
        XCTAssertTrue(shell.contains("AccountPlan.dropsVirt("), "M3")
        XCTAssertTrue(shell.contains("AccountPlan.deletePlan("), "M2")
        XCTAssertTrue(shell.contains("AccountPlan.afterCheck("), "L3")
        XCTAssertTrue(shell.contains("HostMove.isOldRecord(displayName: $0.displayName)"), "M5")
        // L3: one exchange at a time
        XCTAssertEqual(shell.components(separatedBy: "FriendAPI.exchange(").count - 1, 1, "every swap goes through swapSession(_:)")
        // H1: what the page was handed is kept as which item only
        XCTAssertTrue(shell.contains("HandedMemory.last = use"))
        let account = try XCTUnwrap(source("App/Account.swift"))
        XCTAssertTrue(account.contains("UserDefaults.standard.set(newValue?.rawValue, forKey: SessionItems.handedKey)"))
    }

    func testAccountCallsNeverFollowARedirect() throws {
        let account = try XCTUnwrap(source("App/Account.swift"), "the app's sources aren't next to the package")
        XCTAssertTrue(account.contains("URLSession.shared.data(for: req, delegate: NoRedirects.shared)"), "L5")
        XCTAssertEqual(account.components(separatedBy: "URLSession.shared.data(for:").count - 1, 1, "every account call goes through send")
        let start = try XCTUnwrap(account.range(of: "final class NoRedirects"))
        let body = String(account[start.lowerBound...].prefix(500))
        XCTAssertTrue(body.contains("willPerformHTTPRedirection"))
        XCTAssertTrue(body.contains("completionHandler(nil)"))
    }

    func testOnlyTheTestFlightBuildRequiresABundle() throws {
        let tf = try XCTUnwrap(source(".github/workflows/testflight.yml"), "the workflows aren't next to the package")
        let mac = try XCTUnwrap(source(".github/workflows/mac.yml"))
        XCTAssertTrue(tf.contains("python3 scripts/fetch_bundle.py --require"), "M6: a TestFlight build never ships without one")
        XCTAssertFalse(mac.contains("--require"), "the Mac test run still works before the website deploy")
        let fetch = try XCTUnwrap(source("scripts/fetch_bundle.py"))
        XCTAssertTrue(fetch.contains("if status == 404 and args.require:"))
        XCTAssertTrue(fetch.contains(#"HOST = "app.virtstrength.com""#))
    }

    // MARK: - The last review (N1 to N4)

    /// N1: a page still on its first load starts over (a reload would load the empty starting document, with no
    /// session); one that has shown something reloads where it is.
    func testThePageLoadsAgainWhereItIsOnlyOnceItHasShownSomething() throws {
        XCTAssertEqual(AccountPlan.pageLoad(hasCommittedPage: true, scheme: "virt-app"), .reload)
        XCTAssertEqual(AccountPlan.pageLoad(hasCommittedPage: true, scheme: "https"), .reload)
        XCTAssertEqual(AccountPlan.pageLoad(hasCommittedPage: false, scheme: "https"), .startOver, "the first load still going")
        XCTAssertEqual(AccountPlan.pageLoad(hasCommittedPage: false, scheme: nil), .startOver)
        XCTAssertEqual(AccountPlan.pageLoad(hasCommittedPage: true, scheme: "about"), .startOver, "about:blank after a sign-out")
        XCTAssertEqual(AccountPlan.pageLoad(hasCommittedPage: true, scheme: "ABOUT"), .startOver)
        let shell = try XCTUnwrap(source("App/ShellController.swift"), "the app's sources aren't next to the package")
        XCTAssertTrue(shell.contains("AccountPlan.pageLoad(hasCommittedPage: web.backForwardList.currentItem != nil, scheme: web.url?.scheme)"))
        XCTAssertFalse(shell.contains("if web.url == nil || web.url?.scheme == \"about\" { loadStart() } else { web.reload() }"))
    }

    /// N2: moving to a Virt session waits for a workout started while the server was answering; going back to the old
    /// session doesn't (M4).
    func testAMoveToAVirtSessionWaitsForAWorkoutStartedMeanwhile() throws {
        XCTAssertTrue(AccountPlan.movesPageNow(to: .virt, busyNow: false))
        XCTAssertFalse(AccountPlan.movesPageNow(to: .virt, busyNow: true))
        XCTAssertTrue(AccountPlan.movesPageNow(to: .old, busyNow: true), "the page can't work with the session it has")
        XCTAssertTrue(AccountPlan.movesPageNow(to: .old, busyNow: false))
        XCTAssertFalse(AccountPlan.movesPageNow(to: .neither, busyNow: false))
        let shell = try XCTUnwrap(source("App/ShellController.swift"), "the app's sources aren't next to the package")
        XCTAssertTrue(shell.contains("if let virt, AccountPlan.movesPageNow(to: .virt, busyNow: self.trainingBusy(atLaunch: false))"),
                      "checked again at the moment of the move, not with the launch's answer")
    }

    /// N3: a sign-out on an older build leaves the Virt item behind; with no door saved at launch both items go. Never
    /// for a signed-in person, never before the first unlock.
    func testLeftoversAreClearedOnlyWithNoDoorAndAfterTheFirstUnlock() throws {
        let c = AccountPlan.clearsLeftoversAtLaunch
        XCTAssertTrue(c(nil, true), "never chose a door, or a reinstall")
        XCTAssertTrue(c("none", true), "signed out, here or on an older build")
        XCTAssertFalse(c("friend", true), "signed in: never")
        XCTAssertFalse(c("tyler", true), "the test build's studio door: never")
        XCTAssertFalse(c("something-newer", true), "a newer build's door: never")
        XCTAssertFalse(c(nil, false), "before the first unlock the saved door reads as nothing: never then")
        XCTAssertFalse(c("none", false))
        XCTAssertEqual(Door.none, "none")
        let shell = try XCTUnwrap(source("App/ShellController.swift"), "the app's sources aren't next to the package")
        let pick = try XCTUnwrap(shell.range(of: "private func pickDoor() {"))
        XCTAssertTrue(shell[pick.upperBound...].hasPrefix("\n        clearLeftoversIfSignedOut()"), "first, before a door is opened")
        XCTAssertTrue(shell.contains("protectedDataAvailable: UIApplication.shared.isProtectedDataAvailable"))
    }

    /// N4: only a blocked or missing old address, with the phone online, counts toward giving the flush up.
    func testOnlyABlockedOrMissingOldAddressCountsAsAMiss() {
        let m = HostMove.countsAsMiss
        // urlErrorCode, timedOut, online
        XCTAssertTrue(m(nil, true, true), "the 10-second limit")
        XCTAssertTrue(m(-1003, false, true), "the name didn't resolve")
        XCTAssertTrue(m(-1006, false, true), "DNS lookup failed")
        XCTAssertTrue(m(-1004, false, true), "connection refused")
        XCTAssertTrue(m(-1001, false, true), "the request's own timeout")
        XCTAssertFalse(m(-1009, false, true), "not connected to the internet never counts")
        XCTAssertFalse(m(-1009, true, true), "not even with the limit")
        XCTAssertFalse(m(nil, true, false), "offline: never")
        XCTAssertFalse(m(-1003, false, false))
        XCTAssertFalse(m(-1005, false, true), "a dropped connection")
        XCTAssertFalse(m(-1200, false, true), "a certificate problem")
        XCTAssertFalse(m(-999, false, true), "cancelled")
        XCTAssertFalse(m(nil, false, true), "another domain's error (a policy cancel)")
    }

    // MARK: - Leaving: sign out, delete, ran out, sign in again

    func testLeavingDropsBothSessions() {
        for l in [AccountPlan.Leave.signOut, .deleted, .ranOut, .ranOutKeeping, .signInAgain, .signInToDelete] {
            XCTAssertEqual(Set(l.forgets), [SessionItems.virtService, SessionItems.oldService], "\(l): both items go")
        }
        XCTAssertTrue(AccountPlan.Leave.signOut.signsOutOnServer)
        XCTAssertTrue(AccountPlan.Leave.deleted.signsOutOnServer, "the old session of an account the delete kept ends too")
        XCTAssertFalse(AccountPlan.Leave.ranOut.signsOutOnServer)
        XCTAssertFalse(AccountPlan.Leave.signInAgain.signsOutOnServer)
        XCTAssertFalse(AccountPlan.Leave.signInToDelete.signsOutOnServer)
        XCTAssertTrue(AccountPlan.Leave.signInAgain.keepsPageData, "the same person: a workout the page hasn't sent stays")
        XCTAssertTrue(AccountPlan.Leave.signInToDelete.keepsPageData, "nothing was deleted, so nothing on the phone goes either")
        XCTAssertEqual(AccountPlan.Leave.signInToDelete.note,
                       "Nothing was deleted. Sign in with Apple again, then you can delete your account in Settings.")
        for l in [AccountPlan.Leave.signOut, .deleted, .ranOut] { XCTAssertFalse(l.keepsPageData, "\(l)") }
        XCTAssertNil(AccountPlan.Leave.signOut.note)
        XCTAssertEqual(AccountPlan.Leave.deleted.note, "Your Virt account and everything in it are deleted.")
        XCTAssertEqual(AccountPlan.Leave.ranOut.note, "Your sign-in ran out. Sign in again.")
        XCTAssertEqual(AccountPlan.Leave.signInAgain.note, "Sign in with Apple again to keep going.")
    }

    /// Fasting's notifications and the Fasting widget's copy (Dec 15, 2026) go with the person: on a sign-out, a delete
    /// or a session that ran out. The same person asked to sign in again keeps them (their fast is still going).
    func testLeavingClearsFastingUnlessTheSamePersonSignsInAgain() {
        for l in [AccountPlan.Leave.signOut, .deleted, .ranOut] { XCTAssertTrue(l.clearsFasting, "\(l)") }
        XCTAssertFalse(AccountPlan.Leave.signInAgain.clearsFasting, "the same person: their fast is still going")
        XCTAssertFalse(AccountPlan.Leave.signInToDelete.clearsFasting, "nothing was deleted, so nothing on the phone goes either")
    }

    func testOnlyTheServersWordIsADelete() {
        XCTAssertEqual(DeleteAnswer.read(status: 200, body: body(#"{"ok":true,"deleted":true,"appleRevoked":true,"trainingDeleted":true}"#)), .deleted)
        XCTAssertEqual(DeleteAnswer.read(status: 200, body: body(#"{"ok":true,"deleted":false}"#)), .notFinished)
        XCTAssertEqual(DeleteAnswer.read(status: 200, body: body("{}")), .notFinished)
        XCTAssertEqual(DeleteAnswer.read(status: 503, body: body(#"{"ok":false,"error":"Your Training data couldn’t be deleted just now, so nothing was deleted. Try again in a moment.","code":"retry"}"#)), .notDeleted)
        XCTAssertEqual(DeleteAnswer.read(status: 429, body: Data()), .notDeleted)
        XCTAssertEqual(DeleteAnswer.read(status: 0, body: Data()), .noAnswer)
        XCTAssertEqual(DeleteAnswer.read(status: 401, body: body(#"{"ok":false,"error":"Sign in again.","code":"session"}"#)), .signInInvalid)
        XCTAssertEqual(DeleteAnswer.read(status: 500, body: Data()), .notFinished)
        XCTAssertEqual(DeleteAnswer.read(status: 404, body: Data()), .notFinished)
        for a in [DeleteAnswer.notDeleted, .notFinished, .noAnswer, .signInInvalid, .cancelled, .notHere, .signInFirst] {
            XCTAssertFalse(a.message.contains("are deleted"), "\(a) never says it's deleted")
            XCTAssertNotEqual(a.message, DeleteAnswer.deleted.message)
        }
        XCTAssertTrue(DeleteAnswer.notDeleted.message.hasPrefix("Your account wasn't deleted"), "a 503 says it wasn't deleted")
        XCTAssertTrue(DeleteAnswer.notDeleted.message.contains("Try again"))
        XCTAssertTrue(DeleteAnswer.notDeleted.canRetry, "and offers to try again")
        XCTAssertTrue(DeleteAnswer.notFinished.canRetry)
        XCTAssertTrue(DeleteAnswer.noAnswer.canRetry)
        for a in [DeleteAnswer.deleted, .signInInvalid, .cancelled, .notHere, .signInFirst] { XCTAssertFalse(a.canRetry, "\(a)") }
        XCTAssertTrue(DeleteAnswer.deleted.leftTheDoor)
        XCTAssertTrue(DeleteAnswer.signInFirst.leftTheDoor, "the first screen says what happened: no alert over it")
        for a in [DeleteAnswer.notDeleted, .notFinished, .noAnswer, .signInInvalid, .cancelled, .notHere] { XCTAssertFalse(a.leftTheDoor, "\(a)") }
        XCTAssertTrue(DeleteAnswer.signInFirst.message.hasPrefix("Nothing was deleted."))
    }

    // MARK: - The move off the old address

    func testTheMoveOffTheOldAddress() {
        let s = HostMove.step
        // done, hasSession, guest, online, busy, hasOldData
        XCTAssertEqual(s(false, true, false, true, false, true), .run)
        XCTAssertEqual(s(true, true, false, true, false, true), .go, "once")
        XCTAssertEqual(s(false, false, false, true, false, true), .go, "no session: nothing to send with, and not marked done")
        XCTAssertEqual(s(false, true, true, true, false, true), .go, "never for a guest")
        XCTAssertEqual(s(false, true, false, false, false, true), .later, "no signal: a later launch")
        XCTAssertEqual(s(false, true, false, true, true, true), .later, "never with a workout or walk going")
        XCTAssertEqual(s(false, true, false, true, false, false), .doneAndGo, "M5: nothing of the old address here: done, no load")
        XCTAssertEqual(s(false, true, false, false, true, false), .doneAndGo, "with or without a signal")
        XCTAssertTrue(HostMove.isOldRecord(displayName: "time2play.live"))
        XCTAssertTrue(HostMove.isOldRecord(displayName: "train.time2play.live"))
        XCTAssertTrue(HostMove.isOldRecord(displayName: "Time2Play.live"))
        XCTAssertFalse(HostMove.isOldRecord(displayName: "virtstrength.com"))
        XCTAssertFalse(HostMove.isOldRecord(displayName: "nottime2play.live"))
        XCTAssertFalse(HostMove.isOldRecord(displayName: "tyleralocke.com"))
        // M5: a load that never finishes counts (when it says the address is blocked or gone), three of them and it's done;
        // one that finished counts its tries
        XCTAssertTrue(HostMove.after(loaded: false, waiting: true, tries: 0, misses: 0, missCounts: true) == (false, 0, 1))
        XCTAssertTrue(HostMove.after(loaded: false, waiting: true, tries: 1, misses: 1, missCounts: true) == (false, 1, 2))
        XCTAssertTrue(HostMove.after(loaded: false, waiting: true, tries: 1, misses: 2, missCounts: true) == (true, 1, 3), "never every launch for ever")
        XCTAssertTrue(HostMove.after(loaded: false, waiting: true, tries: 1, misses: 2, missCounts: false) == (false, 1, 2),
                      "N4: a bad connection never counts")
        XCTAssertTrue(HostMove.after(loaded: true, waiting: false, tries: 0, misses: 2, missCounts: false) == (true, 0, 2), "sent, or nothing to send")
        XCTAssertTrue(HostMove.after(loaded: true, waiting: true, tries: 0, misses: 0, missCounts: false) == (false, 1, 0))
        XCTAssertTrue(HostMove.after(loaded: true, waiting: true, tries: 2, misses: 0, missCounts: true) == (true, 3, 0), "three tries")
        XCTAssertEqual(HostMove.maxMisses, 3)
        XCTAssertEqual(HostMove.missesKey, "virt.host-move-misses")
        // L6: a walk waiting at the old address counts as much as a workout
        XCTAssertTrue(HostMove.waitingScript.contains("studio.gym.queue"))
        XCTAssertTrue(HostMove.waitingScript.contains("studio.training.walks-waiting"))
        XCTAssertTrue(HostMove.allows(URL(string: "https://train.time2play.live/")))
        XCTAssertTrue(HostMove.allows(URL(string: "https://train.time2play.live/try")))
        XCTAssertFalse(HostMove.allows(URL(string: "http://train.time2play.live/")))
        XCTAssertFalse(HostMove.allows(URL(string: "https://app.virtstrength.com/")))
        XCTAssertFalse(HostMove.allows(URL(string: "https://time2play.live/")))
        XCTAssertFalse(HostMove.allows(URL(string: "https://train.time2play.live.example.com/")))
        XCTAssertFalse(HostMove.allows(nil))
        // its own keys: the build before's move is left exactly as it was
        XCTAssertEqual(HostMove.doneKey, "virt.host-moved")
        XCTAssertEqual(HostMove.triesKey, "virt.host-move-tries")
        for k in [HostMove.doneKey, HostMove.triesKey, HostMove.missesKey] {
            XCTAssertFalse([BundleMove.doneKey, BundleMove.triesKey].contains(k), k)
        }
        // bounded: the earlier move's own time and tries
        XCTAssertEqual(BundleCheck.moveSeconds, 10)
        XCTAssertTrue(BundleMove.after(loaded: true, waiting: true, tries: BundleMove.maxTries - 1).done, "it stops trying")
        XCTAssertFalse(BundleMove.after(loaded: false, waiting: true, tries: 0).done, "never loaded: another launch")
    }

    // MARK: - The app's own code (read from the source, so this runs on Linux too)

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

    func testKeychainItems() throws {
        XCTAssertEqual(SessionItems.oldService, "com.tyleralocke.virt.friend", "the item builds up to 119 read: never renamed")
        XCTAssertEqual(SessionItems.virtService, "com.tyleralocke.virt.account")
        XCTAssertEqual(SessionItems.account, "session")
        XCTAssertNotEqual(SessionItems.oldService, SessionItems.virtService)
        let account = try XCTUnwrap(source("App/Account.swift"), "the app's sources aren't next to the package")
        XCTAssertTrue(account.contains("KeychainSession(service: SessionItems.oldService"))
        XCTAssertTrue(account.contains("KeychainSession(service: SessionItems.virtService"))
        // one type writes both: "after first unlock, this phone only", on the update and on the add
        XCTAssertEqual(account.components(separatedBy: "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly").count - 1, 2)
        XCTAssertFalse(account.contains("kSecAttrAccessibleWhenUnlocked"), "never an item a locked phone can't read")
        XCTAssertFalse(account.contains("kSecAttrSynchronizable"), "never synced to another device")
        // both are moved to that class at launch if an older copy wasn't (lock-screen buttons keep working)
        let locked = try XCTUnwrap(source("App/LockedRead.swift"))
        XCTAssertTrue(locked.contains("service: SessionItems.oldService, account: SessionItems.account"))
        XCTAssertTrue(locked.contains("service: SessionItems.virtService, account: SessionItems.account"))
        // a swapped session goes to the new item only; the old item is left exactly as it was
        let start = try XCTUnwrap(account.range(of: "static func keepSwapped"))
        let rest = account[start.lowerBound...]
        let keepSwapped = String(rest[..<(rest.range(of: "\n    }")?.lowerBound ?? rest.endIndex)])
        XCTAssertTrue(keepSwapped.contains("kept.from = SessionItems.swapMark(of: old.token)"), "M3: its mark of the old session")
        XCTAssertTrue(keepSwapped.contains("virt.save(kept)"))
        XCTAssertFalse(keepSwapped.contains("old.save") || keepSwapped.contains("old.clear"), "the old item isn't touched by a swap")
    }

    func testSignOutAndDeleteDropBothSessionsInTheApp() throws {
        let shell = try XCTUnwrap(source("App/ShellController.swift"), "the app's sources aren't next to the package")
        XCTAssertTrue(shell.contains("FriendKeeper.forget(why.forgets)"), "a leave forgets what AccountPlan.Leave says")
        XCTAssertTrue(shell.contains("leaveDoor(why: .deleted)"), "a delete leaves as a delete")
        XCTAssertTrue(shell.contains("guard answer == .deleted else { return answer }"), "only the server's word is a delete")
        let settings = try XCTUnwrap(source("App/SettingsView.swift"))
        XCTAssertTrue(settings.contains(#"static let deleteMessage = "This deletes your Virt account and all of your training, for good. Apple asks you to confirm it's you.""#))
        XCTAssertTrue(settings.contains(#"Button("Try again") { runDelete() }"#), "a delete that didn't go through is offered again")
    }

    func testTheFlushUsesItsOwnKeysAndTheOldAddressOnly() throws {
        let move = try XCTUnwrap(source("App/BundleMove.swift"), "the app's sources aren't next to the package")
        XCTAssertTrue(move.contains("UserDefaults.standard.bool(forKey: HostMove.doneKey)"))
        XCTAssertTrue(move.contains("UserDefaults.standard.integer(forKey: HostMove.triesKey)"))
        XCTAssertFalse(move.contains("forKey: BundleMove."), "the build before's keys are left alone")
        XCTAssertTrue(move.contains("w.load(URLRequest(url: HostMove.oldHome))"))
        XCTAssertTrue(move.contains("HostMove.handoverScript(token: session.token)"))
        XCTAssertTrue(move.contains("HostMove.allows(action.request.url)"))
        XCTAssertTrue(move.contains("BundleCheck.moveSeconds"), "bounded time")
        XCTAssertTrue(move.contains("HostMove.waitingScript"), "L6: workouts and walks")
        XCTAssertTrue(move.contains("HostMove.after(loaded: loaded, waiting: waiting, tries: Self.tries, misses: Self.misses, missCounts: missCounts)"),
                      "M5: misses count")
        XCTAssertTrue(move.contains("HostMove.countsAsMiss(urlErrorCode: nil, timedOut: true, online: BundleStore.shared.online)"), "N4: the 10-second limit")
        XCTAssertTrue(move.contains("HostMove.countsAsMiss(urlErrorCode: e.domain == NSURLErrorDomain ? e.code : nil, timedOut: false"), "N4: a load's own error")
        XCTAssertTrue(move.contains("func cancel()"), "L2: a leave can stop it")
    }

    /// Nothing a person reads in Virt says Time2Play (Tyler, Dec 5): no line of the app's code, the widgets' or
    /// VirtCore's outside a comment, and no Info.plist string.
    func testNoTime2PlayWhereAPersonReads() throws {
        let files = sources(["App", "Shared", "Widget", "Core/Sources/VirtCore"])
        try XCTSkipIf(files.isEmpty, "the app's sources aren't next to the package")
        for f in files {
            for (i, line) in f.text.components(separatedBy: "\n").enumerated() {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
                XCTAssertFalse(line.contains("Time2Play"), "\(f.name):\(i + 1)")
            }
        }
        let yml = try XCTUnwrap(source("project.yml"))
        for line in yml.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
            XCTAssertFalse(line.lowercased().contains("time2play") && !line.contains("train.time2play.live"), line)
        }
        for w in [KeptWork.note, KeptWork.eraseMessage, KeptWork.otherMessage] { XCTAssertFalse(w.lowercased().contains("time2play"), w) }
        let answers: [DeleteAnswer] = [.deleted, .notDeleted, .notFinished, .noAnswer, .signInInvalid, .cancelled, .notHere, .signInFirst]
        let leaves: [AccountPlan.Leave] = [.signOut, .deleted, .ranOut, .ranOutKeeping, .signInAgain, .signInToDelete]
        var words: [String] = answers.map { $0.message }
        words.append(contentsOf: leaves.compactMap { $0.note })
        for w in words { XCTAssertFalse(w.lowercased().contains("time2play"), w) }
    }
}
