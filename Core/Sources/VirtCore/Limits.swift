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

    // Fasting (Dec 15, 2026; `FastingInfo`, docs/fasting-2026-12.md): the page's `fasting` message.
    /// The longest fast the page may send: a 3-day fast and an hour to spare. A longer one makes the message invalid.
    public static let longestFast: TimeInterval = 73 * 60 * 60
    /// A fasting notification's words, in characters: the title and the body.
    public static let fastingTitle = 60
    public static let fastingBody = 120
    /// Fasting notifications kept pending at once: the first ones the page lists. iOS keeps 64 pending for Virt, and
    /// the reminders use 8 at most (`ReminderPlan`); the workout timer schedules none.
    public static let fastingAlerts = 40
    /// How far ahead a fasting notification may be; a later one is dropped.
    public static let fastingAhead: TimeInterval = 8 * 24 * 60 * 60
    /// A fasting notification's id: 1 to 40 characters, letters, digits, ":", "_" and "-" only.
    public static let fastingIDLength = 40
    /// The scheduled fasts after `next` (`later`, Dec 16): the first ones the page lists.
    public static let laterFasts = 14

    // Walk or run (Dec 18, 2026; docs/walk-bridge.md): what `walk.start` adds.
    /// The week's line under the numbers ("24 of 30 min toward your week"), in characters.
    public static let weekLine = 60
    /// A part of a workout: its title, in characters, and its place ("Part 6 of 6"), 1 to 30 either number.
    public static let partTitle = 40
    public static let parts: ClosedRange<Int> = 1...30
    /// A route's id names its file on the phone (and its picture's address): 8 to 40 of A-Za-z0-9_-.
    public static let routeIDLength: ClosedRange<Int> = 8...40

    /// A route id as the page sent it, or nil (the message is ignored, and no route is kept under it) when it isn't
    /// 8 to 40 letters, digits, "_" and "-".
    public static func routeID(_ s: String?) -> String? {
        guard let s, routeIDLength.contains(s.unicodeScalars.count) else { return nil }
        let ok = s.unicodeScalars.allSatisfy { u in
            switch u {
            case "a"..."z", "A"..."Z", "0"..."9", "_", "-": return true
            default: return false
            }
        }
        return ok ? s : nil
    }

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

    /// A string from the page, cut to `n` characters.
    public static func cut(_ s: String, to n: Int) -> String { s.count <= n ? s : String(s.prefix(max(0, n))) }

    /// A fasting notification's id as the page sent it, or nil (that alert is dropped) when it's empty, too long, or
    /// has anything but letters, digits, ":", "_" and "-".
    public static func fastingID(_ s: String?) -> String? {
        guard let s, (1...fastingIDLength).contains(s.unicodeScalars.count) else { return nil }
        let ok = s.unicodeScalars.allSatisfy { u in
            switch u {
            case "a"..."z", "A"..."Z", "0"..."9", ":", "_", "-": return true
            default: return false
            }
        }
        return ok ? s : nil
    }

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
