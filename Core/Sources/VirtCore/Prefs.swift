import Foundation

// Virt's own settings, shown and changed on Training's You tab (the website's docs/kinetic/bridge.md, "prefs").
// The page and Virt's settings sheet are two views of the same stored values: Virt keeps them, the page asks.
//
// - Virt sets `window.kineticApp.prefs` before the page's scripts on every load (`PageStart.script(build:prefs:)`).
// - Virt dispatches a `kinetic:prefs` event (CustomEvent, `detail` = the same object) whenever one changes, from
//   either side, and when the app comes forward (iOS's notification setting may have changed). The event also
//   updates `kineticApp.prefs` in place, so the page can read either.
// - The page posts `{ type: 'pref', key, value }`, `{ type: 'openNotificationSettings' }`, `{ type: 'deleteAccount' }`
//   and `{ type: 'signOut' }` on the `kinetic` handler (`AppRequest`). Unknown keys and out-of-range values are
//   ignored.
// - No `lockAfter` (Nov 28): Virt has no lock of its own, so it never sends one, and an older page's
//   `{ type: 'pref', key: 'lockAfter' }` is ignored quietly like any other key Virt doesn't know. The website reads an
//   absent `lockAfter` as "no app lock" and shows no Lock and privacy row. Build 100's stored "Lock after"
//   (`lock.after` in UserDefaults) stays on the phone, unread, so a rollback to it still finds the setting.

/// The values the page sees, in the order it sees them.
public struct AppPrefs: Equatable, Sendable {
    /// Virt's "Sounds" switch. Off: no sound from Virt at all, in the app or on the Lock Screen.
    public var sounds: Bool
    /// Any id in `soundStyles`, the full list (`[{ id, name, group }]`, in display order) that comes with every
    /// object, so the page never keeps its own copy of the styles.
    public var soundStyle: SoundStyle
    /// Training-day reminders on.
    public var reminders: Bool
    /// When the reminders come, "6:00 PM on Mon, Tue and Thu"; "" when they're off or Training hasn't said yet.
    public var reminderLine: String
    /// False only when iOS has Virt's notifications turned off (he said no once, or switched them off in Settings).
    /// Never asked yet reads as on: Virt asks when it needs them, and Settings can't help until iOS has asked.
    public var notifications: Bool
    /// False while iOS has never asked on this phone (its setting is "not determined"), so the page can offer a "Turn on"
    /// that asks (fasting's `fastingAlertsAsk`, Dec 16). nil until iOS has been read once this launch: then it's left out
    /// of the object, and the page says nothing (no "Turn on" that flashes and goes). `notifications` keeps its meaning.
    public var notificationsAsked: Bool?
    /// Friends' push (Dec 18, 2026; Push.swift, `PushPlan.pageAllowed`): true only when iOS allows notifications and a
    /// device token came this launch; false when iOS doesn't allow them or no token came. nil (left out of the object) on
    /// a page that isn't told `kineticApp.push` (a guest, the studio door), before iOS has been read this launch, and
    /// while the token is on its way.
    public var pushAllowed: Bool?

    public init(sounds: Bool, soundStyle: SoundStyle, reminders: Bool, reminderLine: String, notifications: Bool,
                notificationsAsked: Bool? = nil, pushAllowed: Bool? = nil) {
        self.sounds = sounds; self.soundStyle = soundStyle; self.reminders = reminders
        self.reminderLine = reminderLine; self.notifications = notifications; self.notificationsAsked = notificationsAsked
        self.pushAllowed = pushAllowed
    }

    /// The object as JSON (valid JavaScript), keys always in this order; `soundStyles` (added Nov 27), then
    /// `notificationsAsked` (added Dec 16, only once iOS has been read), then `pushAllowed` (added Dec 18, only when
    /// known) last. No `lockAfter` since Nov 28: Virt has no lock (the website reads it as optional).
    public var json: String {
        let asked = notificationsAsked.map { ",\"notificationsAsked\":\($0)" } ?? ""
        let push = pushAllowed.map { ",\"pushAllowed\":\($0)" } ?? ""
        return "{\"sounds\":\(sounds),\"soundStyle\":\(Self.quote(soundStyle.rawValue)),\"reminders\":\(reminders),"
            + "\"reminderLine\":\(Self.quote(reminders ? reminderLine : "")),"
            + "\"notifications\":\(Self.quote(notifications ? "on" : "off")),\"soundStyles\":\(SoundStyle.listJSON)"
            + asked + push + "}"
    }

    /// The `kinetic:prefs` event, and `kineticApp.prefs` brought up to date in place.
    public var eventScript: String {
        """
        (() => { try { const p = \(json); const k = window.kineticApp;
          if (k && k.prefs && typeof k.prefs === 'object') Object.assign(k.prefs, p);
          window.dispatchEvent(new CustomEvent('kinetic:prefs', { detail: p })); } catch (e) {} })();
        """
    }

