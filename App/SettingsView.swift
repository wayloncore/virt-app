import SwiftUI
import UIKit
import UserNotifications
import VirtCore

/// Virt's own settings and tips: a native sheet, because the page has no settings for these. Open it from the Home
/// Screen icon (touch and hold, Settings and tips) or `virt://settings`.
/// Who's signed in, for the settings sheet's Sign-in section, and what it can do.
struct SettingsAccount {
    var door: Door?
    /// The friend's name ("Sam"); empty for Tyler's door.
    var name: String
    /// Tyler's own Training, signed in with Apple (#732).
    var owner = false
    /// Signed in with the emailed code, not with Apple (Dec 31, 2026).
    var email = false
    /// Switching waits until the workout's done.
    var midWorkout: Bool
    /// A workout or a walk is going: no card about email, and adding one waits.
    var busy = false
    /// How this account can be signed in to, asked again after an email is added (VirtCore's `SignInMethods`): the
    /// argument is whether the server offers email. nil: the section doesn't show.
    var methods: @MainActor (Bool) -> SignInMethods? = { _ in nil }
    /// What adding an email goes with (the Virt session, and what happens after); nil when it can't be added here.
    var link: EmailFlow.Link?
    /// Asks the server how this account can be signed in to (its `me`); `methods` then reads what it said.
    var refreshMethods: @MainActor () async -> Void = {}
    /// The one question before a sign-out or Delete account, asked by the shell over this sheet: the ordinary
    /// confirmation, or what isn't saved to the account yet (VirtCore's `LeaveWarning`). True to go ahead.
    var mayLeave: (LeaveWarning.Kind) async -> Bool
    var leave: () -> Void
    /// Deletes a friend's account (VirtCore's `DeleteAnswer`): `.deleted` only on the server's own word, and then
    /// Virt has already left the door (the sheet goes with it); anything else says why, and may be tried again.
    var delete: () async -> DeleteAnswer
    /// Training's screens are running from inside the app (the bundle).
    var bundled = false
    /// Loads Training from the website instead, for the rest of this launch (audit M5's escape hatch).
    var reload: () -> Void = {}
}

struct SettingsView: View {
    var account: SettingsAccount
    var done: () -> Void

    /// Asking the page what isn't saved yet, or the question is up: neither button starts another.
    @State private var asking = false
    @State private var deleting = false
    @State private var deleteNote: String?
    /// The last delete didn't go through and can be tried again: the alert offers it.
    @State private var retryDelete = false

    @State private var soundsOn = SoundBoard.shared.enabled
    @State private var style = SoundBoard.shared.style
    @State private var remindersOn = Reminders.shared.enabled == true
    @State private var alertsDenied = false
    private let today = Engine.shared.today
    /// The server offers email (VirtCore's `EmailOffer`, the first screen's own rule and memory).
    @State private var emailOffered = EmailOfferMemory.showsNow
    @State private var nudgeDone = EmailNudgeMemory.done
    @State private var addingEmail = false
    /// Counts up after the add-an-email screens close, so the methods are read again.
    @State private var methodsRead = 0

    private var methods: SignInMethods? {
        _ = methodsRead
        return account.methods(emailOffered)
    }

