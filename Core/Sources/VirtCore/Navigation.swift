import Foundation

/// Which pages open inside Virt's web view, and which go to another app. Each door (`Door`) has its own:
///
/// - A friend's (everyone's, since the studio's sign-in left Virt on Nov 23): app.virtstrength.com only (Virt's own
///   address since build 120; builds up to 119 used train.time2play.live), and in bundled mode the bundle's own pages.
///   The studio, tyleralocke.com, the old address and everything else open in Safari.
/// - Tyler's: the test build's stand-in pages only (Release never opens it, `Door.atLaunch`): tyleralocke.com and
///   its subdomains. The studio's sign-in pages (Cloudflare Access and the identity providers it could send to) are
///   no longer inside (Dec 2026), and no longer app-bound.
///
/// Anything else a link opens in the main window goes to Safari (web pages), Mail or Phone, because it isn't part
/// of Training; any other scheme is blocked. Embedded frames (a video, a check box) load where they are.
public enum Navigation {
    public static let home = URL(string: "https://studio.tyleralocke.com/training")!
    /// Studio Training's host (Tyler's door).
    public static let studioHost = "studio.tyleralocke.com"
    /// Training for friends (#578): the website's own Training screens on the friend's data. Virt's own address since
    /// build 120 (the website's docs/virt-separation-plan.md, Stage 1): the same Worker serves the same Training here
    /// as at the old address.
    public static let friendHost = "app.virtstrength.com"
    /// The address builds up to 119 used. Build 120 opens it only once, hidden, to send a workout a page there saved
    /// on the phone (`HostMove`); it's app-bound in this build for that load alone. Never inside the app otherwise.
    public static let oldFriendHost = "train.time2play.live"
    public static let friendHome = URL(string: "https://\(friendHost)/")!
    /// Try a workout with no account (the website's #806, behind its `training-guest` switch).
    public static let guestPath = "/try"
    public static let guestHome = URL(string: "https://\(friendHost)\(guestPath)")!

    /// Bundled mode (tyleralocke#822): Training's screens served from inside the app at `virt-app://train/`, the
    /// same paths as the site. Only ever a friend's door (everyone's, since the studio's sign-in left Virt).
    public static let bundleScheme = "virt-app"
    public static let bundleHost = "train"
    public static let bundleOrigin = "\(bundleScheme)://\(bundleHost)"
    public static let bundledHome = URL(string: "\(bundleOrigin)/")!
    public static let bundledGuestHome = URL(string: "\(bundleOrigin)\(guestPath)")!
    /// The same test in the page's own words, for the scripts Virt runs there.
    static let bundledCheck = "location.protocol === '\(bundleScheme):' && location.host === '\(bundleHost)'"

    /// True for a page served from the bundle.
    public static func isBundled(_ url: URL?) -> Bool {
        url?.scheme?.lowercased() == bundleScheme && url?.host?.lowercased() == bundleHost
    }

    /// Where a message from the page may come from to count as the friends' Training: app.virtstrength.com over
    /// https, and in bundled mode the bundle's own origin. Nothing else (not the old address either).
    public static func isFriendOrigin(scheme: String, host: String, bundled: Bool) -> Bool {
        if scheme.lowercased() == "https" && host.lowercased() == friendHost { return true }
        return bundled && scheme.lowercased() == bundleScheme && host.lowercased() == bundleHost
    }

    /// Where a `kinetic` or `virtAccount` message may come from for the door in use (audit M4): Training's own page
    /// only. A friend's door (and a guest): app.virtstrength.com over https, and in bundled mode the bundle's own
    /// origin. Tyler's door (the test build's stand-in pages only, since the studio's sign-in left Virt): the studio
    /// over https. The shell also requires the main frame. Nothing else: no other bound site, no embedded frame.
    public static func isTrainingOrigin(scheme: String, host: String, door: Door, bundled: Bool) -> Bool {
        switch door {
        case .friend: return isFriendOrigin(scheme: scheme, host: host, bundled: bundled)
        case .tyler: return scheme.lowercased() == "https" && host.lowercased() == studioHost
        }
    }

    /// Whether a link that leaves Virt may be handed to iOS to open (Safari, Mail, Phone): web pages, mail and phone
    /// numbers only. Anything else (another app's scheme, a file) is dropped (audit M4).
    public static func opensOutside(_ url: URL?) -> Bool {
        guard let scheme = url?.scheme?.lowercased() else { return false }
        return scheme == "https" || scheme == "http" || outsideSchemes.contains(scheme)
    }