    /// A string as a JSON string literal: quotes, backslashes and every control character escaped, and the two line
    /// separators JavaScript once treated as line ends, so nothing the page sent can break out of it.
    static func quote(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "<": out += "\\u003c"  // never "</script>", wherever the string ends up
            default:
                if u.value < 0x20 || u.value == 0x2028 || u.value == 0x2029 || (0x7F...0x9F).contains(u.value) {
                    out += String(format: "\\u%04x", u.value)
                } else {
                    out.unicodeScalars.append(u)
                }
            }
        }
        return out + "\""
    }
}

/// The reminders' words: the page's one line ("6:00 PM on Mon, Tue and Thu", "6:00 PM every day", "" until Training
/// has said both the time and the days), the settings sheet's longer line, and when the first-time ask comes.
///
/// "Any days" (`TodayInfo.anyDays`, Dec 4): there are no days to remind on, so there are no day reminders; the only
/// one left is the streak's morning nudge (`ReminderPlan.streakPlan`). The words say so plainly and never name days
/// the person didn't pick.
public enum ReminderLine {
    /// "9:00 AM", when the streak's nudge comes (`ReminderPlan.streakHour`).
    public static var streakTime: String {
        TodayInfo.clockLabel(String(format: "%02d:00", ReminderPlan.streakHour)) ?? "9:00 AM"
    }

    /// The page's line (`reminderLine`).
    public static func short(_ t: TodayInfo?) -> String {
        if t?.anyDays == true { return "Any days · \(streakTime) nudge when your streak needs it" }
        guard let time = TodayInfo.clockLabel(t?.usualTime) else { return "" }
        let days = TodayInfo.daysLine((t?.trainingDays ?? []).filter { (0...6).contains($0) })
        if days.isEmpty { return "" }
        return days == "every day" ? "\(time) every day" : "\(time) on \(days)"
    }

    /// The settings sheet's line under the switch, and the first-time ask's: what turning reminders on does.
    public static func long(_ t: TodayInfo?) -> String {
        if t?.anyDays == true {
            return "Any days, so no day reminders. With this on, one nudge at \(streakTime) on a day your streak needs a workout."
        }
        let time = TodayInfo.clockLabel(t?.usualTime)
        let days = t?.trainingDays.map(TodayInfo.daysLine) ?? ""
        let when: String
        switch (time, days.isEmpty) {
        case (let time?, false): when = days == "every day" ? "at \(time) every day" : "at \(time) on \(days)"
        case (let time?, true): when = "at \(time) on your training days"
        case (nil, false): when = "on \(days), at your usual time once Virt knows it"
        default: when = "on your training days, at your usual time once Virt knows it"
        }
        return "One nudge \(when), with the day's workout. It's skipped once you've trained, and Move it pushes it an hour."
    }

    /// The settings sheet's switch.
    public static func toggleTitle(_ t: TodayInfo?) -> String {
        t?.anyDays == true ? "Streak reminder" : "Training-day reminders"
    }

    /// The first-time ask's question.
    public static func askTitle(_ t: TodayInfo?) -> String {
        t?.anyDays == true ? "A nudge to keep your streak?" : "A nudge on training days?"
    }

    /// Whether the first-time ask has something to offer yet: set days and the usual time (the day reminders), or
    /// any days from a page that keeps the day streak (the morning nudge needs no days and no time).
    public static func readyToAsk(_ t: TodayInfo?) -> Bool {
        guard let t else { return false }
        if t.anyDays { return t.streak != nil }
        return TodayInfo.time(t.usualTime) != nil && !(t.trainingDays ?? []).isEmpty
    }
}

/// What the page asks of Virt on the `kinetic` handler, beyond the workout's own messages. Not Engine messages: the
/// app does them itself. nil for anything else, a key Virt doesn't know or a value out of range (ignored). That
/// includes an older page's `lockAfter`: Virt has no lock since Nov 28.
public enum AppRequest: Equatable, Sendable {
    case setSounds(Bool)
    case setSoundStyle(SoundStyle)
    case setReminders(Bool)
    /// iOS Settings, at Virt's notifications.
    case openNotificationSettings
    /// iOS Settings, at Virt's own page (where Location is), for a walk the page was told is `denied`.
    case openLocationSettings
    /// The app's own Delete account flow, after the page's confirmation (Apple's sheet next; no second alert).
    case deleteAccount
    /// The page's Sign out, after its own confirmation (Virt asks no second time: `AccountAsk`).
    case signOut
    /// The person turned on fasting notifications in the page (Dec 15, 2026): iOS asks for permission if it never has,
    /// then, once its question has closed (or at once, if it was decided already), the page hears `kinetic:prefs` with
    /// `notificationsAsked: true` and the real `notifications`: that event is the page's answer. The only place fasting
    /// may ask.
    case fastingAlertsAsk
    /// Virt's own scanner for a friend's code (Dec 17, 2026; FriendLink.swift): the page hears `kinetic:scan`
    /// (`ScanAnswer`). Only for someone signed in (`ScanPlan`).
    case scanCode
    /// iOS Settings, at Virt's own page (where Camera is), after the page heard `camera-off` from a scan.
    case openAppSettings
    /// The person turned on Friends' invites arriving with Virt closed (Dec 18, 2026; Push.swift): iOS asks if it never
    /// has (alert and sound, no badge), then Virt registers with APNs if allowed; once iOS's question has closed (and
    /// the token came, or `PushPlan.tokenWait` passed), the page hears `kinetic:prefs` with `pushAllowed`. Only for the
    /// friends' door, never a guest (`PushPlan.askStep`). The only place push may ask.
    case pushAsk

