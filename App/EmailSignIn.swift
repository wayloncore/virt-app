import SwiftUI
import UIKit
import VirtCore

/// Sign in or sign up with email (Tyler, Dec 31, 2026; docs/email-signin-2026-12.md): the first screen's second pill,
/// "Continue with email", and the three screens behind it. Nothing to remember: the server emails a 6-digit code.
///
/// 1. The address. 2. The code (six boxes, filled from the keyboard's one-time-code suggestion or by hand, sent by
/// itself on the sixth digit). 3. Only for an address with no Virt account yet: a first name and "I'm 13 or older".
/// Then Training, exactly as after Sign in with Apple: the session is a Virt session in the same Keychain item
/// (`FriendKeeper.signedIn`), handed to the page the same way.
///
/// Every rule is VirtCore's (`EmailSignIn`, `EmailCode`, `EmailOffer`; `EmailSignInTests` on Linux). Here: the calls,
/// through `FriendAPI.send` like every account call (both app headers, never a redirect, that host only), and the
/// screens. Nothing typed here is logged or kept on the phone but the session itself; the address is sent only to
/// app.virtstrength.com. No AI, no analytics.

/// Since Jan 1, 2027 the same two screens also add an email to the account someone is signed in to (Settings' "Add an
/// email"; VirtCore's `EmailLink`): `EmailFlow.Link` is the session it goes with and what happens after.

/// The calls to the email paths. The test build never asks the real server: with `-uitest-email` (or
/// `-uitest-email-link`) a stand-in answers (`EmailStandIn`), and without it the answer is a 404, so every older test sees
/// the first screen as it always was.
enum EmailAPI {
    private static func post(_ url: URL, _ body: Data, token: String? = nil) async -> (Int, Data) {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-uitest") {
            guard args.contains("-uitest-email") || args.contains("-uitest-email-link") else { return (404, Data()) }
            return await EmailStandIn.answer(url, body, token: token)
        }
        #endif
        return await FriendAPI.send(url, body: body, token: token)
    }

    /// Adding an email to the signed-in account (VirtCore's `EmailLink`): the session goes as a Bearer token.
    static func linkStart(email: String, token: String) async -> EmailLink.StartAnswer {
        let (status, data) = await post(EmailLink.startURL, EmailSignIn.startBody(email: email), token: token)
        return EmailLink.startAnswer(status: status, body: data)
    }

    static func linkVerify(email: String, code: String, token: String) async -> EmailLink.VerifyAnswer {
        let (status, data) = await post(EmailLink.verifyURL, EmailSignIn.verifyBody(email: email, code: code), token: token)
        return EmailLink.verifyAnswer(status: status, body: data, email: email)
    }

    /// Whether this server offers email (VirtCore's `EmailOffer`): nil when it can't be told.
    static func offered() async -> Bool? {
        let (status, data) = await post(EmailSignIn.startURL, EmailOffer.askBody)
        return EmailOffer.read(status: status, body: data)
    }

    static func start(email: String) async -> EmailSignIn.StartAnswer {
        let (status, data) = await post(EmailSignIn.startURL, EmailSignIn.startBody(email: email))
        return EmailSignIn.startAnswer(status: status, body: data)
    }

    static func verify(email: String, code: String, profile: EmailSignIn.Profile?) async -> EmailSignIn.VerifyAnswer {
        let (status, data) = await post(EmailSignIn.verifyURL, EmailSignIn.verifyBody(email: email, code: code, profile: profile))
        return EmailSignIn.verifyAnswer(status: status, body: data, email: email)
    }
}

/// The server's last word on whether it offers email (VirtCore's `EmailOffer`: the answer and its time, a new
/// UserDefaults key), and whether it has answered this launch.
@MainActor enum EmailOfferMemory {
    static var kept: EmailOffer? {
        get { EmailOffer.decode(UserDefaults.standard.data(forKey: EmailOffer.key)) }
        set {
            if let d = newValue?.encoded() { UserDefaults.standard.set(d, forKey: EmailOffer.key) } else { UserDefaults.standard.removeObject(forKey: EmailOffer.key) }
        }
    }

