import XCTest
@testable import VirtCore

/// Training opens inside the app; everything else a link opens goes to Safari, Mail or Phone.
final class NavigationTests: XCTestCase {
    func choose(_ s: String, main: Bool = true) -> Navigation.Choice { Navigation.choose(URL(string: s), mainFrame: main) }

    /// Tyler's door (the test build's stand-in pages only): tyleralocke.com stays inside. The studio's sign-in pages
    /// left with it (Dec 2026): Cloudflare Access and the identity providers go outside now.
    func testStudioStaysInsideOnTheTestDoor() {
        XCTAssertEqual(choose("https://studio.tyleralocke.com/training"), .load)
        XCTAssertEqual(choose("https://tyleralocke.com/library"), .load)
        XCTAssertEqual(choose("https://studio.tyleralocke.com/cdn-cgi/access/authorized?token=x"), .load)
        XCTAssertEqual(choose("https://proud-unit-177a.cloudflareaccess.com/cdn-cgi/access/login/studio.tyleralocke.com?kid=x"), .openOutside)
        XCTAssertEqual(choose("https://challenges.cloudflare.com/cdn-cgi/challenge-platform/x"), .openOutside)
        XCTAssertEqual(choose("https://accounts.google.com/o/oauth2/auth"), .openOutside)
        XCTAssertEqual(choose("about:blank"), .load)
    }

    func testOtherPagesGoOutside() {
        XCTAssertEqual(choose("https://www.youtube.com/watch?v=x"), .openOutside)
        XCTAssertEqual(choose("https://github.com/wayloncore"), .openOutside)
        XCTAssertEqual(choose("https://github.com/login"), .openOutside)
        XCTAssertEqual(choose("https://eviltyleralocke.com/"), .openOutside, "a look-alike host isn't the studio")
        XCTAssertEqual(choose("mailto:someone@example.com"), .openOutside)
        XCTAssertEqual(choose("tel:5551234"), .openOutside)
        XCTAssertEqual(choose("sms:5551234"), .block, "mail and phone only (Dec 2026)")
        XCTAssertEqual(choose("javascript:alert(1)"), .block)
        XCTAssertEqual(choose("file:///etc/passwd"), .block)
    }

    func testFramesLoadWhereTheyAre() {
        XCTAssertEqual(choose("https://www.youtube.com/embed/x", main: false), .load)
    }

    func testWhichPage() {
        XCTAssertTrue(Navigation.isTraining(URL(string: "https://studio.tyleralocke.com/training#today")))
        XCTAssertFalse(Navigation.isTraining(URL(string: "https://studio.tyleralocke.com/live")))
        XCTAssertEqual(Navigation.home.absoluteString, "https://studio.tyleralocke.com/training")
    }

    func testTheGuestPageIsTrainingOnTheFriendsDoor() {
        XCTAssertEqual(Navigation.guestHome.absoluteString, "https://app.virtstrength.com/try")
        XCTAssertTrue(Navigation.isTraining(Navigation.guestHome, door: .friend))
        XCTAssertFalse(Navigation.isTraining(URL(string: "https://app.virtstrength.com/privacy"), door: .friend))
        XCTAssertFalse(Navigation.isTraining(URL(string: "https://train.time2play.live/try"), door: .friend), "the old address")
        XCTAssertTrue(BridgeMessage.isGuestSignIn(object: ["type": "signIn", "from": "guest"]))
        XCTAssertFalse(BridgeMessage.isGuestSignIn(object: ["type": "today"]))
        XCTAssertFalse(BridgeMessage.isGuestSignIn(object: "signIn"))
        XCTAssertTrue(BridgeMessage.isOpenSettings(object: ["type": "settings"]))
        XCTAssertFalse(BridgeMessage.isOpenSettings(object: ["type": "signIn"]))
        XCTAssertFalse(BridgeMessage.isOpenSettings(object: ["settings": true]))
    }
}
