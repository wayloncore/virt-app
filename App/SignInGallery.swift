#if DEBUG
import SwiftUI
import VirtCore

/// The test build's sign-in gallery (`-uitest-signin`, one page per launch, `VIRT_SIGNIN_PAGE`): the first screen and
/// the email screens, each in one still state, so the Mac run can screenshot what a simulator can't reach by itself
/// (a wrong code, too many tries, no connection) and what one simulator can't be (the smallest iPhone). Nothing here
/// talks to a server.
///
/// - `first`, `first-apple`: the first screen with both pills, and with Apple alone (as before email).
/// - `first-small`, `first-small-apple`: the same at 375 × 667 points, the smallest iPhone Virt runs on (iPhone SE),
///   drawn at real size with a line around it. `first-small-large`: that size with very large text (Accessibility 3).
/// - `email-empty`, `email`, `email-error`, `code`, `code-typing`, `code-filled`, `code-error`, `code-too-many`,
///   `code-offline`, `profile`, `profile-filled`: `EmailFlow.picture`. A `-small` or `-large` ending draws it at the
///   small size, or there with very large text.
/// - `link-email`, `link-code`, `link-added`, `link-taken`, `link-has`, `link-not-offered`: Settings' "Add an email"
///   (`EmailFlow.picture`). `settings-nudge`, `settings-both`: the settings sheet with the card, and with both methods.
struct SignInGallery: View {
    let page: String

    private var small: Bool { page.contains("-small") }
    private var large: Bool { page.hasSuffix("-large") }
    private var name: String {
        var n = page
        for end in ["-large", "-small"] where n.hasSuffix(end) { n = String(n.dropLast(end.count)) }
        return n
    }

    var body: some View {
        Group {
            if small {
                ZStack {
                    Color(white: 0.16).ignoresSafeArea()
                    screen
                        .frame(width: 375, height: 667)
                        .background(Color.black)
                        .clipped()
                        .overlay(Rectangle().stroke(Color.white.opacity(0.35), lineWidth: 1))
                }
            } else {
                screen
            }
        }
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("signin-gallery-\(page)")
    }

    /// Someone signed in with Apple, with no email yet or with one.
    private var settings: SettingsAccount {
        let both = name.hasSuffix("-both")
        return SettingsAccount(door: .friend, name: "Sam", midWorkout: false,
                               methods: { _ in SignInMethods(apple: true, email: both ? "t••••@example.com" : nil, canAdd: !both) },
                               link: EmailFlow.Link(token: "", has: { _ in }, signInGone: { false }),
                               mayLeave: { _ in false }, leave: {}, delete: { .notHere })
    }

    @ViewBuilder private var screen: some View {
        let sized = large ? DynamicTypeSize.accessibility3 : DynamicTypeSize.large
        if name.hasPrefix("first") {
            DoorsView(opened: { _ in }, note: name.hasSuffix("-note") ? AccountPlan.Leave.ranOut.note : nil,
                      tryIt: {}, emailPill: !name.contains("-apple"))
                .dynamicTypeSize(sized)
        } else if name.hasPrefix("settings") {
            SettingsView(account: settings) {}
                .dynamicTypeSize(sized)
        } else {
            EmailFlowView(flow: EmailFlow.picture(name), end: { _ in })
                .dynamicTypeSize(sized)
        }
    }
}
#endif