    /// The server has answered since Virt started: it isn't asked again until the next launch.
    static var answered = false
    private static var asking = false

    /// Whether the first screen shows the email pill right now, before any answer.
    static var showsNow: Bool { EmailOffer.atLaunch(kept: kept, now: Date()).shows }

    /// Asks the server once per launch, if the kept answer says to. nil: nothing new (not asked, or no answer).
    static func ask() async -> Bool? {
        guard !answered, !asking, EmailOffer.atLaunch(kept: kept, now: Date()).asks else { return nil }
        asking = true
        let answer = await EmailAPI.offered()
        asking = false
        guard answer != nil else { return nil }
        answered = true
        let after = EmailOffer.after(answer: answer, kept: kept, now: Date())
        kept = after.kept
        return after.shows
    }

    /// The server said 404 in the middle of the flow.
    static func turnedOff() {
        answered = true
        kept = EmailOffer.turnedOff(now: Date())
    }
}

/// Whether the settings sheet's one card about adding an email is done with on this phone (VirtCore's `EmailNudge`).
@MainActor enum EmailNudgeMemory {
    static var done: Bool { UserDefaults.standard.bool(forKey: EmailNudge.key) }
    static func finish() { UserDefaults.standard.set(true, forKey: EmailNudge.key) }
}

/// The flow behind "Continue with email", and behind Settings' "Add an email" (`link`): which screen, what's typed, and
/// what the server said.
@MainActor final class EmailFlow: ObservableObject {
    /// `profile` is only for signing in; `added` and `refused` only for adding an email.
    enum Stage: Equatable { case email, code, profile, added, refused(EmailLink.Refusal) }
    /// How the flow ends, for the screen it came from.
    enum End: Equatable { case signedIn, back, notOffered, tooYoung }

    /// Adding an email to the account that's signed in.
    struct Link {
        /// The Virt session it's for.
        let token: String
        /// The account has an email now: how it's shown, or nil when only that there is one is known.
        let has: @MainActor (_ masked: String?) -> Void
        /// The server refused the session: the shell checks it and, when it's really gone, goes to the first screen with
        /// anything unsent kept (`signInRanOut`). True when Virt has moved on; false when nothing changed.
        let signInGone: @MainActor () async -> Bool
    }
    let link: Link?

    @Published var stage = Stage.email
    @Published var typedEmail = ""
    /// The address the code went to.
    @Published private(set) var email = ""
    @Published private(set) var code = EmailCode(sentAt: Date())
    @Published var name = ""
    @Published var age13 = false
    /// A call is on its way (the code screen's own try is `code.checking`).
    @Published private(set) var busy = false
    /// What the screen says, besides the code's own words.
    @Published private(set) var problem: String?
    /// A picture of one state for the test build's gallery: nothing is focused, so no keyboard covers it.
    let still: Bool

    var end: @MainActor (End) -> Void = { _ in }

    init(link: Link? = nil, still: Bool = false) {
        self.link = link
        self.still = still
    }

    var emailOk: Bool { EmailSignIn.cleanEmail(typedEmail) != nil }
    var profile: EmailSignIn.Profile? { EmailSignIn.Profile(name: name, age13: age13) }

    func editedEmail() { if problem != nil { problem = nil } }

    // MARK: The address

    func sendEmail() {
        guard !busy else { return }
        guard let e = EmailSignIn.cleanEmail(typedEmail) else {
            problem = EmailSignIn.says(.badEmail)
            return
        }
        busy = true
        problem = nil
        Task {
            guard await askForCode(e) else { return }
            email = e
            code = EmailCode(sentAt: Date())
            stage = .code
        }
    }

    /// Asks for a code for this address, to sign in or to add it. True when it's on its way; anything else is already
    /// said (or has left the screen). `busy` is over when it answers.
    private func askForCode(_ e: String) async -> Bool {
        guard let link else {
            let answer = await EmailAPI.start(email: e)
            busy = false
            switch answer {
            case .sent: return true
            case .notOffered: leaveNotOffered()
            case .badEmail:
                stage = .email
                problem = EmailSignIn.says(answer)
            default: problem = EmailSignIn.says(answer)
            }
            return false
        }
        let answer = await EmailAPI.linkStart(email: e, token: link.token)
        // still busy while the shell checks the sign-in, so nothing else is tapped meanwhile
        if answer == .signInAgain, await link.signInGone() { return false }
        busy = false
        if let r = EmailLink.refusal(answer) {
            refused(r)
            return false
        }
        if answer == .badEmail { stage = .email }
        problem = EmailLink.says(answer)
        return answer == .sent
    }

