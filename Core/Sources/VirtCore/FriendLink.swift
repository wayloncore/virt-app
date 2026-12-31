import Foundation

// Adding a friend inside Virt (Tyler, Dec 17, 2026: "The process of adding a friend is terrible. I scan the QR Code and
// it takes me to the website not the app"; docs/friends-2026-12.md). Two ways in, one check:
//
// - A friend's link opens Virt (a universal link: the Associated Domains in project.yml, the website's
//   apple-app-site-association for /f/*). Virt keeps only its path and its `s`, checked here (`FriendLink`), holds it on
//   the phone (`PendingLink`), and hands it to the page as a `kinetic:link` event once the page can take it
//   (`LinkPlan`). A guest or a signed-out phone keeps it for after sign-in.
// - The page asks Virt to scan (`{ type: 'scanCode' }`, `AppRequest.scanCode`). Virt's own scanner reads QR codes only,
//   takes only a friend's code that passes the same check, and answers the page with a `kinetic:scan` event
//   (`ScanAnswer`). Nothing from the camera is kept or sent anywhere: only the checked path goes to the page.
//
// The contract with the website: Virt sets `window.kineticApp.links = true` before every load, and
// `window.kineticApp.scan = true` when this phone can scan (`PageStart.script`).

/// A friend's link or code: https on Virt's own address or its website, the path `/f/` and a code, and an optional
/// `s`. Everything else about it (another host or scheme, a port, a name and password, other query items, a fragment)
/// is dropped or makes it not a friend's link at all.
public enum FriendLink {
    /// The hosts a friend's link may be on (project.yml's Associated Domains: applinks:app.virtstrength.com and
    /// applinks:virtstrength.com).
    public static let hosts: Set<String> = ["app.virtstrength.com", "virtstrength.com"]
    /// The path every friend's link starts with.
    public static let prefix = "/f/"
    /// The code after `/f/`: 4 to 16 of A-Z, a-z, 0-9 and "-".
    public static let codeLength: ClosedRange<Int> = 4...16
    /// The `s` query item: 1 to 64 of A-Z, a-z, 0-9, "_" and "-".
    public static let signatureLength: ClosedRange<Int> = 1...64
    /// A scanned code longer than this isn't read at all.
    public static let longestScan = 2048

    /// The path and query the page gets for a link: "/f/Ab12-cd" or "/f/Ab12-cd?s=x_Y-9". nil for anything that isn't
    /// a friend's link. Built again from the checked parts only, so nothing else from the link reaches the page. One
    /// trailing "/" after the code is allowed. Of the query, only the first `s` is read; an `s` that fails its check
    /// is dropped (the code still counts), and every other item is dropped.
    public static func path(from url: URL) -> String? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme?.lowercased() == "https", let host = c.host?.lowercased(), hosts.contains(host),
              c.port == nil, c.user == nil, c.password == nil else { return nil }
        let p = c.percentEncodedPath
        guard p.hasPrefix(prefix) else { return nil }
        var code = p.dropFirst(prefix.count)
        if code.hasSuffix("/") { code = code.dropLast() }
        guard isCode(code) else { return nil }
        var out = prefix + String(code)
        if let s = signature(in: c.percentEncodedQuery) { out += "?s=" + s }
        return out
    }

    /// A QR code's text (the scanner): the same check, on the text as a URL. Spaces and line breaks around it are
    /// trimmed.
    public static func path(fromScan text: String) -> String? {
        guard text.utf8.count <= longestScan else { return nil }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let url = URL(string: t) else { return nil }
        return path(from: url)
    }

    /// True for a path as `path(from:)` makes it (a held copy read back from the phone is checked again).
    public static func isPath(_ path: String) -> Bool {
        guard let url = URL(string: "https://app.virtstrength.com" + path) else { return false }
        return Self.path(from: url) == path
    }

    /// The `kinetic:link` event that hands a path to the page. nil for a path that doesn't pass the check (it can
    /// never be written into the script). The path's characters are letters, digits, "/", "?", "=", "_" and "-" only.
    public static func eventScript(path: String) -> String? {
        guard isPath(path) else { return nil }
        return "window.dispatchEvent(new CustomEvent('kinetic:link', { detail: { path: '\(path)' } }));"
    }

    static func isCode<S: StringProtocol>(_ s: S) -> Bool {
        codeLength.contains(s.unicodeScalars.count) && s.unicodeScalars.allSatisfy { isLetterOrDigit($0) || $0 == "-" }
    }

    static func isSignature<S: StringProtocol>(_ s: S) -> Bool {
        signatureLength.contains(s.unicodeScalars.count) && s.unicodeScalars.allSatisfy { isLetterOrDigit($0) || $0 == "-" || $0 == "_" }
    }

    /// The first `s` in a query, if it passes; nil when there's none or it doesn't.
    static func signature(in query: String?) -> String? {
        guard let query else { return nil }
        for item in query.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.first == "s" else { continue }
            guard parts.count == 2, isSignature(parts[1]) else { return nil }
            return String(parts[1])
        }
        return nil
    }

    /// ASCII only: a-z, A-Z, 0-9.
    static func isLetterOrDigit(_ u: Unicode.Scalar) -> Bool {
        (0x61...0x7A).contains(u.value) || (0x41...0x5A).contains(u.value) || (0x30...0x39).contains(u.value)
    }
}

