import XCTest
@testable import VirtCore

/// Adding an email to the account someone already has (Jan 1, 2027; docs/email-signin-2026-12.md, "Adding an email"):
/// the requests, every refusal of the server's contract, what Settings shows, the one card, and the website's Open app.
final class EmailLinkTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_798_800_000)
    let virtToken = "Vacct" + String(repeating: "0a", count: 32)

    func body(_ s: String) -> Data { Data(s.utf8) }

    func apple() -> FriendSession { FriendSession(token: virtToken, name: "Sam") }
    func email() -> FriendSession {
        var s = apple()
        s.via = EmailSignIn.via
        s.emailMasked = "s••••@example.com"
        return s
    }

    // MARK: - The calls

    func testThePathsAreVirtsOwn() {
        XCTAssertEqual(EmailLink.startURL.absoluteString, "https://app.virtstrength.com/live/train/account/email/link/start")
        XCTAssertEqual(EmailLink.verifyURL.absoluteString, "https://app.virtstrength.com/live/train/account/email/link/verify")
    }

    func testOnlyAVirtSessionAddsAnEmail() {
        XCTAssertTrue(EmailLink.canLink(apple()))
        XCTAssertFalse(EmailLink.canLink(nil))
        XCTAssertFalse(EmailLink.canLink(FriendSession(token: "uitestfriendsession0123456789", name: "Sam")), "an old-path session is swapped first")
        XCTAssertFalse(EmailLink.canLink(FriendSession(token: virtToken, name: "Tyler", owner: true)), "never the owner session")
    }

    func testStartAnswers() {
        XCTAssertEqual(EmailLink.startAnswer(status: 200, body: body(#"{"ok":true}"#)), .sent)
        XCTAssertEqual(EmailLink.startAnswer(status: 200, body: body("<html>")), .failed)
        XCTAssertEqual(EmailLink.startAnswer(status: 400, body: body(#"{"ok":false,"error":"email"}"#)), .badEmail)
        XCTAssertEqual(EmailLink.startAnswer(status: 429, body: body(#"{"error":"slow","retryAfter":24}"#)), .slow(seconds: 24))
        XCTAssertEqual(EmailLink.startAnswer(status: 409, body: body(#"{"ok":false,"error":"has"}"#)), .has)
        XCTAssertEqual(EmailLink.startAnswer(status: 409, body: body("{}")), .failed)
        XCTAssertEqual(EmailLink.startAnswer(status: 401, body: body(#"{"ok":false,"error":"session","code":"session"}"#)), .signInAgain)
        XCTAssertEqual(EmailLink.startAnswer(status: 401, body: body("")), .failed, "a 401 that doesn't say so signs nobody out")
        XCTAssertEqual(EmailLink.startAnswer(status: 404, body: body("")), .notOffered)
        XCTAssertEqual(EmailLink.startAnswer(status: 503, body: body(#"{"error":"retry"}"#)), .failed)
        XCTAssertEqual(EmailLink.startAnswer(status: 0, body: Data()), .noConnection)
    }

    func testVerifyAnswers() {
        func read(_ status: Int, _ s: String) -> EmailLink.VerifyAnswer { EmailLink.verifyAnswer(status: status, body: body(s), email: "Tyler@Example.com") }
        XCTAssertEqual(read(200, #"{"ok":true,"email":"tyler@example.com"}"#), .added(masked: "t••••@example.com"))
        XCTAssertEqual(read(200, #"{"ok":true}"#), .added(masked: "t••••@example.com"), "the address the code went to, when the server didn't say")
        XCTAssertEqual(read(200, "<html>"), .failed, "only the server's ok is an email added")
        XCTAssertEqual(read(401, #"{"error":"code"}"#), .wrongCode)
        XCTAssertEqual(read(401, #"{"error":"session","code":"session"}"#), .signInAgain)
        XCTAssertEqual(read(401, ""), .failed)
        XCTAssertEqual(read(429, #"{"error":"tries"}"#), .tooMany(seconds: nil))
        XCTAssertEqual(read(429, #"{"error":"slow","retryAfter":30}"#), .tooMany(seconds: 30))
        XCTAssertEqual(read(409, #"{"error":"has"}"#), .has)
        XCTAssertEqual(read(409, #"{"error":"taken"}"#), .taken)
        XCTAssertEqual(read(409, "{}"), .failed)
        XCTAssertEqual(read(400, #"{"error":"email"}"#), .badEmail)
        XCTAssertEqual(read(404, ""), .notOffered)
        XCTAssertEqual(read(503, #"{"error":"retry"}"#), .failed)
        XCTAssertEqual(read(0, ""), .noConnection)
    }

    // MARK: - What a person reads

    func testRefusalsSayNothingWasChanged() {
        XCTAssertEqual(EmailLink.refusal(EmailLink.StartAnswer.has), .has)
        XCTAssertEqual(EmailLink.refusal(EmailLink.StartAnswer.notOffered), .notOffered)
        XCTAssertNil(EmailLink.refusal(EmailLink.StartAnswer.failed))
        XCTAssertEqual(EmailLink.refusal(EmailLink.VerifyAnswer.taken), .taken)
        XCTAssertEqual(EmailLink.refusal(EmailLink.VerifyAnswer.has), .has)
        XCTAssertNil(EmailLink.refusal(EmailLink.VerifyAnswer.wrongCode))
        for r in [EmailLink.Refusal.has, .taken, .notOffered] { XCTAssertTrue(r.words.contains("Nothing was changed"), r.title) }
        XCTAssertTrue(EmailLink.Refusal.taken.words.contains("another Virt account that has training"))
        XCTAssertTrue(EmailLink.Refusal.taken.words.contains("never merges two accounts"))
        XCTAssertTrue(EmailLink.Refusal.taken.pointsToSupport)
        XCTAssertEqual(EmailLink.supportURL.absoluteString, "https://virtstrength.com/support")
        XCTAssertEqual(EmailLink.addedTitle + " " + EmailLink.addedWords, "Email added. You can now sign in with either.")
        XCTAssertNil(EmailLink.says(.sent))
        XCTAssertNil(EmailLink.says(.has), "its own screen")
        XCTAssertEqual(EmailLink.says(.slow(seconds: 40)), "Too many codes asked for. Try again in 40 seconds.")
        XCTAssertEqual(EmailLink.says(.noConnection), EmailSignIn.says(.noConnection))
        XCTAssertNotNil(EmailLink.says(.failed))
        XCTAssertNotNil(EmailLink.says(.signInAgain))
    }

    func testAnAddressIsShownMasked() {
        XCTAssertEqual(EmailLink.masked("tyler@example.com"), "t••••@example.com")
        XCTAssertEqual(EmailLink.masked(" Ty@Example.com "), "t••••@example.com", "lowercased as the server keeps it, and never how long it is")
        XCTAssertEqual(EmailLink.masked("t@example.com"), "••••@example.com", "a one-letter name isn't shown whole")
        XCTAssertNil(EmailLink.masked("nope"))
        XCTAssertNil(EmailLink.masked(""))
    }

    /// The code screen follows the sign-in's own rules.
    func testTheCodeScreenTakesALinksAnswers() {
        func tried(_ a: EmailLink.VerifyAnswer) -> EmailCode {
            var c = EmailCode(sentAt: t0)
            XCTAssertTrue(c.typed("123456", now: t0))
            c.linkAnswered(a, now: t0)
            XCTAssertFalse(c.checking)
            return c
        }
        XCTAssertEqual(tried(.wrongCode).problem, .wrong)
        XCTAssertEqual(tried(.wrongCode).digits, "")
        XCTAssertTrue(tried(.tooMany(seconds: nil)).spent)
        XCTAssertTrue(tried(.tooMany(seconds: 30)).waiting(now: t0))
        XCTAssertTrue(tried(.noConnection).offersTryAgain)
        XCTAssertTrue(tried(.failed).offersTryAgain)
        for a: EmailLink.VerifyAnswer in [.added(masked: "x"), .has, .taken, .badEmail, .signInAgain, .notOffered] { XCTAssertNil(tried(a).problem) }
    }

    // MARK: - What's kept

    func testTheSavedSessionStaysReadable() throws {
        let linked = apple().withEmail(masked: "s••••@example.com")
        XCTAssertTrue(linked.hasEmail)
        XCTAssertFalse(linked.isEmail, "still an Apple sign-in: Delete account still asks Apple")
        XCTAssertTrue(AccountPlan.deleteAsksApple(page: linked))
        let data = try XCTUnwrap(linked.encoded())
        let j = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(j.keys), ["token", "name", "emailLinked", "emailMasked"], "added fields only; the build before skips them")
        XCTAssertEqual(FriendSession.decode(data), linked)
        let plain = try XCTUnwrap(try JSONSerialization.jsonObject(with: try XCTUnwrap(apple().encoded())) as? [String: Any])
        XCTAssertEqual(Set(plain.keys), ["token", "name"], "nothing added until there's an email")
        // learned only that there is one: an earlier mask stays
        XCTAssertEqual(linked.withEmail(masked: nil).emailMasked, "s••••@example.com")
        XCTAssertNil(apple().withEmail(masked: nil).emailMasked)
        // signing in by email keeps the mask, never the address
        let answer = #"{"ok":true,"account":{"id":"a1","name":"Sam"},"token":"\#(virtToken)","new":false}"#
        guard case .signedIn(let s, _) = EmailSignIn.verifyAnswer(status: 200, body: body(answer), email: "sam@example.com") else { return XCTFail("signed in") }
        XCTAssertEqual(s.emailMasked, "s••••@example.com")
        XCTAssertFalse(String(data: try XCTUnwrap(s.encoded()), encoding: .utf8)?.contains("sam@example.com") ?? true)
    }

    // MARK: - Settings

    func testSignInMethods() {
        XCTAssertNil(SignInMethods.of(apple(), emailOffered: false), "email not offered: settings as before")
        XCTAssertNil(SignInMethods.of(nil, emailOffered: true))
        XCTAssertNil(SignInMethods.of(FriendSession(token: virtToken, name: "Tyler", owner: true), emailOffered: true))
        XCTAssertEqual(SignInMethods.of(apple(), emailOffered: true), SignInMethods(apple: true, email: nil, canAdd: true))
        XCTAssertEqual(SignInMethods.of(apple().withEmail(masked: "s••••@example.com"), emailOffered: true),
                       SignInMethods(apple: true, email: "s••••@example.com", canAdd: false))
        XCTAssertEqual(SignInMethods.of(apple().withEmail(masked: nil), emailOffered: true), SignInMethods(apple: true, email: "Added", canAdd: false))
        XCTAssertEqual(SignInMethods.of(email(), emailOffered: true), SignInMethods(apple: false, email: "s••••@example.com", canAdd: false),
                       "Apple isn't claimed for an account signed in to by email")
    }

    /// `account/me`'s `methods`, word for word as the website's contract has it. Absent or odd is "not known", never "none".
    func testTheServersMethods() {
        func read(_ s: String) -> EmailLink.Methods? { EmailLink.methods(in: body(s)) }
        XCTAssertEqual(read(#"{"ok":true,"account":{"id":"a_1","name":"Sam"},"methods":{"apple":true,"email":"t••••@example.com"}}"#),
                       .init(apple: true, hasEmail: true, email: "t••••@example.com"))
        XCTAssertEqual(read(#"{"ok":true,"methods":{"apple":true,"email":null}}"#), .init(apple: true, hasEmail: false, email: nil))
        XCTAssertEqual(read(#"{"ok":true,"methods":{"apple":false,"email":"••••@example.com"}}"#), .init(apple: false, hasEmail: true, email: "••••@example.com"))
        XCTAssertEqual(read(#"{"methods":{"apple":false,"email":"tyler@example.com"}}"#)?.email, "t••••@example.com", "a whole address is never kept")
        for s in ["", "<html>", #"{"ok":true,"account":{"id":"a_1"}}"#, #"{"methods":null}"#, #"{"methods":{}}"#, #"{"methods":{"apple":true}}"#,
                  #"{"methods":{"email":null}}"#, #"{"methods":{"apple":"yes","email":null}}"#, #"{"methods":{"apple":true,"email":7}}"#,
                  #"{"methods":{"apple":true,"email":""}}"#, #"{"methods":["apple"]}"#] { XCTAssertNil(read(s), s) }
    }

    func testSettingsGoesByTheServersWordWhenItHasOne() throws {
        func shown(_ s: FriendSession) -> SignInMethods? { SignInMethods.of(s, emailOffered: true) }
        let both = EmailLink.Methods(apple: true, hasEmail: true, email: "s••••@example.com")
        let all = SignInMethods(apple: true, email: "s••••@example.com", canAdd: false)
        XCTAssertEqual(shown(apple().withMethods(both)), all, "an email added on the website")
        XCTAssertEqual(shown(email().withMethods(both)), all, "signed in by email: Apple is on the account too")
        XCTAssertEqual(shown(email().withMethods(.init(apple: false, hasEmail: true, email: "s••••@example.com"))),
                       SignInMethods(apple: false, email: "s••••@example.com", canAdd: false))
        // signed out and in again with Apple: a new session that knows nothing, until `me` says so
        XCTAssertEqual(shown(apple())?.canAdd, true)
        // the server's "none" replaces what was learned; "not known" changes nothing
        let learned = apple().withEmail(masked: "s••••@example.com")
        XCTAssertEqual(shown(learned.withMethods(.init(apple: true, hasEmail: false, email: nil))), SignInMethods(apple: true, email: nil, canAdd: true))
        XCTAssertEqual(learned.withMethods(nil), learned)
        // an email added here after the server said there was none
        let none = apple().withMethods(.init(apple: true, hasEmail: false, email: nil))
        XCTAssertEqual(shown(none.withEmail(masked: "s••••@example.com")), all)
        XCTAssertEqual(shown(apple().withMethods(.init(apple: true, hasEmail: true, email: nil)))?.email, "Added")
        // how the session was made is still its own: Delete account asks Apple only for one made with Apple
        XCTAssertFalse(AccountPlan.deleteAsksApple(page: email().withMethods(both)))
        XCTAssertTrue(AccountPlan.deleteAsksApple(page: apple().withMethods(both)))
        // only a Virt session, never the owner's
        let owner = FriendSession(token: virtToken, name: "Tyler", owner: true)
        XCTAssertEqual(owner.withMethods(both), owner)
        let old = FriendSession(token: "uitestfriendsession0123456789", name: "Sam")
        XCTAssertEqual(old.withMethods(both), old)
        // saved: added optional fields only, and read back
        let s = apple().withMethods(both)
        let data = try XCTUnwrap(s.encoded())
        let j = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(j.keys), ["token", "name", "appleLinked", "emailLinked", "emailMasked"])
        XCTAssertEqual(FriendSession.decode(data), s)
        XCTAssertFalse(EmailNudge.shows(methods: shown(s), done: false, busy: false), "no card for an account that has one")
    }

    func testTheCardShowsOnceAndNeverDuringAWorkout() {
        let m = SignInMethods.of(apple(), emailOffered: true)
        XCTAssertTrue(EmailNudge.shows(methods: m, done: false, busy: false))
        XCTAssertFalse(EmailNudge.shows(methods: m, done: true, busy: false), "dismissed, or an email was added here")
        XCTAssertFalse(EmailNudge.shows(methods: m, done: false, busy: true), "a workout or a walk is going")
        XCTAssertFalse(EmailNudge.shows(methods: nil, done: false, busy: false), "not offered")
        XCTAssertFalse(EmailNudge.shows(methods: SignInMethods.of(email(), emailOffered: true), done: false, busy: false))
        XCTAssertFalse(EmailNudge.shows(methods: SignInMethods.of(apple().withEmail(masked: nil), emailOffered: true), done: false, busy: false))
        XCTAssertEqual(EmailNudge.key, "virt.email.nudge.done", "a new key")
    }

    // MARK: - The website's Open app

    func testOpenLinks() {
        func open(_ s: String) -> Bool { OpenLink.matches(URL(string: s)) }
        for s in ["https://virtstrength.com/open", "https://app.virtstrength.com/open", "HTTPS://VirtStrength.com/open", "https://virtstrength.com/open/",
                  "https://virtstrength.com/open/training", "https://virtstrength.com/open?from=account#top"] { XCTAssertTrue(open(s), s) }
        for s in ["http://virtstrength.com/open", "virt://open", "https://www.virtstrength.com/open", "https://virtstrength.com.evil.com/open",
                  "https://evil.com/open", "https://virtstrength.com:8443/open", "https://sam@virtstrength.com/open", "https://a:b@virtstrength.com/open",
                  "https://virtstrength.com/opener", "https://virtstrength.com/Open", "https://virtstrength.com/%6Fpen", "https://virtstrength.com//open",
                  "https://virtstrength.com/f/open", "https://virtstrength.com/", "https://virtstrength.com"] { XCTAssertFalse(open(s), s) }
        XCTAssertFalse(OpenLink.matches(nil))
        // never a friend's link, so it can never be held or handed to the page
        XCTAssertNil(FriendLink.path(from: URL(string: "https://virtstrength.com/open?s=abcd")!))
        XCTAssertFalse(PageLink.isPath("/open"))
        XCTAssertFalse(OpenLink.matches(URL(string: "https://virtstrength.com/f/Ab12-cd")))
    }

    // MARK: - The app's own code (read from the source)

    func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func testTheAppsSide() throws {
        let main = try source("App/AppMain.swift")
        XCTAssertTrue(main.contains("if Self.isOpenLink(userActivity) {"), "a warm launch")
        XCTAssertTrue(main.contains("options.userActivities.contains { Self.isOpenLink($0) }"), "a cold launch")
        XCTAssertTrue(main.contains("EmailNudge.key"), "the test build's reset")
        let shell = try source("App/ShellController.swift")
        let start = try XCTUnwrap(shell.range(of: "func openedFromWebsite() {"))
        let end = try XCTUnwrap(shell.range(of: "\n    }\n", range: start.upperBound..<shell.endIndex))
        let opened = shell[start.lowerBound..<end.lowerBound]
        XCTAssertFalse(opened.contains("LinkInbox") || opened.contains("evaluateJavaScript"), "nothing is held or handed to the page")
        let gone = try XCTUnwrap(shell.range(of: "private func linkSignInGone("))
        XCTAssertTrue(shell[gone.lowerBound...].prefix(1_200).contains("signInRanOut(.ranOut)"), "unsent work is kept")
        // the server's word on the methods: at launch with the account's mark, and as the settings sheet opens
        XCTAssertTrue(shell.contains("RouteOwner.marked(s, answer: body).withMethods(EmailLink.methods(in: body))"))
        XCTAssertTrue(shell.contains("s.withMethods(EmailLink.methods(in: body))"))
        // the card is only in the settings sheet
        for f in ["App/ShellController.swift", "App/Account.swift"] { XCTAssertFalse(try source(f).contains("EmailNudge.shows("), f) }
        XCTAssertTrue(try source("App/SettingsView.swift").contains("EmailNudge.shows(methods: methods, done: nudgeDone, busy: account.busy)"))
    }
}