    private func refused(_ r: EmailLink.Refusal) {
        if r == .has { link?.has(nil) }
        if r == .notOffered { EmailOfferMemory.turnedOff() }
        problem = nil
        stage = .refused(r)
    }

    // MARK: The code

    /// The code field changed: the sixth digit sends it.
    func typedCode(_ raw: String) {
        if problem != nil { problem = nil }
        if code.typed(raw, now: Date()) { verify() }
    }

    func tryCodeAgain() {
        if code.tryAgain(now: Date()) { verify() }
    }

    func sendNewCode() {
        guard !busy, code.canResend(now: Date()) else { return }
        busy = true
        problem = nil
        Task {
            if await askForCode(email) { code.resent(now: Date()) }
        }
    }

    func differentEmail() {
        guard !busy, !code.checking else { return }
        problem = nil
        stage = .email
    }

    // MARK: A new account

    func createAccount() {
        guard !busy, let p = profile else { return }
        // the code ran out while the name was typed: back to the code screen, which says so
        guard code.tryAgain(now: Date()) else {
            stage = .code
            return
        }
        busy = true
        problem = nil
        verify(p)
    }

    /// One try with the server, from the code screen (no profile) or the profile screen.
    private func verify(_ profile: EmailSignIn.Profile? = nil) {
        if let link { return verifyLink(link) }
        let e = email, c = code.digits
        Task {
            let answer = await EmailAPI.verify(email: e, code: c, profile: profile)
            busy = false
            code.answered(answer, now: Date())
            switch answer {
            case .signedIn(let session, _):
                // the same Keychain item as Sign in with Apple, and then the same way in
                FriendKeeper.signedIn(session)
                end(.signedIn)
            case .needsProfile:
                stage = .profile
            case .badName:
                stage = .profile
                problem = "Pick a name of at least two characters."
            case .tooYoung:
                end(.tooYoung)
            case .badEmail:
                stage = .email
                problem = EmailSignIn.says(.badEmail)
            case .notOffered:
                leaveNotOffered()
            case .wrongCode, .tooMany:
                // the code screen says which (`EmailCode.says`)
                stage = .code
            case .noConnection:
                if stage == .profile { problem = "No connection. Check your signal and try again." }
            case .failed:
                if stage == .profile { problem = "Couldn't create your account just now. Try again in a moment." }
            }
        }
    }

    /// One try at adding the address, from the code screen.
    private func verifyLink(_ link: Link) {
        let e = email, c = code.digits
        Task {
            let answer = await EmailAPI.linkVerify(email: e, code: c, token: link.token)
            if answer == .signInAgain {
                if await link.signInGone() { return }
                // nobody was signed out: the digits stay, with Try again
                return code.linkAnswered(.failed, now: Date())
            }
            code.linkAnswered(answer, now: Date())
            if let r = EmailLink.refusal(answer) { return refused(r) }
            switch answer {
            case .added(let masked):
                link.has(masked)
                stage = .added
            case .badEmail:
                stage = .email
                problem = EmailSignIn.says(.badEmail)
            default:
                break  // the code screen says which (`EmailCode.says`)
            }
        }
    }

    private func leaveNotOffered() {
        EmailOfferMemory.turnedOff()
        end(.notOffered)
    }

    func back() {
        guard !busy, !code.checking else { return }
        switch stage {
        case .email, .added, .refused: end(.back)
        case .code, .profile: differentEmail()
        }
    }

    /// The profile step's "Back to sign-in options": the first screen, with Sign in with Apple. Nothing was made.
    func backToOptions() {
        guard !busy, !code.checking else { return }
        end(.back)
    }

