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
                       .signedIn(FriendSession(token: virtToken, name: "Sam", expires: 1_800_000_000_000)))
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
        -> (use: AccountPlan.Use, step: AccountPlan.Step, after: AccountPlan.ExchangeStep?) {
        let use = AccountPlan.pick(virt: false, old: true, oldIsOwner: false, server: server)
        let step = AccountPlan.afterProbe(using: use, oldIsOwner: false, hasVirt: false, hasOld: true, server: server, busy: busy)
        guard step == .exchange else { return (use, step, nil) }
        return (use, step, AccountPlan.afterExchange(status: exchange.0, body: body(exchange.1), busy: busy))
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
                        case "200": XCTAssertEqual(r.after, .keep(FriendSession(token: virtToken, name: "Sam", expires: 1_800_000_000_000)), label)
                        case "401": XCTAssertEqual(r.after, .signInAgain, "\(label): Sign in with Apple, once")
                        default: XCTAssertEqual(r.after, .later, "\(label): the old session and path, and again next launch")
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
        let x = { (s: Int, b: String, busy: Bool) in AccountPlan.afterExchange(status: s, body: Data(b.utf8), busy: busy) }
        XCTAssertEqual(x(401, #"{"code":"session"}"#, true), .later, "a workout that started meanwhile: never taken out of it")
        XCTAssertEqual(x(401, "", false), .signInAgain, "a plain 401")
        XCTAssertEqual(x(401, #"{"code":"apple"}"#, false), .later, "only the server's own sign-in-again")
        XCTAssertEqual(x(429, "", false), .later)
        XCTAssertEqual(x(400, #"{"code":"exchange"}"#, false), .later)
        XCTAssertEqual(x(404, "", false), .later)
        XCTAssertEqual(x(500, "", false), .later)
        XCTAssertEqual(x(200, #"{"ok":true,"token":"\#(oldToken)"}"#, false), .later, "a session that isn't a Virt one is never kept")
        XCTAssertEqual(x(200, "{}", false), .later)
    }

    func testAVirtSessionAtLaunch() {
        let s = AccountPlan.afterProbe
        // using, oldIsOwner, hasVirt, hasOld, server, busy
        XCTAssertEqual(s(.virt, false, true, true, .virt, false), .check, "Virt's own `me`: only a 401 there signs out")
        XCTAssertEqual(s(.virt, false, true, false, .virt, true), .check)
        XCTAssertEqual(s(.virt, false, true, true, nil, false), .nothing, "no answer: Virt's path isn't asked")
        XCTAssertEqual(s(.virt, false, true, true, .old, false), .useOld, "a rolled-back server: the old session, now")
        XCTAssertEqual(s(.virt, false, true, true, .old, true), .nothing, "not mid-workout: from the next launch")
        XCTAssertEqual(s(.virt, false, true, false, .old, false), .nothing, "no old session: nobody is signed out")
        XCTAssertEqual(s(.old, true, false, true, .virt, false), .check, "Tyler's owner session: checked, never swapped")
        XCTAssertEqual(s(.old, false, true, true, .virt, false), .check, "a Virt session is kept already: no second swap")
        XCTAssertEqual(s(.neither, false, false, false, .virt, false), .nothing)
        // the next launch after a rolled-back server starts with the old session; once it's back, with Virt's
        XCTAssertEqual(AccountPlan.pick(virt: true, old: true, oldIsOwner: false, server: .old), .old)
        XCTAssertEqual(AccountPlan.pick(virt: true, old: true, oldIsOwner: false, server: .virt), .virt)
    }

    // MARK: - Leaving: sign out, delete, ran out, sign in again

    func testLeavingDropsBothSessions() {
        for l in [AccountPlan.Leave.signOut, .deleted, .ranOut, .signInAgain] {
            XCTAssertEqual(Set(l.forgets), [SessionItems.virtService, SessionItems.oldService], "\(l): both items go")
        }
        XCTAssertTrue(AccountPlan.Leave.signOut.signsOutOnServer)
        XCTAssertTrue(AccountPlan.Leave.deleted.signsOutOnServer, "the old session of an account the delete kept ends too")
        XCTAssertFalse(AccountPlan.Leave.ranOut.signsOutOnServer)
        XCTAssertFalse(AccountPlan.Leave.signInAgain.signsOutOnServer)
        XCTAssertTrue(AccountPlan.Leave.signInAgain.keepsPageData, "the same person: a workout the page hasn't sent stays")
        for l in [AccountPlan.Leave.signOut, .deleted, .ranOut] { XCTAssertFalse(l.keepsPageData, "\(l)") }
        XCTAssertNil(AccountPlan.Leave.signOut.note)
        XCTAssertEqual(AccountPlan.Leave.deleted.note, "Your Virt account and everything in it are deleted.")
        XCTAssertEqual(AccountPlan.Leave.ranOut.note, "Your sign-in ran out. Sign in again.")
        XCTAssertEqual(AccountPlan.Leave.signInAgain.note, "Sign in with Apple again to keep going.")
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
        for a in [DeleteAnswer.notDeleted, .notFinished, .noAnswer, .signInInvalid, .cancelled, .notHere] {
            XCTAssertFalse(a.message.contains("are deleted"), "\(a) never says it's deleted")
            XCTAssertNotEqual(a.message, DeleteAnswer.deleted.message)
        }
        XCTAssertTrue(DeleteAnswer.notDeleted.message.hasPrefix("Your account wasn't deleted"), "a 503 says it wasn't deleted")
        XCTAssertTrue(DeleteAnswer.notDeleted.message.contains("Try again"))
        XCTAssertTrue(DeleteAnswer.notDeleted.canRetry, "and offers to try again")
        XCTAssertTrue(DeleteAnswer.notFinished.canRetry)
        XCTAssertTrue(DeleteAnswer.noAnswer.canRetry)
        for a in [DeleteAnswer.deleted, .signInInvalid, .cancelled, .notHere] { XCTAssertFalse(a.canRetry, "\(a)") }
    }

    // MARK: - The move off the old address

    func testTheMoveOffTheOldAddress() {
        let s = HostMove.step
        // done, hasSession, guest, online, busy
        XCTAssertEqual(s(false, true, false, true, false), .run)
        XCTAssertEqual(s(true, true, false, true, false), .go, "once")
        XCTAssertEqual(s(false, false, false, true, false), .go, "no session: nothing to send with, and not marked done")
        XCTAssertEqual(s(false, true, true, true, false), .go, "never for a guest")
        XCTAssertEqual(s(false, true, false, false, false), .later, "no signal: a later launch")
        XCTAssertEqual(s(false, true, false, true, true), .later, "never with a workout or walk going")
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
        for k in [HostMove.doneKey, HostMove.triesKey] {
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
        XCTAssertTrue(keepSwapped.contains("virt.save(s)"))
        XCTAssertFalse(keepSwapped.contains("old."), "the old item isn't touched by a swap")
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
        let answers: [DeleteAnswer] = [.deleted, .notDeleted, .notFinished, .noAnswer, .signInInvalid, .cancelled, .notHere]
        let leaves: [AccountPlan.Leave] = [.signOut, .deleted, .ranOut, .signInAgain]
        var words: [String] = answers.map { $0.message }
        words.append(contentsOf: leaves.compactMap { $0.note })
        for w in words { XCTAssertFalse(w.lowercased().contains("time2play"), w) }
    }
}