/// A friend's link held on the phone until the page can take it: the page wasn't up yet (iOS opened Virt with it), or
/// nobody is signed in (a guest, or the first screen), so it waits for the sign-in. Only the newest is kept. A tapped
/// Friends push's path ("/friends" or a friend's link, `PushPlan.tapStep`) is held the same way, only for someone
/// signed in.
///
/// Kept in UserDefaults under `key` (a new key) as JSON; the build before never reads it. A link older than `keepFor`
/// is dropped: a link from yesterday shouldn't open an add-friend screen out of nowhere.
public struct PendingLink: Codable, Equatable, Sendable {
    public static let key = "virt.pending.link"
    public static let keepFor: TimeInterval = 24 * 60 * 60

    public var path: String
    public var at: Date

    public init(path: String, at: Date) { self.path = path; self.at = at }

    /// Still to be handed over: a path that passes the check (a friend's link, or "/friends" from a tapped push since
    /// Dec 18, 2026: `PageLink.isPath`), from the last `keepFor` (and not from the future: a clock that moved back more
    /// than a minute). The build before reads the same JSON and drops a held "/friends" as not usable.
    public func usable(now: Date) -> Bool {
        let age = now.timeIntervalSince(at)
        return age >= -60 && age < Self.keepFor && PageLink.isPath(path)
    }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }
    public static func decode(_ data: Data?) -> PendingLink? { data.flatMap { try? JSONDecoder().decode(PendingLink.self, from: $0) } }
}

/// When a held link goes to the page.
public enum LinkPlan {
    /// Someone is signed in on this page: the friends' door with a session (a friend's, or Tyler's own owner session,
    /// which is on the friends' door too since Nov 23). Never a guest (no account to add a friend to) and never the
    /// test build's studio door.
    public static func signedIn(door: Door?, hasSession: Bool, guest: Bool) -> Bool {
        door == .friend && hasSession && !guest
    }

    /// The page showing now takes the held link: someone is signed in, the page has said something on the bridge since
    /// it started loading (its scripts run, so it listens), and the first screen isn't over it.
    public static func handsOver(door: Door?, hasSession: Bool, guest: Bool, pageSpoke: Bool, firstScreenUp: Bool) -> Bool {
        signedIn(door: door, hasSession: hasSession, guest: guest) && pageSpoke && !firstScreenUp
    }

    /// A link that arrives while a guest is trying a workout: the first screen comes up over the workout to sign in
    /// (with "Back to the workout"), as the guest page's own Sign in does.
    public static func asksGuestToSignIn(guest: Bool, firstScreenUp: Bool) -> Bool { guest && !firstScreenUp }

    /// What the first screen says while a friend's link waits for the sign-in (when it has nothing else to say).
    public static let signInNote = "Sign in to add your friend."

    /// Leaving the door drops the held link (Dec 18, 2026, review of #41): after a sign-out, a delete or a session that
    /// ran out, the next person to sign in on this phone never gets a link held for the one before, and the first
    /// screen doesn't say "Sign in to add your friend." for it. Kept only when the same person is asked to sign in again
    /// with the page's data kept (`signInAgain`, `signInToDelete`), as fasting is.
    public static func forgetsHeld(after leave: AccountPlan.Leave) -> Bool { !leave.asksSamePerson }
}

/// Whether the page showing now listens: it has posted a `kinetic` message since it was loaded for whoever is signed in
/// now (Dec 18, 2026, review of #41). `LinkPlan.handsOver`'s `pageSpoke` is `spoke`. A held link must never go to a page
/// that's being replaced (it would take it, and the link would be gone from the phone with that page): when the door
/// or the session changes, or a load starts, nothing the page says counts until the next page commits. A load that
/// fails before its commit leaves the page there as it was, so it counts again (unless the door changed).
public struct PageListens: Equatable, Sendable {
    /// The page has spoken since it was loaded for the person signed in now.
    public private(set) var spoke = false
    /// The door or the session changed since the page showing was loaded: only the next commit ends this.
    public private(set) var replaced = false
    /// Loads started and not yet committed or failed.
    public private(set) var loads = 0