    #if DEBUG
    /// One state, drawn still, for the gallery (`-uitest-signin`).
    static func picture(_ name: String) -> EmailFlow {
        // "link-…": the same screens adding an email to the account that's signed in
        let linking = name.hasPrefix("link-")
        let f = EmailFlow(link: linking ? Link(token: "", has: { _ in }, signInGone: { false }) : nil, still: true)
        let now = Date()
        f.typedEmail = "sam@example.com"
        f.email = "sam@example.com"
        switch name {
        case "email-empty":
            f.typedEmail = ""
        case "email-error":
            f.typedEmail = "sam@example"
            f.problem = EmailSignIn.says(.badEmail)
        case "code":
            f.stage = .code
            f.code = EmailCode(sentAt: now)
        case "code-typing":
            f.stage = .code
            f.code = EmailCode(sentAt: now.addingTimeInterval(-40))
            _ = f.code.typed("4821", now: now)
        case "code-filled":
            f.stage = .code
            _ = f.code.typed("482193", now: now)
        case "code-error":
            f.stage = .code
            f.code = EmailCode(sentAt: now.addingTimeInterval(-40))
            _ = f.code.typed("482193", now: now)
            f.code.answered(.wrongCode, now: now)
        case "code-too-many":
            f.stage = .code
            f.code = EmailCode(sentAt: now.addingTimeInterval(-40))
            _ = f.code.typed("482193", now: now)
            f.code.answered(.tooMany(seconds: nil), now: now)
        case "code-offline":
            f.stage = .code
            _ = f.code.typed("482193", now: now)
            f.code.answered(.noConnection, now: now)
        case "profile":
            f.stage = .profile
            _ = f.code.typed("482193", now: now)
            f.code.answered(.needsProfile, now: now)
        case "profile-filled":
            f.stage = .profile
            _ = f.code.typed("482193", now: now)
            f.code.answered(.needsProfile, now: now)
            f.name = "Sam"
            f.age13 = true
        case "link-email":
            f.typedEmail = ""
        case "link-code":
            f.stage = .code
            f.code = EmailCode(sentAt: now)
        case "link-added":
            f.stage = .added
        case "link-taken":
            f.stage = .refused(.taken)
        case "link-has":
            f.stage = .refused(.has)
        case "link-not-offered":
            f.stage = .refused(.notOffered)
        default:
            break
        }
        return f
    }
    #endif
}

/// The three screens, on pure black like the first screen they come from. Cream words, one gold button (the next tap).
struct EmailFlowView: View {
    @StateObject private var flow: EmailFlow
    private let end: @MainActor (EmailFlow.End) -> Void
    private enum Field: Hashable { case email, code, name }
    @FocusState private var focus: Field?

    init(flow: EmailFlow? = nil, end: @escaping @MainActor (EmailFlow.End) -> Void) {
        _flow = StateObject(wrappedValue: flow ?? EmailFlow())
        self.end = end
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button { flow.back() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold))
                        .frame(width: 44, height: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(Color.virtText)
                .accessibilityLabel("Back")
                .accessibilityIdentifier("email-back")
                .padding(.top, 8)
                Group {
                    switch flow.stage {
                    case .email: emailStage
                    case .code: codeStage
                    case .profile: profileStage
                    case .added: addedStage
                    case .refused(let r): refusedStage(r)
                    }
                }
                .padding(.top, 20)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: 468, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.black.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("email-flow")
        .onAppear {
            flow.end = end
            focusStage()
        }
        .onChange(of: flow.stage) { _, _ in focusStage() }
    }

    private func focusStage() {
        guard !flow.still else { return }
        let f: Field
        switch flow.stage {
        case .email: f = .email
        case .code: f = .code
        case .profile: f = .name
        case .added, .refused:
            focus = nil
            return
        }
        // after the screen is in, so the keyboard comes up with it
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { focus = f }
    }

