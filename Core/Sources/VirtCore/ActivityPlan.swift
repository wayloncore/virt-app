import Foundation

/// What the Live Activity does after each refresh (Dec 2026, audit H2 and section 4, "the rest that began at 7:00").
///
/// The page ends one step and starts the next with two messages, `timer.end` then `timer.start`. Between them the
/// board has nothing to show, and ending the activity there lost the lock screen's timer: with Virt in the
/// background iOS won't start a new activity, so the next countdown appeared only when Virt next came forward,
/// already partway down. Now:
///
/// - The board has something to show: show it (the same activity, updated).
/// - Mid-workout with nothing to show: keep the activity up for `grace`, showing what's next in words
///   (`TimerDisplay.between`), so the `timer.start` that follows updates the same activity. Only after `grace` with
///   still nothing does it end.
/// - The workout is over (finished, closed, signed out): end at once.
///
/// A kept activity is only ever updated, never started (`allowsNew`): Virt never starts one just to say "Up next".
public struct ActivityPlan: Equatable, Sendable {
    /// How long a workout's activity stays up with nothing on the board.
    public static let grace: TimeInterval = 120

    public enum Step: Equatable, Sendable {
        /// Show this (update the activity, or start one).
        case show(TimerDisplay)
        /// Keep the activity that's up, showing this, until `until`; then end it. Never starts one.
        case hold(TimerDisplay, until: Date)
        /// End it now.
        case end
    }

    /// What the activity showed last, while it's up.
    public private(set) var lastShown: TimerDisplay?
    /// When the board first had nothing to show, while it still has nothing.
    public private(set) var emptySince: Date?

    public init() {}

    public mutating func next(display: TimerDisplay?, workoutGoing: Bool, now: Date) -> Step {
        if let d = display {
            lastShown = d
            emptySince = nil
            return .show(d)
        }
        guard workoutGoing, let last = lastShown else { return finish() }
        let since = emptySince ?? now
        emptySince = since
        let until = since.addingTimeInterval(Self.grace)
        guard now < until else { return finish() }
        return .hold(TimerDisplay.between(after: last), until: until)
    }

    /// Whether this step may start a new activity (only `show` may).
    public static func allowsNew(_ step: Step) -> Bool {
        if case .show = step { return true }
        return false
    }

    private mutating func finish() -> Step {
        lastShown = nil
        emptySince = nil
        return .end
    }
}
