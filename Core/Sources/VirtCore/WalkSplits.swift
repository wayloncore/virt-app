import Foundation

// Walk or run (Tyler, Dec 18, 2026; the contract with the website is docs/walk-bridge.md, "Walk or run"): one
// activity, no walk or run mode, no auto-pause. Pace alone tells a fast effort from an easy one. The page sends
// `unit` ('mi' or 'km') on `walk.start`; from then on the walk has splits: each full mile or kilometer with its
// moving time, then the leftover part with its time and its pace, the fastest full unit tagged, and the average pace.
// Numbers only: the page never gets a place.

/// The unit the page counts in.
public enum WalkUnit: String, Codable, CaseIterable, Sendable {
    case mi, km

    public var meters: Double { self == .mi ? WalkFormat.metersPerMile : 1_000 }
    /// "Mile", "Kilometer": a split's name ("Mile 2").
    public var name: String { self == .mi ? "Mile" : "Kilometer" }
    /// "mi", "km": after a distance ("1.12 mi") and in a pace ("18:47 min/mi").
    public var short: String { rawValue }

    /// The phone's own (kilometers where it uses the metric system): for a `unit` the page sent that Virt doesn't know.
    public static var phone: WalkUnit { Locale.current.usesMetricSystem ? .km : .mi }
}

/// A walk that's a part of a workout (the pill reads "Part 6 of 6").
public struct WalkPart: Codable, Equatable, Sendable {
    public var title: String
    public var index: Int
    public var of: Int

    public init(title: String, index: Int, of: Int) {
        self.title = title; self.index = index; self.of = of
    }

    var sane: Bool { Limits.parts.contains(index) && Limits.parts.contains(of) && index <= of && title.count <= Limits.partTitle }
}

/// What a walk-or-run page adds to `walk.start`. Every field optional; a page that sends none is an older page.
public struct WalkStartOptions: Equatable, Sendable {
    public var unit: WalkUnit?
    /// "24 of 30 min toward your week", or "Workout 41 min" for a part (cut to 60).
    public var weekLine: String?
    /// The gold line on the card's top edge, 0 to 1.
    public var weekFraction: Double?
    public var part: WalkPart?

    public init(unit: WalkUnit? = nil, weekLine: String? = nil, weekFraction: Double? = nil, part: WalkPart? = nil) {
        self.unit = unit; self.weekLine = weekLine; self.weekFraction = weekFraction; self.part = part
    }

    /// The added fields from the page's message, or nil when one is unusable (the message is then ignored, as any
    /// other message with a number out of range: Limits). A unit Virt doesn't know is the phone's own.
    static func read(_ d: [String: Any]) -> WalkStartOptions? {
        var o = WalkStartOptions()
        if let u = d["unit"] as? String { o.unit = WalkUnit(rawValue: u) ?? WalkUnit.phone }
        if let w = d["weekLine"] as? String {
            let c = Limits.cut(w.trimmingCharacters(in: .whitespacesAndNewlines), to: Limits.weekLine)
            o.weekLine = c.isEmpty ? nil : c
        }
        if let raw = d["weekFraction"], !(raw is NSNull) {
            guard let f = number(raw), f.isFinite, f >= 0, f <= 1 else { return nil }
            o.weekFraction = f
        }
        if let raw = d["part"], !(raw is NSNull) {
            guard let p = raw as? [String: Any], let i = number(p["index"]), let n = number(p["of"]),
                  let index = try? Limits.whole(i, Limits.parts), let of = try? Limits.whole(n, Limits.parts),
                  index <= of else { return nil }
            let title = (p["title"] as? String).map { Limits.cut($0.trimmingCharacters(in: .whitespacesAndNewlines), to: Limits.partTitle) } ?? ""
            o.part = WalkPart(title: title, index: index, of: of)
        }
        return o
    }

    /// A number as the bridge gives it (a Double, an Int, or an NSNumber); nil for anything else.
    static func number(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        return nil
    }
}

/// One full unit: its number (1, 2, ...) and its moving time in whole seconds.
public struct WalkSplit: Codable, Equatable, Sendable {
    public var n: Int
    public var seconds: Int

    public init(n: Int, seconds: Int) { self.n = n; self.seconds = seconds }
}

/// The part after the last full unit: its meters, its time, and its pace (so a short last part never reads as a fast
/// mile).
public struct WalkLast: Codable, Equatable, Sendable {
    public var meters: Int
    public var seconds: Int
    public var paceSecPerUnit: Int

    public init(meters: Int, seconds: Int, paceSecPerUnit: Int) {
        self.meters = meters; self.seconds = seconds; self.paceSecPerUnit = paceSecPerUnit
    }
}

extension WalkBoard {
    /// Full units so far.
    public var fullUnits: Int { marks?.count ?? 0 }

    /// Each full unit's moving time. Each is the difference of the whole seconds at its two ends, so the splits and the
    /// last part add up to the time shown.
    public var splits: [WalkSplit] {
        guard let m = marks, !m.isEmpty else { return [] }
        var out: [WalkSplit] = []
        var before = 0
        for (i, t) in m.enumerated() {
            let r = Int(t.rounded())
            out.append(WalkSplit(n: i + 1, seconds: max(0, r - before)))
            before = r
        }
        return out
    }