    /// The one quiet card about adding an email (VirtCore's `EmailNudge`): here only, never over Training.
    private var nudge: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "envelope.fill").font(.body).foregroundStyle(Color.virtGold)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
                Text(EmailNudge.words).font(.body).foregroundStyle(Color.virtText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("email-nudge")
                Spacer(minLength: 0)
                Button {
                    EmailNudgeMemory.finish()
                    withAnimation { nudgeDone = true }
                } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Color.virtMuted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .padding(.top, -12).padding(.trailing, -12)
                .accessibilityLabel("Dismiss")
                .accessibilityIdentifier("email-nudge-dismiss")
            }
            Button { addingEmail = true } label: {
                Text("Add an email").font(.body.weight(.semibold)).foregroundStyle(Color.virtOnGold)
                    .frame(maxWidth: .infinity).frame(minHeight: 44)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.virtGold))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(deleting || asking)
            .accessibilityIdentifier("email-nudge-add")
        }
        .padding(.vertical, 6)
    }

    private func methodsSection(_ m: SignInMethods) -> some View {
        Section {
            if m.apple {
                LabeledContent("Apple", value: "Connected").accessibilityIdentifier("method-apple")
            }
            if let e = m.email {
                LabeledContent("Email", value: e).accessibilityIdentifier("method-email")
            }
            if m.canAdd, account.link != nil {
                Button("Add an email") { addingEmail = true }
                    .disabled(account.busy || deleting || asking)
                    .accessibilityIdentifier("add-email")
            }
        } header: {
            Text("Sign-in methods")
        } footer: {
            if m.canAdd {
                Text(account.busy ? "You can add an email once your workout or walk is done."
                     : "With an email on your account, you can sign in with a code we send you, on any device.")
            } else if m.apple {
                Text("You can sign in to this account with either.")
            }
        }
    }

    /// One style in the list: its name and what it does, a check on the chosen one.
    private func styleRow(_ s: SoundStyle) -> some View {
        Button {
            style = s
            PrefsHub.shared.setStyle(s, preview: true)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.name).foregroundStyle(soundsOn ? Color.primary : Color.secondary)
                    Text(s.detail).font(.caption).foregroundStyle(Color.virtMuted)  // muted, not the button's gold
                }
                Spacer()
                if s == style {
                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Color.virtGold)
                }
            }
            .contentShape(Rectangle())
        }
        .disabled(!soundsOn)
        .accessibilityIdentifier("style-\(s.rawValue)")
        .accessibilityAddTraits(s == style ? .isSelected : [])
    }

    var body: some View {
        NavigationStack {
            List {
                if EmailNudge.shows(methods: methods, done: nudgeDone, busy: account.busy), account.link != nil {
                    Section { nudge }
                }

                Section {
                    LabeledContent("Signed in", value: account.owner ? "Tyler, with Apple" : account.door == .friend ? (account.name.isEmpty ? (account.email ? "With email" : "With Apple") : account.name) : "Tyler's studio")
                        .accessibilityIdentifier("signed-in-as")
                    Button("Sign out") { ask(.signOut) { account.leave() } }
                        .disabled(account.midWorkout || deleting || asking)
                        .accessibilityIdentifier("switch-sign-in")
                    if account.door == .friend && !account.owner {
                        Button("Delete account", role: .destructive) { ask(.delete) { runDelete() } }
                            .foregroundStyle(Color.virtDanger)  // red only for what can't be taken back
                            .disabled(account.midWorkout || deleting || asking)
                            .accessibilityIdentifier("delete-account")
                    }
                } header: {
                    Text("Sign-in")
                } footer: {
                    Text(signInFooter)
                }

                if let m = methods { methodsSection(m) }

                Section {
                    Toggle("Sounds", isOn: $soundsOn)
                        .onChange(of: soundsOn) { _, on in PrefsHub.shared.setSounds(on) }
                        .accessibilityIdentifier("sounds-toggle")
                } header: {
                    Text("Sounds")
                } footer: {
                    // what really happens (audit M6): in the app they're ambient sounds, except a zero over music, which
                    // takes the playback session to duck it; locked or away there's no sound since the keeper went off
                    // (Tyler, Dec 12, b8bbb1e), and the Live Activity still shows the timer
                    Text("A sound at each zero, a 3-2-1 before it, a click when a set is logged, and a short finish, while Virt is open. They mix with your music and follow the silent switch, except a zero that plays over your music. With the phone locked or Virt in the background there's no sound, and the Lock Screen still shows the timer. With Sounds off, Virt makes no sound at all.")
                }

                // The styles, one plain list (Nov 27: back to the three): tap one to choose it and hear it (its
                // work-ends sound), again to hear it again.
                Section {
                    ForEach(SoundStyle.allCases, id: \.self) { s in styleRow(s) }
                } header: {
                    Text("Style")
                }

                if account.bundled {
                    Section {
                        Button("Load Virt from the website") { account.reload() }
                            .accessibilityIdentifier("load-from-website")
                    } header: {
                        Text("Virt's screens")
                    } footer: {
                        Text("If something in Virt looks wrong, this loads its screens from the website until you next open Virt.")
                    }
                }

                Section {
                    Toggle(ReminderLine.toggleTitle(today), isOn: $remindersOn)
                        .onChange(of: remindersOn) { _, on in PrefsHub.shared.setRemindersFromSheet(on) }
                        .accessibilityIdentifier("reminders-toggle")
                    if alertsDenied {
                        Button("Turn on notifications for Virt") {
                            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                        }
                    }
                } header: {
                    Text("Reminders")
                } footer: {
                    Text(ReminderCopy.line(today))
                }

                Section("Training Focus") {
                    Tip(lines: [
                        "In Settings, open Focus and tap +. Choose Fitness, or Custom and name it Training.",
                        "Under Allowed Notifications, choose Apps and add Virt. Everything else waits until you're done.",
                        "Turn it on from Control Center when you start. To have it come on by itself, make a Shortcuts automation: When Virt is opened, Set Focus to Training, until you turn it off.",
                    ])
                }

                Section("Siri and the Action button") {
                    Tip(lines: [
                        "Say \"Start my workout in Virt\" or \"Start a rest timer in Virt\". \"Rest for 90 seconds in Virt\" works too.",
                        "On an iPhone with an Action button: Settings, Action Button, Shortcut, then Virt's Start a rest timer (90 seconds unless you set it).",
                    ])
                }

                Section("Widgets") {
                    Tip(lines: [
                        "Home Screen: touch and hold an empty spot, tap Edit, then Add Widget, and find Virt.",
                        "Lock Screen: touch and hold it, tap Customize, then the Lock Screen and the row under the clock, and find Virt.",
                    ])
                }
            }
            .navigationTitle("Virt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done).accessibilityIdentifier("settings-done") } }
            // the brand is dark (Dec 2026): true black behind the list, whatever the phone's own appearance
            .scrollContentBackground(.hidden)
            .background(Color.virtPage)
        }
        .preferredColorScheme(.dark)
        .tint(.virtGold)
        // never "deleted" unless the server said so; a try that didn't go through is offered again
        .alert(AccountCopy.notDeletedTitle, isPresented: $retryDelete) {
            Button("Try again") { runDelete() }
            Button("Not now", role: .cancel) {}
        } message: {
            Text(deleteNote ?? "")
        }
        .task {
            let s = await UNUserNotificationCenter.current().notificationSettings()
            alertsDenied = s.authorizationStatus == .denied
        }
        .task {
            // the same question the first screen asks, once a launch, and only for an account that could have an email
            guard account.link != nil else { return }
            if let shows = await EmailOfferMemory.ask() { emailOffered = shows }
            // and what the account has now: an email added on the website since this launch shows
            if emailOffered { await readMethods() }
        }
        .fullScreenCover(isPresented: $addingEmail) {
            EmailFlowView(flow: EmailFlow(link: account.link)) { _ in
                // added, refused or given up: back to settings, which reads what's known again
                addingEmail = false
                emailOffered = EmailOfferMemory.showsNow
                nudgeDone = EmailNudgeMemory.done
                methodsRead += 1
                Task { await readMethods() }
            }
            .preferredColorScheme(.dark)
            .tint(.virtGold)
        }
    }
}