    private func heading(_ title: String, _ text: Text) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title.weight(.bold)).foregroundStyle(Color.virtText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            text.font(.body).foregroundStyle(Color.virtMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 26)
    }

    private func says(_ words: String?, id: String) -> some View {
        Group {
            if let words {
                Label(words, systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(Color.virtText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                    .accessibilityIdentifier(id)
            }
        }
    }

    // MARK: 1. The address

    private var emailStage: some View {
        VStack(alignment: .leading, spacing: 0) {
            if flow.link != nil {
                heading("Add your email", Text("We'll send a 6-digit code to make sure it's yours. Then you can sign in with your email or with Apple, on any device."))
            } else {
                heading("What's your email?", Text("We'll send a 6-digit code to sign you in, or to create your account if you're new."))
            }
            TextField("", text: $flow.typedEmail, prompt: Text(verbatim: "name@example.com").foregroundStyle(Color.virtMuted.opacity(0.7)))
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.continue)
                .focused($focus, equals: .email)
                .font(.system(size: 19))
                .foregroundStyle(Color.virtText)
                .tint(.virtGold)
                .padding(.horizontal, 16)
                .frame(minHeight: 54)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.virtSurface2))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(focus == .email ? Color.virtGold : Color.white.opacity(0.14), lineWidth: 1))
                .accessibilityLabel("Email")
                .accessibilityIdentifier("email-field")
                .onSubmit { flow.sendEmail() }
                .onChange(of: flow.typedEmail) { _, _ in flow.editedEmail() }
            says(flow.problem, id: "email-problem")
            GoldButton(title: "Continue", id: "email-continue", busy: flow.busy, enabled: flow.emailOk, action: { flow.sendEmail() })
                .padding(.top, 20)
            SmallWords(words: flow.link != nil
                       ? "Virt uses this email only to sign you in. [Privacy](https://virtstrength.com/privacy)"
                       : "For ages 13 and up. [Terms](https://virtstrength.com/terms) · [Privacy](https://virtstrength.com/privacy)")
                .padding(.top, 22)
        }
    }

    // MARK: 2. The code

    private var codeStage: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Enter your code", Text("We sent a 6-digit code to \(Text(flow.email).foregroundStyle(Color.virtText)). It's good for 10 minutes."))
            ZStack {
                HStack(spacing: 8) {
                    ForEach(0..<EmailCode.length, id: \.self) { i in box(i) }
                }
                .accessibilityHidden(true)
                // the one real field, over the boxes: it takes the taps, the keyboard's code suggestion and a paste;
                // its own text and caret are clear, since the boxes show the digits
                TextField("", text: Binding(get: { flow.code.digits }, set: { flow.typedCode($0) }))
                    .textContentType(.oneTimeCode)
                    .keyboardType(.numberPad)
                    .focused($focus, equals: .code)
                    .foregroundStyle(.clear)
                    .tint(.clear)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .contentShape(Rectangle())
                    .accessibilityLabel("6-digit code")
                    .accessibilityIdentifier("email-code")
            }
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                VStack(alignment: .leading, spacing: 0) {
                    says(flow.code.says(now: tick.date) ?? flow.problem, id: "email-code-problem")
                    if flow.code.checking {
                        HStack(spacing: 10) {
                            ProgressView().tint(.virtGold)
                            Text("Checking…").font(.subheadline).foregroundStyle(Color.virtMuted)
                        }
                        .padding(.top, 14)
                        .accessibilityIdentifier("email-checking")
                    }
                    if flow.code.offersTryAgain {
                        GoldButton(title: "Try again", id: "email-try-again", busy: false, enabled: true, action: { flow.tryCodeAgain() })
                            .padding(.top, 18)
                    }
                    let can = flow.code.canResend(now: tick.date) && !flow.busy
                    Button { flow.sendNewCode() } label: {
                        Text(flow.code.resendLabel(now: tick.date)).font(.body.weight(.medium)).monospacedDigit()
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .foregroundStyle(can ? Color.virtGold : Color.virtMuted)
                    .disabled(!can)
                    .padding(.top, 14)
                    .accessibilityIdentifier("email-resend")
                }
            }
            Button { flow.differentEmail() } label: {
                Text("Use a different email").font(.body.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
            }
            .foregroundStyle(Color.virtText.opacity(0.8))
            .disabled(flow.busy || flow.code.checking)
            .accessibilityIdentifier("email-different")
        }
    }

    private func box(_ i: Int) -> some View {
        let digits = Array(flow.code.digits)
        let next = i == digits.count && focus == .code && !flow.code.checking
        return RoundedRectangle(cornerRadius: 10).fill(Color.virtSurface2)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(next ? Color.virtGold : Color.white.opacity(0.14), lineWidth: next ? 1.5 : 1))
            .overlay(Text(i < digits.count ? String(digits[i]) : "").font(.system(size: 28, weight: .semibold, design: .rounded)).foregroundStyle(Color.virtText))
            .frame(maxWidth: 64).frame(height: 60)
    }

    // MARK: 3. A new account

    private var profileStage: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Create your account", Text("You're new here. What should we call you? Friends you add see your name; your training stays yours."))
            TextField("", text: $flow.name, prompt: Text("First name").foregroundStyle(Color.virtMuted.opacity(0.7)))
                .textContentType(.givenName)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($focus, equals: .name)
                .font(.system(size: 19))
                .foregroundStyle(Color.virtText)
                .tint(.virtGold)
                .padding(.horizontal, 16)
                .frame(minHeight: 54)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.virtSurface2))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(focus == .name ? Color.virtGold : Color.white.opacity(0.14), lineWidth: 1))
                .accessibilityLabel("First name")
                .accessibilityIdentifier("email-name")
                .onSubmit { focus = nil }
            Button { flow.age13.toggle() } label: {
                HStack(spacing: 12) {
                    Image(systemName: flow.age13 ? "checkmark.square.fill" : "square")
                        .font(.system(size: 26)).foregroundStyle(flow.age13 ? Color.virtGold : Color.virtMuted)
                    Text("I'm 13 or older").font(.body).foregroundStyle(Color.virtText)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 14)
            .accessibilityAddTraits(flow.age13 ? .isSelected : [])
            .accessibilityIdentifier("email-age13")
            says(flow.problem, id: "email-profile-problem")
            // someone who already has an account with Apple lands here too (the server can't tell): the way back, said
            // quietly; creating a new account stays the next tap
            VStack(alignment: .leading, spacing: 0) {
                Text(EmailSignIn.alreadyWithApple).font(.footnote).foregroundStyle(Color.virtMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("email-already-apple")
                Button { flow.backToOptions() } label: {
                    Text(EmailSignIn.backToOptions).font(.footnote.weight(.semibold)).underline()
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .foregroundStyle(Color.virtText)
                .disabled(flow.busy)
                .accessibilityIdentifier("email-back-to-options")
            }
            .padding(.top, 14)
            GoldButton(title: "Create account", id: "email-create", busy: flow.busy, enabled: flow.profile != nil, action: { flow.createAccount() })
                .padding(.top, 8)
            SmallWords(words: "By creating an account you agree to Virt's [Terms](https://virtstrength.com/terms) and [Privacy Policy](https://virtstrength.com/privacy).")
                .padding(.top, 22)
        }
    }

    // MARK: Adding an email: how it ended

    private var addedStage: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(Color.virtDone)
                .padding(.bottom, 18)
                .accessibilityHidden(true)
            heading(EmailLink.addedTitle, Text(EmailLink.addedWords))
            GoldButton(title: "Done", id: "email-link-done", busy: false, enabled: true, action: { flow.back() })
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("email-link-added")
    }

    private func refusedStage(_ r: EmailLink.Refusal) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(r.title, Text(r.words))
            if r == .taken {
                GoldButton(title: "Use a different email", id: "email-link-different", busy: false, enabled: true, action: { flow.differentEmail() })
            } else {
                GoldButton(title: "Done", id: "email-link-done", busy: false, enabled: true, action: { flow.back() })
            }
            if r.pointsToSupport {
                // a SwiftUI link, so it opens in Safari
                Link(destination: EmailLink.supportURL) {
                    Text("Get help from Support").font(.body.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
                }
                .foregroundStyle(Color.virtText.opacity(0.8))
                .padding(.top, 14)
                .accessibilityIdentifier("email-link-support")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("email-link-refused")
    }
}