    /// The fastest full unit's number, once there are two or more (with one, there's nothing to compare). The first
    /// one wins a tie.
    public var fastest: Int? {
        let s = splits
        guard s.count >= 2 else { return nil }
        return s.min(by: { $0.seconds < $1.seconds })?.n
    }

    /// The average pace, seconds per unit: moving time over distance, from 200 m on, and only inside a walking or
    /// running pace (`paceRange`, per kilometer, scaled to the unit).
    public func averagePace(now: Date) -> Int? {
        guard let u = unit?.meters, meters >= Self.paceWindow else { return nil }
        let t = moving(at: now)
        guard t > 0 else { return nil }
        let p = (t / (meters / u)).rounded()
        let low = (Double(Self.paceRange.lowerBound) * u / 1_000).rounded(.down)
        let high = (Double(Self.paceRange.upperBound) * u / 1_000).rounded(.up)
        guard p.isFinite, p >= low, p <= high else { return nil }
        return Int(p)
    }

    /// The leftover part after the last full unit: its meters, its time and its pace. Whenever it has any time it's
    /// there, so the splits and it always add up to the total; a part under a hundredth of a unit (16 m, or 10 m) is too
    /// short to have a pace, and says 0.
    public func last(now: Date) -> WalkLast? {
        guard let u = unit?.meters else { return nil }
        let left = max(0, meters - Double(fullUnits) * u)
        guard left.isFinite else { return nil }
        let total = Int(moving(at: now).rounded())
        let before = Int((marks?.last ?? 0).rounded())
        let secs = total - before
        guard secs > 0 else { return nil }
        var pace = 0
        if left >= u / 100 {
            let p = (Double(secs) / (left / u)).rounded()
            if p.isFinite, p > 0 { pace = Int(min(p, Double(Int32.max))) }
        }
        return WalkLast(meters: Int(left.rounded()), seconds: secs, paceSecPerUnit: pace)
    }
}

/// The live screen's words (App/WalkMap.swift), here so they're tested. (Tyler, Dec 18, 12:40 PM: simple; no pill but
/// a small "Paused", no banners.)
public enum WalkWords {
    /// "Average mile", "Average kilometer".
    public static func averageLabel(_ u: WalkUnit) -> String { "Average \(u.name.lowercased())" }

    /// A time with its units (Tyler's rule): "45 sec", "9 min 28 sec", "1 hr 5 min 12 sec".
    public static func duration(_ seconds: Int) -> String {
        timeParts(max(0, seconds), padded: false).map { "\($0.value) \($0.unit)" }.joined(separator: " ")
    }

    /// The same, for VoiceOver: "9 minutes 28 seconds".
    public static func spoken(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3_600, m = (s % 3_600) / 60, sec = s % 60
        var out: [String] = []
        if h > 0 { out.append("\(h) \(h == 1 ? "hour" : "hours")") }
        if h > 0 || m > 0 { out.append("\(m) \(m == 1 ? "minute" : "minutes")") }
        out.append("\(sec) \(sec == 1 ? "second" : "seconds")")
        return out.joined(separator: " ")
    }

    /// The big time on the live card, as number and unit pairs: under an hour "24 min" "18 sec" (seconds two digits
    /// when `padded`), then "1 hr" "05 min" "12 sec".
    public static func timeParts(_ seconds: Int, padded: Bool = true) -> [(value: String, unit: String)] {
        let s = max(0, seconds)
        let h = s / 3_600, m = (s % 3_600) / 60, sec = s % 60
        func two(_ n: Int) -> String { padded && n < 10 ? "0\(n)" : "\(n)" }
        if h > 0 { return [("\(h)", "hr"), (two(m), "min"), (two(sec), "sec")] }
        if m > 0 || padded { return [("\(m)", "min"), (two(sec), "sec")] }
        return [("\(sec)", "sec")]
    }

    /// A time as a clock: "22:06", "1:04:18" from an hour on.
    public static func clock(_ seconds: Int) -> String {
        timeParts(seconds).enumerated().map { $0.offset == 0 || $0.element.value.count > 1 ? $0.element.value : "0\($0.element.value)" }.joined(separator: ":")
    }

    /// The big distance: "1.12" (two decimals; one from 100 up).
    public static func distance(_ meters: Double, unit: WalkUnit) -> String {
        let v = (meters.isFinite ? max(0, meters) : 0) / unit.meters
        return String(format: v >= 100 ? "%.1f" : "%.2f", v)
    }

    /// A pace as a clock: "18:47" (min:sec per unit), "1:02:10" past an hour, "--:--" with none yet.
    public static func paceClock(_ secPerUnit: Int?) -> String {
        guard let p = secPerUnit, p > 0 else { return "--:--" }
        let h = p / 3_600, m = (p % 3_600) / 60, s = p % 60
        let ss = s < 10 ? "0\(s)" : "\(s)"
        if h > 0 { return "\(h):" + (m < 10 ? "0\(m)" : "\(m)") + ":" + ss }
        return "\(m):" + ss
    }
}
