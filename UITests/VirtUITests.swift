import XCTest

/// Virt in the iPhone simulator: the intro (the cream V, a still since Dec 2026) playing straight into Training with no
/// lock (Nov 28: nothing asks for Face ID or the passcode), the app switcher's cover, the offline screen and Retry, and
/// the bridge end to end with stand-in pages (the test build's studio door, or the friends' door with a made-up
/// session): a rest's zero, the screen kept on, the Live Activity, and a lock-screen button reaching the page.
final class VirtUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// Opens Virt and, unless `waitForIntro` is false, waits for the intro (the V fades in, then out to black) to
    /// play into the app by itself: there's nothing to answer on the way, since Virt has no lock (Nov 28).
    /// `args` adds the test build's door: `-uitest-door-none` (the first screen) or `-uitest-door-friend`; Tyler's
    /// otherwise. `reset: false` opens Virt again as the last test left it (no `-uitest-reset`).
    func launch(env: [String: String] = [:], waitForIntro: Bool = true, args: [String] = [], reset: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"] + (reset ? ["-uitest-reset"] : []) + args
        app.launchEnvironment = env
        app.launch()
        if waitForIntro {
            let intro = app.otherElements["intro"]
            _ = intro.waitForExistence(timeout: 5)
            XCTAssertTrue(intro.waitForNonExistence(timeout: 20), "the intro plays into the app by itself: \(introStage(app))")
        }
        return app
    }

    /// Where the intro is, as the test build's intro window says ("launch", "unlock" or "done").
    func introStage(_ app: XCUIApplication) -> String {
        let t = app.staticTexts["intro-stage"]
        return t.exists ? String(t.label.dropFirst("intro ".count)) : "none"
    }

    func waitIntro(_ app: XCUIApplication, _ stage: String, _ timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if introStage(app) == stage { return true }
            usleep(100_000)
        }
        return false
    }

    /// True while Training's web view can be seen and touched.
    func studioShows(_ app: XCUIApplication) -> Bool {
        let web = app.webViews["studio"]
        return web.exists && web.isHittable
    }

    func status(_ app: XCUIApplication) -> String {
        let s = app.staticTexts["virt-status"]
        return s.exists ? s.label : ""
    }

    func waitStatus(_ app: XCUIApplication, contains text: String, _ timeout: TimeInterval = 20) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if status(app).contains(text) { return true }
            usleep(300_000)
        }
        return false
    }

    /// The stand-in page is up: first Virt's own word that its web view finished loading a page (the status line's
    /// `loaded`, counted from didFinish; `restarts` says whether WebKit's content process ended on the way, and the test
    /// build then gives the stand-in page again), then the page's own first line, "handler: yes". Dec 16: one launch in
    /// the fasting branch's Mac run never showed that line in 20 s while ten others did; this waits on what Virt says
    /// instead of a fixed time, and a failure now tells which side stalled.
    func pageUp(_ app: XCUIApplication, _ timeout: TimeInterval = 30) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end, status(app).range(of: #"loaded [1-9]"#, options: .regularExpression) == nil { usleep(300_000) }
        return app.webViews["studio"].staticTexts["handler: yes"].waitForExistence(timeout: max(5, end.timeIntervalSinceNow))
    }

    /// When the running timer reaches zero, as the status line says ("ends at 1794933871", epoch seconds).
    func endsAt(_ app: XCUIApplication) -> Int? {
        let t = status(app)
        guard let r = t.range(of: #"ends at \d+"#, options: .regularExpression) else { return nil }
        return Int(t[r].dropFirst("ends at ".count))
    }

    /// How many `kinetic:prefs` events Virt has sent the page, as the status line says ("prefs sent 3").
    func prefsSent(_ app: XCUIApplication) -> Int? {
        let t = status(app)
        guard let r = t.range(of: #"prefs sent \d+"#, options: .regularExpression) else { return nil }
        return Int(t[r].dropFirst("prefs sent ".count))
    }

    /// Saves a screenshot as <name>.png in ~/virt-shots on the Mac (the workflow prints them into its log).
    func shot(_ name: String, _ s: XCUIScreenshot = XCUIScreen.main.screenshot()) {
        let a = XCTAttachment(screenshot: s); a.name = name; a.lifetime = .keepAlways; add(a)
        let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] ?? NSTemporaryDirectory()
        let dir = URL(fileURLWithPath: home).appendingPathComponent("virt-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? s.pngRepresentation.write(to: dir.appendingPathComponent("\(name).png"))
    }

    /// The notification permission prompt, if it's up.
    func allowAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
    }

    // MARK: - Training for friends (#578, part 2)

    /// A new phone (#732): one way in, Sign in with Apple on the first screen (a simulator can't finish
    /// it). The studio's sign-in is nowhere, even on a phone that used it.
    func testOneSignInFirst() {
        let app = launch(args: ["-uitest-door-none", "-uitest-studio-used"])
        let apple = app.buttons["apple-sign-in"]
        XCTAssertTrue(apple.waitForExistence(timeout: 15) || app.buttons["Sign in with Apple"].exists, "the first screen: Sign in with Apple (a simulator can't finish it)")
        XCTAssertTrue(app.staticTexts["welcome-line"].exists)
        XCTAssertFalse(app.buttons["get-started"].exists, "no step before Sign in with Apple")
        XCTAssertFalse(app.buttons["age-yes"].exists, "no 13+ question: the first screen says 13 and up")
        XCTAssertFalse(app.staticTexts["Training for friends"].exists, "no door choice")
        sleep(1)
        shot("welcome")

        XCTAssertFalse(app.buttons["door-tyler"].exists, "the studio's sign-in is gone from Virt, even on a phone that used it")
    }

    /// Tyler's phone from before Apple sign-in (still set to the studio's door): the first screen, and nothing about
    /// the studio. It never opens Cloudflare by itself.
    func testAStudioPhoneIsOfferedAppleOnce() {
        let app = launch(args: ["-uitest-apple-not-asked"])
        XCTAssertTrue(app.staticTexts["welcome-line"].waitForExistence(timeout: 15), "the first screen, not the studio's sign-in")
        XCTAssertTrue(app.buttons["apple-sign-in"].exists || app.buttons["Sign in with Apple"].exists, "Sign in with Apple, right there")
        XCTAssertFalse(app.buttons["door-tyler"].exists, "no studio sign-in anywhere")
        XCTAssertFalse(status(app).contains("cloudflareaccess.com"), status(app))
        sleep(1)
        shot("apple-once")
    }

    /// Tyler's phone once his Apple ID has opened his Training: the studio's sign-in is never offered again (it's
    /// his alone, and he's past it). The first screen is the VIRT wordmark, one line, and Sign in with Apple.
    func testNoStudioSignInOnceAppleOpenedHisTraining() {
        let app = launch(args: ["-uitest-door-none", "-uitest-studio-used", "-uitest-owner-opened"])
        XCTAssertTrue(app.staticTexts["welcome-line"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["welcome-line"].label, "Strength is a virtue. Earn it.")
        XCTAssertTrue(app.images["virt-word"].exists, "the flat cream VIRT wordmark (Dec 4)")
        XCTAssertTrue(app.buttons["apple-sign-in"].exists || app.buttons["Sign in with Apple"].exists)
        XCTAssertFalse(app.buttons["door-tyler"].exists, "no studio sign-in once Apple has opened his Training")
        sleep(1)
        shot("first-screen")
    }

    /// The second way in: "Try a workout" under Sign in with Apple opens the guest page with no sign-in and no
    /// session handed over (the stand-in page says which). Nothing is saved, so the next launch asks again.
    func testTryAWorkoutOpensWithNoAccount() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.friendPage], args: ["-uitest-door-none"])
        let tryIt = app.buttons["try-workout"]
        XCTAssertTrue(tryIt.waitForExistence(timeout: 15), "Try a workout, on the first screen")
        XCTAssertEqual(tryIt.label, "Try a workout")
        sleep(1)
        shot("first-screen-try")
        tryIt.tap()
        XCTAssertTrue(waitStatus(app, contains: "door friend guest", 15), status(app))
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20), "the bridge works for a guest: \(status(app))")
        XCTAssertFalse(web.staticTexts["session: handed over"].exists, "no session: a guest has no account")
        XCTAssertFalse(app.buttons["apple-sign-in"].exists, "the first screen is gone")
    }

    // MARK: - Sign in or sign up with email (Tyler, Dec 31, 2026)

    /// With email not offered, the first screen is exactly as it was before email: Sign in with Apple, the outlined
    /// "Try a workout" and the small print, and no email pill. Three ways to be "not offered": the test build's plain
    /// answer (a 404), a stand-in server that says 404, and no answer at all (offline).
    func testWithEmailNotOfferedTheFirstScreenIsAsBefore() {
        let cases: [(String, [String: String], [String])] = [("plain", [:], []),
                                                             ("404", ["VIRT_EMAIL_OFFER": "off"], ["-uitest-email"]),
                                                             ("no-answer", ["VIRT_EMAIL_OFFER": "none"], ["-uitest-email"])]
        for (name, env, args) in cases {
            let app = launch(env: env, args: ["-uitest-door-none"] + args)
            XCTAssertTrue(app.staticTexts["welcome-line"].waitForExistence(timeout: 15), name)
            XCTAssertTrue(app.buttons["apple-sign-in"].exists || app.buttons["Sign in with Apple"].exists, name)
            sleep(3)  // longer than the stand-in takes to answer
            XCTAssertFalse(app.buttons["email-sign-in"].exists, "\(name): no email pill")
            XCTAssertFalse(app.buttons["Continue with email"].exists, name)
            XCTAssertEqual(app.buttons["try-workout"].label, "Try a workout", name)
            XCTAssertTrue(element(app, "first-small-print").exists, name)
            if name == "plain" { shot("first-screen-no-email") }
            app.terminate()
        }
    }

    /// Someone with an account: "Continue with email" under Sign in with Apple, the address, the code (a wrong one
    /// says so and clears; the right one signs in by itself on the sixth digit), then Training with a Virt session
    /// handed over, exactly as after Sign in with Apple. Settings says email, and Delete account's question doesn't
    /// mention Apple. The stand-in server (`-uitest-email`): the code is always 123456.
    func testSigningInWithEmail() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.friendPage], args: ["-uitest-door-none", "-uitest-email"])
        let pill = app.buttons["email-sign-in"]
        XCTAssertTrue(pill.waitForExistence(timeout: 15), "the server offers email: the second pill")
        XCTAssertEqual(pill.label, "Continue with email")
        let apple = app.buttons["apple-sign-in"].exists ? app.buttons["apple-sign-in"] : app.buttons["Sign in with Apple"]
        XCTAssertTrue(apple.exists, "Sign in with Apple is still there")
        XCTAssertLessThan(apple.frame.minY, pill.frame.minY, "and still first")
        XCTAssertEqual(apple.frame.height, pill.frame.height, accuracy: 2, "the same height (the pill's hairline edge adds a point to its frame)")
        XCTAssertEqual(apple.frame.width, pill.frame.width, accuracy: 1, "the same width")
        XCTAssertTrue(app.buttons["try-workout"].exists, "Try a workout stays")
        XCTAssertTrue(element(app, "first-small-print").exists)
        sleep(1)
        shot("email-1-first-screen")
        pill.tap()

        // 1. the address
        let field = app.textFields["email-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 8), "the email screen")
        XCTAssertFalse(app.buttons["apple-sign-in"].exists)
        field.tap()
        field.typeText("sam@example")
        XCTAssertFalse(app.buttons["email-continue"].isEnabled, "not an address yet")
        field.typeText(".com")
        XCTAssertTrue(app.buttons["email-continue"].isEnabled)
        sleep(1)
        shot("email-2-address")
        app.buttons["email-continue"].tap()

        // 2. the code
        let code = app.textFields["email-code"]
        XCTAssertTrue(code.waitForExistence(timeout: 8), "the code screen")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'sam@example.com'")).firstMatch.exists, "it says where the code went")
        XCTAssertTrue(app.buttons["email-resend"].label.hasPrefix("Send a new code in 0:"), app.buttons["email-resend"].label)
        XCTAssertFalse(app.buttons["email-resend"].isEnabled, "a new code only after 30 seconds")
        sleep(1)
        shot("email-3-code")
        code.tap()
        code.typeText("111111")
        let wrong = element(app, "email-code-problem")
        XCTAssertTrue(wrong.waitForExistence(timeout: 8), "a wrong code says so")
        XCTAssertTrue(wrong.label.contains("isn't right"), wrong.label)
        shot("email-4-wrong-code")
        code.tap()
        code.typeText("123456")

        // signed in by itself on the sixth digit: Training, with a Virt session handed over
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["session: handed over"].waitForExistence(timeout: 20), "the page got the session: \(status(app))")
        XCTAssertTrue(waitStatus(app, contains: "account virt"), status(app))
        XCTAssertTrue(status(app).contains("door friend"), status(app))
        XCTAssertFalse(status(app).contains("guest"), status(app))
        XCTAssertFalse(app.textFields["email-code"].exists, "the sign-in screens are gone")

        // settings: signed in with email, and Delete account's one question has no Apple in it
        web.buttons["Account and app settings"].tap()
        XCTAssertTrue(app.buttons["Delete account"].waitForExistence(timeout: 8), "Virt's settings sheet")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Signed in with email'")).firstMatch.exists)
        // its methods (Jan 1, 2027): the email, masked; Apple isn't claimed, and there's nothing to add
        XCTAssertTrue(element(app, "method-email").exists)
        XCTAssertFalse(element(app, "method-apple").exists)
        XCTAssertFalse(app.buttons["add-email"].exists)
        XCTAssertFalse(element(app, "email-nudge").exists)
        sleep(1)
        shot("email-5-settings")
        app.buttons["Delete account"].tap()
        let del = app.alerts["Delete your account?"]
        XCTAssertTrue(del.waitForExistence(timeout: 8))
        XCTAssertTrue(del.staticTexts["This deletes your Virt account and all of your training, for good. It can't be undone."].exists,
                      "no Apple sheet follows for an email account, so the question doesn't promise one")
        del.buttons["Cancel"].tap()
        XCTAssertTrue(del.waitForNonExistence(timeout: 5))

        // the next launch opens Training: the session is in the Keychain item an Apple sign-in uses
        app.terminate()
        let again = launch(env: ["VIRT_TEST_HTML": Self.friendPage], args: ["-uitest-door-friend", "-uitest-email"], reset: false)
        XCTAssertTrue(again.webViews["studio"].staticTexts["session: handed over"].waitForExistence(timeout: 20), status(again))
        XCTAssertTrue(waitStatus(again, contains: "account virt"), status(again))
    }

    /// Someone new: the same button and code, then (only for an address with no account) a first name and "I'm 13 or
    /// older" with the Terms and Privacy links, and Create account. On the way: an address asked to wait says so, and
    /// "Use a different email" goes back.
    func testSigningUpWithEmail() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.friendPage], args: ["-uitest-door-none", "-uitest-email"])
        XCTAssertTrue(app.buttons["email-sign-in"].waitForExistence(timeout: 15))
        app.buttons["email-sign-in"].tap()
        let field = app.textFields["email-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("slow@example.com")
        app.buttons["email-continue"].tap()
        let slow = element(app, "email-problem")
        XCTAssertTrue(slow.waitForExistence(timeout: 8), "too many codes asked for says so")
        XCTAssertTrue(slow.label.contains("Try again in 40 seconds"), slow.label)

        // back to the first screen and in again: a fresh start
        app.buttons["email-back"].tap()
        XCTAssertTrue(app.buttons["email-sign-in"].waitForExistence(timeout: 8), "back: the first screen")
        app.buttons["email-sign-in"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("sam@example.com")
        app.buttons["email-continue"].tap()
        XCTAssertTrue(app.textFields["email-code"].waitForExistence(timeout: 8))
        app.buttons["email-different"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 8), "Use a different email: the address again")
        // the address typed before is still there (to fix a typo): the caret to its end, and clear it
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20))
        field.typeText("new@example.com")
        app.buttons["email-continue"].tap()
        let code = app.textFields["email-code"]
        XCTAssertTrue(code.waitForExistence(timeout: 8))
        code.tap()
        code.typeText("123456")

        // 3. only for a new address: a name and the 13-and-up confirmation
        let name = app.textFields["email-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8), "no account yet: the profile step")
        XCTAssertFalse(app.buttons["email-create"].isEnabled)
        name.tap()
        name.typeText("Sam")
        XCTAssertFalse(app.buttons["email-create"].isEnabled, "not without the 13-or-older confirmation")
        app.buttons["email-age13"].tap()
        XCTAssertTrue(app.buttons["email-create"].isEnabled)
        XCTAssertTrue(app.links["Terms"].exists || element(app, "email-small-print").exists, "the Terms and Privacy links")
        sleep(1)
        shot("email-6-profile")
        app.buttons["email-create"].tap()

        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["session: handed over"].waitForExistence(timeout: 20), "the new account's Training: \(status(app))")
        XCTAssertTrue(waitStatus(app, contains: "account virt"), status(app))

        // signing out goes back to the first screen, with the email pill there at once (the answer is kept for a day)
        web.buttons["Sign out here"].tap()
        XCTAssertTrue(app.staticTexts["welcome-line"].waitForExistence(timeout: 10), "signed out: the first screen")
        XCTAssertTrue(app.buttons["email-sign-in"].waitForExistence(timeout: 5))
    }

    /// The sign-in screens, one still state per launch (`-uitest-signin`), for the screenshots: the first screen with
    /// both pills (this iPhone, the smallest iPhone, and the smallest with very large text), with Apple alone, and
    /// every state of the email, code and profile screens.
    func testSignInGallery() {
        let pages = ["first", "first-small", "first-small-large", "first-apple", "first-small-apple", "first-note-small",
                     "email-empty", "email", "email-error", "code", "code-typing", "code-filled", "code-error",
                     "code-too-many", "code-offline", "profile", "profile-filled",
                     "email-error-small-large", "code-error-small-large", "profile-filled-small-large"]
        for (i, page) in pages.enumerated() {
            let app = launch(env: ["VIRT_SIGNIN_PAGE": page], args: ["-uitest-signin"])
            sleep(1)
            if page.hasPrefix("first") {
                XCTAssertEqual(app.buttons["email-sign-in"].exists, !page.contains("-apple"), page)
                XCTAssertTrue(app.buttons["try-workout"].exists, page)
                XCTAssertTrue(app.buttons["apple-sign-in"].exists || app.buttons["Sign in with Apple"].exists, page)
            }
            shot(String(format: "signin-%02d-%@", i + 1, page))
            app.terminate()
        }
    }

    // MARK: - Adding an email to an account made with Apple (Jan 1, 2027)

    static let appleToken = "Vacct" + String(repeating: "0a", count: 32)

    /// Someone signed in with Apple (a made-up Virt session), on a server that offers email (`-uitest-email-link`).
    func launchSignedInWithApple(offered: Bool = true, env: [String: String] = [:], reset: Bool = true) -> XCUIApplication {
        var e = ["VIRT_TEST_HTML": Self.friendPage]
        if reset { e["VIRT_ACCOUNT_TOKEN"] = Self.appleToken }
        let app = launch(env: e.merging(env) { $1 }, args: ["-uitest-door-friend"] + (offered ? ["-uitest-email-link"] : []), reset: reset)
        XCTAssertTrue(app.webViews["studio"].staticTexts["session: handed over"].waitForExistence(timeout: 20), status(app))
        return app
    }

    func openSettings(_ app: XCUIApplication) {
        app.webViews["studio"].buttons["Account and app settings"].tap()
        XCTAssertTrue(app.buttons["settings-done"].waitForExistence(timeout: 8), "Virt's settings sheet")
    }

    /// The address screen: types an address over whatever is there, and Continue.
    func sendEmail(_ app: XCUIApplication, _ address: String) {
        let field = app.textFields["email-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 8), "the address screen")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 24))
        field.typeText(address)
        app.buttons["email-continue"].tap()
    }

    func typeCode(_ app: XCUIApplication, _ digits: String) {
        let code = app.textFields["email-code"]
        XCTAssertTrue(code.waitForExistence(timeout: 8), "the code screen")
        code.tap()
        code.typeText(digits)
    }

    /// Settings' "Sign-in methods": Apple alone with the one card, Add an email, an address that belongs to another
    /// account with training (`taken`: nothing changed), a different one, a wrong code, the right one, then both methods,
    /// no card and nothing more to add, on the next launch too.
    func testAddingAnEmailToAnAppleAccount() {
        let app = launchSignedInWithApple()
        openSettings(app)
        XCTAssertTrue(element(app, "email-nudge").waitForExistence(timeout: 8), "the card, once the server has said it offers email")
        XCTAssertEqual(element(app, "email-nudge").label, "Add an email so you can sign in on any device.")
        XCTAssertTrue(element(app, "method-apple").exists)
        XCTAssertFalse(element(app, "method-email").exists)
        XCTAssertTrue(app.buttons["add-email"].isEnabled)
        sleep(1)
        shot("link-01-settings-apple-only")
        app.buttons["add-email"].tap()

        XCTAssertTrue(app.staticTexts["Add your email"].waitForExistence(timeout: 8))
        sleep(1)
        shot("link-02-add-email")
        sendEmail(app, "taken@example.com")
        typeCode(app, "123456")
        XCTAssertTrue(app.staticTexts["That email is in use"].waitForExistence(timeout: 8), "taken: its own screen")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Nothing was changed'")).firstMatch.exists)
        XCTAssertTrue(element(app, "email-link-support").exists, "the way to Support")
        sleep(1)
        shot("link-03-taken")

        app.buttons["email-link-different"].tap()
        sendEmail(app, "tyler@example.com")
        XCTAssertTrue(app.textFields["email-code"].waitForExistence(timeout: 8))
        sleep(1)
        shot("link-04-code")
        typeCode(app, "111111")
        XCTAssertTrue(element(app, "email-code-problem").waitForExistence(timeout: 8), "a wrong code says so, as signing in does")
        typeCode(app, "123456")
        XCTAssertTrue(app.staticTexts["Email added."].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["You can now sign in with either."].exists)
        sleep(1)
        shot("link-05-added")
        app.buttons["email-link-done"].tap()

        let email = element(app, "method-email")
        XCTAssertTrue(email.waitForExistence(timeout: 8), "settings again, with the email")
        XCTAssertTrue(app.staticTexts["t••••@example.com"].exists || email.label.contains("t••••@example.com"), email.label)
        XCTAssertTrue(element(app, "method-apple").exists)
        XCTAssertFalse(app.buttons["add-email"].exists, "one email, added once")
        XCTAssertFalse(element(app, "email-nudge").exists)
        sleep(1)
        shot("link-06-settings-apple-and-email")

        // the same session, still in the Keychain item an Apple sign-in uses, and what was learned with it
        app.terminate()
        let again = launchSignedInWithApple(reset: false)
        XCTAssertTrue(waitStatus(again, contains: "account virt"), status(again))
        openSettings(again)
        XCTAssertTrue(element(again, "method-email").waitForExistence(timeout: 8))
        XCTAssertFalse(again.buttons["add-email"].exists)
        XCTAssertFalse(element(again, "email-nudge").exists)
    }

    /// What the server says the account can be signed in with (`VIRT_TEST_METHODS` stands in for `me`) is what Settings
    /// shows: an email added on the website, with no card and nothing to add; kept for a launch whose server doesn't say.
    func testSettingsShowsTheServersSignInMethods() {
        let app = launchSignedInWithApple(env: ["VIRT_TEST_METHODS": #"{"ok":true,"methods":{"apple":true,"email":"w••••@example.com"}}"#])
        openSettings(app)
        let email = element(app, "method-email")
        XCTAssertTrue(email.waitForExistence(timeout: 10), "the email added on the website")
        XCTAssertTrue(app.staticTexts["w••••@example.com"].exists || email.label.contains("w••••@example.com"), email.label)
        XCTAssertTrue(element(app, "method-apple").exists)
        XCTAssertFalse(app.buttons["add-email"].exists)
        XCTAssertFalse(element(app, "email-nudge").exists)
        sleep(1)
        shot("link-11-settings-from-the-server")
        app.terminate()

        let again = launchSignedInWithApple(reset: false)
        openSettings(again)
        XCTAssertTrue(element(again, "method-email").waitForExistence(timeout: 8), "a server that doesn't say changes nothing")
        XCTAssertFalse(again.buttons["add-email"].exists)
    }

    /// An account that has an email already (`has`) says so and Settings remembers it; a session the server no longer
    /// takes goes to the first screen to sign in again.
    func testAddingAnEmailWhenThereIsOneOrTheSignInRanOut() {
        let app = launchSignedInWithApple()
        openSettings(app)
        XCTAssertTrue(app.buttons["add-email"].waitForExistence(timeout: 8))
        app.buttons["add-email"].tap()
        sendEmail(app, "has@example.com")
        XCTAssertTrue(app.staticTexts["This account already has an email"].waitForExistence(timeout: 8))
        sleep(1)
        shot("link-07-has")
        app.buttons["email-link-done"].tap()
        XCTAssertTrue(element(app, "method-email").waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["add-email"].exists)
        XCTAssertFalse(element(app, "email-nudge").exists)
        app.terminate()

        let gone = launchSignedInWithApple()
        openSettings(gone)
        XCTAssertTrue(gone.buttons["add-email"].waitForExistence(timeout: 8))
        gone.buttons["add-email"].tap()
        sendEmail(gone, "gone@example.com")
        XCTAssertTrue(gone.staticTexts["welcome-line"].waitForExistence(timeout: 20), "the first screen, to sign in again")
        XCTAssertTrue(gone.staticTexts["doors-problem"].waitForExistence(timeout: 5))
        XCTAssertEqual(gone.staticTexts["doors-problem"].label, "Your sign-in ran out. Sign in again.")
        sleep(1)
        shot("link-08-sign-in-again")
    }

    /// The card shows once: dismissed, it never comes back on this phone, and Add an email stays in its section. Never
    /// with a timer going, and nothing about email at all on a server that doesn't offer it.
    func testTheEmailCardShowsOnceAndNeverDuringAWorkout() {
        let app = launchSignedInWithApple()
        openSettings(app)
        XCTAssertTrue(element(app, "email-nudge").waitForExistence(timeout: 8))
        app.buttons["email-nudge-dismiss"].tap()
        XCTAssertTrue(element(app, "email-nudge").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["add-email"].exists, "the row stays")
        sleep(1)
        shot("link-09-card-dismissed")
        app.terminate()
        let again = launchSignedInWithApple(reset: false)
        openSettings(again)
        XCTAssertTrue(again.buttons["add-email"].waitForExistence(timeout: 8))
        XCTAssertFalse(element(again, "email-nudge").exists, "remembered on the phone")
        again.terminate()

        let busy = launchSignedInWithApple()
        busy.webViews["studio"].buttons["Start rest"].tap()
        XCTAssertTrue(waitStatus(busy, contains: "ends at"), status(busy))
        openSettings(busy)
        XCTAssertTrue(busy.buttons["add-email"].waitForExistence(timeout: 8))
        XCTAssertFalse(busy.buttons["add-email"].isEnabled, "waits for the workout")
        XCTAssertFalse(element(busy, "email-nudge").exists, "no card during a workout")
        busy.terminate()

        let off = launchSignedInWithApple(offered: false)
        openSettings(off)
        sleep(2)
        XCTAssertFalse(element(off, "email-nudge").exists)
        XCTAssertFalse(off.buttons["add-email"].exists)
        XCTAssertFalse(element(off, "method-apple").exists, "settings as it was before email")
    }

    /// The profile step ("You're new here") says what to do for someone who already has an account with Apple, and the way
    /// back goes to the first screen; creating an account is still there.
    func testTheNewAccountStepPointsAppleUsersBack() {
        let app = launch(args: ["-uitest-door-none", "-uitest-email"])
        XCTAssertTrue(app.buttons["email-sign-in"].waitForExistence(timeout: 15))
        app.buttons["email-sign-in"].tap()
        sendEmail(app, "new@example.com")
        typeCode(app, "123456")
        let line = element(app, "email-already-apple")
        XCTAssertTrue(line.waitForExistence(timeout: 8))
        XCTAssertTrue(line.label.hasPrefix("Already use Virt with Apple?"), line.label)
        XCTAssertTrue(app.buttons["email-create"].exists, "a new account can still be made")
        XCTAssertLessThan(line.frame.maxY, app.buttons["email-create"].frame.minY, "above Create account")
        sleep(1)
        shot("link-10-profile-step")
        app.buttons["email-back-to-options"].tap()
        XCTAssertTrue(app.staticTexts["welcome-line"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["apple-sign-in"].exists || app.buttons["Sign in with Apple"].exists)
    }

    /// The website's Open app (`VIRT_TEST_LINK` stands in for iOS, cold and with Virt running): Virt comes forward and
    /// nothing else happens. The page is never handed anything, and a signed-out phone's first screen says nothing.
    func testTheWebsitesOpenAppOnlyBringsVirtForward() {
        for (name, env) in [("cold", [String: String]()), ("warm", ["VIRT_TEST_LINK_AFTER": "12"])] {
            let app = launch(env: ["VIRT_TEST_HTML": Self.friendsPage, "VIRT_ACCOUNT_TOKEN": Self.appleToken,
                                   "VIRT_TEST_LINK": "https://virtstrength.com/open?next=/f/Ab12-cd#x"].merging(env) { $1 },
                             args: ["-uitest-door-friend"])
            XCTAssertTrue(pageUp(app), "\(name): \(status(app))")
            XCTAssertTrue(waitStatus(app, contains: "opens 1"), "\(name): \(status(app))")
            sleep(1)
            XCTAssertTrue(app.webViews["studio"].staticTexts["link: none"].exists, "\(name): the page isn't handed it")
            XCTAssertTrue(status(app).contains("link none · links sent 0"), "\(name): \(status(app))")
            app.terminate()
        }
        let out = launch(env: ["VIRT_TEST_LINK": "https://app.virtstrength.com/open"], args: ["-uitest-door-none"])
        XCTAssertTrue(out.staticTexts["welcome-line"].waitForExistence(timeout: 15), "signed out: the first screen")
        XCTAssertFalse(out.staticTexts["doors-problem"].exists, "which says nothing about it")
    }

    /// The add-an-email screens and the settings sheet in still states (`-uitest-signin`), the smallest iPhone and very
    /// large text included.
    func testAddEmailGallery() {
        let pages = ["settings-nudge", "settings-both", "link-email", "link-code", "link-added", "link-taken", "link-has",
                     "link-not-offered", "link-email-small", "link-taken-small", "link-taken-small-large", "profile-small",
                     "profile-small-large", "settings-nudge-small", "settings-nudge-small-large"]
        for (i, page) in pages.enumerated() {
            let app = launch(env: ["VIRT_SIGNIN_PAGE": page], args: ["-uitest-signin"])
            sleep(1)
            shot(String(format: "addemail-%02d-%@", i + 1, page))
            app.terminate()
        }
    }

    /// You's "Account and app settings" row (the page's `settings` message) opens Virt's own settings sheet, where
    /// sign out and Delete account are: one tap from inside the app, not only from the Home Screen icon's menu.
    func testThePageOpensVirtsSettings() {
        let token = "uitestfriendsession0123456789"
        let app = launch(env: ["VIRT_TEST_HTML": Self.friendPage, "VIRT_FRIEND_TOKEN": token], args: ["-uitest-door-friend"])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20), status(app))
        web.buttons["Account and app settings"].tap()
        XCTAssertTrue(app.staticTexts["signed-in-as"].waitForExistence(timeout: 8) || app.staticTexts["Signed in"].waitForExistence(timeout: 2),
                      "Virt's settings sheet is up")
        XCTAssertTrue(app.buttons["Delete account"].waitForExistence(timeout: 5), "Delete account is there, one tap from the page")
        sleep(1)
        shot("settings-from-page")

        // the sheet's own buttons keep their one native confirmation (no page asked in front of them); cancelled here
        app.buttons["switch-sign-in"].tap()
        let leave = app.alerts["Sign out of Virt?"]
        XCTAssertTrue(leave.waitForExistence(timeout: 8), "the sheet's Sign out asks once")
        shot("settings-sign-out-confirm")
        leave.buttons["Cancel"].tap()
        XCTAssertTrue(leave.waitForNonExistence(timeout: 5))
        app.buttons["Delete account"].tap()
        let del = app.alerts["Delete your account?"]
        XCTAssertTrue(del.waitForExistence(timeout: 8), "the sheet's Delete account asks once")
        XCTAssertTrue(del.staticTexts["This deletes your Virt account and all of your training, for good. Apple asks you to confirm it's you."].exists,
                      "Virt's own words, no other app's name")
        shot("delete-confirm")
        del.buttons["Cancel"].tap()
        XCTAssertTrue(del.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Delete account"].exists, "cancelled: still signed in, the sheet still up")
    }

    // MARK: - Nothing unsent is erased without asking (Dec 30, 2026)

    /// Two workouts the page hasn't sent: the settings sheet's Sign out says so; Try again says what happened each time;
    /// Delete account says so too and is never held up; the page's own signOut is asked about unless the page looked.
    func testSigningOutWithUnsentWorkAsksFirst() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.unsentPage, "VIRT_FRIEND_TOKEN": "uitestfriendsession0123456789"], args: ["-uitest-door-friend"])
        let web = app.webViews["studio"]
        XCTAssertTrue(pageUp(app), status(app))
        web.buttons["Keep two"].tap()
        XCTAssertTrue(web.staticTexts["waiting: 2"].waitForExistence(timeout: 5))

        // the page's own signOut, from a page that didn't say it looked
        web.buttons["Page sign out"].tap()
        let warning = app.alerts["Not saved yet"]
        XCTAssertTrue(warning.waitForExistence(timeout: 8), status(app))
        XCTAssertTrue(warning.staticTexts["2 workouts haven't been saved to your account yet, and signing out erases them from this phone."].exists)
        warning.buttons["Cancel"].tap()
        XCTAssertTrue(warning.waitForNonExistence(timeout: 5))
        XCTAssertTrue(status(app).contains("door friend"), "still signed in: \(status(app))")

        web.buttons["Account and app settings"].tap()
        let del = app.buttons["Delete account"]
        XCTAssertTrue(del.waitForExistence(timeout: 8))
        del.tap()
        let gone = app.alerts["Delete your account?"]
        XCTAssertTrue(gone.waitForExistence(timeout: 8))
        XCTAssertTrue(gone.staticTexts.element(matching: NSPredicate(format: "label CONTAINS %@", "2 workouts haven't been saved")).exists)
        XCTAssertTrue(gone.buttons["Delete"].exists, "never held up")
        shot("delete-unsent")
        gone.buttons["Cancel"].tap()
        XCTAssertTrue(gone.waitForNonExistence(timeout: 5))

        app.buttons["switch-sign-in"].tap()
        XCTAssertTrue(warning.waitForExistence(timeout: 8))
        shot("sign-out-unsent")
        func says(_ start: String) -> Bool {
            app.alerts.staticTexts.element(matching: NSPredicate(format: "label BEGINSWITH %@", start)).waitForExistence(timeout: 8)
        }
        warning.buttons["Try again"].tap()
        XCTAssertTrue(says("That didn't go through. 2 workouts haven't"))
        app.alerts.buttons["Try again"].tap()
        XCTAssertTrue(says("1 saved. 1 workout hasn't"))
        shot("sign-out-one-saved")
        app.alerts.buttons["Try again"].tap()
        XCTAssertTrue(says("Everything is saved to your account now."))
        app.alerts["Sign out of Virt?"].buttons["Sign out"].tap()
        XCTAssertTrue(app.staticTexts["welcome-line"].waitForExistence(timeout: 15), "signed out: the first screen")
        XCTAssertFalse(app.staticTexts["doors-problem"].exists)
    }

    /// The page looked and asked already (`checked: true`): Virt signs out with no question of its own.
    func testAPageThatAskedAlreadyIsntAskedAgain() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.unsentPage, "VIRT_FRIEND_TOKEN": "uitestfriendsession0123456789"], args: ["-uitest-door-friend"])
        let web = app.webViews["studio"]
        XCTAssertTrue(pageUp(app), status(app))
        web.buttons["Keep two"].tap()
        web.buttons["Page asked"].tap()
        XCTAssertTrue(app.staticTexts["welcome-line"].waitForExistence(timeout: 10), "signed out at once")
    }

    /// A sign-in that ran out keeps unsent work on the phone, through a relaunch, until the person signs in again or
    /// chooses to erase it on the first screen.
    func testASignInThatRanOutKeepsUnsentWork() {
        let env = ["VIRT_TEST_HTML": Self.unsentPage, "VIRT_FRIEND_TOKEN": "uitestfriendsession0123456789"]
        let app = launch(env: env, args: ["-uitest-door-friend"])
        XCTAssertTrue(pageUp(app), status(app))
        app.webViews["studio"].buttons["Keep two"].tap()
        XCTAssertTrue(app.webViews["studio"].staticTexts["waiting: 2"].waitForExistence(timeout: 5))
        app.buttons["dbg-ranout"].tap()
        XCTAssertTrue(app.staticTexts["welcome-line"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["doors-problem"].label, "Your sign-in ran out. Sign in again to save what's still on this phone.")
        XCTAssertEqual(app.buttons["try-workout"].label, "Sign out anyway")
        sleep(1)
        shot("ran-out-kept")
        app.terminate()

        // signed in again (the test build's made-up session): it's all still there
        let again = launch(env: env, args: ["-uitest-door-friend"], reset: false)
        XCTAssertTrue(pageUp(again), status(again))
        XCTAssertTrue(again.webViews["studio"].staticTexts["waiting: 2"].exists, "kept: \(status(again))")
        again.buttons["dbg-ranout"].tap()
        XCTAssertTrue(again.staticTexts["welcome-line"].waitForExistence(timeout: 15))
        again.buttons["try-workout"].tap()
        let erase = again.alerts["Erase what's on this phone?"]
        XCTAssertTrue(erase.waitForExistence(timeout: 8))
        shot("ran-out-erase")
        erase.buttons["Sign out anyway"].tap()
        let plain = NSPredicate(format: "label == %@", "Try a workout")
        expectation(for: plain, evaluatedWith: again.buttons["try-workout"])
        waitForExpectations(timeout: 10)
        again.terminate()
        let after = launch(env: env, args: ["-uitest-door-friend"], reset: false)
        XCTAssertTrue(pageUp(after), status(after))
        XCTAssertTrue(after.webViews["studio"].staticTexts["waiting: 0"].exists, "erased: \(status(after))")
    }

    /// A friend's phone (never used the studio): no studio sign-in anywhere on the first screen.
    func testAFriendsPhoneHasNoStudioDoor() {
        let app = launch(args: ["-uitest-door-none"])
        XCTAssertTrue(app.staticTexts["welcome-line"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["apple-sign-in"].waitForExistence(timeout: 5) || app.buttons["Sign in with Apple"].exists)
        XCTAssertFalse(app.buttons["door-tyler"].exists, "no studio sign-in on a friend's phone")
    }

    /// A friend signed in (a made-up session from the old path, as builds up to 119 kept it): app.virtstrength.com
    /// (build 120) gets the session before its scripts run, the kinetic bridge works there the same (a rest, its alert
    /// at zero, the Live Activity), and the page's own "Sign out here" signs Virt out too, back to the first screen.
    /// The stand-in page talks like the friends' page.
    func testFriendDoorOpensTraining() {
        let token = "uitestfriendsession0123456789"
        let app = launch(env: ["VIRT_TEST_HTML": Self.friendPage, "VIRT_FRIEND_TOKEN": token], args: ["-uitest-door-friend"])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["session: handed over"].waitForExistence(timeout: 20), "the page got the session: \(status(app))")
        XCTAssertTrue(web.staticTexts["handler: yes"].exists, "the kinetic bridge on app.virtstrength.com")
        XCTAssertTrue(waitStatus(app, contains: "door friend"), status(app))
        XCTAssertTrue(status(app).contains("host app.virtstrength.com"), status(app))
        XCTAssertTrue(status(app).contains("account old"), "the old item's session, not swapped in the test build: \(status(app))")
        sleep(2)
        shot("friend-today")

        web.buttons["Start rest"].tap()
        allowAlerts()
        XCTAssertTrue(waitStatus(app, contains: "timer rest:"), status(app))
        XCTAssertTrue(status(app).contains("alerts 1"), "the alert at zero: \(status(app))")
        XCTAssertTrue(status(app).contains("workout Full body A"), status(app))

        web.buttons["Sign out here"].tap()
        XCTAssertTrue(app.staticTexts["welcome-line"].waitForExistence(timeout: 10), "signed out: the first screen")
    }

    /// A Virt account session (build 120, `Vacct` and 64 hex, made up) in the new Keychain item: the page on Virt's own
    /// address gets it under both names, and the page's own "Sign out here" signs Virt out, back to the first screen.
    func testAVirtSessionIsHandedToVirtsOwnAddress() {
        let token = "Vacct" + String(repeating: "0a", count: 32)
        let app = launch(env: ["VIRT_TEST_HTML": Self.friendPage, "VIRT_ACCOUNT_TOKEN": token], args: ["-uitest-door-friend"])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["session: handed over"].waitForExistence(timeout: 20), "the page got the session: \(status(app))")
        XCTAssertTrue(waitStatus(app, contains: "account virt"), status(app))
        XCTAssertTrue(status(app).contains("host app.virtstrength.com"), status(app))
        web.buttons["Sign out here"].tap()
        XCTAssertTrue(app.staticTexts["welcome-line"].waitForExistence(timeout: 10), "signed out: the first screen")
    }

    // MARK: - Adding a friend inside Virt (Tyler, Dec 17, 2026)

    /// A friend's link that opened Virt (`VIRT_TEST_LINK` stands in for iOS handing Virt a universal link at launch: the
    /// simulator's unsigned build has no Associated Domains) is held on the phone and reaches the page as `kinetic:link`
    /// after the page's first bridge message, with only its path and `s` (the extra query item and the fragment are
    /// dropped). The page is told Virt takes links and can scan.
    func testAFriendLinkHeldAtLaunchReachesThePage() {
        let token = "uitestfriendsession0123456789"
        let app = launch(env: ["VIRT_TEST_HTML": Self.friendsPage, "VIRT_FRIEND_TOKEN": token,
                               "VIRT_TEST_LINK": "https://virtstrength.com/f/Ab12-cd?s=x_Y-9&utm_source=qr#top"],
                         args: ["-uitest-door-friend", "-uitest-scan"])
        let web = app.webViews["studio"]
        XCTAssertTrue(pageUp(app), "the stand-in page: \(status(app))")
        XCTAssertTrue(web.staticTexts["session: handed over"].exists, "signed in: \(status(app))")
        XCTAssertTrue(web.staticTexts["link: /f/Ab12-cd?s=x_Y-9"].waitForExistence(timeout: 10), "the held link reached the page: \(status(app))")
        XCTAssertTrue(web.staticTexts["links: yes, scan: yes"].exists, "window.kineticApp says links and scan")
        XCTAssertTrue(waitStatus(app, contains: "link none · links sent 1"), "handed over once, and gone from the phone: \(status(app))")
        sleep(1)
        shot("friend-link-reached-page")
    }

    /// A signed-out phone keeps a friend's link for after sign-in: the first screen says what it's for, and a guest's
    /// page never gets it (it stays held on the phone).
    func testASignedOutPhoneKeepsAFriendsLinkForAfterSignIn() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.friendsPage, "VIRT_TEST_LINK": "https://app.virtstrength.com/f/Ab12-cd"],
                         args: ["-uitest-door-none", "-uitest-scan"])
        XCTAssertTrue(app.staticTexts["welcome-line"].waitForExistence(timeout: 15))
        let note = app.staticTexts["doors-problem"]
        XCTAssertTrue(note.waitForExistence(timeout: 5), "the first screen says something")
        XCTAssertEqual(note.label, "Sign in to add your friend.")
        sleep(1)
        shot("friend-link-sign-in-first")
        app.buttons["try-workout"].tap()
        let web = app.webViews["studio"]
        XCTAssertTrue(pageUp(app), "the guest page: \(status(app))")
        sleep(2)
        XCTAssertTrue(web.staticTexts["link: none"].exists, "a guest's page isn't handed the link")
        XCTAssertTrue(web.staticTexts["links: yes, scan: no"].exists, "a guest's page isn't told it could scan, on a phone that can")
        XCTAssertTrue(web.staticTexts["push: no"].exists, "nor push (Dec 18, 2026)")
        XCTAssertTrue(status(app).contains("door friend guest"), status(app))
        XCTAssertTrue(status(app).contains("link held · links sent 0"), "kept on the phone for the sign-in: \(status(app))")
    }

    /// Signing out forgets a friend's link held for the person leaving (Dec 18, 2026, review of #41). This page never
    /// speaks on the bridge, so the link stays held while it's up; after the settings sheet's Sign out the first screen
    /// doesn't ask to sign in for it, and nothing is held at the next launch.
    func testSigningOutForgetsAHeldFriendsLink() {
        let token = "uitestfriendsession0123456789"
        let app = launch(env: ["VIRT_TEST_HTML": Self.friendsQuietPage, "VIRT_FRIEND_TOKEN": token,
                               "VIRT_TEST_LINK": "https://app.virtstrength.com/f/Ab12-cd"],
                         args: ["-uitest-door-friend"])
        XCTAssertTrue(pageUp(app), "the stand-in page: \(status(app))")
        XCTAssertTrue(waitStatus(app, contains: "link held · links sent 0", 5), "a page that hasn't spoken: held: \(status(app))")
        XCTAssertTrue(app.webViews["studio"].staticTexts["link: none"].exists)
        app.buttons["dbg-settings"].tap()
        let signOut = app.buttons["switch-sign-in"]
        XCTAssertTrue(signOut.waitForExistence(timeout: 8), "Virt's settings sheet")
        signOut.tap()
        let leave = app.alerts["Sign out of Virt?"]
        XCTAssertTrue(leave.waitForExistence(timeout: 8))
        // this page never answers, as an older one wouldn't: Virt says it can't check, and the person chooses
        XCTAssertTrue(leave.staticTexts["Virt can't check whether everything on this phone is saved to your account. Signing out erases anything that isn't."].exists)
        shot("sign-out-cannot-check")
        leave.buttons["Sign out anyway"].tap()
        XCTAssertTrue(app.staticTexts["welcome-line"].waitForExistence(timeout: 15), "signed out: the first screen")
        sleep(1)
        XCTAssertFalse(app.staticTexts["doors-problem"].exists, "the first screen doesn't ask anyone to sign in for the last person's link")
        shot("friend-link-forgotten-on-sign-out")
        app.terminate()
        let again = launch(args: ["-uitest-door-none"], reset: false)
        XCTAssertTrue(again.staticTexts["welcome-line"].waitForExistence(timeout: 15))
        sleep(1)
        XCTAssertFalse(again.staticTexts["doors-problem"].exists, "nothing held on the phone")
    }

    /// Scanning inside Virt (`-uitest-scan`: the scanner's own screen with no camera, reading one fixed code through the
    /// same check): the page asks with `scanCode` and hears `kinetic:scan` with the checked path; a second scan is
    /// cancelled; with camera access off the page hears camera-off and no scanner opens.
    func testScanningAFriendsCodeInsideVirt() {
        let token = "uitestfriendsession0123456789"
        let app = launch(env: ["VIRT_TEST_HTML": Self.friendsPage, "VIRT_FRIEND_TOKEN": token, "VIRT_SCAN_AFTER": "2"],
                         args: ["-uitest-door-friend", "-uitest-scan"])
        let web = app.webViews["studio"]
        XCTAssertTrue(pageUp(app), status(app))
        web.buttons["Scan code"].tap()
        let cancel = app.buttons["scan-cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "Virt's own scanner, full screen")
        XCTAssertTrue(web.staticTexts["scan: /f/TEST-1234?s=uitest_1"].waitForExistence(timeout: 10),
                      "the stand-in's code, checked, reached the page: \(status(app))")
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5), "the scanner closed itself")
        XCTAssertTrue(status(app).contains("scan /f/TEST-1234?s=uitest_1"), status(app))

        // a second scan (the stand-in reads only the first): its screen, then Cancel
        web.buttons["Scan code"].tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["scan-line"].exists)
        XCTAssertEqual(app.staticTexts["scan-line"].label, "Point at a friend's Virt code")
        sleep(1)
        shot("scanner")
        cancel.tap()
        XCTAssertTrue(web.staticTexts["scan: cancelled"].waitForExistence(timeout: 8), status(app))
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))

        // camera access off: no scanner, and the page hears camera-off
        app.terminate()
        let off = launch(env: ["VIRT_TEST_HTML": Self.friendsPage, "VIRT_FRIEND_TOKEN": token, "VIRT_SCAN_CAMERA": "off"],
                         args: ["-uitest-door-friend", "-uitest-scan"])
        let page = off.webViews["studio"]
        XCTAssertTrue(pageUp(off), status(off))
        page.buttons["Scan code"].tap()
        XCTAssertTrue(page.staticTexts["scan: camera-off"].waitForExistence(timeout: 8), status(off))
        XCTAssertFalse(off.buttons["scan-cancel"].exists, "no scanner without the camera")
    }

    // MARK: - Friends' push (Dec 18, 2026; docs/push-2026-12.md)

    /// `-uitest-push` stands in for iOS (a made-up permission, question and token) and the test build sends nothing: the
    /// status line counts what would go to the server. The page is told `push`; Virt never asks on its own; the page's
    /// `pushAsk` asks, registers and sends the token once (the page hears `pushAllowed: true`); the next launch, already
    /// allowed, registers without asking and doesn't send it again; signing out deletes it and forgets it, so the next
    /// sign-in sends it again.
    func testPushAskSendsTheTokenOnceAndSigningOutDeletesIt() {
        let token = "uitestfriendsession0123456789"
        let app = launch(env: ["VIRT_TEST_HTML": Self.friendsPage, "VIRT_FRIEND_TOKEN": token],
                         args: ["-uitest-door-friend", "-uitest-push"])
        let web = app.webViews["studio"]
        XCTAssertTrue(pageUp(app), "the stand-in page: \(status(app))")
        XCTAssertTrue(web.staticTexts["push: yes"].exists, "kineticApp.push on the friends' door")
        XCTAssertTrue(waitStatus(app, contains: "push not asked · token none · posts 0", 10), status(app))
        sleep(2)
        XCTAssertTrue(status(app).contains("push not asked · token none · posts 0"), "never asks or registers on its own: \(status(app))")
        web.buttons["Turn on invites"].tap()
        XCTAssertTrue(web.staticTexts["pushAllowed: true"].waitForExistence(timeout: 15), "the ask's answer: \(status(app))")
        XCTAssertTrue(waitStatus(app, contains: "push allowed · token abababab · posts 1 sandbox build 1 · deletes 0"),
                      "the token sent once, with this build's environment: \(status(app))")
        sleep(1)
        shot("push-allowed")

        // already allowed: registered at launch with no question, and not sent again (the same token, session and build)
        app.terminate()
        let again = launch(env: ["VIRT_TEST_HTML": Self.friendsPage, "VIRT_FRIEND_TOKEN": token, "VIRT_PUSH_PERMISSION": "allowed"],
                           args: ["-uitest-door-friend", "-uitest-push"], reset: false)
        XCTAssertTrue(pageUp(again), status(again))
        XCTAssertTrue(waitStatus(again, contains: "push allowed · token abababab · posts 0"), "registered, not sent again: \(status(again))")
        XCTAssertTrue(again.webViews["studio"].staticTexts["pushAllowed: true"].waitForExistence(timeout: 10), status(again))

        // signing out deletes it on the server and forgets it: the next sign-in sends it again
        again.buttons["dbg-settings"].tap()
        let signOut = again.buttons["switch-sign-in"]
        XCTAssertTrue(signOut.waitForExistence(timeout: 8), "Virt's settings sheet")
        signOut.tap()
        let leave = again.alerts["Sign out of Virt?"]
        XCTAssertTrue(leave.waitForExistence(timeout: 8))
        leave.buttons["Sign out"].tap()
        XCTAssertTrue(again.staticTexts["welcome-line"].waitForExistence(timeout: 15), "signed out: the first screen")
        sleep(2)
        again.terminate()
        let next = launch(env: ["VIRT_TEST_HTML": Self.friendsPage, "VIRT_FRIEND_TOKEN": token, "VIRT_PUSH_PERMISSION": "allowed"],
                          args: ["-uitest-door-friend", "-uitest-push"], reset: false)
        XCTAssertTrue(pageUp(next), status(next))
        XCTAssertTrue(waitStatus(next, contains: "push allowed · token abababab · posts 1"), "forgotten on sign-out, so sent again: \(status(next))")
    }

    /// A tapped Friends push (`VIRT_TEST_PUSH_TAP` stands in for one, through the same code as a real tap): its `p` reaches
    /// the page as `kinetic:link` through the held link, at a cold launch (held until the page's first message) and with
    /// the page up; a `p` that isn't Friends or a friend's link is ignored. The page moving to Friends clears Friends'
    /// delivered notifications.
    func testATappedPushReachesThePage() {
        let token = "uitestfriendsession0123456789"
        let tap = { (p: String) in #"{"aps":{"alert":{"title":"Sam","body":"wants to be friends"},"thread-id":"virt.friends"},"p":"\#(p)"}"# }
        let app = launch(env: ["VIRT_TEST_HTML": Self.friendsPage, "VIRT_FRIEND_TOKEN": token, "VIRT_TEST_PUSH_TAP": tap("/friends")],
                         args: ["-uitest-door-friend"])
        let web = app.webViews["studio"]
        XCTAssertTrue(pageUp(app), status(app))
        XCTAssertTrue(web.staticTexts["link: /friends"].waitForExistence(timeout: 10), "a cold launch's tap reached the page: \(status(app))")
        XCTAssertTrue(waitStatus(app, contains: "link none · links sent 1"), "handed over once: \(status(app))")
        XCTAssertTrue(status(app).contains("tap /friends"), status(app))
        // the page on Friends, Virt in front: Friends' delivered notifications go
        web.buttons["Friends tab"].tap()
        XCTAssertTrue(waitStatus(app, contains: "cleared 1", 8), status(app))
        sleep(1)
        shot("push-tap-friends")

        // with the page up: a path that isn't Friends or a friend's link is ignored
        app.terminate()
        let bad = launch(env: ["VIRT_TEST_HTML": Self.friendsPage, "VIRT_FRIEND_TOKEN": token, "VIRT_TEST_PUSH_TAP": tap("/profile"),
                               "VIRT_TEST_PUSH_AFTER": "4"], args: ["-uitest-door-friend"])
        XCTAssertTrue(pageUp(bad), status(bad))
        XCTAssertTrue(waitStatus(bad, contains: "tap ignored", 15), status(bad))
        XCTAssertTrue(bad.webViews["studio"].staticTexts["link: none"].exists)
        XCTAssertTrue(status(bad).contains("links sent 0"), status(bad))

        // with the page up: a friend's link from a push goes straight to it
        bad.terminate()
        let warm = launch(env: ["VIRT_TEST_HTML": Self.friendsPage, "VIRT_FRIEND_TOKEN": token, "VIRT_TEST_PUSH_TAP": tap("/f/Ab12-cd?s=x_Y-9"),
                                "VIRT_TEST_PUSH_AFTER": "4"], args: ["-uitest-door-friend"])
        XCTAssertTrue(pageUp(warm), status(warm))
        XCTAssertTrue(warm.webViews["studio"].staticTexts["link: /f/Ab12-cd?s=x_Y-9"].waitForExistence(timeout: 15), status(warm))
    }

    // MARK: - Training's screens inside the app (tyleralocke#822)

    /// Bundled mode (`-uitest-bundle`: the test build makes a tiny bundle of its own, with this stand-in page as its
    /// front page): Training loads from virt-app://train/ with no network, its script comes from the bundle with the
    /// right type, a file that isn't in the manifest is a 404, the session is handed over, the page is told it's
    /// bundled and where its API is, the kinetic bridge works both ways, and the page's own "Sign out here" signs
    /// Virt out too.
    func testBundledTrainingLoadsFromInsideTheApp() {
        let token = "uitestfriendsession0123456789"
        let app = launch(env: ["VIRT_TEST_HTML": Self.bundledPage, "VIRT_FRIEND_TOKEN": token], args: ["-uitest-door-friend", "-uitest-bundle"])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20), "the kinetic bridge on the bundled page: \(status(app))")
        XCTAssertTrue(waitStatus(app, contains: "page virt-app://train/"), status(app))
        XCTAssertTrue(status(app).contains("bundle fixture-1"), status(app))
        XCTAssertTrue(status(app).contains("door friend"), status(app))
        XCTAssertTrue(web.staticTexts["origin: virt-app://train"].exists, "the page's own address")
        XCTAssertTrue(web.staticTexts["session: handed over"].exists, "the session, before the page's scripts")
        XCTAssertTrue(web.staticTexts["app: bundled, build ok"].exists, "window.kineticApp says bundled and the build number")
        XCTAssertTrue(web.staticTexts["api: https://app.virtstrength.com, https://app.virtstrength.com"].exists,
                      "window.VIRT_API_BASE and window.T2P_API_BASE: Virt's own address")
        XCTAssertTrue(web.staticTexts["script: loaded"].waitForExistence(timeout: 10), "a script file from the bundle ran")
        XCTAssertTrue(web.staticTexts["missing: 404"].waitForExistence(timeout: 10), "a path that isn't in the manifest is a 404")
        sleep(1)
        shot("bundled-today")

        web.buttons["Start rest"].tap()
        allowAlerts()
        XCTAssertTrue(waitStatus(app, contains: "timer rest:"), status(app))
        XCTAssertTrue(status(app).contains("alerts 1"), "the alert at zero: \(status(app))")
        XCTAssertTrue(status(app).contains("workout Full body A"), status(app))
        app.buttons["dbg-add15"].tap()
        XCTAssertTrue(web.staticTexts["command: add15"].waitForExistence(timeout: 10), "a lock-screen button reaches the bundled page")
        web.buttons["Finish"].tap()
        XCTAssertTrue(waitStatus(app, contains: "timer none"), status(app))

        // 9 seconds on, the bundle is still the one in use: its first message called the start watch off
        sleep(9)
        XCTAssertTrue(status(app).contains("bundle fixture-1"), status(app))
        XCTAssertFalse(status(app).contains("failed"), status(app))

        let signOut = web.buttons["Sign out here"]
        XCTAssertTrue(signOut.waitForExistence(timeout: 10), status(app))
        signOut.tap()
        // the sign-out's own signals, waited for like the rest of this test (it flaked on a fixed 10 s, Nov 28): Virt
        // leaves the friend's door (the status line stops saying so, then hides under the first screen), and the first
        // screen is up
        let end = Date().addingTimeInterval(20)
        while Date() < end, status(app).contains("door friend") { usleep(300_000) }
        let welcome = app.staticTexts["welcome-line"]
        if !welcome.waitForExistence(timeout: 10) { shot("bundled-sign-out-missing") }
        XCTAssertTrue(welcome.exists, "signed out from the bundled page: the first screen: \(status(app))")
    }

    /// A guest in bundled mode: "Try a workout" opens virt-app://train/try with no session. A link to the site's
    /// Privacy page opens the bundle's own copy, and a link to anywhere else goes to Safari, never inside.
    func testBundledGuestPrivacyAndOutsideLinks() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.bundledPage], args: ["-uitest-door-none", "-uitest-bundle"])
        let tryIt = app.buttons["try-workout"]
        XCTAssertTrue(tryIt.waitForExistence(timeout: 15), "Try a workout, on the first screen")
        tryIt.tap()
        XCTAssertTrue(waitStatus(app, contains: "door friend guest", 15), status(app))
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20), "the bridge works for a bundled guest: \(status(app))")
        XCTAssertTrue(status(app).contains("page virt-app://train/try"), status(app))
        XCTAssertTrue(web.staticTexts["session: none"].exists, "no session: a guest has no account")
        XCTAssertTrue(web.staticTexts["app: bundled, build ok"].exists)

        web.links["Privacy"].tap()
        XCTAssertTrue(web.staticTexts["privacy: from the bundle"].waitForExistence(timeout: 10), "the site's Privacy link opens the bundle's page: \(status(app))")
        XCTAssertTrue(waitStatus(app, contains: "page virt-app://train/privacy", 5), status(app))
        XCTAssertEqual(app.state, .runningForeground, "nothing was sent to Safari")
        sleep(1)
        shot("bundled-privacy")

        web.links["Outside"].tap()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 30), "an outside link opens in Safari")
        app.activate()
        XCTAssertTrue(waitStatus(app, contains: "page virt-app://train/privacy", 15), "and never loaded inside: \(status(app))")
    }

    /// A bundle whose page never speaks on the bridge (a broken version): after 8 seconds Virt marks it failed and
    /// goes back; with nothing older here, that's the website, as before bundles.
    func testABundleThatDoesNotStartFallsBack() {
        let token = "uitestfriendsession0123456789"
        let app = launch(env: ["VIRT_TEST_HTML": Self.friendPage, "VIRT_FRIEND_TOKEN": token], args: ["-uitest-door-friend", "-uitest-bundle"])
        XCTAssertTrue(waitStatus(app, contains: "bundle none (failed fixture-1)", 30), "the silent bundle was given up on: \(status(app))")
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20), status(app))
        XCTAssertTrue(waitStatus(app, contains: "page https://app.virtstrength.com/"), "the website, Virt's own address: \(status(app))")
        XCTAssertTrue(web.staticTexts["session: handed over"].exists, "and the session still reaches it")
        XCTAssertFalse(status(app).contains("offline screen"), status(app))
    }

    /// With no way to reach the studio: the plain offline screen, and Retry.
    func testOfflineScreenAndRetry() {
        let app = launch(env: ["VIRT_START_URL": "https://virt-offline-check.invalid/"])
        let retry = app.buttons["retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 30), "the offline screen shows: \(status(app))")
        XCTAssertTrue(app.staticTexts["Can't reach the studio"].exists)
        shot("offline")
        retry.tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 30), "Retry tries again and lands on the same screen while still offline")
    }

    /// The bridge end to end, with a stand-in page that talks exactly like studio Training.
    func testBridgeTimerLiveActivityAndButtons() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.page])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20), "the page sees the kinetic handler")
        XCTAssertTrue(waitStatus(app, contains: "awake off"), status(app))

        web.buttons["Start rest"].tap()
        allowAlerts()
        XCTAssertTrue(waitStatus(app, contains: "timer rest:"), status(app))
        XCTAssertTrue(status(app).contains("alerts 1"), "one alert at the exact zero: \(status(app))")
        XCTAssertTrue(status(app).contains("awake on"), "the screen stays on: \(status(app))")
        XCTAssertTrue(status(app).contains("workout Bridge test"), status(app))
        shot("bridge-rest")

        // a lock-screen button: the app applies it and hands it to the page, which answers with the new end
        let before = endsAt(app) ?? 0
        app.buttons["dbg-add15"].tap()
        XCTAssertTrue(web.staticTexts["command: add15"].waitForExistence(timeout: 10), "the page got kinetic:command")
        XCTAssertTrue(waitStatus(app, contains: "ends at \(before + 15)", 5), "+15 moved the end 15 s: \(before), then \(status(app))")
        app.buttons["dbg-pause"].tap()
        XCTAssertTrue(web.staticTexts["command: pause"].waitForExistence(timeout: 10))
        XCTAssertTrue(waitStatus(app, contains: "paused"), status(app))
        XCTAssertTrue(status(app).contains("alerts 0"), "no alert while paused: \(status(app))")
        app.buttons["dbg-resume"].tap()
        XCTAssertTrue(waitStatus(app, contains: "running"), status(app))
        let activityOn = status(app).contains("activity on")

        // the Live Activity: the Dynamic Island from the home screen, then the lock-screen view in Notification Center
        XCUIDevice.shared.press(.home)
        sleep(3)
        shot("dynamic-island")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.005))
        top.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.7)))
        sleep(3)
        shot("live-activity")
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()

        XCTAssertTrue(web.buttons["Finish"].waitForExistence(timeout: 10))
        web.buttons["Finish"].tap()
        XCTAssertTrue(waitStatus(app, contains: "timer none"), status(app))
        XCTAssertTrue(waitStatus(app, contains: "awake off"), "a saved workout lets the screen sleep: \(status(app))")
        XCTAssertTrue(status(app).contains("alerts 0"), status(app))
        XCTAssertTrue(activityOn, "the Live Activity started")
    }

    /// The zero sound with the phone locked (Tyler, Nov 27): the sound keeper follows the timer. The test build's
    /// `-uitest-keeper-away` counts the app as away, so the status line can be read with it open: on with a zero
    /// scheduled while resting, nothing scheduled while paused or after a skip, off when the workout ends. No
    /// notification permission is asked when a workout starts (the timer has no notifications).
    func testSoundKeeperFollowsTheTimer() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.page], args: ["-uitest-keeper-away"])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20))
        XCTAssertTrue(waitStatus(app, contains: "sound keeper off"), "no workout, no keeper: \(status(app))")

        web.buttons["Start rest"].tap()
        XCTAssertTrue(waitStatus(app, contains: "timer rest:"), status(app))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertFalse(springboard.alerts.buttons["Allow"].waitForExistence(timeout: 3), "no notification ask for a workout")
        XCTAssertTrue(waitStatus(app, contains: "sound keeper on", 10), "the keeper runs in a workout: \(status(app))")
        let end = endsAt(app) ?? 0
        // Chime: the green light's count-in starts 3 s before the zero (Nov 27)
        XCTAssertTrue(status(app).range(of: #"cue \d+"#, options: .regularExpression) != nil, "a zero scheduled: \(status(app))")
        if let r = status(app).range(of: #"cue \d+"#, options: .regularExpression), let cue = Int(status(app)[r].dropFirst(4)) {
            XCTAssertTrue(abs(cue - (end - 3)) <= 1, "the count-in starts 3 s before the zero: cue \(cue), ends \(end)")
        }
        shot("keeper-on")

        app.buttons["dbg-pause"].tap()
        XCTAssertTrue(waitStatus(app, contains: "paused"), status(app))
        XCTAssertTrue(waitStatus(app, contains: "cue none", 5), "nothing to play while paused: \(status(app))")
        XCTAssertTrue(status(app).contains("sound keeper on"), "still the workout: \(status(app))")

        app.buttons["dbg-resume"].tap()
        XCTAssertTrue(waitStatus(app, contains: "running"), status(app))
        XCTAssertTrue(status(app).range(of: #"cue \d+"#, options: .regularExpression) != nil, "the zero is back: \(status(app))")

        app.buttons["dbg-skip"].tap()
        XCTAssertTrue(waitStatus(app, contains: "cue none", 5), "skipped: nothing ahead: \(status(app))")

        web.buttons["Finish"].tap()
        XCTAssertTrue(waitStatus(app, contains: "sound keeper off"), "the workout's over: \(status(app))")
        XCTAssertTrue(status(app).contains("cue none"), status(app))
    }

    /// The real trip, with the keeper off (Tyler, Dec 12, b8bbb1e: switching apps mid-workout quieted, then stopped, his
    /// music): Virt leaves the screen mid-rest and the keeper never starts, so Virt doesn't touch the audio session
    /// while away; the timer keeps going and the Live Activity still shows it. Back on the screen the app plays its own
    /// sounds, as before. Only `-uitest-keeper-away` still runs the keeper (`testSoundKeeperFollowsTheTimer`).
    func testSoundKeeperStaysOffWhenVirtLeavesTheScreen() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.page])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20))
        web.buttons["Start rest"].tap()
        XCTAssertTrue(waitStatus(app, contains: "timer rest:"), status(app))
        XCTAssertTrue(status(app).contains("sound keeper off"), "on the screen, the app chimes itself: \(status(app))")
        XCUIDevice.shared.press(.home)
        sleep(3)
        app.activate()
        XCTAssertTrue(waitStatus(app, contains: "timer rest:", 10), "the rest kept going while away: \(status(app))")
        XCTAssertTrue(status(app).contains("sound keeper off"), status(app))
        XCTAssertTrue(status(app).contains("keeper-seen none"), "it never ran while away: \(status(app))")
        XCTAssertTrue(status(app).contains("activity on"), "the Live Activity still shows the timer: \(status(app))")
        web.buttons["Finish"].tap()
        XCTAssertTrue(waitStatus(app, contains: "timer none"), status(app))
    }

    // MARK: - Today, reminders, Siri's commands and the set haptic

    /// The page's `today` reaches Virt (status line, shared store), the friendly reminders ask comes once, a logged set
    /// taps, and Siri's two commands reach the page (a rest starts at once and the page takes it over).
    func testTodayRemindersAndCommands() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.page])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20))

        web.buttons["Post today"].tap()
        XCTAssertTrue(waitStatus(app, contains: "today Legs A"), status(app))
        let ask = app.buttons["remind-yes"]
        if !ask.waitForExistence(timeout: 10) { shot("reminder-ask-missing") }
        XCTAssertTrue(ask.exists, "the friendly ask, the first time: \(status(app))")
        sleep(1)
        shot("reminder-ask")
        ask.tap()
        allowAlerts()
        XCTAssertTrue(waitStatus(app, contains: "reminders 6") || waitStatus(app, contains: "reminders 7", 5), status(app))
        XCTAssertFalse(status(app).contains("store not saved"), status(app))

        web.buttons["Post done"].tap()
        XCTAssertTrue(waitStatus(app, contains: "today Legs A done"), status(app))
        XCTAssertTrue(waitStatus(app, contains: "reminders 6"), "today's is skipped once done: \(status(app))")
        XCTAssertFalse(ask.exists, "asked once only")

        web.buttons["Log set"].tap()
        XCTAssertTrue(waitStatus(app, contains: "taps 1"), "a light tap for a logged set: \(status(app))")

        app.buttons["dbg-start"].tap()
        XCTAssertTrue(web.staticTexts["command: startToday"].waitForExistence(timeout: 10), status(app))
        app.buttons["dbg-rest"].tap()
        XCTAssertTrue(web.staticTexts["command: rest 90"].waitForExistence(timeout: 10), status(app))
        XCTAssertTrue(waitStatus(app, contains: "timer rest:"), "the page's rest took over from Virt's: \(status(app))")
        XCTAssertTrue(status(app).contains("alerts 1"), status(app))
        shot("commands")

        // Virt's settings sheet (the Home Screen quick action and virt://settings open it the same way)
        app.buttons["dbg-settings"].tap()
        let settings = app.buttons["settings-done"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "the settings sheet opens")
        sleep(1)
        shot("settings")
        app.swipeUp()
        sleep(1)
        shot("settings-2")
        app.buttons["settings-done"].tap()
    }

    /// "Any days" (Dec 4, `trainingDays: []`): the first-time ask offers the streak's morning nudge, with no day
    /// reminders, and the settings sheet says "Any days" instead of naming days.
    func testAnyDaysReminders() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.page])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20))
        web.buttons["Post any days"].tap()
        XCTAssertTrue(waitStatus(app, contains: "today Legs A"), status(app))
        let ask = app.buttons["remind-yes"]
        if !ask.waitForExistence(timeout: 10) { shot("reminder-ask-anydays-missing") }
        XCTAssertTrue(ask.exists, "any days: the ask still comes: \(status(app))")
        XCTAssertTrue(app.staticTexts["A nudge to keep your streak?"].exists)
        sleep(1)
        shot("reminder-ask-anydays")
        ask.tap()
        allowAlerts()
        XCTAssertTrue(waitStatus(app, contains: "reminders 0"), "no day reminders, and the streak isn't at risk: \(status(app))")
        app.buttons["dbg-settings"].tap()
        XCTAssertTrue(app.buttons["settings-done"].waitForExistence(timeout: 10), "the settings sheet opens")
        let toggle = app.switches["reminders-toggle"]
        if !toggle.exists { app.swipeUp() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.label, "Streak reminder")
        // The note sits under the switch, and a list only builds the rows on screen: bring it up before reading it.
        let note = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Any days, so no day reminders'")).firstMatch
        if !note.waitForExistence(timeout: 3) { app.swipeUp() }
        if !note.waitForExistence(timeout: 5) { shot("settings-anydays-missing") }
        XCTAssertTrue(note.exists, "the note under the switch says any days: \(status(app))")
        sleep(1)
        shot("settings-anydays")
        app.buttons["settings-done"].tap()
    }

    /// Routes that pass the same stretch more than once (Jan 1, 2027), for looking at: the full-screen map, the live map
    /// and the page's pictures, dark then light.
    func testRouteGallery() {
        let app = launch(args: ["-uitest-routes"])
        for theme in ["dark", "light"] {
            for page in ["street", "block", "pond", "eight", "live", "pictures"] {
                sleep(page == "live" ? 12 : 4)
                shot("route-\(page)-\(theme)")
                XCTAssertTrue(app.buttons["route-next"].exists)
                app.buttons["route-next"].tap()
            }
        }
    }

    /// The widgets' own views at real size (a UI test can't add a widget to the Home Screen).
    func testWidgetGallery() {
        let app = launch(args: ["-uitest-widgets"])
        sleep(2)
        shot("widgets-home")
        app.buttons["Lock"].tap()
        sleep(1)
        shot("widgets-lock")
        app.buttons["StandBy"].tap()
        sleep(1)
        shot("widgets-standby")
        app.buttons["Activity"].tap()
        sleep(1)
        shot("widgets-activity")
        app.swipeUp()
        sleep(1)
        shot("widgets-activity-2")
        app.swipeUp()
        sleep(1)
        shot("widgets-activity-3")
        app.swipeUp()
        sleep(1)
        shot("widgets-activity-4")
        // "any days" (Dec 4, trainingDays []): never "Rest day" or "0 of 0"
        app.buttons["Any days"].tap()
        sleep(1)
        app.swipeDown()  // from the top, whatever the last page's scroll
        app.swipeDown()
        sleep(1)
        shot("widgets-anydays")
        app.swipeUp()
        sleep(1)
        shot("widgets-anydays-2")
        XCTAssertFalse(app.staticTexts["Rest day"].exists, "any days: no rest day by the calendar")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'of 0'")).firstMatch.exists, "never 0 of 0")
        // a day-old message with set days (Dec 6, C8): never "Rest day" or "Training day" by the calendar
        app.buttons["Day old"].tap()
        sleep(1)
        app.swipeDown()
        app.swipeDown()
        sleep(1)
        shot("widgets-dayold")
        app.swipeUp()
        sleep(1)
        shot("widgets-dayold-2")
        for word in ["Rest day", "Training day", "Legs A"] {
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", word)).firstMatch.exists,
                           "day old: no \(word)")
        }
        // fasting (Dec 15): hours left, the last minutes, a 3-day fast on day 2, next later today and tomorrow, nothing
        app.buttons["Fasting"].tap()
        sleep(1)
        app.swipeDown()
        app.swipeDown()
        sleep(1)
        shot("widgets-fasting")
        app.swipeUp()
        sleep(1)
        shot("widgets-fasting-2")
        app.swipeUp()
        sleep(1)
        shot("widgets-fasting-3")
        app.swipeUp()
        sleep(1)
        shot("widgets-fasting-4")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'No fast running'")).firstMatch.exists,
                      "nothing known: a quiet No fast running")
    }

    /// Log set (wayloncore/tyleralocke#573): the page names the next set, the Live Activity shows it between sets,
    /// and Log set reaches the page, which logs it and starts the rest (shown at once, before the page answers).
    func testLogSetFromTheLockScreen() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.page])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20), "the page sees the kinetic handler")
        web.buttons["Open exercise"].tap()
        allowAlerts()
        XCTAssertTrue(waitStatus(app, contains: "next Chest press machine · set 2 of 4 · 105 × 10"), status(app))
        XCTAssertTrue(status(app).contains("timer none"), status(app))
        XCTAssertTrue(waitStatus(app, contains: "activity on", 5), "between sets, the activity shows the next set: \(status(app))")
        XCUIDevice.shared.press(.home)
        sleep(3)
        shot("logset-island")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.005))
        top.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.7)))
        sleep(3)
        shot("logset-between")
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()

        // Log set (the same path as the Live Activity's button)
        XCTAssertTrue(app.buttons["dbg-log"].waitForExistence(timeout: 10))
        app.buttons["dbg-log"].tap()
        XCTAssertTrue(web.staticTexts["logged: 1"].waitForExistence(timeout: 10), "the page logged the set")
        XCTAssertTrue(web.staticTexts["command: log"].exists)
        XCTAssertTrue(waitStatus(app, contains: "timer rest:"), "the page's rest took over: \(status(app))")
        XCTAssertTrue(waitStatus(app, contains: "next Chest press machine · set 3 of 4 · 105 × 10"), status(app))
        XCTAssertTrue(status(app).contains("alerts 1"), status(app))
        XCUIDevice.shared.press(.home)
        sleep(3)
        top.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.7)))
        sleep(3)
        shot("logset-resting")
        XCUIDevice.shared.press(.home)
        sleep(1)
        // the Dynamic Island expanded (a long press on it), the rest with the next set under the buttons
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)).press(forDuration: 1.2)
        sleep(2)
        shot("logset-island-expanded")
        app.activate()

        XCTAssertTrue(web.buttons["Finish"].waitForExistence(timeout: 10))
        web.buttons["Finish"].tap()
        XCTAssertTrue(waitStatus(app, contains: "next none"), status(app))
        XCTAssertTrue(waitStatus(app, contains: "activity off"), status(app))
    }

    /// One press is one set (Tyler, Nov 24: Log set on the lock screen logged a whole exercise): three presses in the
    /// same moment reach the page as one `log`, with its own id, and the page logs one set.
    func testABurstOfLogSetPressesLogsOneSet() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.page])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20), "the page sees the kinetic handler")
        web.buttons["Open exercise"].tap()
        allowAlerts()
        XCTAssertTrue(waitStatus(app, contains: "next Chest press machine · set 2 of 4 · 105 × 10"), status(app))
        XCTAssertTrue(app.buttons["dbg-log3"].waitForExistence(timeout: 10))
        app.buttons["dbg-log3"].tap()
        XCTAssertTrue(web.staticTexts["logged: 1"].waitForExistence(timeout: 10), "the page logged a set")
        XCTAssertTrue(web.staticTexts["log id: yes"].exists, "the log carried its own id")
        sleep(2)
        XCTAssertFalse(web.staticTexts["logged: 2"].exists, "one set for the burst, not three")
        XCTAssertTrue(waitStatus(app, contains: "next Chest press machine · set 3 of 4 · 105 × 10"), status(app))
        XCTAssertTrue(web.buttons["Finish"].waitForExistence(timeout: 10))
        web.buttons["Finish"].tap()
        XCTAssertTrue(waitStatus(app, contains: "next none"), status(app))
    }

    /// Tyler, Nov 27: "instead of the word rest between workouts I want next exercise starts in: ... but in between
    /// reps/sets it's still rest". The Live Activity's name for a rest: "Rest" between sets of the same exercise (Log
    /// set's own rest, then the page's), "Next exercise" before a different one, shown on the Lock Screen's view and in
    /// the expanded Dynamic Island at their real widths.
    func testARestBeforeTheNextExerciseSaysSo() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.page])
        let web = app.webViews["studio"]
        XCTAssertTrue(pageUp(app), "the page loaded and sees the handler: \(status(app))")
        web.buttons["Open exercise"].tap()
        XCTAssertTrue(waitStatus(app, contains: "next Chest press machine · set 2 of 4 · 105 × 10"), status(app))
        XCTAssertTrue(app.buttons["dbg-log"].waitForExistence(timeout: 10))
        app.buttons["dbg-log"].tap()
        XCTAssertTrue(web.staticTexts["logged: 1"].waitForExistence(timeout: 10), "the page logged the set")
        XCTAssertTrue(waitStatus(app, contains: "timer rest:"), "the page's rest took over: \(status(app))")
        XCTAssertTrue(waitStatus(app, contains: "label Rest · "), "another set of the same exercise: Rest: \(status(app))")

        web.buttons["Next exercise rest"].tap()
        XCTAssertTrue(waitStatus(app, contains: "label Next exercise · "), "before a different exercise: \(status(app))")
        XCTAssertTrue(waitStatus(app, contains: "activity on", 5), status(app))
        // at real width: the Lock Screen's view in Notification Center, then the expanded Dynamic Island
        XCUIDevice.shared.press(.home)
        sleep(3)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.005))
        top.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.7)))
        sleep(3)
        shot("next-exercise-live-activity")
        XCUIDevice.shared.press(.home)
        sleep(1)
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)).press(forDuration: 1.2)
        sleep(2)
        shot("next-exercise-island-expanded")
        app.activate()
        XCTAssertTrue(web.buttons["Finish"].waitForExistence(timeout: 10))
        web.buttons["Finish"].tap()
        XCTAssertTrue(waitStatus(app, contains: "timer none"), status(app))
    }

    /// Tyler, Nov 25: Log set from the lock screen with no Face ID. The simulator can't lock and press a Live Activity
    /// button, so this checks what can be: every button's intent runs locked and never opens the app (read from the
    /// real types), what a press reads is kept readable with the phone locked, and a press made while the page is asleep
    /// (or before iOS has made a screen for Virt) is held and reaches the page once it's up, as one set.
    func testLockScreenButtonsNeverAskToUnlock() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.page])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20), "the page sees the kinetic handler")
        XCTAssertTrue(waitStatus(app, contains: "intents ok", 5), "every button's intent: \(status(app))")
        XCTAssertTrue(status(app).contains("locked-read ok"), "readable with the phone locked: \(status(app))")
        web.buttons["Open exercise"].tap()
        allowAlerts()
        XCTAssertTrue(waitStatus(app, contains: "next Chest press machine · set 2 of 4 · 105 × 10"), status(app))
        XCTAssertTrue(status(app).contains("held 0"), status(app))
        XCTAssertTrue(app.buttons["dbg-logheld"].waitForExistence(timeout: 10))
        app.buttons["dbg-logheld"].tap()
        XCTAssertTrue(waitStatus(app, contains: "held 1", 5), "the press waits for the page: \(status(app))")
        XCTAssertTrue(status(app).contains("timer virt-rest:"), "its rest started with the page asleep: \(status(app))")
        XCTAssertFalse(web.staticTexts["logged: 1"].exists, "not handed to a sleeping page")
        // the page wakes when the test says (no timer racing the checks above)
        app.buttons["dbg-wake"].tap()
        XCTAssertTrue(web.staticTexts["logged: 1"].waitForExistence(timeout: 10), "handed over once the page was up: \(status(app))")
        XCTAssertTrue(web.staticTexts["log id: yes"].exists, "with its own id")
        XCTAssertTrue(waitStatus(app, contains: "held 0", 5), status(app))
        XCTAssertTrue(waitStatus(app, contains: "next Chest press machine · set 3 of 4 · 105 × 10"), "one set, not two: \(status(app))")
        sleep(2)
        XCTAssertFalse(web.staticTexts["logged: 2"].exists, "handed over once")
        XCTAssertTrue(status(app).contains("locked-read ok"), "still readable locked after the saves: \(status(app))")
        XCTAssertTrue(web.buttons["Finish"].waitForExistence(timeout: 10))
        web.buttons["Finish"].tap()
        XCTAssertTrue(waitStatus(app, contains: "next none"), status(app))
    }

    /// The intro's pictures, held still (the test build's VIRT_INTRO_AT and VIRT_UNLOCK_AT, seconds into the fade in
    /// and the fade out): the cream V fading in, held, and fading to black (a still since Dec 2026).
    func testIntroFrames() {
        let frames: [(String, [String: String])] = [
            ("intro-1-fade-in", ["VIRT_INTRO_AT": "0.2"]),
            ("intro-2-held", ["VIRT_INTRO_AT": "0.8"]),
            ("unlock-1-fading", ["VIRT_UNLOCK_AT": "0.2"]),
        ]
        for (name, env) in frames {
            let app = XCUIApplication()
            app.launchArguments = ["-uitest", "-uitest-reset"]
            app.launchEnvironment = env.merging(["VIRT_TEST_HTML": Self.page]) { a, _ in a }
            app.launch()
            XCTAssertTrue(app.otherElements["intro"].waitForExistence(timeout: 15), name)
            sleep(2)
            shot(name)
            app.terminate()
        }
    }

    /// No lock (Tyler, Nov 28: "the phone might need the Face ID to log in with Apple, but not to log into the app
    /// ever"): a fresh launch fades the V in, holds it, fades it to black, and lands in Training by itself. Nothing asks for Face ID or the passcode on the way: no Unlock button, no system prompt.
    func testAFreshLaunchGoesStraightIntoTraining() {
        // the intro at a quarter of its speed (about 4.4 s before the fade out), so the test sees it on a slow
        // simulator: the still intro is under 2 s at full speed
        let app = launch(env: ["VIRT_TEST_HTML": Self.page, "VIRT_INTRO_RATE": "0.25"], waitForIntro: false)
        let intro = app.otherElements["intro"]
        XCTAssertTrue(intro.waitForExistence(timeout: 10), "the intro first")
        usleep(1_000_000)
        shot("launch-1-v")
        _ = waitIntro(app, "unlock", 8)  // for the picture; the order is checked on the status line below
        usleep(500_000)
        shot("launch-2-fade-out")
        XCTAssertTrue(intro.waitForNonExistence(timeout: 15), "the intro plays into Training by itself: \(introStage(app))")
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 10), "Training, with nothing to answer")
        XCTAssertTrue(studioShows(app))
        XCTAssertTrue(waitStatus(app, contains: "intro launch>unlock>done · ", 5), "the V in, the V out, Training: \(status(app))")
        XCTAssertFalse(app.buttons["unlock"].exists, "no Unlock button anywhere")
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists, "no system prompt")
        sleep(1)
        shot("launch-3-training")
    }

    /// A tap skips to the V: the fade to black follows, then Training.
    func testATapSkipsTheIntro() {
        // the fade in and hold at a fifth of their speed (about 5.5 s), so the tap lands during them on a slow simulator
        let app = launch(env: ["VIRT_TEST_HTML": Self.page, "VIRT_INTRO_RATE": "0.2"], waitForIntro: false)
        let skip = app.descendants(matching: .any)["skip-intro"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10), "the intro can be skipped")
        XCTAssertEqual(introStage(app), "launch")
        skip.tap()
        XCTAssertTrue(app.webViews["studio"].staticTexts["handler: yes"].waitForExistence(timeout: 8),
                      "the fade to black, then Training, before the slowed fade in would have ended")
        XCTAssertTrue(waitStatus(app, contains: "intro launch>unlock>done · ", 5), "skipped to the fade out: \(status(app))")
    }

    /// Reduce Motion: no video at all, straight into Training.
    func testReduceMotionHasNoVideo() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.page], waitForIntro: false, args: ["-uitest-reduce-motion"])
        XCTAssertTrue(app.webViews["studio"].staticTexts["handler: yes"].waitForExistence(timeout: 10))
        XCTAssertTrue(studioShows(app))
        XCTAssertTrue(waitStatus(app, contains: "intro done · ", 5), "no intro: \(status(app))")
        XCTAssertFalse(app.otherElements["intro"].exists)
    }

    // MARK: - The app switcher's cover (no lock)

    /// The app switcher's picture shows the cover, not Training; coming back lifts it, with nothing to answer.
    func testAppSwitcherCoverAndAQuickTrip() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.page])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20))
        // swipe up from the bottom edge and hold: the app switcher
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.998))
        bottom.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)),
                     withVelocity: .slow, thenHoldForDuration: 1.2)
        sleep(2)
        shot("app-switcher")
        // the simulator's own way in, too: home twice, quickly
        XCUIDevice.shared.press(.home)
        sleep(1)
        XCUIDevice.shared.press(.home)
        usleep(150_000)
        XCUIDevice.shared.press(.home)
        sleep(2)
        shot("app-switcher-2")
        app.activate()
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 10), "back in Training")
        XCTAssertFalse(app.otherElements["privacy-cover"].exists, "the cover lifted")
        XCTAssertFalse(app.otherElements["intro"].exists, "no intro on the way back")
        XCTAssertTrue(studioShows(app))
    }

    /// A phone that had build 100's Lock after set to Right away (that stored value stays on the phone, unread, for a
    /// rollback; `-lock.after now` puts it there): coming back, mid-workout or not, is straight into Training, the same
    /// page, with no intro and nothing to answer.
    func testComingBackNeverAsksEvenWithBuild100sLockSetting() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.page], args: ["-lock.after", "now"])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20))
        web.buttons["Start rest"].tap()
        XCTAssertTrue(waitStatus(app, contains: "timer rest:"), status(app))

        XCUIDevice.shared.press(.home)
        sleep(4)
        app.activate()
        XCTAssertTrue(web.buttons["Finish"].waitForExistence(timeout: 10), "mid-workout: straight back in")
        XCTAssertFalse(app.otherElements["intro"].exists, "no intro on the way back")

        web.buttons["Finish"].tap()
        XCTAssertTrue(waitStatus(app, contains: "timer none"), status(app))
        XCUIDevice.shared.press(.home)
        sleep(4)
        app.activate()
        XCTAssertTrue(web.buttons["Finish"].waitForExistence(timeout: 10), "no workout: straight back in too, the same page")
        XCTAssertTrue(studioShows(app))
        XCTAssertFalse(app.otherElements["intro"].exists)
        XCTAssertFalse(app.otherElements["privacy-cover"].exists, "the cover lifted")
        XCTAssertFalse(app.buttons["unlock"].exists, "no Unlock button")
        XCTAssertTrue(status(app).contains("intro launch>unlock>done · "), "the intro played once, at launch: \(status(app))")
        shot("back-no-lock")
    }

    // MARK: - Settings through the bridge (the You tab)

    /// The page's You tab and Virt's settings sheet are two views of the same values: the page reads
    /// `kineticApp.prefs` at load (with no `lockAfter`: Virt has no lock since Nov 28), changes one with
    /// `{ type: 'pref' }`, and hears `kinetic:prefs` back; an older page's Lock after and a bad value are ignored; the
    /// next load starts with the new value; the sheet shows it; and the page's sign out signs out with no second
    /// confirmation (the page asked already), while Delete account isn't offered on this door at all.
    func testThePageChangesASettingAndHearsIt() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.prefsPage])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20), status(app))
        XCTAssertTrue(web.staticTexts["at start: no lock, sounds true, style chime"].exists, "kineticApp.prefs before the page's scripts, no lockAfter")
        XCTAssertTrue(waitStatus(app, contains: "prefs sent"), status(app))
        sleep(2)
        let sentBefore = prefsSent(app)
        shot("prefs-start")

        // an older page's Lock after: ignored quietly (nothing stored, no kinetic:prefs, and still no lockAfter)
        web.buttons["Lock never"].tap()
        sleep(2)
        XCTAssertEqual(prefsSent(app), sentBefore, "no kinetic:prefs for it: \(status(app))")
        XCTAssertFalse(web.staticTexts["now: lock never"].exists, status(app))

        // the style list comes with the prefs (Nov 27: back to three, one plain list), and any id in it can be chosen
        XCTAssertTrue(web.staticTexts["styles: 3, first Chime (), last Classic ()"].exists, "kineticApp.prefs.soundStyles")
        web.buttons["Classic"].tap()
        XCTAssertTrue(waitStatus(app, contains: "style classic"), status(app))
        web.buttons["Glass"].tap()  // a style Virt no longer has: ignored
        sleep(2)
        XCTAssertTrue(status(app).contains("style classic"), status(app))

        // the sheet's list: the chosen one is checked; tapping another chooses it
        app.buttons["dbg-settings"].tap()
        let classic = app.buttons["style-classic"]
        XCTAssertTrue(app.buttons["settings-done"].waitForExistence(timeout: 8))
        for _ in 0..<4 where !classic.isHittable { app.swipeUp() }
        XCTAssertTrue(classic.isSelected, "the page's choice is checked in the sheet")
        shot("sound-styles")
        app.buttons["style-digital"].tap()
        XCTAssertTrue(app.buttons["style-digital"].isSelected)
        XCTAssertFalse(classic.isSelected)
        app.buttons["settings-done"].tap()
        XCTAssertTrue(classic.waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitStatus(app, contains: "style digital"), status(app))

        web.buttons["Sounds off"].tap()
        XCTAssertTrue(web.staticTexts["event: no lock, sounds false"].waitForExistence(timeout: 10), "kinetic:prefs reached the page")
        XCTAssertTrue(web.staticTexts["now: no lock, sounds false"].exists, "kineticApp.prefs is up to date too")

        app.buttons["dbg-reload"].tap()  // the test build loads the stand-in page again
        XCTAssertTrue(web.staticTexts["at start: no lock, sounds false, style digital"].waitForExistence(timeout: 20),
                      "the next load starts with the new values")

        // the native sheet shows the same values
        app.buttons["dbg-settings"].tap()
        let sounds = app.switches["sounds-toggle"]
        XCTAssertTrue(sounds.waitForExistence(timeout: 8), "Virt's settings sheet")
        XCTAssertEqual(sounds.value as? String, "0", "Sounds is off in the sheet too")
        shot("prefs-sheet")
        app.buttons["settings-done"].tap()
        XCTAssertTrue(sounds.waitForNonExistence(timeout: 5))

        // Delete account: not on this door. Sign out from the page: the page asked already (Dec 5, ask once), so
        // Virt signs out at once, with no second alert of its own, back to the first screen
        web.buttons["Delete account"].tap()
        sleep(2)
        XCTAssertFalse(app.alerts.firstMatch.exists, "the studio's door has no Delete account: ignored")
        web.buttons["Sign out"].tap()
        XCTAssertTrue(app.staticTexts["welcome-line"].waitForExistence(timeout: 10), "signed out: the first screen: \(status(app))")
        XCTAssertFalse(app.alerts.firstMatch.exists, "no second confirmation")
        shot("prefs-sign-out")
    }

    // MARK: - Walks (Dec 2026, docs/walk-bridge.md)

    /// The walk bridge end to end with made-up fixes (`-uitest-walk`: a straight walk at 1.4 m/s, no permission asked):
    /// a walk can't start during a workout (`busy`), the page hears `kinetic:walk` with growing meters, a rest can't
    /// start during a walk, Pause and Resume, the Live Activity, and Finish ends it with nothing left behind.
    func testAWalkThroughTheBridge() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.walkPage], args: ["-uitest-walk"])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20), status(app))
        XCTAssertTrue(web.staticTexts["walks: yes"].exists, "kineticApp.walks")

        // a workout going: no walk
        web.buttons["Start rest"].tap()
        XCTAssertTrue(waitStatus(app, contains: "timer rest:"), status(app))
        web.buttons["Start walk"].tap()
        XCTAssertTrue(web.staticTexts["walk: busy"].waitForExistence(timeout: 10), "busy during a workout")
        XCTAssertTrue(status(app).contains("walk none"), status(app))
        web.buttons["Finish rest"].tap()
        XCTAssertTrue(waitStatus(app, contains: "timer none"), status(app))

        web.buttons["Start walk"].tap()
        XCTAssertTrue(web.staticTexts["walk: running"].waitForExistence(timeout: 10), status(app))
        XCTAssertTrue(waitStatus(app, contains: "walk running"), status(app))
        XCTAssertTrue(web.staticTexts["moved: yes"].waitForExistence(timeout: 20), "the meters grow: \(status(app))")
        XCTAssertTrue(waitStatus(app, contains: "activity on", 5), status(app))

        // a rest can't start during a walk
        web.buttons["Start rest"].tap()
        sleep(2)
        XCTAssertTrue(status(app).contains("timer none"), "no timer during a walk: \(status(app))")

        web.buttons["Pause walk"].tap()
        XCTAssertTrue(web.staticTexts["walk: paused"].waitForExistence(timeout: 10), status(app))
        web.buttons["Resume walk"].tap()
        XCTAssertTrue(web.staticTexts["walk: running"].waitForExistence(timeout: 10), status(app))

        // the Live Activity: the Dynamic Island, then the lock-screen view in Notification Center
        XCUIDevice.shared.press(.home)
        sleep(3)
        shot("walk-island")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.005))
        top.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.7)))
        sleep(3)
        shot("walk-live-activity")
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()

        XCTAssertTrue(web.buttons["Finish walk"].waitForExistence(timeout: 10))
        web.buttons["Finish walk"].tap()
        XCTAssertTrue(web.staticTexts["walk: stopped"].waitForExistence(timeout: 10), status(app))
        XCTAssertTrue(waitStatus(app, contains: "walk none"), status(app))
        XCTAssertTrue(waitStatus(app, contains: "activity off"), status(app))
    }

    // MARK: - A walk's first start: iOS's location question (Dec 19, 2026, build 123's first-walk bug)

    /// A number after a word in the status line ("walk-time 2").
    func statusNumber(_ app: XCUIApplication, _ word: String) -> Int? {
        // one read: the line changes between reads (the walk's meters and time tick), so an index found in one read
        // is never used on another
        let line = status(app)
        guard let r = line.range(of: word + " ") else { return nil }
        return Int(line[r.upperBound...].prefix { $0.isNumber })
    }

    /// Location never asked (`VIRT_WALK_PERMISSION=ask` stands in for iOS; its answer, Allow, comes 5 s after the
    /// ask): Start asks and nothing starts while the question is up (no walk, no map, no Live Activity, no event), then
    /// the walk or run starts at the answer, with its time near 0.
    func testAWalkWaitsForTheLocationAnswerThenStarts() {
        let page = Self.walkOrRunPage.replacingOccurrences(of: "__UNIT__", with: "mi").replacingOccurrences(of: "__THEME__", with: "dark")
        let app = launch(env: ["VIRT_TEST_HTML": page, "VIRT_WALK_THEME": "dark", "VIRT_WALK_PERMISSION": "ask", "VIRT_WALK_PERMISSION_AFTER": "5"],
                         args: ["-uitest-walk"])
        let web = app.webViews["studio"]
        XCTAssertTrue(pageUp(app), status(app))
        web.buttons["Start walk or run"].tap()
        XCTAssertTrue(waitStatus(app, contains: "walk asking", 4), status(app))
        // while iOS asks: nothing of the walk exists, so nothing can end
        for _ in 0..<4 {
            let s = status(app)
            if !s.contains("walk asking") { break }
            XCTAssertTrue(s.contains("walkmap down"), "no map under the question: \(s)")
            XCTAssertTrue(s.contains("activity off"), "no Live Activity under the question: \(s)")
            XCTAssertTrue(web.staticTexts["walk: none"].exists, "the page has heard nothing yet")
            usleep(500_000)
        }
        // Allow: the walk starts now
        XCTAssertTrue(waitStatus(app, contains: "walkmap up", 10), status(app))
        let time = statusNumber(app, "walk-time")
        XCTAssertNotNil(time, status(app))
        XCTAssertLessThanOrEqual(time ?? 99, 3, "its time counts from the answer, not the tap: \(status(app))")
        XCTAssertTrue(status(app).contains("walk running"), status(app))
        XCTAssertTrue(status(app).contains("walk-asks 1"), status(app))
        XCTAssertTrue(element(app, "walk-time").waitForExistence(timeout: 10))
        // and it keeps going: nothing ends it after the answer
        sleep(6)
        XCTAssertTrue(status(app).contains("walk running"), status(app))
        XCTAssertTrue(status(app).contains("walkmap up"), status(app))
        shot("walk-after-the-location-answer")

        // every button takes a tap anywhere on its shape (Tyler, Dec 19: "I have to hit the word pause"). Small
        // sheet: the round Pause near its top edge, then Resume the same way
        tapEdge(element(app, "walk-pause"), x: 0.5, y: 0.12)
        XCTAssertTrue(waitStatus(app, contains: "walk paused", 5), "the round Pause near its edge: \(status(app))")
        tapEdge(element(app, "walk-resume"), x: 0.5, y: 0.88)
        XCTAssertTrue(waitStatus(app, contains: "walk running", 5), status(app))
        // Open, at the left of its box (not on the word)
        let toggle = element(app, "walk-sheet")
        tapEdge(toggle, x: 0.08, y: 0.5)
        XCTAssertTrue(waitValue(toggle, "open"), "Open takes a tap beside its word")
        XCTAssertTrue(element(app, "walk-pace").waitForExistence(timeout: 5))
        sleep(1)
        // the wide outlined Pause at its far left and far right, away from the word; Resume the same
        tapEdge(element(app, "walk-pause"), x: 0.04, y: 0.5)
        XCTAssertTrue(waitStatus(app, contains: "walk paused", 5), "Pause at its left edge: \(status(app))")
        tapEdge(element(app, "walk-resume"), x: 0.96, y: 0.5)
        XCTAssertTrue(waitStatus(app, contains: "walk running", 5), status(app))
        tapEdge(element(app, "walk-pause"), x: 0.96, y: 0.85)
        XCTAssertTrue(waitStatus(app, contains: "walk paused", 5), "Pause at its right edge: \(status(app))")
        tapEdge(element(app, "walk-resume"), x: 0.04, y: 0.15)
        XCTAssertTrue(waitStatus(app, contains: "walk running", 5), status(app))
        tapEdge(toggle, x: 0.92, y: 0.5)
        XCTAssertTrue(waitValue(toggle, "small"), "Close takes a tap beside its word")
        sleep(1)

        // Finish, at its edge, asks once in an alert; Keep going leaves the walk going with the back arrow clear
        tapEdge(element(app, "walk-finish"), x: 0.08, y: 0.5)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5), "Finish at its edge asks: \(status(app))")
        app.alerts.firstMatch.buttons["Keep going"].firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(status(app).contains("walk running"), status(app))
        XCTAssertTrue(element(app, "walk-minimize").isHittable, "nothing sits over the back arrow")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Finish'")).count, 1, "no second Finish left on the screen")
        finishOnTheMap(app)
        XCTAssertTrue(web.staticTexts["walk: finished"].waitForExistence(timeout: 10), status(app))
    }

    /// Don't Allow (the stand-in's answer 3 s after the ask): the page hears one `denied` with no time and nothing
    /// measured (its "Location is off" screen), no walk ever existed, and a second Start is refused at once without
    /// asking again.
    func testDontAllowIsAZeroSecondDenied() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.walkPage, "VIRT_WALK_PERMISSION": "ask", "VIRT_WALK_ANSWER": "deny"], args: ["-uitest-walk"])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20), status(app))
        web.buttons["Start walk"].tap()
        XCTAssertTrue(waitStatus(app, contains: "walk asking", 4), status(app))
        XCTAssertTrue(web.staticTexts["events: 0"].exists, "nothing is said while iOS asks")
        XCTAssertTrue(status(app).contains("activity off"), status(app))
        XCTAssertTrue(web.staticTexts["last: denied 0 s 0 m location"].waitForExistence(timeout: 10), status(app))
        XCTAssertTrue(web.staticTexts["events: 1"].exists, "one answer")
        XCTAssertTrue(waitStatus(app, contains: "walk none", 5), status(app))
        XCTAssertTrue(status(app).contains("activity off"), status(app))
        web.buttons["Start walk"].tap()
        XCTAssertTrue(web.staticTexts["events: 2"].waitForExistence(timeout: 5), "refused at once: \(status(app))")
        XCTAssertTrue(web.staticTexts["last: denied 0 s 0 m location"].exists)
        XCTAssertTrue(status(app).contains("walk-asks 1"), "iOS is asked once: \(status(app))")
        XCTAssertTrue(status(app).contains("walk none"), status(app))
    }

    /// iOS's question goes away with no answer (`VIRT_WALK_ANSWER=none`; he swiped home, or iOS showed none): once
    /// Virt is back in front for 2 seconds the page hears the 0-second `denied`, so it never stays on "Starting", and
    /// Virt doesn't ask again by itself.
    func testAQuestionLeftUnansweredNeverLeavesAStartWaiting() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.walkPage, "VIRT_WALK_PERMISSION": "ask", "VIRT_WALK_ANSWER": "none"], args: ["-uitest-walk"])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20), status(app))
        web.buttons["Start walk"].tap()
        XCTAssertTrue(waitStatus(app, contains: "walk asking", 4), status(app))
        sleep(4)
        XCTAssertTrue(status(app).contains("walk asking"), "it waits while Virt stays in front: \(status(app))")
        XCTAssertTrue(web.staticTexts["events: 0"].exists)
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(web.staticTexts["last: denied 0 s 0 m location"].waitForExistence(timeout: 12), status(app))
        XCTAssertTrue(web.staticTexts["events: 1"].exists, "one answer")
        XCTAssertTrue(waitStatus(app, contains: "walk none", 5), status(app))
        XCTAssertTrue(status(app).contains("walk-asks 1"), "never asked again by itself: \(status(app))")
        XCTAssertTrue(status(app).contains("activity off"), status(app))
    }

    // MARK: - Walk or run (Tyler, Dec 18, 2026; docs/walk-bridge.md, "Walk or run")

    /// Any element by its accessibility identifier (SwiftUI's combined elements come through as different types).
    func element(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    static var finishAskShot = false

    /// The live map's Finish, then "Finish" in the question that follows: one plain alert with both answers (Dec 19,
    /// 2026: it was a confirmation dialog, which iOS 26 drew as a lone "Finish" pill over the back arrow).
    func finishOnTheMap(_ app: XCUIApplication) {
        let alert = app.alerts.firstMatch
        tapTaking(element(app, "walk-finish"), "walk-finish") { alert.exists }
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "Finish asks once, in an alert: \(status(app))")
        XCTAssertTrue(alert.buttons["Keep going"].exists, "both answers show")
        XCTAssertTrue(alert.buttons["Finish"].firstMatch.exists, "and Finish")
        if !Self.finishAskShot {
            Self.finishAskShot = true
            sleep(1)
            shot("walk-finish-ask")
        }
        // (on iOS 26.2 two buttons labeled Finish matched besides the map's own; the alert's first is the one to tap)
        alert.buttons["Finish"].firstMatch.tap()
    }

    /// A tap just inside an element's edge (x and y as fractions of its box): the whole shape must take it.
    func tapEdge(_ e: XCUIElement, x: CGFloat, y: CGFloat) {
        e.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }

    /// A tap on the live map's chrome whose effect (`took`) must follow: if it hasn't shown in 5 seconds, one more tap
    /// at the element's middle. The simulator now and then loses a synthesized tap while the map follows a fast
    /// made-up walk (run 50556532281: Finish in the kill test and Open in the native-map test, both passing on the
    /// same code in run 50551527299 and in the other walk tests of the same run). Each second tap is printed as a
    /// "Test Case note" line, so the log shows how often it happens.
    func tapTaking(_ e: XCUIElement, _ name: String, took: () -> Bool) {
        e.tap()
        let end = Date().addingTimeInterval(5)
        while Date() < end { if took() { return }; usleep(200_000) }
        if took() { return }
        print("Test Case note: \(name) took a second tap (the first didn't take in 5 s)")
        // and a picture, which the Mac run always prints into its log (the note line alone was never seen to print)
        shot("retap-\(name.replacingOccurrences(of: " ", with: "-"))")
        e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// The sheet's two states (1:49 and 1:52 PM): it opens Small; the slim row's numbers stay put as they tick (tabular
    /// digits in fixed slots); the one toggle opens it to 80 percent with everything, and closes it again.
    func sheetStates(_ app: XCUIApplication, _ tone: String) {
        let toggle = element(app, "walk-sheet")
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "small", "it opens Small: the map is the screen")
        XCTAssertEqual(toggle.label, "Open the numbers")
        sleep(1)
        shot("sheet-small-\(tone)")
        let time = element(app, "walk-time"), distance = element(app, "walk-distance")
        var frames: Set<String> = []
        for _ in 0..<4 {
            frames.insert("\(Int(time.frame.width)) \(Int(time.frame.minX)) \(Int(distance.frame.width)) \(Int(distance.frame.minX))")
            sleep(1)
        }
        XCTAssertEqual(frames.count, 1, "the numbers never move as they tick: \(frames)")
        tapTaking(toggle, "walk-sheet open") { (toggle.value as? String) == "open" }
        XCTAssertTrue(waitValue(toggle, "open"), "Open: everything")
        XCTAssertTrue(element(app, "walk-pace").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "walk-details").exists)
        XCTAssertTrue(element(app, "walk-finish").isHittable, "Finish stays at the top: the map's top always shows")
        sleep(1)
        shot("sheet-open-\(tone)")
        tapTaking(toggle, "walk-sheet close") { (toggle.value as? String) == "small" }
        XCTAssertTrue(waitValue(toggle, "small"))
    }

    func waitValue(_ e: XCUIElement, _ v: String, _ timeout: TimeInterval = 5) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if (e.value as? String) == v { return true }; usleep(200_000) }
        return false
    }

    /// The native map end to end in bundled mode with made-up fixes (`-uitest-walk` at 6.9 m/s, kilometers, so the
    /// first split comes in about two and a half minutes): a walk can't start during a countdown but can with a
    /// workout open; the map comes up on walk.start with nothing over it, the numbers move, the way back to you shows
    /// only after the map is moved, Pause shows a small "Paused" and reaches the page, the chevron minimizes and
    /// walk.show brings it back, a full kilometer reaches the page as a split, Finish sends `finished` with the
    /// splits and the route, Save walk keeps the route and its picture loads (and can't be read by the page's
    /// scripts), walk.map shows it full screen, Discard removes a second walk's file, and History's delete the first.
    func testWalkOrRunOnTheNativeMap() {
        let token = "uitestfriendsession0123456789"
        let page = Self.walkOrRunPage.replacingOccurrences(of: "__UNIT__", with: "km").replacingOccurrences(of: "__THEME__", with: "dark")
        let app = launch(env: ["VIRT_TEST_HTML": page, "VIRT_FRIEND_TOKEN": token, "VIRT_WALK_SPEED": "6.9", "VIRT_WALK_THEME": "dark"],
                         args: ["-uitest-door-friend", "-uitest-bundle", "-uitest-walk"])
        let web = app.webViews["studio"]
        XCTAssertTrue(pageUp(app), status(app))
        XCTAssertTrue(web.staticTexts["map: yes"].exists, "kineticApp.walkMap")

        // a countdown running: busy, and no map
        web.buttons["Start rest"].tap()
        XCTAssertTrue(waitStatus(app, contains: "timer rest:"), status(app))
        web.buttons["Start walk or run"].tap()
        XCTAssertTrue(web.staticTexts["walk: busy"].waitForExistence(timeout: 10), status(app))
        XCTAssertTrue(status(app).contains("walkmap down"), status(app))
        web.buttons["Finish rest"].tap()
        XCTAssertTrue(waitStatus(app, contains: "timer none"), status(app))

        // a workout open, no countdown: the walk is a part of it, and the map comes up at once
        web.buttons["Open workout"].tap()
        XCTAssertTrue(waitStatus(app, contains: "workout Dumbbells"), status(app))
        web.buttons["Start walk or run"].tap()
        XCTAssertTrue(waitStatus(app, contains: "walkmap up"), status(app))
        XCTAssertTrue(waitStatus(app, contains: "walk running"), status(app))
        let time = element(app, "walk-time"), distance = element(app, "walk-distance")
        XCTAssertTrue(time.waitForExistence(timeout: 10), status(app))
        XCTAssertFalse(element(app, "walk-paused").exists, "nothing over the map while it runs")
        XCTAssertFalse(element(app, "walk-recenter").exists, "the way back to you only after you've moved the map")
        let t1 = time.label, d1 = distance.label
        sleep(3)
        XCTAssertNotEqual(time.label, t1, "the time moves")
        XCTAssertNotEqual(distance.label, d1, "the distance moves")
        XCTAssertTrue(distance.label.contains("kilometers"), distance.label)
        shot("walk-or-run-live-dark")
        sheetStates(app, "dark")

        // moving the map brings the way back to you; it goes once you're followed again
        let map = app.maps.firstMatch
        if map.waitForExistence(timeout: 5) {
            map.swipeLeft()
            let back = element(app, "walk-recenter")
            XCTAssertTrue(back.waitForExistence(timeout: 5), "moved the map: the way back")
            back.tap()
            XCTAssertTrue(back.waitForNonExistence(timeout: 5))
        }

        // Pause reaches the page; the chevron minimizes; walk.show brings the map back
        element(app, "walk-pause").tap()
        XCTAssertTrue(waitStatus(app, contains: "walk paused"), status(app))
        XCTAssertTrue(element(app, "walk-paused").waitForExistence(timeout: 5), "a small Paused")
        sleep(1)
        shot("walk-or-run-paused-dark")
        element(app, "walk-minimize").tap()
        XCTAssertTrue(waitStatus(app, contains: "walkmap down"), status(app))
        XCTAssertTrue(web.staticTexts["walk: paused"].waitForExistence(timeout: 10), "the page heard the map's Pause")
        web.buttons["Show map"].tap()
        XCTAssertTrue(waitStatus(app, contains: "walkmap up"), status(app))
        element(app, "walk-resume").tap()
        XCTAssertTrue(waitStatus(app, contains: "walk running"), status(app))

        // a full kilometer (a split for the page; nothing new on the map)
        XCTAssertTrue(waitStatus(app, contains: "units 1", 240), status(app))
        XCTAssertFalse(element(app, "walk-paused").exists)
        shot("walk-or-run-first-km-dark")
        sleep(3)  // past the kilometer, so the last part is more than a hundredth of one

        // Finish: the map closes and the page hears `finished` with the splits and a kept route
        finishOnTheMap(app)
        XCTAssertTrue(waitStatus(app, contains: "walkmap down"), status(app))
        XCTAssertTrue(web.staticTexts["walk: finished"].waitForExistence(timeout: 10), status(app))
        XCTAssertTrue(web.staticTexts["final: 1 splits, last yes, route true"].waitForExistence(timeout: 5), status(app))
        XCTAssertTrue(waitStatus(app, contains: "routes kept 0 finished 1"), status(app))
        XCTAssertTrue(waitStatus(app, contains: "walk stopped"), "it waits for Save or Discard: \(status(app))")
        // the workout around it is still open: its card stays, saying what's next, as between any two of its steps
        XCTAssertTrue(waitStatus(app, contains: "activity on (between)"), "the finished walk isn't on the Lock Screen: \(status(app))")

        // Save walk: kept; its picture loads in an <img>, and the page's scripts can't read its pixels
        web.buttons["Save walk"].tap()
        XCTAssertTrue(waitStatus(app, contains: "routes kept 1 finished 0"), status(app))
        XCTAssertTrue(waitStatus(app, contains: "walk none"), "answered, so it goes: \(status(app))")
        XCTAssertTrue(web.staticTexts["picture: loaded"].waitForExistence(timeout: 30), "the picture address answers: \(status(app))")
        XCTAssertTrue(web.staticTexts["pixels: blocked"].waitForExistence(timeout: 5), "no CORS: the page can show it, not read it")
        XCTAssertTrue(web.staticTexts["other: error"].waitForExistence(timeout: 10), "a route that isn't there is a 404")
        sleep(1)
        shot("walk-or-run-picture-bundled")

        // walk.map: the route full screen, read-only, with Done
        web.buttons["Full map"].tap()
        let done = element(app, "route-map-done")
        XCTAssertTrue(done.waitForExistence(timeout: 10), "the full-screen map: \(status(app))")
        sleep(3)
        shot("walk-or-run-full-map-dark")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10))
        XCTAssertTrue(waitStatus(app, contains: "routemap down"), status(app))

        // a second walk, finished and discarded: its file goes; the kept one stays
        web.buttons["Start walk or run"].tap()
        XCTAssertTrue(waitStatus(app, contains: "walkmap up"), status(app))
        sleep(4)
        finishOnTheMap(app)
        XCTAssertTrue(waitStatus(app, contains: "routes kept 1 finished 1"), status(app))
        // the map holds the whole route for a moment, then the page shows through
        XCTAssertTrue(waitStatus(app, contains: "walkmap down"), status(app))
        web.buttons["Discard"].tap()
        XCTAssertTrue(waitStatus(app, contains: "routes kept 1 finished 0"), status(app))
        // History's delete: the kept one goes too
        web.buttons["Delete walk"].tap()
        XCTAssertTrue(waitStatus(app, contains: "routes kept 0 finished 0"), status(app))
    }

    /// A sent walk's map (docs/walk-send-map.md), the test build's stand-in server in between: the page asks for a saved
    /// walk's route to be sent, then (as the friend) for the one that came with the item. It's kept under the friend's
    /// walk's id, its picture loads, the server's copy is gone, and it's never sent on.
    func testASentWalksMapGoesAndComesBack() {
        let page = Self.walkOrRunPage.replacingOccurrences(of: "__UNIT__", with: "km").replacingOccurrences(of: "__THEME__", with: "dark")
        let app = launch(env: ["VIRT_TEST_HTML": page, "VIRT_FRIEND_TOKEN": "uitestfriendsession0123456789", "VIRT_WALK_SPEED": "6.9", "VIRT_WALK_THEME": "dark"],
                         args: ["-uitest-door-friend", "-uitest-bundle", "-uitest-walk"])
        let web = app.webViews["studio"]
        XCTAssertTrue(pageUp(app), status(app))
        XCTAssertTrue(web.staticTexts["sendmap: yes"].exists, "kineticApp.walkSendMap")
        web.buttons["Get map"].tap()
        XCTAssertTrue(web.staticTexts["route: get gone"].waitForExistence(timeout: 10), "nothing sent yet: \(status(app))")
        web.buttons["Start walk or run"].tap()
        XCTAssertTrue(waitStatus(app, contains: "walkmap up"), status(app))
        sleep(12)
        finishOnTheMap(app)
        XCTAssertTrue(waitStatus(app, contains: "walkmap down"), status(app))
        web.buttons["Save walk"].tap()
        XCTAssertTrue(waitStatus(app, contains: "routes kept 1 finished 0"), status(app))
        web.buttons["Send map"].tap()
        XCTAssertTrue(web.staticTexts["route: send sent"].waitForExistence(timeout: 10), status(app))
        web.buttons["Get map"].tap()
        XCTAssertTrue(web.staticTexts["route: get stored"].waitForExistence(timeout: 10), status(app))
        XCTAssertTrue(waitStatus(app, contains: "routes kept 2 finished 0"), status(app))
        XCTAssertTrue(waitStatus(app, contains: "map sent 1 got 1 done 1"), status(app))
        XCTAssertTrue(web.staticTexts["received: loaded"].waitForExistence(timeout: 30), "the friend's picture: \(status(app))")
        sleep(1)
        shot("walk-send-map-received")
        web.buttons["Send on"].tap()
        XCTAssertTrue(web.staticTexts["route: send none"].waitForExistence(timeout: 10), "a friend's route is never sent on: \(status(app))")
    }

    private func togetherApp(_ friend: String, theme: String, after: Int = 0) -> XCUIApplication {
        let page = Self.walkOrRunPage.replacingOccurrences(of: "__UNIT__", with: "mi").replacingOccurrences(of: "__THEME__", with: theme)
        let app = launch(env: ["VIRT_TEST_HTML": page, "VIRT_FRIEND_TOKEN": "uitestfriendsession0123456789", "VIRT_WALK_SPEED": "6.9", "VIRT_WALK_THEME": theme,
                               // the open ocean: no real place in a picture
                               "VIRT_WALK_AT": "1.0,-150.0",
                               "VIRT_TOGETHER": friend, "VIRT_TOGETHER_AFTER": "\(after)"],
                         args: ["-uitest-door-friend", "-uitest-bundle", "-uitest-walk"])
        XCTAssertTrue(pageUp(app), status(app))
        app.webViews["studio"].buttons["Walk with Sam"].tap()
        XCTAssertTrue(waitStatus(app, contains: "walkmap up"), status(app))
        return app
    }

    /// Walking together, live (docs/walk-bridge.md), the test build's stand-in friend in between: invited, then the
    /// friend's line with the distance, opened with the time and the average, and Stop sharing, which ends the line and not
    /// the walk. Still exactly two sheet states.
    func testWalkingTogetherShowsTheFriendsNumbers() {
        let app = togetherApp("walking", theme: "dark", after: 4)
        let web = app.webViews["studio"]
        let line = element(app, "walk-friend")
        XCTAssertTrue(line.waitForExistence(timeout: 10), status(app))
        XCTAssertTrue(line.label.hasPrefix("Sam, Invit"), line.label)
        sleep(1)
        shot("together-invited-dark")
        // every 15 seconds with Virt in front
        XCTAssertTrue(waitStatus(app, contains: "line numbers", 40), status(app))
        XCTAssertEqual(line.label, "Sam, 22 minutes 6 seconds, 1.14 miles")
        shot("together-small-dark")
        element(app, "walk-sheet").tap()
        XCTAssertTrue(element(app, "walk-friend-numbers").waitForExistence(timeout: 5))
        sleep(1)
        shot("together-open-dark")
        let stop = element(app, "walk-stop-sharing")
        XCTAssertTrue(stop.exists, "Stop sharing is there")
        XCTAssertLessThan(stop.frame.maxY, app.frame.maxY - 20, "and on the screen")
        // by its place: the test build's see-through status line lies over the foot of the sheet, so XCTest won't call it hittable
        tapEdge(stop, x: 0.15, y: 0.5)
        XCTAssertTrue(waitStatus(app, contains: "line none"), status(app))
        XCTAssertFalse(element(app, "walk-friend-numbers").exists)
        XCTAssertTrue(status(app).contains("walk running"), "the walk goes on: \(status(app))")
        element(app, "walk-sheet").tap()
        sleep(1)
        XCTAssertFalse(line.exists)
        shot("together-stopped-dark")
        finishOnTheMap(app)
        XCTAssertTrue(web.staticTexts["walk: finished"].waitForExistence(timeout: 10), status(app))
        XCTAssertTrue(waitStatus(app, contains: "walkmap down"), status(app))
        XCTAssertTrue(web.staticTexts["friend: {\"state\":\"over\"}"].waitForExistence(timeout: 5))
    }

    /// The friend finished first: said, this walk goes on, and the page hears their last numbers at the finish. In Light.
    func testWalkingTogetherWhenTheFriendFinishesFirst() {
        let app = togetherApp("finished", theme: "light")
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["together: yes"].exists, "kineticApp.walkTogether")
        XCTAssertTrue(waitStatus(app, contains: "line Finished", 20), status(app))
        sleep(1)
        shot("together-finished-light")
        element(app, "walk-sheet").tap()
        sleep(1)
        shot("together-open-light")
        element(app, "walk-sheet").tap()
        finishOnTheMap(app)
        XCTAssertTrue(waitStatus(app, contains: "walkmap down"), status(app))
        XCTAssertTrue(web.staticTexts["friend: {\"meters\":3235,\"seconds\":2310,\"state\":\"finished\"}"].waitForExistence(timeout: 10)
                      || web.staticTexts["friend: {\"state\":\"finished\",\"seconds\":2310,\"meters\":3235}"].exists, status(app))
    }

    /// The other states, each a launch: paused, no word for 3 minutes, an older Virt, and no.
    func testWalkingTogetherEveryOtherState() {
        for (friend, word, theme) in [("paused", "Paused", "dark"), ("quiet", "3 min ago", "dark"), ("older", "Walking", "dark"), ("walking", "numbers", "light"), ("declined", "Can't this time", "dark")] {
            let app = togetherApp(friend, theme: theme)
            XCTAssertTrue(waitStatus(app, contains: "line \(word)", 20), "\(friend): \(status(app))")
            shot("together-\(friend)-\(theme)")
            if friend == "declined" {
                sleep(12)
                XCTAssertFalse(element(app, "walk-friend").exists, "then the line goes")
                shot("together-declined-gone-dark")
            }
            app.terminate()
        }
    }

    /// The same screen with the phone in Light (VIRT_WALK_THEME stands in for the setting), on the website path
    /// (Tyler's test door), miles: live and paused screenshots, and whether the picture loads when Training comes from
    /// the website instead of the bundle (WebKit may refuse another scheme on an https page; the page then shows its
    /// "No map on this phone" card). The answer is in the last screenshot's name.
    func testWalkOrRunInLightOnTheWebsitePath() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.walkOrRunPage.replacingOccurrences(of: "__UNIT__", with: "mi").replacingOccurrences(of: "__THEME__", with: "light"),
                               "VIRT_WALK_THEME": "light"],
                         args: ["-uitest-walk"])
        let web = app.webViews["studio"]
        XCTAssertTrue(pageUp(app), status(app))
        web.buttons["Start walk or run"].tap()
        XCTAssertTrue(waitStatus(app, contains: "walkmap up"), status(app))
        XCTAssertTrue(element(app, "walk-time").waitForExistence(timeout: 10))
        sleep(8)
        XCTAssertTrue(element(app, "walk-distance").label.contains("miles"), element(app, "walk-distance").label)
        shot("walk-or-run-live-light")
        sheetStates(app, "light")
        element(app, "walk-pause").tap()
        XCTAssertTrue(waitStatus(app, contains: "walk paused"), status(app))
        sleep(1)
        shot("walk-or-run-paused-light")
        element(app, "walk-resume").tap()
        finishOnTheMap(app)
        XCTAssertTrue(web.staticTexts["walk: finished"].waitForExistence(timeout: 10), status(app))
        // the map holds the whole route for a moment first; the page's Save is under it until then
        XCTAssertTrue(waitStatus(app, contains: "walkmap down"), status(app))
        web.buttons["Save walk"].tap()
        XCTAssertTrue(waitStatus(app, contains: "routes kept 1"), status(app))
        let loaded = web.staticTexts["picture: loaded"], failed = web.staticTexts["picture: error"]
        let end = Date().addingTimeInterval(30)
        while Date() < end, !loaded.exists, !failed.exists { usleep(300_000) }
        shot(loaded.exists ? "website-picture-loads" : failed.exists ? "website-picture-refused" : "website-picture-no-answer")
        web.buttons["Full map"].tap()
        let done = element(app, "route-map-done")
        XCTAssertTrue(done.waitForExistence(timeout: 10), "the full-screen map: \(status(app))")
        sleep(3)
        shot("walk-or-run-full-map-light")
        done.tap()
    }

    /// The meters in the status line's "walk running 123 m".
    func walkMeters(_ app: XCUIApplication) -> Int? {
        let s = status(app)
        guard let r = s.range(of: #"walk (running|paused) (\d+) m"#, options: .regularExpression) else { return nil }
        return Int(s[r].split(separator: " ")[2])
    }

    /// Virt killed mid-walk (iOS, the person swiping it away, a restart, a dead battery): opened again, the walk is
    /// there from its file (written at least every 5 s), still running, its distance kept and its time counted from
    /// the start, the map back over Training, and it carries on to Finish.
    func testAWalkComesBackAfterVirtIsKilled() {
        let page = Self.walkOrRunPage.replacingOccurrences(of: "__UNIT__", with: "mi").replacingOccurrences(of: "__THEME__", with: "dark")
        let env = ["VIRT_TEST_HTML": page, "VIRT_WALK_SPEED": "3", "VIRT_WALK_THEME": "dark"]
        let app = launch(env: env, args: ["-uitest-walk"])
        XCTAssertTrue(pageUp(app), status(app))
        let started = Date()
        app.webViews["studio"].buttons["Start walk or run"].tap()
        XCTAssertTrue(waitStatus(app, contains: "walkmap up"), status(app))
        sleep(14)
        let before = walkMeters(app) ?? 0
        XCTAssertGreaterThan(before, 20, status(app))
        app.terminate()
        sleep(3)
        // and iOS says "never asked" at the relaunch (an Allow Once that ran out while Virt was gone; the stand-in's
        // answer, Allow, comes 3 s after the ask): Virt asks as it comes forward, once, and the walk carries on
        let again = launch(env: env.merging(["VIRT_WALK_PERMISSION": "ask"]) { $1 }, args: ["-uitest-walk"], reset: false)
        XCTAssertTrue(waitStatus(again, contains: "walk running", 20), "the walk came back: \(status(again))")
        XCTAssertTrue(waitStatus(again, contains: "walk-asks ", 10), status(again))
        let askEnd = Date().addingTimeInterval(20)
        var asked = statusNumber(again, "walk-asks") ?? 0
        while Date() < askEnd, asked < 1 { usleep(300_000); asked = statusNumber(again, "walk-asks") ?? 0 }
        XCTAssertEqual(asked, 1, "asked once as Virt came forward: \(status(again))")
        XCTAssertGreaterThanOrEqual(walkMeters(again) ?? 0, before - 40, "its distance kept (up to 5 s of it may be lost): \(status(again))")
        XCTAssertTrue(waitStatus(again, contains: "walkmap up", 20), "the map comes back: \(status(again))")
        let time = element(again, "walk-time")
        XCTAssertTrue(time.waitForExistence(timeout: 10))
        // "Time, 1 minute 4 seconds": counted from the walk's start, the time Virt was gone included
        let words = time.label.split(separator: " ")
        var shown = 0
        for (i, w) in words.enumerated() where i > 0 {
            if w.hasPrefix("minute"), let n = Int(words[i - 1]) { shown += 60 * n }
            if w.hasPrefix("second"), let n = Int(words[i - 1]) { shown += n }
        }
        XCTAssertGreaterThanOrEqual(shown, Int(Date().timeIntervalSince(started)) - 4, "time from the start: \(time.label)")
        sleep(3)
        XCTAssertGreaterThan(walkMeters(again) ?? 0, before, "and it carries on: \(status(again))")
        shot("walk-back-after-a-kill")
        finishOnTheMap(again)
        XCTAssertTrue(again.webViews["studio"].staticTexts["walk: finished"].waitForExistence(timeout: 10), status(again))
    }

    /// Finished on the map, and iOS closes Virt before Save (Dec 31, 2026): opened again, the summary is back with the
    /// same numbers and its route, nothing is on the Lock Screen, and Discard lets it go for good.
    func testAWalkFinishedOnTheMapIsBackAfterAKillBeforeSave() {
        let page = Self.walkOrRunPage.replacingOccurrences(of: "__UNIT__", with: "mi").replacingOccurrences(of: "__THEME__", with: "dark")
            .replacingOccurrences(of: "text('state', 'walk: ' + d.state);",
                                  with: "walkId = d.id; text('state', 'walk: ' + d.state); if (d.state === 'finished') text('row', 'numbers: ' + [d.id, d.meters, d.seconds, d.startedAt, d.endedAt].join(' '));")
        let env = ["VIRT_TEST_HTML": page, "VIRT_WALK_SPEED": "3", "VIRT_WALK_THEME": "dark", "VIRT_FRIEND_TOKEN": "uitestfriendsession0123456789"]
        let app = launch(env: env, args: ["-uitest-walk", "-uitest-door-friend"])
        XCTAssertTrue(pageUp(app), status(app))
        app.webViews["studio"].buttons["Start walk or run"].tap()
        XCTAssertTrue(waitStatus(app, contains: "walkmap up"), status(app))
        sleep(12)
        finishOnTheMap(app)
        XCTAssertTrue(waitStatus(app, contains: "walkmap down"), status(app))
        let isNumbers = NSPredicate(format: "label BEGINSWITH 'numbers: walk_'")
        let first = app.webViews["studio"].staticTexts.element(matching: isNumbers)
        XCTAssertTrue(first.waitForExistence(timeout: 10), status(app))
        let numbers = first.label
        XCTAssertTrue(status(app).contains("walk stopped"), "waiting for Save: \(status(app))")
        XCTAssertTrue(waitStatus(app, contains: "activity off", 5), "off the Lock Screen at once: \(status(app))")
        app.terminate()

        let again = launch(env: env, args: ["-uitest-walk", "-uitest-door-friend"], reset: false)
        let web = again.webViews["studio"]
        XCTAssertTrue(pageUp(again), status(again))
        XCTAssertTrue(web.staticTexts["walk: finished"].waitForExistence(timeout: 15), "the summary is back: \(status(again))")
        XCTAssertEqual(web.staticTexts.element(matching: isNumbers).label, numbers, "the same numbers")
        XCTAssertTrue(web.staticTexts["final: 0 splits, last yes, route true"].exists, status(again))
        XCTAssertTrue(waitStatus(again, contains: "activity off", 5), status(again))
        shot("walk-back-before-save")
        web.buttons["Discard"].tap()
        XCTAssertTrue(waitStatus(again, contains: "routes kept 0 finished 0"), status(again))
        XCTAssertTrue(waitStatus(again, contains: "walk none"), "answered: \(status(again))")
    }

    /// Finished from the Lock Screen and never answered, then iOS ends Virt (Dec 31, 2026): opened again, the page hears
    /// the finished walk with its numbers and its route, so it can still be saved. A new start brings that summary back
    /// instead of dropping it, signing out counts it, and the answer lets it go for good.
    func testAWalkFinishedOnTheLockScreenWaitsThroughARelaunch() {
        let page = Self.walkOrRunPage.replacingOccurrences(of: "__UNIT__", with: "mi").replacingOccurrences(of: "__THEME__", with: "dark")
            // the walk's id from what Virt says: after a relaunch the page doesn't remember it, and it answers `unsent`
            .replacingOccurrences(of: "text('state', 'walk: ' + d.state);", with: "walkId = d.id; text('state', 'walk: ' + d.state);")
            .replacingOccurrences(of: "function show() {", with: "addEventListener('kinetic:unsent', (e) => post({ type: 'unsent', id: e.detail.id, workouts: 0 }));\n    function show() {")
        let env = ["VIRT_TEST_HTML": page, "VIRT_WALK_SPEED": "3", "VIRT_WALK_THEME": "dark", "VIRT_FRIEND_TOKEN": "uitestfriendsession0123456789"]
        let app = launch(env: env, args: ["-uitest-walk", "-uitest-door-friend"])
        XCTAssertTrue(pageUp(app), status(app))
        app.webViews["studio"].buttons["Start walk or run"].tap()
        XCTAssertTrue(waitStatus(app, contains: "walkmap up"), status(app))
        sleep(12)
        XCTAssertGreaterThan(walkMeters(app) ?? 0, 15, status(app))
        element(app, "walk-minimize").tap()
        XCTAssertTrue(waitStatus(app, contains: "walkmap down"), status(app))
        app.buttons["dbg-walkstop"].tap()
        XCTAssertTrue(waitStatus(app, contains: "walk stopped"), "it waits for its answer: \(status(app))")
        XCTAssertTrue(waitStatus(app, contains: "finished 1"), status(app))
        app.terminate()

        let again = launch(env: env, args: ["-uitest-walk", "-uitest-door-friend"], reset: false)
        let web = again.webViews["studio"]
        XCTAssertTrue(pageUp(again), status(again))
        XCTAssertTrue(web.staticTexts["walk: finished"].waitForExistence(timeout: 15), "the page hears it after the relaunch: \(status(again))")
        XCTAssertTrue(web.staticTexts["final: 0 splits, last yes, route true"].waitForExistence(timeout: 5), "with its numbers and its route: \(status(again))")
        XCTAssertTrue(status(again).contains("walkmap down"), "nothing is measured or drawn: \(status(again))")
        shot("walk-waits-after-a-relaunch")

        // a start doesn't drop it
        web.buttons["Start walk or run"].tap()
        sleep(2)
        XCTAssertTrue(status(again).contains("walk stopped"), status(again))

        // signing out counts it, with no Try again: only the person can answer it
        again.buttons["dbg-settings"].tap()
        XCTAssertTrue(again.buttons["switch-sign-in"].waitForExistence(timeout: 8))
        again.buttons["switch-sign-in"].tap()
        let warning = again.alerts["Not saved yet"]
        XCTAssertTrue(warning.waitForExistence(timeout: 8), status(again))
        XCTAssertTrue(warning.staticTexts["1 walk hasn't been saved to your account yet, and signing out erases it from this phone."].exists)
        XCTAssertFalse(warning.buttons["Try again"].exists)
        shot("sign-out-walk-waiting")
        warning.buttons["Stay signed in"].tap()
        XCTAssertTrue(warning.waitForNonExistence(timeout: 5))
        again.buttons["settings-done"].tap()

        // Save walk: the route is kept and the walk goes
        XCTAssertTrue(web.buttons["Save walk"].waitForExistence(timeout: 8))
        web.buttons["Save walk"].tap()
        XCTAssertTrue(waitStatus(again, contains: "routes kept 1 finished 0"), status(again))
        XCTAssertTrue(waitStatus(again, contains: "walk none"), "answered: \(status(again))")
    }

    /// Precise Location off: the walk goes on (the time counts), the map says so plainly with the way to Settings,
    /// and the distance reads "--", never a 0.00 that looks measured.
    func testPreciseLocationOffIsSaidPlainly() {
        let page = Self.walkOrRunPage.replacingOccurrences(of: "__UNIT__", with: "mi").replacingOccurrences(of: "__THEME__", with: "light")
        let app = launch(env: ["VIRT_TEST_HTML": page, "VIRT_WALK_THEME": "light"], args: ["-uitest-walk", "-uitest-walk-rough"])
        XCTAssertTrue(pageUp(app), status(app))
        app.webViews["studio"].buttons["Start walk or run"].tap()
        XCTAssertTrue(waitStatus(app, contains: "walkmap up"), status(app))
        XCTAssertTrue(element(app, "walk-rough").waitForExistence(timeout: 10), "said plainly: \(status(app))")
        XCTAssertTrue(element(app, "walk-precise-settings").exists, "with the way to Settings")
        sleep(5)
        XCTAssertTrue(waitStatus(app, contains: "walk running 0 m"), status(app))
        XCTAssertTrue(element(app, "walk-distance").label.contains("not measured"), element(app, "walk-distance").label)
        shot("walk-precise-off-light")
        finishOnTheMap(app)
    }

    // MARK: - Fasting (Dec 15, 2026; docs/fasting-2026-12.md)

    /// The page's fasting message: posting it never asks iOS, and nothing is scheduled until iOS allows it. The page's
    /// ask (`fastingAlertsAsk`) has iOS ask if it never has, the page hears kinetic:prefs, and the page's list is what's
    /// pending (a past one and a bad id dropped). A bad message changes nothing, the next fast alone shows "next", and
    /// an empty list clears them.
    func testFastingAlertsFollowThePagesList() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.fastingPage])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20), status(app))
        XCTAssertTrue(web.staticTexts["fasting: yes"].exists, "kineticApp.fasting")
        web.buttons["Post fasting"].tap()
        XCTAssertTrue(waitStatus(app, contains: "widget fasting"), status(app))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertFalse(springboard.alerts.firstMatch.waitForExistence(timeout: 3), "a fasting message never asks iOS")
        if !status(app).contains("notify allowed") {
            XCTAssertTrue(status(app).contains("fasting 0 alerts"), "nothing scheduled before iOS allows it: \(status(app))")
        }
        // the page's ask: iOS asks if it never has (this simulator may have said yes in an earlier test)
        web.buttons["Turn on alerts"].tap()
        allowAlerts()
        // the page's answer (an earlier event may have said "on" already: never asked reads on, so wait for "asked")
        XCTAssertTrue(web.staticTexts["asked: true"].waitForExistence(timeout: 10), "the ask's answer says iOS has asked: \(status(app))")
        XCTAssertTrue(web.staticTexts["notifications: on"].exists, "and the real setting")
        XCTAssertTrue(waitStatus(app, contains: "fasting 2 alerts · widget fasting · notify allowed"), status(app))
        sleep(1)
        shot("fasting-alerts")
        web.buttons["Post bad"].tap()
        sleep(2)
        XCTAssertTrue(status(app).contains("fasting 2 alerts · widget fasting"), "a bad message is ignored whole: \(status(app))")
        web.buttons["Post next only"].tap()
        XCTAssertTrue(waitStatus(app, contains: "fasting 1 alerts · widget next"), status(app))
        web.buttons["Post nothing"].tap()
        XCTAssertTrue(waitStatus(app, contains: "fasting 0 alerts · widget none"), "an empty list clears them: \(status(app))")
        // once iOS has been read, the next load's kineticApp.prefs carries notificationsAsked before the page's scripts
        // (before that read it's left out, so the page says nothing)
        app.buttons["dbg-reload"].tap()
        XCTAssertTrue(web.staticTexts["asked at start: true"].waitForExistence(timeout: 20), status(app))
    }

    /// A sign-out takes fasting's notifications and the widget's copy with it: Virt opened again, not reset, finds none.
    func testSigningOutClearsFasting() {
        let app = launch(env: ["VIRT_TEST_HTML": Self.fastingPage])
        let web = app.webViews["studio"]
        XCTAssertTrue(web.staticTexts["handler: yes"].waitForExistence(timeout: 20), status(app))
        web.buttons["Turn on alerts"].tap()
        allowAlerts()
        XCTAssertTrue(web.staticTexts["asked: true"].waitForExistence(timeout: 10), status(app))
        web.buttons["Post fasting"].tap()
        XCTAssertTrue(waitStatus(app, contains: "fasting 2 alerts · widget fasting"), status(app))
        web.buttons["Sign out"].tap()
        XCTAssertTrue(app.staticTexts["welcome-line"].waitForExistence(timeout: 10), "signed out: the first screen")
        sleep(2)  // the clear is a moment's work for iOS
        app.terminate()
        let again = launch(env: ["VIRT_TEST_HTML": Self.fastingPage], reset: false)
        XCTAssertTrue(again.webViews["studio"].staticTexts["handler: yes"].waitForExistence(timeout: 20), status(again))
        // once Virt has read what iOS has (its setting comes with the count), nothing of the last fast is left
        XCTAssertTrue(waitStatus(again, contains: "notify allowed"), status(again))
        XCTAssertTrue(status(again).contains("fasting 0 alerts · widget none"), status(again))
    }

    /// Stands in for Training's fasting (docs/fasting-2026-12.md): posts `fasting` and `fastingAlertsAsk`, and shows
    /// kinetic:prefs. The words are made up for the test; the page writes its own.
    static let fastingPage = """
    <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="theme-color" content="#09090a"></head>
    <body style="font: 17px -apple-system; margin: 0; padding: 20px 18px; background: #09090a; color: #f4eee2">
    <h2 style="margin: 0 0 10px">Fasting</h2>
    <p id="has">handler: no</p>
    <p id="cap">fasting: no</p>
    <p><button onclick="postFast()" style="font-size: 17px">Post fasting</button>
    <button onclick="postNext()" style="font-size: 17px">Post next only</button></p>
    <p><button onclick="post({ type: 'fastingAlertsAsk' })" style="font-size: 17px">Turn on alerts</button>
    <button onclick="postBad()" style="font-size: 17px">Post bad</button></p>
    <p><button onclick="postNone()" style="font-size: 17px">Post nothing</button>
    <button onclick="post({ type: 'signOut' })" style="font-size: 17px">Sign out</button></p>
    <p id="notify">notifications: none</p>
    <p id="asked">asked: none</p>
    <p id="askedAtStart">asked at start: none</p>
    <script>
    const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.kinetic;
    document.getElementById('has').textContent = h ? 'handler: yes' : 'handler: no';
    document.getElementById('cap').textContent = (window.kineticApp || {}).fasting === true ? 'fasting: yes' : 'fasting: no';
    const p0 = (window.kineticApp || {}).prefs || {};
    document.getElementById('askedAtStart').textContent = 'asked at start: ' + ('notificationsAsked' in p0 ? p0.notificationsAsked : 'none');
    const post = (m) => h && h.postMessage(m);
    const H = 3600e3;
    // 2 hours into a 16-hour fast, the next one 6 hours after it ends: two alerts, plus one in the past and one with a bad id
    function postFast() {
      const n = Date.now(), end = n + 14 * H, next = n + 20 * H;
      post({ type: 'fasting', now: { start: n - 2 * H, end }, next: { start: next, end: next + 16 * H }, alerts: [
        { id: 'end:' + end, at: end, title: 'Test end', body: 'Test body' },
        { id: 'start:' + next, at: next, title: 'Test start', body: 'Test body' },
        { id: 'past:1', at: n - 1000, title: 'Past', body: 'Test body' },
        { id: 'bad id', at: end, title: 'Bad', body: 'Test body' } ] });
    }
    function postNext() {
      const next = Date.now() + 3 * H;
      post({ type: 'fasting', now: null, next: { start: next, end: next + 16 * H }, alerts: [
        { id: 'start:' + next, at: next, title: 'Test start', body: 'Test body' } ] });
    }
    // ends before it starts: ignored whole
    function postBad() { const n = Date.now(); post({ type: 'fasting', now: { start: n, end: n - 1 }, next: null, alerts: [] }); }
    function postNone() { post({ type: 'fasting', now: null, next: null, alerts: [] }); }
    addEventListener('kinetic:prefs', (e) => {
      const d = e.detail || {};
      document.getElementById('notify').textContent = 'notifications: ' + (d.notifications || 'none');
      document.getElementById('asked').textContent = 'asked: ' + ('notificationsAsked' in d ? d.notificationsAsked : 'none');
    });
    </script></body></html>
    """

    /// Stands in for Training's walk screen (docs/walk-bridge.md): posts walk.* and shows each kinetic:walk.
    static let walkPage = """
    <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="theme-color" content="#09090a"></head>
    <body style="font: 17px -apple-system; margin: 0; padding: 20px 18px; background: #09090a; color: #f4eee2">
    <h2 style="margin: 0 0 10px">Walk</h2>
    <p id="has">handler: no</p>
    <p id="walks">walks: no</p>
    <p><button onclick="start()" style="font-size: 18px">Start walk</button>
    <button onclick="walkPause()" style="font-size: 18px">Pause walk</button>
    <button onclick="walkResume()" style="font-size: 18px">Resume walk</button>
    <button onclick="walkFinish()" style="font-size: 18px">Finish walk</button></p>
    <p><button onclick="rest()" style="font-size: 18px">Start rest</button>
    <button onclick="finRest()" style="font-size: 18px">Finish rest</button></p>
    <p id="state">walk: none</p>
    <p id="meters">meters: 0</p>
    <p id="moved">moved: no</p>
    <p id="events">events: 0</p>
    <p id="last">last: none</p>
    <script>
    let events = 0;
    const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.kinetic;
    document.getElementById('has').textContent = h ? 'handler: yes' : 'handler: no';
    document.getElementById('walks').textContent = (window.kineticApp || {}).walks === true ? 'walks: yes' : 'walks: no';
    const post = (m) => h && h.postMessage(m);
    // (named functions: inside an inline onclick, a bare `id` is the button's own id attribute, "")
    let walkId = '', rs = 0;
    function start() { walkId = 'walk:' + Date.now(); post({ type: 'walk.start', id: walkId, title: 'Evening walk' }); }
    function walkPause() { post({ type: 'walk.pause', id: walkId }); }
    function walkResume() { post({ type: 'walk.resume', id: walkId }); }
    function walkFinish() { post({ type: 'walk.stop', id: walkId, keep: true }); }
    function rest() { rs = Date.now(); post({ type: 'workout.start', title: 'Bridge test' });
      post({ type: 'timer.start', id: 'rest:' + rs, kind: 'rest', label: 'Rest', endsAt: rs + 90000, startedAt: rs }); }
    function finRest() { post({ type: 'timer.cancel', id: 'rest:' + rs }); post({ type: 'workout.finish', summary: { mins: 1, exercises: 1, sets: 1, steps: 0 } }); }
    addEventListener('kinetic:walk', (e) => {
      const d = e.detail || {};
      events += 1;
      document.getElementById('events').textContent = 'events: ' + events;
      document.getElementById('last').textContent = 'last: ' + d.state + ' ' + d.movingSeconds + ' s ' + d.meters + ' m ' + (d.reason || '');
      document.getElementById('state').textContent = 'walk: ' + d.state;
      document.getElementById('meters').textContent = 'meters: ' + d.meters;
      if (d.meters > 0) document.getElementById('moved').textContent = 'moved: yes';
    });
    </script></body></html>
    """

    /// Stands in for Training's walk or run (docs/walk-bridge.md, "Walk or run"): starts one with the added fields (the
    /// unit the test puts in for __UNIT__; a part of a workout once one is open), shows each
    /// kinetic:walk, answers Save walk, Discard and History's delete, asks for the full map and walk.show, and shows
    /// the route's picture in an <img> (and tries to read its pixels, which must fail).
    static let walkOrRunPage = """
    <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="theme-color" content="#09090a"></head>
    <body style="font: 16px -apple-system; margin: 0; padding: 16px 16px; background: #09090a; color: #f4eee2">
    <h2 style="margin: 0 0 8px">Walk or run</h2>
    <p id="has">handler: no</p>
    <p id="map">map: no</p>
    <p><button onclick="start()" style="font-size: 17px">Start walk or run</button>
    <button onclick="show()" style="font-size: 17px">Show map</button></p>
    <p><button onclick="keep()" style="font-size: 17px">Save walk</button>
    <button onclick="discard()" style="font-size: 17px">Discard</button>
    <button onclick="del()" style="font-size: 17px">Delete walk</button>
    <button onclick="full()" style="font-size: 17px">Full map</button></p>
    <p><button onclick="rest()" style="font-size: 17px">Start rest</button>
    <button onclick="finRest()" style="font-size: 17px">Finish rest</button>
    <button onclick="openWorkout()" style="font-size: 17px">Open workout</button></p>
    <p><button onclick="route('send', keptId)" style="font-size: 17px">Send map</button>
    <button onclick="route('get', theirs)" style="font-size: 17px">Get map</button>
    <button onclick="route('send', theirs)" style="font-size: 17px">Send on</button></p>
    <p><button onclick="together()" style="font-size: 17px">Walk with Sam</button></p>
    <p id="together">together: no</p>
    <p id="friend">friend: none</p>
    <p id="sendmap">sendmap: no</p>
    <p id="route">route: none</p>
    <p id="received">received: none</p>
    <p id="state">walk: none</p>
    <p id="splits">splits: none</p>
    <p id="final">final: none</p>
    <p id="pic">picture: none</p>
    <p id="size">size: none</p>
    <p id="px">pixels: none</p>
    <p id="other">other: none</p>
    <img id="img" alt="" style="width: 100%; border-radius: 12px">
    <p style="display: flex; gap: 10px; align-items: center"><img id="thumb" alt="" style="width: 72px; height: 72px; object-fit: cover; border-radius: 10px">
    <span id="row">History row</span></p>
    <script>
    const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.kinetic;
    document.getElementById('has').textContent = h ? 'handler: yes' : 'handler: no';
    document.getElementById('map').textContent = (window.kineticApp || {}).walkMap === true ? 'map: yes' : 'map: no';
    const post = (m) => h && h.postMessage(m);
    const text = (id, t) => { document.getElementById(id).textContent = t; };
    const unit = '__UNIT__', theme = '__THEME__';
    // as Training does: its first word, then a real message (the bundle's start and health watches)
    post({ type: 'ready' });
    post({ type: 'set.next', next: null });
    let walkId = '', keptId = '', rs = 0, workout = false;
    const item = 'abcdefgh2345', theirs = 'walk-from-' + item;
    text('sendmap', (window.kineticApp || {}).walkSendMap === true ? 'sendmap: yes' : 'sendmap: no');
    function route(op, id) { text('route', 'route: none'); post({ type: 'walk.route.' + op, id, item }); }
    addEventListener('kinetic:walk-route', (e) => {
      const d = e.detail || {};
      text('route', 'route: ' + d.op + ' ' + d.state);
      if (d.state !== 'stored') return;
      const t = document.getElementById('thumb');
      t.onload = () => text('received', 'received: loaded');
      t.onerror = () => text('received', 'received: error');
      t.src = 'virt-app://route/' + d.id + '.png?theme=' + theme + '&w=320&h=320';
    });
    function start() {
      walkId = 'walk_' + Date.now();
      const m = { type: 'walk.start', id: walkId, title: 'Evening walk', unit,
                  weekLine: '24 of 30 min toward your week', weekFraction: 0.8 };
      if (workout) { m.part = { title: 'Run', index: 2, of: 2 }; m.weekLine = 'Workout 12 min'; }
      post(m);
    }
    text('together', (window.kineticApp || {}).walkTogether === true ? 'together: yes' : 'together: no');
    // as Training does: the walk first, then who it's with, then again once the server has the invite
    function together() {
      start();
      const m = { type: 'walk.together', id: walkId, room: 'abcdefgh2345', name: 'Sam', joined: false, ready: false };
      post(m);
      setTimeout(() => post({ ...m, ready: true }), 300);
    }
    function show() { post({ type: 'walk.show' }); }
    function keep() { keptId = walkId; post({ type: 'walk.keep', id: walkId }); setTimeout(picture, 600); }
    function discard() { post({ type: 'walk.discard', id: walkId }); }
    function del() { post({ type: 'walk.delete', id: keptId }); }
    function full() { post({ type: 'walk.map', id: keptId }); }
    function rest() { rs = Date.now(); post({ type: 'workout.start', title: 'Bridge test' });
      post({ type: 'timer.start', id: 'rest:' + rs, kind: 'rest', label: 'Rest', endsAt: rs + 90000, startedAt: rs }); }
    function finRest() { post({ type: 'timer.cancel', id: 'rest:' + rs }); post({ type: 'workout.finish', summary: { mins: 1, exercises: 1, sets: 1, steps: 0 } }); }
    function openWorkout() { workout = true; post({ type: 'workout.start', title: 'Dumbbells' }); }
    function picture() {
      const img = document.getElementById('img');
      img.onload = () => {
        text('pic', 'picture: loaded');
        text('size', 'size: ' + img.naturalWidth + 'x' + img.naturalHeight);
        try { const c = document.createElement('canvas'); c.width = 4; c.height = 4; const x = c.getContext('2d');
          x.drawImage(img, 0, 0); x.getImageData(0, 0, 1, 1); text('px', 'pixels: readable'); } catch (e) { text('px', 'pixels: blocked'); }
      };
      img.onerror = () => text('pic', 'picture: error');
      img.src = 'virt-app://route/' + walkId + '.png?theme=' + theme + '&w=780';
      const t = document.getElementById('thumb');
      t.onload = () => text('row', 'Evening walk · thumbnail ' + t.naturalWidth + 'x' + t.naturalHeight);
      t.src = 'virt-app://route/' + walkId + '.png?theme=' + theme + '&w=320&h=320';
      const o = new Image();
      o.onload = () => text('other', 'other: loaded');
      o.onerror = () => text('other', 'other: error');
      o.src = 'virt-app://route/walk_0000000000.png?w=780';
    }
    addEventListener('kinetic:walk', (e) => {
      const d = e.detail || {};
      text('state', 'walk: ' + d.state);
      if (d.friend) text('friend', 'friend: ' + JSON.stringify(d.friend));
      if (d.splits) text('splits', 'splits: ' + d.splits.map((s) => s.n + ':' + s.seconds).join(',') || 'splits: none');
      if (d.state === 'finished') text('final', 'final: ' + (d.splits || []).length + ' splits, last ' + (d.last ? 'yes' : 'no') + ', route ' + d.route);
    });
    </script></body></html>
    """

    /// Stands in for the You tab: reads kineticApp.prefs at load, posts prefs (and, as an older page would, Lock after)
    /// and account asks, and shows each kinetic:prefs event.
    static let prefsPage = """
    <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="theme-color" content="#09090a"></head>
    <body style="font: 17px -apple-system; margin: 0; padding: 20px 18px; background: #09090a; color: #f2f2f2">
    <h2 style="margin: 0 0 10px">You</h2>
    <p id="has">handler: no</p>
    <p id="start">at start: none</p>
    <p id="event">event: none</p>
    <p id="now">now: none</p>
    <p><button onclick="pref('lockAfter', 'never')" style="font-size: 17px">Lock never</button>
    <button onclick="pref('sounds', false)" style="font-size: 17px">Sounds off</button></p>
    <p id="styles">styles: none</p>
    <p><button onclick="pref('soundStyle', 'classic')" style="font-size: 17px">Classic</button>
    <button onclick="pref('soundStyle', 'glass')" style="font-size: 17px">Glass</button></p>
    <p><button onclick="post({ type: 'signOut' })" style="font-size: 17px">Sign out</button>
    <button onclick="post({ type: 'deleteAccount' })" style="font-size: 17px">Delete account</button></p>
    <script>
    const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.kinetic;
    document.getElementById('has').textContent = h ? 'handler: yes' : 'handler: no';
    const post = (m) => h && h.postMessage(m);
    const pref = (key, value) => post({ type: 'pref', key, value });
    const k = window.kineticApp || {};
    const p = k.prefs;
    const lock = (o) => o && 'lockAfter' in o ? 'lock ' + o.lockAfter : 'no lock';
    document.getElementById('start').textContent = p ? 'at start: ' + lock(p) + ', sounds ' + p.sounds + ', style ' + p.soundStyle : 'at start: none';
    const ls = (p && p.soundStyles) || [];
    if (ls.length) document.getElementById('styles').textContent = 'styles: ' + ls.length + ', first ' + ls[0].name + ' (' + ls[0].group + '), last ' + ls[ls.length - 1].name + ' (' + ls[ls.length - 1].group + ')';
    addEventListener('kinetic:prefs', (e) => {
      const d = e.detail || {};
      const now = window.kineticApp && window.kineticApp.prefs;
      document.getElementById('event').textContent = 'event: ' + lock(d) + ', sounds ' + d.sounds;
      document.getElementById('now').textContent = now ? 'now: ' + lock(now) + ', sounds ' + now.sounds : 'now: none';
    });
    </script></body></html>
    """

    /// Stands in for app.virtstrength.com's Today (the friends' Training): its paper look, the session the app hands
    /// over (window.VIRT_SESSION or window.T2P_SESSION, read once and both deleted, as the page's client.js does), the
    /// kinetic bridge, and the page's own "Sign out here" (data-sign-out).
    /// The stand-in for Training's page inside the bundle (`-uitest-bundle` serves it at virt-app://train/ and
    /// /try). It says what it was given, loads a script from the bundle, asks for a file that isn't there, and
    /// posts a first bridge message as it opens, as Training does.
    static let bundledPage = """
    <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="theme-color" content="#09090a"></head>
    <body style="font: 17px -apple-system; margin: 0; padding: 20px 18px; background: #09090a; color: #f2f2f2">
    <h1 style="font: 700 30px -apple-system; margin: 6px 0 12px">Full body A</h1>
    <p><button onclick="go()" style="font-size: 18px; padding: 10px 18px; border: 0; border-radius: 12px; background: #ff4b3a; color: #fff">Start rest</button>
    <button onclick="fin()" style="font-size: 18px; padding: 10px 18px">Finish</button></p>
    <p><button data-sign-out onclick="out()" style="font-size: 16px">Sign out here</button></p>
    <p><a href="https://app.virtstrength.com/privacy" style="color: #dfc297; font-size: 18px">Privacy</a></p>
    <p id="origin" style="font-size: 13px">origin: ?</p>
    <p id="session" style="font-size: 13px">session: none</p>
    <p id="has" style="font-size: 13px">handler: no</p>
    <p id="app" style="font-size: 13px">app: ?</p>
    <p id="api" style="font-size: 13px">api: none</p>
    <p id="script" style="font-size: 13px">script: no</p>
    <p id="missing" style="font-size: 13px">missing: ?</p>
    <p id="cmd" style="font-size: 13px">command: none</p>
    <script>
    const t = [window.VIRT_SESSION, window.T2P_SESSION].find((v) => typeof v === 'string' && /^[A-Za-z0-9]{16,200}$/.test(v));
    try { delete window.VIRT_SESSION; delete window.T2P_SESSION; } catch (e) {}
    document.getElementById('origin').textContent = 'origin: ' + location.origin;
    document.getElementById('session').textContent = t ? 'session: handed over' : 'session: none';
    const k = window.kineticApp || {};
    document.getElementById('app').textContent = 'app: ' + (k.bundled === true ? 'bundled' : 'not bundled') + ', build ' + (typeof k.build === 'number' && k.build >= 0 ? 'ok' : 'missing');
    document.getElementById('api').textContent = 'api: ' + (window.VIRT_API_BASE || 'none') + ', ' + (window.T2P_API_BASE || 'none');
    const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.kinetic;
    document.getElementById('has').textContent = h ? 'handler: yes' : 'handler: no';
    const post = (m) => h && h.postMessage(m);
    post({ type: 'set.next', next: null });
    let start = 0, end = 0;
    const startMsg = () => ({ type: 'timer.start', id: 'rest:' + start, kind: 'rest', label: 'Rest', endsAt: end, startedAt: start });
    function go() { start = Date.now(); end = start + 90000; post({ type: 'workout.start', title: 'Full body A' }); post(startMsg()); }
    function fin() { post({ type: 'timer.cancel', id: 'rest:' + start }); post({ type: 'workout.finish', summary: { mins: 1, exercises: 1, sets: 1, steps: 0 } }); }
    function out() { document.getElementById('session').textContent = 'signed out'; }
    addEventListener('kinetic:command', (e) => {
      const c = typeof e.detail === 'string' ? e.detail : e.detail && e.detail.command;
      document.getElementById('cmd').textContent = 'command: ' + c;
      if (c === 'add15') { end += 15000; post(startMsg()); }
    });
    fetch('/_train/immutable/not-in-the-manifest.js').then((r) => { document.getElementById('missing').textContent = 'missing: ' + r.status; },
      () => { document.getElementById('missing').textContent = 'missing: failed'; });
    </script>
    <script src="/_train/immutable/app.js"></script>
    </body></html>
    """

    /// Stands in for Training's friends screen (the website's side of the friend's link and the scanner): signed in on
    /// the friends' door, it says what `kineticApp` told it, asks to scan, and shows each `kinetic:link` and
    /// `kinetic:scan`. Its listeners are set up before its first bridge message, as Training's must be.
    static let friendsPage = """
    <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="theme-color" content="#09090a"></head>
    <body style="font: 17px -apple-system; margin: 0; padding: 20px 18px; background: #09090a; color: #f4eee2">
    <h2 style="margin: 0 0 10px">Friends</h2>
    <p id="has">handler: no</p>
    <p id="session">session: none</p>
    <p id="caps">links: no, scan: no</p>
    <p><button onclick="post({ type: 'scanCode' })" style="font-size: 18px; padding: 10px 18px; border: 1px solid #f2bd6b; border-radius: 12px; background: none; color: #f2bd6b">Scan code</button></p>
    <p id="link">link: none</p>
    <p id="scan">scan: none</p>
    <p id="push">push: no</p>
    <p><button onclick="post({ type: 'pushAsk' })" style="font-size: 16px; padding: 8px 14px">Turn on invites</button>
    <button onclick="location.hash = 'friends'" style="font-size: 16px; padding: 8px 14px">Friends tab</button></p>
    <p id="allowed">pushAllowed: none</p>
    <script>
    const t = [window.VIRT_SESSION, window.T2P_SESSION].find((v) => typeof v === 'string' && /^[A-Za-z0-9]{16,200}$/.test(v));
    try { delete window.VIRT_SESSION; delete window.T2P_SESSION; } catch (e) {}
    document.getElementById('session').textContent = t ? 'session: handed over' : 'session: none';
    const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.kinetic;
    document.getElementById('has').textContent = h ? 'handler: yes' : 'handler: no';
    const post = (m) => h && h.postMessage(m);
    const k = window.kineticApp || {};
    document.getElementById('caps').textContent = 'links: ' + (k.links === true ? 'yes' : 'no') + ', scan: ' + (k.scan === true ? 'yes' : 'no');
    addEventListener('kinetic:link', (e) => { document.getElementById('link').textContent = 'link: ' + ((e.detail || {}).path || 'none'); });
    addEventListener('kinetic:scan', (e) => {
      const d = e.detail || {};
      document.getElementById('scan').textContent = 'scan: ' + (d.path || (d.cancelled ? 'cancelled' : d.error || 'none'));
    });
    // Friends' push (Dec 18, 2026): kineticApp.push, and pushAllowed from kineticApp.prefs and each kinetic:prefs
    document.getElementById('push').textContent = 'push: ' + (k.push === true ? 'yes' : 'no');
    const allowed = (p) => { if (p && typeof p.pushAllowed === 'boolean') document.getElementById('allowed').textContent = 'pushAllowed: ' + p.pushAllowed; };
    allowed(k.prefs);
    addEventListener('kinetic:prefs', (e) => allowed(e.detail));
    // what isn't saved yet (docs/unsent-2026-12.md): nothing
    addEventListener('kinetic:unsent', (e) => post({ type: 'unsent', id: e.detail.id, workouts: 0 }));
    // Training's first message as it opens, after its listeners (with kineticApp.links, `ready`; tyleralocke #1060): a
    // link held on the phone comes after it
    post({ type: 'ready' });
    </script></body></html>
    """

    /// The friends stand-in page, but it never posts anything (its listeners are there): a held link stays held.
    static let friendsQuietPage = friendsPage.replacingOccurrences(of: "post({ type: 'ready' });", with: "")
        .replacingOccurrences(of: "addEventListener('kinetic:unsent'", with: "addEventListener('kinetic:not-known'")

    static let friendPage = """
    <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="theme-color" content="#f4ede1"></head>
    <body style="font: 17px -apple-system; margin: 0; padding: 20px 18px; background: #f4ede1; color: #2a1d12">
    <p style="margin: 0; font-size: 13px; letter-spacing: .08em; text-transform: uppercase; color: #7a2232">Week 1 · Today</p>
    <h1 style="font: italic 700 34px Georgia, serif; margin: 6px 0 4px">Full body A</h1>
    <p style="margin: 0 0 16px; color: #6b5a4a">5 moves · about 45 minutes. This week finds your weights: one you could lift about 12 times.</p>
    <ol style="padding-left: 22px; line-height: 1.9; margin: 0 0 18px">
    <li>Goblet squat · 3 × 8–12</li><li>Dumbbell bench press · 3 × 8–12</li><li>Seated cable row · 3 × 8–12</li>
    <li>Romanian deadlift · 3 × 8–12</li><li>Plank · 3 × 30 s</li></ol>
    <p><button onclick="go()" style="font-size: 18px; padding: 10px 18px; border: 0; border-radius: 12px; background: #7a2232; color: #fff">Start rest</button>
    <button onclick="fin()" style="font-size: 18px; padding: 10px 18px">Finish</button></p>
    <p><button onclick="post({ type: 'settings' })" style="font-size: 16px">Account and app settings</button></p>
    <p><button data-sign-out onclick="out()" style="font-size: 16px">Sign out here</button></p>
    <p id="session" style="font-size: 13px; color: #6b5a4a">session: none</p>
    <p id="has" style="font-size: 13px; color: #6b5a4a">handler: no</p>
    <script>
    const t = [window.VIRT_SESSION, window.T2P_SESSION].find((v) => typeof v === 'string' && /^[A-Za-z0-9]{16,200}$/.test(v));
    try { delete window.VIRT_SESSION; delete window.T2P_SESSION; } catch (e) {}
    document.getElementById('session').textContent = t && window.VIRT_SESSION === undefined && window.T2P_SESSION === undefined ? 'session: handed over' : 'session: none';
    const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.kinetic;
    document.getElementById('has').textContent = h ? 'handler: yes' : 'handler: no';
    const post = (m) => h && h.postMessage(m);
    // what isn't saved yet (docs/unsent-2026-12.md): nothing, unless the test put something in this page's storage
    let waiting = 0;
    try { waiting = Number(localStorage.getItem('uitest.waiting') || 0); } catch (e) {}
    const showWaiting = () => { const w = document.getElementById('waiting'); if (w) w.textContent = 'waiting: ' + waiting; };
    const setWaiting = (n) => { waiting = n; try { localStorage.setItem('uitest.waiting', String(n)); } catch (e) {} showWaiting(); };
    showWaiting();
    let sends = 0;
    addEventListener('kinetic:unsent', (e) => {
      // the first send doesn't get through, the second sends one, the next the rest
      if (e.detail.send) { sends += 1; if (sends === 2) setWaiting(waiting - 1); else if (sends > 2) setWaiting(0); }
      post({ type: 'unsent', id: e.detail.id, workouts: waiting, refused: 0, walks: 0, drafts: 0, plan: false, notes: 0 });
    });
    let start = 0, end = 0;
    function go() { start = Date.now(); end = start + 90000; post({ type: 'workout.start', title: 'Full body A' });
      post({ type: 'timer.start', id: 'rest:' + start, kind: 'rest', label: 'Rest', endsAt: end, startedAt: start }); }
    function fin() { post({ type: 'timer.cancel', id: 'rest:' + start }); post({ type: 'workout.finish', summary: { mins: 1, exercises: 1, sets: 1, steps: 0 } }); }
    function out() { document.getElementById('session').textContent = 'signed out'; }
    </script></body></html>
    """

    /// The friends' stand-in with unsent work: its exercise list gives way to buttons that keep two workouts in this
    /// page's storage and sign out from the page, clear of the status line.
    static let unsentPage: String = {
        guard let a = friendPage.range(of: "<ol"), let b = friendPage.range(of: "</ol>") else { return friendPage }
        return friendPage.replacingCharacters(in: a.lowerBound..<b.upperBound, with: """
        <p><button onclick="setWaiting(2)" style="font-size: 16px">Keep two</button>
        <button onclick="post({ type: 'signOut' })" style="font-size: 16px">Page sign out</button>
        <button onclick="post({ type: 'signOut', checked: true })" style="font-size: 16px">Page asked</button></p>
        <p id="waiting" style="font-size: 13px; color: #6b5a4a">waiting: 0</p>
        """)
    }()

    /// Talks to the app the way studio Training does (docs/kinetic/bridge.md on the website).
    static let page = """
    <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="theme-color" content="#f4ede1"></head>
    <body style="font: 18px -apple-system; padding: 16px; background: #f4ede1; color: #2a1d12">
    <h2>Bridge check</h2>
    <p id="has">handler: no</p>
    <p><button onclick="go()" style="font-size: 20px">Start rest</button> <button onclick="fin()" style="font-size: 20px">Finish</button></p>
    <p><button onclick="today(false)">Post today</button> <button onclick="today(true)">Post done</button> <button onclick="post({ type: 'set.logged' })">Log set</button></p>
    <p><button onclick="openEx()">Open exercise</button> <button onclick="nextUp()">Next exercise rest</button> <button onclick="anyDays()">Post any days</button></p>
    <p id="cmd">command: none</p>
    <p id="logged">logged: 0</p>
    <p id="logid">log id: none</p>
    <script>
    const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.kinetic;
    document.getElementById('has').textContent = h ? 'handler: yes' : 'handler: no';
    let start = 0, end = 0, left = 0, paused = false;
    const post = (m) => h && h.postMessage(m);
    const startMsg = () => ({ type: 'timer.start', id: 'rest:' + start, kind: 'rest', label: 'Rest', endsAt: end, startedAt: start, next: { label: 'set 2 of Plank' } });
    function go() { start = Date.now(); end = start + 90000; post({ type: 'workout.start', title: 'Bridge test' }); post(startMsg()); }
    function today(done) {
      const n = new Date(), later = new Date(n.getTime() + 2 * 3600e3), p = (x) => String(x).padStart(2, '0');
      post({ type: 'today', date: n.getFullYear() + '-' + p(n.getMonth() + 1) + '-' + p(n.getDate()), title: 'Legs A', kind: 'workout',
        done, minutes: 45, weekDone: done ? 3 : 2, weekPlanned: 4, streakWeeks: 3, trainingDays: [0, 1, 2, 3, 4, 5, 6],
        usualTime: p(later.getHours()) + ':' + p(later.getMinutes()) });
    }
    // "any days" (Dec 4): trainingDays [], four a week, the day streak kept (not at risk today)
    function anyDays() {
      const n = new Date(), p = (x) => String(x).padStart(2, '0');
      post({ type: 'today', date: n.getFullYear() + '-' + p(n.getMonth() + 1) + '-' + p(n.getDate()), title: 'Legs A', kind: 'workout',
        done: false, minutes: 45, weekDone: 2, weekPlanned: 4, streakWeeks: 3, trainingDays: [], usualTime: '18:30',
        streak: 9, streakAtRisk: false, streakAtRiskTomorrow: false });
    }
    // Log set (#573): the open exercise's next set, as Training sends it, and the log command
    let setNo = 2, logged = 0;
    const nextSet = () => setNo > 4 ? null : { exercise: 'Chest press machine', set: setNo, of: 4, weight: 105, reps: 10,
      label: 'Chest press machine · set ' + setNo + ' of 4 · 105 × 10', rest: 90 };
    function openEx() { post({ type: 'workout.start', title: 'Bridge test' }); post({ type: 'set.next', next: nextSet() }); }
    function logIt(at) {
      if (!nextSet()) return;
      logged++; setNo++;
      document.getElementById('logged').textContent = 'logged: ' + logged;
      post({ type: 'set.logged', exercise: 'Chest press machine' });
      start = at; end = start + 90000; paused = false;
      post(Object.assign(startMsg(), { nextSet: nextSet() }));
      post({ type: 'set.next', next: nextSet() });
    }
    function fin() { post({ type: 'timer.cancel', id: 'rest:' + start }); post({ type: 'workout.finish', summary: { mins: 1, exercises: 1, sets: 1, steps: 0 } }); }
    // the chest press's last set logged by hand: the rest before the next exercise, as Training sends it
    function nextUp() {
      const leg = { exercise: 'Leg press', set: 1, of: 3, weight: 180, reps: 12, label: 'Leg press · set 1 of 3 · 180 × 12', rest: 90 };
      post({ type: 'set.logged', exercise: 'Chest press machine' });
      start = Date.now(); end = start + 90000; paused = false;
      post({ type: 'timer.start', id: 'rest:' + start, kind: 'rest', label: 'Rest', endsAt: end, startedAt: start, next: { label: 'Leg press' }, nextSet: leg });
      post({ type: 'set.next', next: leg });
    }
    addEventListener('kinetic:command', (e) => {
      const c = typeof e.detail === 'string' ? e.detail : e.detail && e.detail.command;
      document.getElementById('cmd').textContent = 'command: ' + c + (c === 'rest' ? ' ' + e.detail.seconds : '');
      if (c === 'log') {
        document.getElementById('logid').textContent = 'log id: ' + (typeof e.detail.id === 'string' && e.detail.id.length > 8 ? 'yes' : 'no');
        const at = e.detail && e.detail.at; logIt(typeof at === 'number' && at <= Date.now() ? at : Date.now());
      }
      if (c === 'rest') { paused = false; start = Date.now(); end = start + e.detail.seconds * 1000; post({ type: 'workout.start', title: 'Bridge test' }); post(startMsg()); }
      if (c === 'add15' && !paused) { end += 15000; post(startMsg()); }
      if (c === 'pause' && !paused) { paused = true; left = end - Date.now(); post({ type: 'timer.pause', id: 'rest:' + start, remaining: left }); }
      if (c === 'resume' && paused) { paused = false; end = Date.now() + left; post({ type: 'timer.resume', id: 'rest:' + start, endsAt: end }); }
    });
    </script></body></html>
    """
}