/// The one filled gold button of a screen: the next tap. The label is the brand's on-gold.
private struct GoldButton: View {
    let title: String
    let id: String
    let busy: Bool
    let enabled: Bool
    let action: @MainActor () -> Void

    var body: some View {
        Button { action() } label: {
            ZStack {
                Text(title).font(.system(size: 19, weight: .semibold)).opacity(busy ? 0 : 1)
                if busy { ProgressView().tint(.virtOnGold) }
            }
            .frame(maxWidth: .infinity).frame(height: 52)
            .contentShape(Rectangle())
        }
        .foregroundStyle(Color.virtOnGold)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.virtGold.opacity(enabled || busy ? 1 : 0.35)))
        .disabled(!enabled || busy)
        .accessibilityIdentifier(id)
    }
}

/// The small print, with its links (SwiftUI links, so they open in Safari).
private struct SmallWords: View {
    let words: LocalizedStringKey

    var body: some View {
        Text(words).font(.footnote).foregroundStyle(.white.opacity(0.55)).tint(.white.opacity(0.8))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("email-small-print")
    }
}

#if DEBUG
/// The test build's stand-in for the email paths (`-uitest-email`; no network): any well-formed address is sent a
/// code, and the code is always 123456. An address starting "new" has no account yet; "slow" is asked to wait;
/// "offline" gets no answer. 000000 is "too many tries"; any other code is wrong. `VIRT_EMAIL_OFFER`: `off` answers
/// 404 (email not offered) and `none` never answers. Adding an email (`-uitest-email-link`; only with a session, like the
/// server): "has" is an account that has one, "taken" belongs to an account with training, "gone" is a session the server
/// no longer takes.
enum EmailStandIn {
    static let code = "123456"
    static let token = "Vacct" + String(repeating: "e1", count: 32)

