import Foundation

/// What iOS says about location for Virt, read fresh every time it matters (never remembered: he may have changed it
/// in Settings since). "Allow Once" and "While Using the App" both read `allowed`.
public enum WalkAuth: String, Equatable, Sendable {
    /// iOS has never asked (or an "Allow Once" has run out): asking shows its question.
    case notDetermined
    case allowed
    /// Refused for Virt, or Location Services off for the whole phone.
    case denied
    /// Off by a rule he can't change (Screen Time, a managed phone).
    case restricted

    /// Location is off for Virt and asking again shows nothing.
    public var off: Bool { self == .denied || self == .restricted }
}

/// The order a walk starts in (Dec 19, 2026; Tyler's first walk on build 123 ended after 2 seconds with "Location
/// turned off": the walk's clock and map had started under iOS's location question, and the first refusal-like signal
/// ended it). The rule: with location never asked, Virt asks and **waits**. Nothing of the walk exists while iOS's
/// question is up (no board, no clock, no map, no pedometer, no Live Activity), so nothing can end. Allow starts the
/// walk at that moment; Don't Allow tells the page the 0-second `denied` it already knows.
public struct WalkAsk: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        /// Start the walk now: its time counts from this moment.
        case start
        /// Ask iOS, and start nothing.
        case ask
        /// Location is off: the page hears `denied` with no time and nothing measured.
        case refuse
        /// Nothing to do (still asking, or nobody is waiting).
        case wait
        /// Virt came forward with iOS still unanswered: read what iOS says once more after `recheckAfter`, with
        /// `recheck(auth:)`.
        case recheck
    }

    /// How long after Virt comes forward iOS gets to report its answer before the wait is given up.
    public static let recheckAfter: TimeInterval = 2

    /// The id of the walk waiting for iOS's answer, if one is.
    public private(set) var waiting: String?

    public init() {}

    public var asking: Bool { waiting != nil }

    /// The page's `walk.start`, with what iOS says right now. A start while already asking takes the wait over (the
    /// newest id) and asks again, which is harmless while iOS's question is up and shows it if it never came.
    public mutating func start(id: String, auth: WalkAuth) -> Step {
        switch auth {
        case .allowed:
            waiting = nil
            return .start
        case .denied, .restricted:
            waiting = nil
            return .refuse
        case .notDetermined:
            waiting = id
            return .ask
        }
    }

    /// iOS's answer (its authorization change, or what it says as Virt comes forward), for the walk that's waiting.
    /// With nobody waiting, or no answer yet, nothing happens.
    public mutating func answer(auth: WalkAuth) -> Step {
        guard waiting != nil else { return .wait }
        switch auth {
        case .notDetermined: return .wait
        case .allowed:
            waiting = nil
            return .start
        case .denied, .restricted:
            waiting = nil
            return .refuse
        }
    }

    /// Virt came forward while a walk waits (iOS's question covers Virt, so coming forward means the question is
    /// gone). Answered: the walk starts or is refused. Still unanswered: `recheck`, since iOS may report its answer
    /// a moment after Virt is back. Never asks again here: with Location Services off for the whole phone each
    /// Cancel of iOS's own alert would bring it straight back.
    public mutating func cameForward(auth: WalkAuth) -> Step {
        guard waiting != nil else { return .wait }
        return auth == .notDetermined ? .recheck : answer(auth: auth)
    }

    /// The second look, `recheckAfter` seconds after coming forward. Still unanswered (he left during the question,
    /// or iOS showed none) with Virt in front: the wait ends and the page hears the 0-second `denied`, so it's never
    /// left on "Starting". The next Start asks again. Not in front (`inFront` false: iOS put its question up again
    /// as Virt came back, which takes Virt out of front, or he left again): it keeps waiting, for iOS's answer or the
    /// next time Virt comes forward.
    public mutating func recheck(auth: WalkAuth, inFront: Bool = true) -> Step {
        guard waiting != nil else { return .wait }
        if auth == .notDetermined {
            guard inFront else { return .wait }
            waiting = nil
            return .refuse
        }
        return answer(auth: auth)
    }

    /// The walk iOS was last asked about as Virt came forward, this launch (`asksOnReturn`).
    public private(set) var askedOnReturn: String?

    /// A walk that's going (`walk`, its id; nil with none) while iOS says "never asked" (an Allow Once that ran out
    /// while Virt was gone): iOS is asked as Virt comes forward, the only time it shows its question, and only once
    /// for that walk this launch, so iOS's alert can never come straight back after each Cancel (Location Services
    /// off for the whole phone). The walk carries on either way.
    public mutating func asksOnReturn(walk: String?, auth: WalkAuth) -> Bool {
        guard let walk, auth == .notDetermined, askedOnReturn != walk else { return false }
        askedOnReturn = walk
        return true
    }

    /// The page stopped the walk it was waiting to start, or the person left (sign-out): nobody waits any more.
    public mutating func cancel(id: String? = nil) {
        if id == nil || id == waiting { waiting = nil }
    }

    /// Whether a walk that is going ends because of location. Only when iOS itself says location is off for Virt
    /// right now. An error from Core Location while still allowed is a gap in GPS, and the gap rules apply; "not
    /// determined" (an Allow Once that ran out) ends nothing either.
    public static func endsWalk(auth: WalkAuth) -> Bool { auth.off }
}
