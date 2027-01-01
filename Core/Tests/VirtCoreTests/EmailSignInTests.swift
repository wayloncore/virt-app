import XCTest
@testable import VirtCore

/// Sign in or sign up with email (Dec 31, 2026; docs/email-signin-2026-12.md): the requests and answers, what counts
/// as an address, the code screen's rules, and when the first screen offers email at all.
final class EmailSignInTests: XCTestCase {
    let virtToken = "Vacct" + String(repeating: "0a", count: 32)
    let oldToken = String(repeating: "f0", count: 32)
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func body(_ s: String) -> Data { Data(s.utf8) }
    func json(_ d: Data) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any]) }

    func signedIn(new: Bool, id: Bool = true) -> String {
        let account = id ? #"{"id":"a_0123456789abcdef01234567","name":"Sam","created":1}"# : #"{"name":"Sam"}"#
        return #"{"ok":true,"account":\#(account),"token":"\#(virtToken)","expires":1800000000000,"new":\#(new)}"#
    }

    // MARK: - The paths and bodies

    func testThePathsAreOnVirtsOwnAccounts() {
        XCTAssertEqual(EmailSignIn.startURL.absoluteString, "https://app.virtstrength.com/live/train/account/email/start")
        XCTAssertEqual(EmailSignIn.verifyURL.absoluteString, "https://app.virtstrength.com/live/train/account/email/verify")
    }

    func testTheBodiesCarryOnlyWhatTheContractNames() throws {
        XCTAssertEqual(String(data: EmailSignIn.startBody(email: "sam@example.com"), encoding: .utf8), #"{"email":"sam@example.com"}"#)
        let plain = try json(EmailSignIn.verifyBody(email: "sam@example.com", code: "123456"))
        XCTAssertEqual(Set(plain.keys), ["email", "code"], "no name or age until the server asks for a profile")
        XCTAssertEqual(plain["code"] as? String, "123456", "the code is a string: a leading zero stays")
        let p = try XCTUnwrap(EmailSignIn.Profile(name: "  Sam  ", age13: true))
        let full = try json(EmailSignIn.verifyBody(email: "sam@example.com", code: "012345", profile: p))
        XCTAssertEqual(Set(full.keys), ["email", "code", "name", "age13"])
        XCTAssertEqual(full["name"] as? String, "Sam")
        XCTAssertEqual(full["age13"] as? Bool, true)
        XCTAssertEqual(full["code"] as? String, "012345")
    }

    func testAProfileNeedsANameAndThePersonsOwnThirteen() {
        XCTAssertNil(EmailSignIn.Profile(name: "Sam", age13: false), "never sent without the person's own yes")
        XCTAssertNil(EmailSignIn.Profile(name: "S", age13: true), "two characters at least, as the Apple path")
        XCTAssertNil(EmailSignIn.Profile(name: "   ", age13: true))
        XCTAssertEqual(EmailSignIn.Profile(name: String(repeating: "a", count: 40), age13: true)?.name.count, 24)
    }

    // MARK: - What counts as an address

    func testAnAddressIsCheckedBeforeItCostsARoundTrip() {
        for ok in ["sam@example.com", "  sam@example.com \n", "Sam.Lee+virt@mail.example.co.uk", "a@b.io", "a@b.c", "o'neil@example.org",
                   "x_y-z@sub-domain.example.dev", "1234@example.com", "sam@exämple.com", "sam@example.c0m", "sam,lee@example.com"] {
            XCTAssertNotNil(EmailSignIn.cleanEmail(ok), "\(ok): the server's rule takes it, so Virt sends it")
        }
        XCTAssertEqual(EmailSignIn.cleanEmail("  Sam@Example.com "), "Sam@Example.com", "trimmed, otherwise as typed (the server lowercases)")
        for bad in ["", "sam", "sam@", "@example.com", "sam@example", "sam@@example.com", "sam@exa mple.com", "sa m@example.com",
                    "sam@.example.com", "sam@example..com", "sam@example.com.", "sam@example.com\u{0}", "sam\t@example.com",
                    "sam@exam\u{A0}ple.com", "sam@example.com@example.com", "@b.c"] {
            XCTAssertNil(EmailSignIn.cleanEmail(bad), bad)
        }
        XCTAssertNotNil(EmailSignIn.cleanEmail(String(repeating: "a", count: 242) + "@example.com"), "254 characters")
        XCTAssertNil(EmailSignIn.cleanEmail(String(repeating: "a", count: 243) + "@example.com"), "over 254")
    }

    func testACodeIsSixDigits() {
        XCTAssertTrue(EmailSignIn.codeOk("012345"))
        for bad in ["", "12345", "1234567", "12345a", "12 345", "１２３４５６"] { XCTAssertFalse(EmailSignIn.codeOk(bad), bad) }
    }

    // MARK: - start's answers

    func testWhatStartAnswers() {
        XCTAssertEqual(EmailSignIn.startAnswer(status: 200, body: body(#"{"ok":true}"#)), .sent)
        XCTAssertEqual(EmailSignIn.startAnswer(status: 200, body: body("<html>")), .failed, "a 200 that isn't the server's own isn't a code sent")
        XCTAssertEqual(EmailSignIn.startAnswer(status: 400, body: body(#"{"error":"email"}"#)), .badEmail)
        XCTAssertEqual(EmailSignIn.startAnswer(status: 429, body: body(#"{"error":"slow","retryAfter":40}"#)), .slow(seconds: 40))
        XCTAssertEqual(EmailSignIn.startAnswer(status: 429, body: body(#"{"error":"slow","retryAfter":12.2}"#)), .slow(seconds: 13))
        XCTAssertEqual(EmailSignIn.startAnswer(status: 429, body: body(#"{"error":"slow"}"#)), .slow(seconds: 60))
        XCTAssertEqual(EmailSignIn.startAnswer(status: 429, body: body(#"{"error":"slow","retryAfter":-5}"#)), .slow(seconds: 1))
        XCTAssertEqual(EmailSignIn.startAnswer(status: 429, body: body(#"{"error":"slow","retryAfter":999999}"#)), .slow(seconds: 3_600))
        XCTAssertEqual(EmailSignIn.startAnswer(status: 404, body: Data()), .notOffered)
        XCTAssertEqual(EmailSignIn.startAnswer(status: 0, body: Data()), .noConnection)
        XCTAssertEqual(EmailSignIn.startAnswer(status: 503, body: body(#"{"ok":false,"error":"retry"}"#)), .failed)
        XCTAssertEqual(EmailSignIn.startAnswer(status: 400, body: body(#"{"ok":false,"error":"email","message":"That isn't an email address."}"#)), .badEmail)
        XCTAssertEqual(EmailSignIn.startAnswer(status: 302, body: Data()), .failed, "a redirect is never followed, and never a code sent")
    }

    func testWhatTheEmailScreenSays() {
        XCTAssertNil(EmailSignIn.says(.sent))
        XCTAssertNil(EmailSignIn.says(.notOffered))
        XCTAssertEqual(EmailSignIn.says(.slow(seconds: 40)), "Too many codes asked for. Try again in 40 seconds.")
        XCTAssertEqual(EmailSignIn.says(.slow(seconds: 61)), "Too many codes asked for. Try again in 2 minutes.")
        XCTAssertEqual(EmailSignIn.says(.noConnection), "No connection. Check your signal and try again.")
        XCTAssertEqual(EmailSignIn.waitWords(1), "1 second")
        XCTAssertEqual(EmailSignIn.waitWords(60), "1 minute")
        XCTAssertEqual(EmailSignIn.waitWords(3_600), "60 minutes")
    }

    // MARK: - verify's answers

    func testAnAccountThatIsThereSignsInWithAVirtSession() throws {
        guard case .signedIn(let s, let new) = EmailSignIn.verifyAnswer(status: 200, body: body(signedIn(new: false)), email: "sam@example.com") else {
            return XCTFail("signed in")
        }
        XCTAssertFalse(new)
        XCTAssertEqual(s.token, virtToken)
        XCTAssertTrue(s.isVirt, "a Virt session like any other: the same Keychain item and hand-over")
        XCTAssertEqual(s.name, "Sam")
        XCTAssertEqual(s.expires, 1_800_000_000_000)
        XCTAssertEqual(s.via, "email")
        XCTAssertTrue(s.isEmail)
        XCTAssertEqual(s.accountMark, RouteOwner.idMark("a_0123456789abcdef01234567", path: "virt"), "the server's own account id, as with Apple")
        XCTAssertNotNil(FriendSignIn.handoverScript(token: s.token), "handed to the page exactly as an Apple session is")
    }

    func testANewAccount() {
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 200, body: body(#"{"needs":"profile"}"#), email: "new@example.com"), .needsProfile)
        guard case .signedIn(_, let new) = EmailSignIn.verifyAnswer(status: 200, body: body(signedIn(new: true)), email: "new@example.com") else {
            return XCTFail("signed in")
        }
        XCTAssertTrue(new)
        // `new` left out reads as an account that was there
        let plain = #"{"ok":true,"account":{"name":"Sam"},"token":"\#(virtToken)"}"#
        guard case .signedIn(_, let n2) = EmailSignIn.verifyAnswer(status: 200, body: body(plain), email: "sam@example.com") else { return XCTFail("signed in") }
        XCTAssertFalse(n2)
    }

    func testWithNoAccountIdTheMarkComesFromTheAddress() {
        guard case .signedIn(let a, _) = EmailSignIn.verifyAnswer(status: 200, body: body(signedIn(new: false, id: false)), email: " Sam@Example.com ") else {
            return XCTFail("signed in")
        }
        guard case .signedIn(let b, _) = EmailSignIn.verifyAnswer(status: 200, body: body(signedIn(new: false, id: false)), email: "sam@example.com") else {
            return XCTFail("signed in")
        }
        XCTAssertEqual(a.accountMark, RouteOwner.emailMark("sam@example.com"))
        XCTAssertEqual(a.accountMark, b.accountMark, "the same address is the same mark, however it was typed")
        XCTAssertTrue(RouteOwner.isMark(try! XCTUnwrap(a.accountMark)))
        XCTAssertFalse(a.accountMark!.contains("sam"), "a salted hash, never the address")
        XCTAssertNotEqual(RouteOwner.emailMark("sam@example.com"), RouteOwner.emailMark("pat@example.com"))
        XCTAssertNil(RouteOwner.emailMark("  "))
        // what Virt keeps for the account on this phone stays under one mark: never a session's own line
        XCTAssertEqual(RouteOwner.mark(of: a), a.accountMark)
    }

    func testOnlyAVirtSessionIsEverKept() {
        let notVirt = #"{"ok":true,"account":{"name":"Sam"},"token":"\#(oldToken)","expires":1,"new":false}"#
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 200, body: body(notVirt), email: "sam@example.com"), .failed)
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 200, body: body(#"{"ok":true}"#), email: "sam@example.com"), .failed)
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 200, body: body("<html>"), email: "sam@example.com"), .failed)
    }

    func testWhatVerifyRefuses() {
        let e = "sam@example.com"
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 401, body: body(#"{"error":"code"}"#), email: e), .wrongCode)
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 401, body: Data(), email: e), .wrongCode)
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 429, body: body(#"{"error":"slow","retryAfter":300}"#), email: e), .tooMany(seconds: 300))
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 429, body: Data(), email: e), .tooMany(seconds: nil))
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 429, body: body(#"{"ok":false,"error":"tries"}"#), email: e), .tooMany(seconds: nil),
                       "the fifth wrong try: that code is dead, and only a new one will do")
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 429, body: body(#"{"ok":false,"error":"tries","retryAfter":30}"#), email: e), .tooMany(seconds: nil))
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 503, body: body(#"{"ok":false,"error":"retry"}"#), email: e), .failed, "nothing changed: the code is still good")
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 400, body: body(#"{"ok":false,"error":"name","message":"Pick a name."}"#), email: e), .badName)
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 404, body: Data(), email: e), .notOffered)
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 0, body: Data(), email: e), .noConnection)
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 400, body: body(#"{"error":"email"}"#), email: e), .badEmail)
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 400, body: body(#"{"error":"name"}"#), email: e), .badName)
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 400, body: body(#"{"ok":false,"error":"Pick a name of at least two characters.","code":"name"}"#), email: e), .badName,
                       "the Apple path's shape, if the server answers that way")
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 403, body: body(#"{"ok":false,"error":"Accounts are for 13 and up.","code":"age"}"#), email: e), .tooYoung)
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 400, body: body(#"{"error":"age13"}"#), email: e), .tooYoung)
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 503, body: Data(), email: e), .failed, "an outage is a retry, never a wrong code")
        XCTAssertEqual(EmailSignIn.verifyAnswer(status: 302, body: Data(), email: e), .failed)
    }

    // MARK: - The code screen

    func testTypingKeepsOnlySixDigits() {
        XCTAssertEqual(EmailCode.digits(in: "123 456"), "123456")
        XCTAssertEqual(EmailCode.digits(in: "Your Virt code is 012345."), "012345")
        XCTAssertEqual(EmailCode.digits(in: "1234567890"), "123456")
        XCTAssertEqual(EmailCode.digits(in: "abc"), "")
        XCTAssertEqual(EmailCode.digits(in: "１２３"), "", "ASCII digits only")
    }

    func testTheSixthDigitSendsByItself() {
        var c = EmailCode(sentAt: t0)
        for (i, typed) in ["1", "12", "123", "1234", "12345"].enumerated() {
            XCTAssertFalse(c.typed(typed, now: t0.addingTimeInterval(Double(i))), typed)
            XCTAssertFalse(c.checking)
        }
        XCTAssertTrue(c.typed("123456", now: t0.addingTimeInterval(6)), "the sixth digit sends it")
        XCTAssertTrue(c.checking)
        XCTAssertFalse(c.typed("1234567", now: t0.addingTimeInterval(7)), "typing waits while a try is with the server")
        XCTAssertEqual(c.digits, "123456")
        XCTAssertFalse(c.tryAgain(now: t0.addingTimeInterval(7)), "one try at a time")
    }

    func testAPastedCodeSendsAtOnceAndARepeatDoesNot() {
        var c = EmailCode(sentAt: t0)
        XCTAssertTrue(c.typed("Code: 654 321", now: t0))
        c.answered(.noConnection, now: t0)
        XCTAssertFalse(c.typed("654321", now: t0), "the same digits again change nothing (the field echoing back)")
        XCTAssertEqual(c.problem, .noConnection)
        XCTAssertTrue(c.offersTryAgain)
        XCTAssertTrue(c.tryAgain(now: t0), "Try again sends the same six")
        XCTAssertNil(c.problem)
    }

    func testAWrongCodeClearsTheBoxesAndSaysSo() {
        var c = EmailCode(sentAt: t0)
        XCTAssertTrue(c.typed("111111", now: t0))
        c.answered(.wrongCode, now: t0.addingTimeInterval(1))
        XCTAssertEqual(c.digits, "")
        XCTAssertFalse(c.checking)
        XCTAssertEqual(c.problem, .wrong)
        XCTAssertEqual(c.says(now: t0), "That code isn't right. Check it and try again.")
        XCTAssertFalse(c.offersTryAgain, "nothing to send again")
        XCTAssertFalse(c.typed("2", now: t0.addingTimeInterval(2)))
        XCTAssertNil(c.problem, "typing again clears the words")
        XCTAssertTrue(c.typed("222222", now: t0.addingTimeInterval(3)))
        c.answered(.wrongCode, now: t0.addingTimeInterval(4))
        XCTAssertEqual(c.wrongTries, 2)
        XCTAssertEqual(c.says(now: t0), "Still not it. Check the newest email from Virt, or send a new code.")
    }

    func testACodeOlderThanTenMinutesRanOut() {
        var c = EmailCode(sentAt: t0)
        XCTAssertFalse(c.ranOut(now: t0.addingTimeInterval(599)))
        XCTAssertTrue(c.ranOut(now: t0.addingTimeInterval(600)))
        XCTAssertFalse(c.typed("123456", now: t0.addingTimeInterval(601)), "never sent: the server would only refuse it")
        XCTAssertFalse(c.checking)
        XCTAssertEqual(c.problem, .ranOut)
        XCTAssertEqual(c.says(now: t0.addingTimeInterval(601)), "That code ran out. Send a new one.")
        XCTAssertTrue(c.canResend(now: t0.addingTimeInterval(601)))
        c.resent(now: t0.addingTimeInterval(610))
        XCTAssertEqual(c.digits, "")
        XCTAssertNil(c.problem)
        XCTAssertTrue(c.typed("123456", now: t0.addingTimeInterval(620)), "the new code is tried")
        // a 401 that comes back just past ten minutes is said as ran out, not wrong
        var d = EmailCode(sentAt: t0)
        XCTAssertTrue(d.typed("123456", now: t0.addingTimeInterval(599)))
        d.answered(.wrongCode, now: t0.addingTimeInterval(600.5))
        XCTAssertEqual(d.problem, .ranOut)
    }

    func testTooManyTriesWaitsOrNeedsANewCode() {
        // the server named a wait: nothing is sent until it's over
        var c = EmailCode(sentAt: t0)
        XCTAssertTrue(c.typed("111111", now: t0))
        c.answered(.tooMany(seconds: 120), now: t0.addingTimeInterval(1))
        XCTAssertEqual(c.digits, "")
        XCTAssertEqual(c.says(now: t0.addingTimeInterval(1)), "Too many tries. Try again in 2 minutes.")
        XCTAssertFalse(c.typed("222222", now: t0.addingTimeInterval(60)), "not sent during the wait")
        XCTAssertEqual(c.problem, .tooMany, "and the words stay")
        XCTAssertEqual(c.says(now: t0.addingTimeInterval(100)), "Too many tries. Try again in 21 seconds.")
        XCTAssertEqual(c.says(now: t0.addingTimeInterval(122)), "Too many tries. Enter the code again, or send a new one.")
        XCTAssertTrue(c.tryAgain(now: t0.addingTimeInterval(122)), "the six typed meanwhile go once the wait is over")
        // no wait named: that code is done
        var d = EmailCode(sentAt: t0)
        XCTAssertTrue(d.typed("111111", now: t0))
        d.answered(.tooMany(seconds: nil), now: t0.addingTimeInterval(1))
        XCTAssertTrue(d.spent)
        XCTAssertEqual(d.says(now: t0.addingTimeInterval(1)), "Too many tries. Send a new code.")
        XCTAssertFalse(d.typed("222222", now: t0.addingTimeInterval(5)))
        XCTAssertFalse(d.tryAgain(now: t0.addingTimeInterval(5)))
        d.resent(now: t0.addingTimeInterval(40))
        XCTAssertFalse(d.spent)
        XCTAssertTrue(d.typed("333333", now: t0.addingTimeInterval(45)))
    }

    func testSendANewCodeAfterThirtySeconds() {
        var c = EmailCode(sentAt: t0)
        XCTAssertEqual(c.resendIn(now: t0), 30)
        XCTAssertFalse(c.canResend(now: t0))
        XCTAssertEqual(c.resendLabel(now: t0), "Send a new code in 0:30")
        XCTAssertEqual(c.resendLabel(now: t0.addingTimeInterval(5.5)), "Send a new code in 0:25")
        XCTAssertEqual(c.resendLabel(now: t0.addingTimeInterval(24)), "Send a new code in 0:06")
        XCTAssertFalse(c.canResend(now: t0.addingTimeInterval(29.5)))
        XCTAssertTrue(c.canResend(now: t0.addingTimeInterval(30)))
        XCTAssertEqual(c.resendLabel(now: t0.addingTimeInterval(30)), "Send a new code")
        XCTAssertTrue(c.typed("123456", now: t0.addingTimeInterval(31)))
        XCTAssertFalse(c.canResend(now: t0.addingTimeInterval(40)), "not while a try is with the server")
        c.answered(.wrongCode, now: t0.addingTimeInterval(41))
        c.resent(now: t0.addingTimeInterval(50))
        XCTAssertEqual(c.wrongTries, 0, "a fresh start")
        XCTAssertEqual(c.resendIn(now: t0.addingTimeInterval(50)), 30, "and the 30 seconds again")
        XCTAssertEqual(c.resendIn(now: t0.addingTimeInterval(49)), 30, "a clock that stepped back never shows more than the 30 seconds")
    }

    func testTheAnswersThatLeaveTheScreenOnlyStopTheSpinner() {
        for a: EmailSignIn.VerifyAnswer in [.needsProfile, .badName, .tooYoung, .badEmail, .notOffered] {
            var c = EmailCode(sentAt: t0)
            XCTAssertTrue(c.typed("123456", now: t0))
            c.answered(a, now: t0)
            XCTAssertFalse(c.checking)
            XCTAssertNil(c.problem)
            XCTAssertEqual(c.digits, "123456", "the code stands: a profile is verified with the same one")
        }
        var c = EmailCode(sentAt: t0)
        XCTAssertTrue(c.typed("123456", now: t0))
        c.answered(.failed, now: t0)
        XCTAssertEqual(c.says(now: t0), "Couldn't check the code just now. Try again in a moment.")
        XCTAssertTrue(c.offersTryAgain)
    }

    // MARK: - Whether the first screen offers email

    func testOnlyTheEmailPathsOwnWordsMeanOffered() {
        XCTAssertEqual(String(data: EmailOffer.askBody, encoding: .utf8), #"{"email":""}"#, "an empty address: no code is ever sent by the question")
        XCTAssertEqual(EmailOffer.read(status: 400, body: body(#"{"error":"email"}"#)), true)
        XCTAssertEqual(EmailOffer.read(status: 400, body: body(#"{"ok":false,"error":"email","message":"That isn't an email address."}"#)), true)
        XCTAssertEqual(EmailOffer.read(status: 429, body: body(#"{"error":"slow","retryAfter":30}"#)), true)
        XCTAssertEqual(EmailOffer.read(status: 200, body: body(#"{"ok":true}"#)), true)
        XCTAssertEqual(EmailOffer.read(status: 404, body: Data()), false)
        XCTAssertEqual(EmailOffer.read(status: 404, body: body(#"{"error":"email"}"#)), false)
        for (status, b) in [(0, ""), (503, ""), (500, #"{"error":"email"}"#), (400, ""), (400, #"{"ok":false,"error":"Bad request"}"#),
                            (401, #"{"code":"session"}"#), (429, ""), (200, "<html>"), (302, ""), (405, "")] {
            XCTAssertNil(EmailOffer.read(status: status, body: body(b)), "\(status) \(b): decides nothing")
        }
    }

    func testWithNothingKeptThereIsNoPillUntilTheServerSaysSo() {
        let first = EmailOffer.atLaunch(kept: nil, now: t0)
        XCTAssertFalse(first.shows)
        XCTAssertTrue(first.asks)
        // no answer (offline): still no pill, nothing kept
        let none = EmailOffer.after(answer: nil, kept: nil, now: t0)
        XCTAssertFalse(none.shows)
        XCTAssertNil(none.kept)
        // a 404: no pill, and that's kept
        let no = EmailOffer.after(answer: false, kept: nil, now: t0)
        XCTAssertFalse(no.shows)
        XCTAssertEqual(no.kept, EmailOffer(offered: false, at: t0))
        // offered
        let yes = EmailOffer.after(answer: true, kept: nil, now: t0)
        XCTAssertTrue(yes.shows)
        XCTAssertEqual(yes.kept, EmailOffer(offered: true, at: t0))
    }

    func testAnAnswerIsKeptForADay() {
        let no = EmailOffer(offered: false, at: t0)
        let soon = EmailOffer.atLaunch(kept: no, now: t0.addingTimeInterval(3_600))
        XCTAssertFalse(soon.shows)
        XCTAssertFalse(soon.asks, "a 404 isn't asked again for a day")
        let next = EmailOffer.atLaunch(kept: no, now: t0.addingTimeInterval(86_400))
        XCTAssertFalse(next.shows)
        XCTAssertTrue(next.asks, "a day on, asked again")

        let yes = EmailOffer(offered: true, at: t0)
        let again = EmailOffer.atLaunch(kept: yes, now: t0.addingTimeInterval(3_600))
        XCTAssertTrue(again.shows, "a fresh yes shows the pill at once")
        XCTAssertTrue(again.asks, "and is asked again quietly, so a switch turned off is seen")
        let stale = EmailOffer.atLaunch(kept: yes, now: t0.addingTimeInterval(86_401))
        XCTAssertFalse(stale.shows, "a day-old yes is no yes")
        XCTAssertTrue(stale.asks)
        // no answer this launch: a fresh yes stands, a stale one doesn't
        XCTAssertTrue(EmailOffer.after(answer: nil, kept: yes, now: t0.addingTimeInterval(3_600)).shows)
        XCTAssertFalse(EmailOffer.after(answer: nil, kept: yes, now: t0.addingTimeInterval(90_000)).shows)
        // the switch went off: the pill goes, and that's what's kept
        let off = EmailOffer.after(answer: false, kept: yes, now: t0.addingTimeInterval(3_600))
        XCTAssertFalse(off.shows)
        XCTAssertEqual(off.kept?.offered, false)
        // a clock set back never makes an old answer fresh
        XCTAssertFalse(EmailOffer.atLaunch(kept: yes, now: t0.addingTimeInterval(-10)).shows)
        XCTAssertEqual(EmailOffer.turnedOff(now: t0), no)
    }

    func testTheKeptAnswerIsOnlyTheAnswerAndItsTime() throws {
        let kept = EmailOffer(offered: true, at: t0)
        let j = try json(try XCTUnwrap(kept.encoded()))
        XCTAssertEqual(Set(j.keys), ["offered", "at"])
        XCTAssertEqual(EmailOffer.decode(kept.encoded()), kept)
        XCTAssertNil(EmailOffer.decode(nil))
        XCTAssertNil(EmailOffer.decode(Data("nope".utf8)))
        XCTAssertEqual(EmailOffer.key, "virt.email.offer", "a new key")
    }

    // MARK: - The session downstream

    func testTheSavedSessionStaysReadableByTheBuildBefore() throws {
        // an Apple session's saved JSON is exactly as it was: `via` is only there for an email one
        let apple = try json(try XCTUnwrap(FriendSession(token: virtToken, name: "Sam", expires: 5).encoded()))
        XCTAssertEqual(Set(apple.keys), ["token", "name", "expires"])
        guard case .signedIn(let s, _) = EmailSignIn.verifyAnswer(status: 200, body: body(signedIn(new: false)), email: "sam@example.com") else {
            return XCTFail("signed in")
        }
        let saved = try XCTUnwrap(s.encoded())
        let j = try json(saved)
        XCTAssertEqual(j["via"] as? String, "email")
        XCTAssertEqual(j["token"] as? String, virtToken, "the fields the build before reads are unchanged")
        XCTAssertEqual(j["name"] as? String, "Sam")
        XCTAssertEqual(FriendSession.decode(saved), s)
        // a session saved before this build reads back with no `via`: an Apple sign-in
        let before = try XCTUnwrap(FriendSession.decode(body(#"{"token":"\#(virtToken)","name":"Sam"}"#)))
        XCTAssertNil(before.via)
        XCTAssertFalse(before.isEmail)
    }

    func testDeleteAccountAsksAppleOnlyForAnAppleSignIn() {
        var email = FriendSession(token: virtToken, name: "Sam")
        email.via = EmailSignIn.via
        XCTAssertFalse(AccountPlan.deleteAsksApple(page: email), "no Apple sheet for someone who never used Apple")
        XCTAssertTrue(AccountPlan.deleteAsksApple(page: FriendSession(token: virtToken, name: "Sam")))
        XCTAssertTrue(AccountPlan.deleteAsksApple(page: FriendSession(token: oldToken, name: "Sam")), "every older session was made with Apple")
        // the rest of the delete rules don't look at how the session was made
        XCTAssertEqual(AccountPlan.deletePlan(hasVirt: true, hasOld: false, oldIsOwner: false, server: .virt), .virt)
        XCTAssertEqual(String(data: FriendSignIn.deleteBody(authorizationCode: nil), encoding: .utf8), "{}", "and the delete's body has no Apple code")
    }

    func testAnEmailSessionIsTheSamePersonWhenTheySignInAgain() throws {
        guard case .signedIn(let first, _) = EmailSignIn.verifyAnswer(status: 200, body: body(signedIn(new: false, id: false)), email: "sam@example.com") else {
            return XCTFail("signed in")
        }
        let kept = KeptWork(sessions: [first])
        // a later sign-in with the same address (another session) isn't "someone else", even with no account id
        let other = "Vacct" + String(repeating: "1b", count: 32)
        let again = #"{"ok":true,"account":{"name":"Sam"},"token":"\#(other)","new":false}"#
        guard case .signedIn(let second, _) = EmailSignIn.verifyAnswer(status: 200, body: body(again), email: "SAM@example.com") else {
            return XCTFail("signed in")
        }
        XCTAssertFalse(kept.isSomeoneElse(second))
        guard case .signedIn(let pat, _) = EmailSignIn.verifyAnswer(status: 200, body: body(again), email: "pat@example.com") else {
            return XCTFail("signed in")
        }
        XCTAssertTrue(kept.isSomeoneElse(pat), "another address with unsent work on the phone is asked first")
    }

    // MARK: - The app's own code (read from the source, so this runs on Linux too)

    var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func source(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }

    func testTheAppKeepsAnEmailSessionWhereAnAppleOneGoes() throws {
        let flow = try XCTUnwrap(source("App/EmailSignIn.swift"), "the app's sources aren't next to the package")
        XCTAssertTrue(flow.contains("FriendKeeper.signedIn(session)"), "the same Keychain item as Sign in with Apple")
        XCTAssertTrue(flow.contains("FriendAPI.send("), "the same headers, no redirect, that host only")
        XCTAssertFalse(flow.contains("URLSession"), "no network of its own")
        XCTAssertFalse(flow.contains("print(") || flow.contains("NSLog") || flow.contains("os_log") || flow.contains("Logger("), "nothing logged")
        XCTAssertTrue(flow.contains(".textContentType(.oneTimeCode)"))
        XCTAssertTrue(flow.contains(".textContentType(.emailAddress)"))
        XCTAssertFalse(flow.contains("SecureField") || flow.lowercased().contains("password"), "no password anywhere")
        let shell = try XCTUnwrap(source("App/ShellController.swift"))
        XCTAssertTrue(shell.contains("if AccountPlan.deleteAsksApple(page: page) {"), "Apple's sheet only for an Apple sign-in")
    }

    func testTheTestBuildNeverAsksTheRealServer() throws {
        let flow = try XCTUnwrap(source("App/EmailSignIn.swift"), "the app's sources aren't next to the package")
        XCTAssertTrue(flow.contains(#"args.contains("-uitest")"#), "-uitest: a stand-in or nothing, never the network")
        XCTAssertTrue(flow.contains(#"args.contains("-uitest-email")"#))
    }
}