    static func answer(_ url: URL, _ body: Data, token: String? = nil) async -> (Int, Data) {
        try? await Task.sleep(nanoseconds: 300_000_000)
        switch ProcessInfo.processInfo.environment["VIRT_EMAIL_OFFER"] {
        case "off": return (404, Data())
        case "none": return (0, Data())
        default: break
        }
        let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let email = (j["email"] as? String ?? "").lowercased()
        guard EmailSignIn.cleanEmail(email) != nil else { return (400, Data(#"{"error":"email"}"#.utf8)) }
        if email.hasPrefix("offline") { return (0, Data()) }
        if url == EmailLink.startURL || url == EmailLink.verifyURL {
            guard let token, VirtAccount.isVirtToken(token), !email.hasPrefix("gone") else { return (401, Data(#"{"ok":false,"error":"session","code":"session"}"#.utf8)) }
            if email.hasPrefix("has") { return (409, Data(#"{"ok":false,"error":"has"}"#.utf8)) }
            if url == EmailLink.verifyURL {
                guard j["code"] as? String == code else { return (401, Data(#"{"ok":false,"error":"code"}"#.utf8)) }
                if email.hasPrefix("taken") { return (409, Data(#"{"ok":false,"error":"taken"}"#.utf8)) }
                return (200, (try? JSONSerialization.data(withJSONObject: ["ok": true, "email": email])) ?? Data())
            }
        }
        if url == EmailSignIn.startURL || url == EmailLink.startURL {
            if email.hasPrefix("slow") { return (429, Data(#"{"error":"slow","retryAfter":40}"#.utf8)) }
            return (200, Data(#"{"ok":true}"#.utf8))
        }
        let typed = j["code"] as? String ?? ""
        if typed == "000000" { return (429, Data(#"{"error":"slow"}"#.utf8)) }
        guard typed == code else { return (401, Data(#"{"error":"code"}"#.utf8)) }
        let isNew = email.hasPrefix("new")
        let name = FriendSignIn.cleanName(j["name"] as? String ?? "")
        if isNew && (name == nil || (j["age13"] as? Bool) != true) { return (200, Data(#"{"needs":"profile"}"#.utf8)) }
        let o: [String: Any] = ["ok": true, "account": ["id": "a_uitest_" + (isNew ? "new" : "sam"), "name": name ?? "Sam"],
                                "token": Self.token, "new": isNew]
        return (200, (try? JSONSerialization.data(withJSONObject: o)) ?? Data())
    }
}
#endif