    /// The message types this reads; anything else isn't an AppRequest at all.
    public static let types: Set<String> = ["pref", "openNotificationSettings", "openLocationSettings", "deleteAccount", "signOut",
                                            "fastingAlertsAsk", "scanCode", "openAppSettings", "pushAsk"]

    /// True for a message of one of these types, valid or not (so the app never hands it on to the Engine).
    public static func isRequest(object: Any) -> Bool {
        guard let d = object as? [String: Any], let t = d["type"] as? String else { return false }
        return types.contains(t)
    }

    public static func decode(object: Any) -> AppRequest? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return decode(data)
    }

    public static func decode(_ data: Data) -> AppRequest? {
        guard let raw = try? JSONDecoder().decode(Raw.self, from: data), let type = raw.type else { return nil }
        switch type {
        case "openNotificationSettings": return .openNotificationSettings
        case "openLocationSettings": return .openLocationSettings
        case "deleteAccount": return .deleteAccount
        case "signOut": return .signOut
        case "fastingAlertsAsk": return .fastingAlertsAsk
        case "scanCode": return .scanCode
        case "openAppSettings": return .openAppSettings
        case "pushAsk": return .pushAsk
        case "pref": break
        default: return nil
        }
        switch (raw.key, raw.value) {
        case ("sounds", .bool(let b)?): return .setSounds(b)
        case ("reminders", .bool(let b)?): return .setReminders(b)
        case ("soundStyle", .text(let s)?): return SoundStyle(rawValue: s).map { .setSoundStyle($0) }
        default: return nil
        }
    }

    /// Only Training's own pages may ask, and only from their main frame: the friends' page (or the bundle's own),
    /// and studio Training (https). The same rule as the page's `settings` message.
    public static func allowed(isMainFrame: Bool, scheme: String, host: String, bundled: Bool) -> Bool {
        guard isMainFrame else { return false }
        if Navigation.isFriendOrigin(scheme: scheme, host: host, bundled: bundled) { return true }
        return scheme.lowercased() == "https" && host.lowercased() == Navigation.studioHost
    }

    private enum Value: Decodable, Equatable {
        case bool(Bool), text(String), other
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let b = try? c.decode(Bool.self) { self = .bool(b) } else if let s = try? c.decode(String.self) { self = .text(s) } else { self = .other }
        }
    }

    private struct Raw: Decodable {
        var type: String?, key: String?, value: Value?
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? nil
            key = (try? c.decodeIfPresent(String.self, forKey: .key)) ?? nil
            value = (try? c.decodeIfPresent(Value.self, forKey: .value)) ?? nil
        }
        enum K: String, CodingKey { case type, key, value }
    }
}

/// What the app does with the page's `signOut` and `deleteAccount` (Dec 5: ask once). The page has already asked
/// before it posts either one (the gold You's "Sign out of Virt?" and "Delete your account?" dialogs; the older
/// Account's "Keep it / Delete account" box), so Virt acts without a second alert of its own. Sign out can be taken
/// back (sign in with Apple again); Delete account still shows Apple's own sheet, which can cancel it. The settings
/// sheet's own buttons keep their one native confirmation (that path has no page confirmation in front of it).
public enum AccountAsk: Equatable, Sendable {
    /// Sign out now, no second confirmation (the page asked).
    case signOutNow
    /// Start Delete account now (Apple's sheet, then the server), no second confirmation (the page asked).
    case deleteNow
    /// Mid-workout: say "Finish the workout first, then you can sign out." and do nothing else.
    case finishFirst
    /// Not here: a guest (no account), no one signed in, or Delete account where the sheet doesn't offer it.
    case ignore

    /// `owner`: Tyler's own Training, signed in with Apple. The sheet offers Delete account only on a friend's door
    /// that isn't Tyler's, and sign out on any door; a guest gets neither.
    public static func decide(_ r: AppRequest, door: Door?, owner: Bool, guest: Bool, midWorkout: Bool) -> AccountAsk {
        guard let door, !guest else { return .ignore }
        switch r {
        case .signOut:
            return midWorkout ? .finishFirst : .signOutNow
        case .deleteAccount:
            guard door == .friend, !owner else { return .ignore }
            return midWorkout ? .finishFirst : .deleteNow
        default:
            return .ignore
        }
    }

    public static let finishFirstLine = "Finish the workout first, then you can sign out."
}
