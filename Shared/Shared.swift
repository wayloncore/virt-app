import ActivityKit
import AppIntents
import SwiftUI
import UIKit
import VirtCore

// Compiled into both the app and the timer extension (the Live Activity).

/// The Live Activity: the day's name stays fixed; the countdown is the content that changes.
struct VirtTimerAttributes: ActivityAttributes {
    typealias ContentState = TimerDisplay
    /// "Legs A", or "Workout". Saved-data rule: add fields only, and make new ones optional.
    var title: String
}

/// A lock-screen or Dynamic Island button, and Control Center's Log set. The system runs it in the app, in the
/// background, which updates the Live Activity at once and hands the command to the page as `kinetic:command`.
///
/// It must work with the phone locked and never ask for Face ID, the way a music app's buttons do (Tyler, Nov 24 and
/// 25; docs/lock-screen-buttons.md has Apple's words for each line here):
/// - `LiveActivityIntent` and `AudioPlaybackIntent`: Apple's two kinds of intent that run in the app's own process
///   from a widget or Live Activity. Apple says to adopt the audio one when the interaction starts or pauses
///   playback; Virt's buttons pause, move and skip the timer whose zero is a sound, and Log set starts a rest that
///   ends in one. It's the kind music apps' lock-screen buttons use.
/// - `authenticationPolicy = .alwaysAllowed`: "allows the app intent to run at any time, including when the device is
///   locked". It's Apple's default, said outright anyway.
/// - It never opens the app (`openAppWhenRun = false`; on iOS 26, `supportedModes = .background`): opening an app
///   from the Lock Screen is what asks for Face ID.
/// - What it runs (Engine.command) asks iOS for nothing and reads only what a locked phone allows after its first
///   unlock (UserDefaults, and keychain copies kept "after first unlock": VirtCore's LockedAccess).
/// - No parameter is left for the system to ask about: the button fills in `command`.
/// VirtCore's LockScreenButtonsTests reads this declaration and fails if any of it goes.
struct TimerCommandIntent: LiveActivityIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Timer button"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static let openAppWhenRun: Bool = false
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Command") var command: String

    init() {}
    init(_ c: TimerCommand) { self.command = c.rawValue }

    func perform() async throws -> some IntentResult {
        if let c = TimerCommand(rawValue: command) { await CommandSink.run(c) }
        return .result()
    }
}

/// A walk's lock-screen and Dynamic Island buttons (Pause, Resume, Finish; docs/walk-bridge.md). The same rules as
/// `TimerCommandIntent`: it runs in Virt's process with the phone locked, never opens the app, asks nothing, and
/// VirtCore's LockScreenButtonsTests reads it from here. (`AudioPlaybackIntent` too, as every lock-screen button here
/// is, so it may run in the background like the timer's.)
struct WalkCommandIntent: LiveActivityIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Walk button"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static let openAppWhenRun: Bool = false
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Command") var command: String

    init() {}
    init(_ c: WalkCommand) { self.command = c.rawValue }

    func perform() async throws -> some IntentResult {
        if let c = WalkCommand(rawValue: command) { await WalkSink.run(c) }
        return .result()
    }
}

/// Virt's colors, one definition for the app, its widgets and the Live Activity (Dec 2026 rebrand), matching the
/// website's gold tokens (src/lib/training/gold/tokens.css). The rules: gold is lines, words, the mark, the next tap
/// and "now", never a tinted fill; green means done; red only for an action that can't be taken back. The launch
/// screen, the intro and the app switcher's cover stay pure black (#000), the black the cream artwork sits on.
enum Brand {
    /// The page: true black.
    static let page: UInt32 = 0x09090A
    /// Surfaces on it, the second one raised a step.
    static let surface: UInt32 = 0x111112
    static let surface2: UInt32 = 0x18181A
    /// Text, and muted text.
    static let text: UInt32 = 0xF4EEE2
    static let muted: UInt32 = 0xA4A4A4
    /// The mark, the thing to tap, and "now".
    static let gold: UInt32 = 0xF2BD6B
    /// A label on a filled gold button (the website's --g-on-gold).
    static let onGold: UInt32 = 0x1A1206
    /// Done.
    static let done: UInt32 = 0x5FC38A
    /// Only for actions that can't be taken back.
    static let danger: UInt32 = 0xFF5A4A
}

extension UIColor {
    convenience init(virtHex h: UInt32) {
        self.init(red: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: 1)
    }

    static let virtPage = UIColor(virtHex: Brand.page)
    static let virtSurface = UIColor(virtHex: Brand.surface)
    static let virtSurface2 = UIColor(virtHex: Brand.surface2)
    static let virtText = UIColor(virtHex: Brand.text)
    static let virtMuted = UIColor(virtHex: Brand.muted)
    static let virtGold = UIColor(virtHex: Brand.gold)
    static let virtOnGold = UIColor(virtHex: Brand.onGold)
    static let virtDone = UIColor(virtHex: Brand.done)
    static let virtDanger = UIColor(virtHex: Brand.danger)
}

extension Color {
    init(virtHex h: UInt32) {
        self.init(red: Double((h >> 16) & 0xFF) / 255, green: Double((h >> 8) & 0xFF) / 255, blue: Double(h & 0xFF) / 255)
    }

    static let virtPage = Color(virtHex: Brand.page)
    static let virtSurface = Color(virtHex: Brand.surface)
    static let virtSurface2 = Color(virtHex: Brand.surface2)
    static let virtText = Color(virtHex: Brand.text)
    static let virtMuted = Color(virtHex: Brand.muted)
    static let virtGold = Color(virtHex: Brand.gold)
    static let virtOnGold = Color(virtHex: Brand.onGold)
    static let virtDone = Color(virtHex: Brand.done)
    static let virtDanger = Color(virtHex: Brand.danger)
}