extension SettingsView {
    func readMethods() async {
        await account.refreshMethods()
        methodsRead += 1
    }

    func ask(_ kind: LeaveWarning.Kind, then go: @escaping () -> Void) {
        guard !asking else { return }
        asking = true
        Task {
            let yes = await account.mayLeave(kind)
            asking = false
            if yes { go() }
        }
    }

    /// Apple's sheet, then the server (ShellController.deleteFriendAccount). When Virt has left the door the sheet is
    /// already going.
    func runDelete() {
        deleting = true
        deleteNote = nil
        Task {
            let answer = await account.delete()
            deleting = false
            // deleted, or asked to sign in first: Virt has left the door and its first screen says so
            guard !answer.leftTheDoor else { return }
            deleteNote = answer.message
            retryDelete = answer.canRetry
        }
    }

    var signInFooter: String {
        if account.midWorkout { return AccountAsk.finishFirstLine }
        if deleting { return "Deleting…" }
        if let n = deleteNote { return n }
        if account.owner { return "Your own account, signed in with Apple. Only your Apple ID opens it." }
        if account.door == .friend && account.email {
            return "Signed in with email to your Virt account. Only you see your training: no AI and no analytics."
        }
        return account.door == .friend
            ? "Signed in with Apple to your Virt account. Only you see your training: no AI and no analytics."
            : "Studio Training (the test build's door only: everyone else signs in with Apple)."
    }
}

/// The words of the settings sheet's sign-out and Delete account confirmations (the shell shows them:
/// `ShellController.mayLeave`, VirtCore's `LeaveWarning`). The page's own requests don't show them: the page asked
/// already (Dec 5, ask once: VirtCore's `AccountAsk`), unless something isn't saved yet.
enum AccountCopy {
    static func signOutMessage(_ door: Door?) -> String {
        door == .friend
            ? "You're signed out on this phone and Virt goes back to its first screen. Your training stays in your account."
            : "This phone signs out of the studio and Virt goes back to its first screen. The copy on this phone stays."
    }
    static let deleteMessage = "This deletes your Virt account and all of your training, for good. Apple asks you to confirm it's you."
    /// For an account signed in with email: no Apple sheet follows, so this is the one question.
    static let deleteMessageEmail = "This deletes your Virt account and all of your training, for good. It can't be undone."
    static let notDeletedTitle = "Not deleted"
}

private struct Tip: View {
    let lines: [String]

    var body: some View {
        ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(i + 1)").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Color.virtGold)
                Text(l).font(.subheadline)
            }
        }
    }
}

enum ReminderCopy {
    /// "One nudge at 6:30 PM on Mon, Wed and Fri, with the day's workout..." or, with any days, what the streak's
    /// morning nudge does (VirtCore's `ReminderLine.long`, tested there).
    static func line(_ t: TodayInfo?) -> String { ReminderLine.long(t) }
}

/// The friendly first ask, as a small sheet, the first time Training says which days he trains (or, with any days,
/// once the page keeps the streak: then it offers the streak's morning nudge).
struct ReminderAskView: View {
    let today: TodayInfo?
    var answer: (Bool) -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "bell.badge").font(.system(size: 34, weight: .semibold)).foregroundStyle(Color.virtGold)
                .padding(.top, 8)
            Text(ReminderLine.askTitle(today)).font(.title2.weight(.semibold)).foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Text(ReminderCopy.line(today)).font(.body).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
            VStack(spacing: 10) {
                Button { answer(true) } label: {
                    Text("Remind me").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.virtGold)
                .foregroundStyle(Color.virtOnGold)
                .accessibilityIdentifier("remind-yes")
                Button { answer(false) } label: {
                    Text("Not now").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .foregroundStyle(.white.opacity(0.8))
                .accessibilityIdentifier("remind-no")
            }
            Text("You can change this any time in Virt's settings (touch and hold the Virt icon).")
                .font(.footnote).foregroundStyle(.white.opacity(0.5)).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.virtPage)
    }
}
