import Foundation

/// What Virt accepts from the page (and from its own copies kept on the phone), so a number, a string or a list from a
/// buggy or hostile page can never crash it, flood the Live Activity or keep the phone busy for hours (audit
/// 2026-12, H1, H3, M4). A number that isn't finite or is out of range makes the message invalid, and it's ignored;
/// strings are cut to `text`; lists are cut to their cap.
public enum Limits {
    /// The latest moment a page time may be (epoch milliseconds, the year 2100): far past any real date and far inside
    /// what Int and Date hold, so turning one into a whole number can never trap.
    public static let latestMs: Double = 4_102_444_800_000
    /// Counts the page sends (sets, reps, minutes, exercises, steps).
    public static let counts: ClosedRange<Int> = 0...100_000
    /// A weight, either way.
    public static let weight: Double = 100_000
    /// A countdown may end at most this long after now; a later end is ignored (TimerBoard), so a far-future `endsAt`
    /// can't keep the sound keeper or the Live Activity alive.
    public static let maxAhead: TimeInterval = 3 * 60 * 60
    /// Seconds a rest the plan gives (`nextSet.rest`) may last, and a paused countdown may have left.
    public static let restSeconds: ClosedRange<Int> = 0...Int(maxAhead)
    /// Strings from the page (labels, names, titles), in characters.
    public static let text = 120
    /// Ids ("rest:1763373600000", "int:5:2"): a longer one makes the message invalid (an id has to match exactly).
    public static let idLength = 200
    /// The steps after the running one (`upcoming`), and the sets after the next one (`then`).
    public static let upcoming = 64
    public static let thenSets = 12
    /// `trainingDays`: one week.
    public static let days = 7

    /// A number the page sent that isn't usable: the message it came in is ignored.
    public struct Bad: Error, Equatable {}

    /// A whole number, or nil when the page left it out. Throws when it isn't finite or is out of range.
    public static func whole(_ d: Double?, _ range: ClosedRange<Int> = counts) throws -> Int? {
        guard let d else { return nil }
        let r = d.rounded()
        guard r.isFinite, r >= Double(range.lowerBound), r <= Double(range.upperBound) else { throw Bad() }
        return Int(r)
    }

    /// A plain number (a weight), or nil when left out. Throws when it isn't finite or is out of range.
    public static func number(_ d: Double?, limit: Double = weight) throws -> Double? {
        guard let d else { return nil }
        guard d.isFinite, abs(d) <= limit else { throw Bad() }
        return d
    }

    /// A moment in epoch milliseconds, or nil when left out. Throws before 1970 or after `latestMs`.
    public static func time(ms: Double?) throws -> Date? {
        guard let ms else { return nil }
        guard ms.isFinite, ms >= 0, ms <= latestMs else { throw Bad() }
        return Date(timeIntervalSince1970: ms / 1000)
    }

    /// A length in milliseconds, as seconds, or nil when left out. Throws past `maxAhead` either way.
    public static func seconds(ms: Double?) throws -> TimeInterval? {
        guard let ms else { return nil }
        guard ms.isFinite, abs(ms) / 1000 <= maxAhead else { throw Bad() }
        return ms / 1000
    }

    /// An id, as it must match exactly: nil (the message is invalid) when it's empty or too long.
    public static func checkedID(_ s: String?) -> String? {
        guard let s, !s.isEmpty, s.count <= idLength else { return nil }
        return s
    }

    /// A string from the page, cut to `text` characters.
    public static func cut(_ s: String) -> String { s.count <= text ? s : String(s.prefix(text)) }

    /// A moment Virt can turn into numbers safely (kept copies: build 111's, or a damaged one).
    public static func sane(_ d: Date?) -> Bool {
        guard let d else { return true }
        let t = d.timeIntervalSince1970
        return t.isFinite && t >= 0 && t <= latestMs / 1000
    }

    /// A length Virt can turn into numbers safely: finite, and within a day either way.
    public static func sane(_ t: TimeInterval?) -> Bool {
        guard let t else { return true }
        return t.isFinite && abs(t) <= 24 * 60 * 60
    }
}