    /// In bundled mode, a link to one of the site's pages that the bundle has ("https://app.virtstrength.com/privacy")
    /// opens from the bundle instead. nil for anything else. `isPage` is the manifest's.
    public static func bundledPage(for url: URL?, isPage: (String) -> Bool) -> URL? {
        guard let url, url.scheme?.lowercased() == "https", url.host?.lowercased() == friendHost else { return nil }
        let path = url.path.isEmpty ? "/" : url.path
        guard isPage(path) else { return nil }
        return URL(string: bundleOrigin + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "/"))
    }

    public enum Choice: Equatable, Sendable { case load, openOutside, block }

    /// Tyler's door (the test build's): tyleralocke.com and its subdomains.
    static let insideHosts = ["tyleralocke.com"]
    /// The only other schemes a link may open outside (Dec 2026, audit M4: mail and phone numbers, nothing else).
    static let outsideSchemes: Set<String> = ["mailto", "tel"]

    /// `bundled`: Training is being served from inside the app. Then the bundle's own pages are inside, and
    /// everything on the web, app.virtstrength.com's pages included, opens in Safari (the shell first sends a link
    /// to one of the bundle's pages to the bundle: `bundledPage`).
    public static func choose(_ url: URL?, mainFrame: Bool, door: Door = .tyler, bundled: Bool = false) -> Choice {
        guard let url, let scheme = url.scheme?.lowercased() else { return .block }
        switch scheme {
        case "about", "blob", "data": return .load
        case "http", "https": break
        case bundleScheme: return bundled && door == .friend && isBundled(url) ? .load : .block
        default: return outsideSchemes.contains(scheme) ? .openOutside : .block
        }
        if !mainFrame { return .load }
        return isInside(url, door: door, bundled: bundled) ? .load : .openOutside
    }

    /// True for tyleralocke.com and the studio on Tyler's (test-only) door; for a friend, app.virtstrength.com only
    /// (in bundled mode, the bundle's pages only).
    public static func isInside(_ url: URL, door: Door = .tyler, bundled: Bool = false) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        if door == .friend {
            if bundled { return isBundled(url) }
            return host == friendHost && url.scheme?.lowercased() == "https"
        }
        return insideHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) })
    }

    /// True while the page shown is studio Training (not the sign-in or another studio tab); for a friend, Training's
    /// page on app.virtstrength.com (its front page, not the privacy page).
    public static func isTraining(_ url: URL?, door: Door = .tyler, bundled: Bool = false) -> Bool {
        guard let url, let host = url.host?.lowercased() else { return false }
        if door == .friend {
            let here = bundled ? isBundled(url) : host == friendHost
            return here && (url.path == "/" || url.path.isEmpty || url.path == guestPath)
        }
        return host == "studio.tyleralocke.com" && (url.path == "/training" || url.path.hasPrefix("/training/"))
    }

    /// What opening Virt "to today" does (a widget tap, a reminder, Start my workout): Training's front page, unless
    /// a workout is going (never pull him off it) or nothing has loaded yet (the first load is Training already).
    public enum TodayAction: Equatable, Sendable { case stay, loadHome }

    public static func todayAction(current: URL?, midWorkout: Bool, door: Door = .tyler, bundled: Bool = false) -> TodayAction {
        guard let url = current else { return .stay }
        if midWorkout { return .stay }
        if door == .friend { return isTraining(url, door: .friend, bundled: bundled) ? .stay : .loadHome }
        if isTraining(url) && (url.path == "/training" || url.path == "/training/") { return .stay }
        return .loadHome
    }

    /// The domains Virt's web view is bound to (Info.plist WKAppBoundDomains). Being bound is what lets Training's
    /// service worker run inside the app, so Training keeps working with no signal, and the kinetic bridge works only
    /// on bound domains. Only main-frame pages are limited; embedded frames load from anywhere. iOS allows ten.
    /// app.virtstrength.com is everyone's Training (build 120 on); train.time2play.live, the old address, is here in
    /// build 120 only, for the one hidden load that sends a workout saved there (`HostMove`); tyleralocke.com and the
    /// studio are the test build's door (one Info.plist serves both builds, so Release lists them too, unused: it never
    /// opens that door); appleid.apple.com is kept for Sign in with Apple. The last one, with its colon, is a scheme,
    /// not a domain: WebKit reads an entry that ends in ":" as an app-bound scheme (WebKit bug 213889), which is what
    /// lets the bundle's pages at virt-app://train/ load in the bound web view with the bridge. A scheme counts toward
    /// the ten. Six of ten since build 120.
    public static let appBoundDomains = [
        "tyleralocke.com", "studio.tyleralocke.com", "appleid.apple.com", friendHost, oldFriendHost, "\(bundleScheme):",
    ]
}