    public init() {}

    /// Whether a message from the page counts now.
    public var counts: Bool { !replaced && loads == 0 }

    /// The door or the session changed (openDoor, openGuest, leaveDoor): the page showing was loaded for whoever was
    /// here before.
    public mutating func doorChanged() {
        spoke = false
        replaced = true
    }

    /// A load started (the page showing stays until the new one commits).
    public mutating func loadStarted() {
        spoke = false
        loads += 1
    }

    /// A load failed before its commit.
    public mutating func loadFailed() { loads = max(0, loads - 1) }

    /// A new page committed: it hasn't spoken yet, and what it says counts.
    public mutating func committed() {
        spoke = false
        replaced = false
        loads = 0
    }

    /// The page posted a message (from Training's main frame).
    public mutating func heard() { if counts { spoke = true } }
}

/// What Virt answers the page's `scanCode` with: a `kinetic:scan` event whose detail is `{ path }`, `{ cancelled: true }`
/// or `{ error: 'camera-off' }`.
public enum ScanAnswer: Equatable, Sendable {
    /// A friend's code, checked (`FriendLink.path(fromScan:)`).
    case path(String)
    /// Cancel, or the scanner couldn't open now.
    case cancelled
    /// iOS has camera access off for Virt (denied or restricted): the page may offer `openAppSettings`.
    case cameraOff

    /// The event's detail as a script literal. A path that doesn't pass the check is never written: it's `cancelled`.
    public var detail: String {
        switch self {
        case .path(let p) where FriendLink.isPath(p): return "{ path: '\(p)' }"
        case .path, .cancelled: return "{ cancelled: true }"
        case .cameraOff: return "{ error: 'camera-off' }"
        }
    }

    public var script: String { "window.dispatchEvent(new CustomEvent('kinetic:scan', { detail: \(detail) }));" }

    /// For the test build's status line.
    public var note: String {
        switch self {
        case .path(let p) where FriendLink.isPath(p): return p
        case .path, .cancelled: return "cancelled"
        case .cameraOff: return "camera-off"
        }
    }
}

/// What a `scanCode` from the page does.
public enum ScanPlan {
    /// Virt's camera access, as iOS says it.
    public enum Camera: Equatable, Sendable {
        case allowed
        /// iOS hasn't asked yet: it asks now (`NSCameraUsageDescription`), then the scanner opens or the page hears
        /// camera-off.
        case notAsked
        /// Denied in Settings, or restricted (Screen Time, a managed phone).
        case denied
    }

    public enum Step: Equatable, Sendable {
        /// Nothing: nobody signed in (a guest, the first screen), or a scanner is already up (its own answer comes).
        case ignore
        /// The page hears `cancelled`: another sheet is up, or this phone can't scan (the page wasn't told `scan`).
        case cancelled
        /// The page hears `camera-off`.
        case cameraOff
        /// iOS asks for the camera first (`afterAsk`).
        case ask
        /// The scanner opens, full screen.
        case open
    }

    public static func step(door: Door?, hasSession: Bool, guest: Bool, scannerUp: Bool, sheetUp: Bool, canScan: Bool,
                            camera: Camera) -> Step {
        guard LinkPlan.signedIn(door: door, hasSession: hasSession, guest: guest) else { return .ignore }
        if scannerUp { return .ignore }
        if sheetUp || !canScan { return .cancelled }
        switch camera {
        case .allowed: return .open
        case .notAsked: return .ask
        case .denied: return .cameraOff
        }
    }

    /// After iOS's own question.
    public static func afterAsk(granted: Bool) -> Step { granted ? .open : .cameraOff }

    /// Whether the page is told `kineticApp.scan` (Dec 18, 2026, review of #41): only when this phone can scan, and
    /// never a guest's page (a guest has no account to add a friend to, and its `scanCode` is ignored, so its page is
    /// never told it could ask).
    public static func tellsPage(canScan: Bool, guest: Bool) -> Bool { canScan && !guest }
}

/// The scanner's words (Virt's own; the page writes the rest).
public enum ScanWords {
    public static let line = "Point at a friend's Virt code"
    /// A QR code that isn't a friend's Virt code: said once under the frame, and scanning goes on.
    public static let notAFriendCode = "That's not a Virt friend code."
    public static let cancel = "Cancel"
}
