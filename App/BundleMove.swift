import UIKit
import VirtCore
import WebKit

/// The move to Virt's own address (build 120; the rules are VirtCore's `HostMove`, its tries rule `BundleMove`'s, as
/// the earlier move from the old way used it): on a launch with a session, a signal, no workout or walk going and
/// something of that address kept on the phone, the old address's page (https://train.time2play.live/) is loaded once
/// in a web view nobody sees, with the session handed over to that page only, so it can send a workout or walk it had
/// saved on the phone, in that address's own storage. It gets up to 10 seconds, less when it has nothing waiting. Then
/// Training opens (from the bundle, or from app.virtstrength.com), and the old address is never loaded again.
/// Its own keys (`HostMove.doneKey`, `triesKey`, `missesKey`): the earlier move's (`BundleMove.doneKey`) are left as
/// they were for the build before.
@MainActor final class OldPageMove: NSObject, WKNavigationDelegate {
    static var done: Bool {
        get { UserDefaults.standard.bool(forKey: HostMove.doneKey) }
        set { UserDefaults.standard.set(newValue, forKey: HostMove.doneKey) }
    }

    private static var tries: Int {
        get { UserDefaults.standard.integer(forKey: HostMove.triesKey) }
        set { UserDefaults.standard.set(newValue, forKey: HostMove.triesKey) }
    }

    /// Loads that never finished (the old address blocked, gone or too slow): `HostMove.maxMisses` of them and it's done.
    private static var misses: Int {
        get { UserDefaults.standard.integer(forKey: HostMove.missesKey) }
        set { UserDefaults.standard.set(newValue, forKey: HostMove.missesKey) }
    }

    private var web: WKWebView?
    private var then: (() -> Void)?
    private var loaded = false
    private var loadedAt = Date()
    private var deadline: DispatchWorkItem?
    private var poll: Timer?

    /// Loads the old page behind everything in `view`, and calls `then` once it's had its time.
    func run(session: FriendSession, behind view: UIView, then: @escaping () -> Void) {
        self.then = then
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()  // the same storage the old page always had
        config.applicationNameForUserAgent = "Virt/1.0"
        // the old address is app-bound in this build for this load alone (Navigation.appBoundDomains)
        config.limitsNavigationsToAppBoundDomains = true
        if let handover = HostMove.handoverScript(token: session.token) {
            config.userContentController.addUserScript(WKUserScript(source: handover, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        // in the window (so the page isn't put to sleep) but behind the real web view, and never touched or read out
        let w = WKWebView(frame: view.bounds, configuration: config)
        w.navigationDelegate = self
        w.isUserInteractionEnabled = false
        w.accessibilityElementsHidden = true
        w.isOpaque = false
        w.backgroundColor = .virtPage
        view.insertSubview(w, at: 0)
        web = w
        let work = DispatchWorkItem { [weak self] in self?.timeUp() }
        deadline = work
        DispatchQueue.main.asyncAfter(deadline: .now() + BundleCheck.moveSeconds, execute: work)
        w.load(URLRequest(url: HostMove.oldHome))
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // only the old address's own page; nothing is ever sent to Safari from here
        let main = action.targetFrame?.isMainFrame ?? true
        decisionHandler(!main || HostMove.allows(action.request.url) ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !loaded else { return }
        loaded = true
        loadedAt = Date()
        // ask the page now and then whether anything is still waiting; once nothing is, it's done early
        poll = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.ask(final: false) }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if !loaded { end(waiting: true, missCounts: Self.countsAsMiss(error)) }  // another launch
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if !loaded { end(waiting: true, missCounts: Self.countsAsMiss(error)) }
    }

    private func timeUp() {
        if loaded { return ask(final: true) }
        end(waiting: true, missCounts: HostMove.countsAsMiss(urlErrorCode: nil, timedOut: true, online: BundleStore.shared.online))
    }

    /// A load that never finished counts toward `HostMove.maxMisses` only when the old address is blocked or gone with
    /// the phone online (VirtCore's `HostMove.countsAsMiss`), never for a bad or missing connection.
    private static func countsAsMiss(_ error: Error) -> Bool {
        let e = error as NSError
        return HostMove.countsAsMiss(urlErrorCode: e.domain == NSURLErrorDomain ? e.code : nil, timedOut: false,
                                     online: BundleStore.shared.online)
    }

    private func ask(final: Bool) {
        guard let web else { return }
        web.evaluateJavaScript(HostMove.waitingScript) { [weak self] value, _ in
            let waiting = (value as? Bool) ?? true
            Task { @MainActor in
                guard let self, self.web != nil else { return }
                // a moment after loading even with nothing waiting, so the page has read what it saved
                if final || (!waiting && Date().timeIntervalSince(self.loadedAt) >= 1.5) { self.end(waiting: waiting, missCounts: false) }
            }
        }
    }

    /// Stops it now, someone leaving the door: the hidden page goes with its session (it can't send it or set its
    /// cookie again after the wipe), nothing is counted or marked, and `then` isn't called.
    func cancel() {
        guard let w = web else { return }
        web = nil
        then = nil
        deadline?.cancel()
        poll?.invalidate()
        w.navigationDelegate = nil
        w.stopLoading()
        w.configuration.userContentController.removeAllUserScripts()
        w.removeFromSuperview()
    }

    private func end(waiting: Bool, missCounts: Bool) {
        guard let w = web else { return }
        web = nil
        deadline?.cancel()
        poll?.invalidate()
        let result = HostMove.after(loaded: loaded, waiting: waiting, tries: Self.tries, misses: Self.misses, missCounts: missCounts)
        Self.tries = result.tries
        Self.misses = result.misses
        if result.done { Self.done = true }
        w.navigationDelegate = nil
        w.stopLoading()
        w.removeFromSuperview()
        let go = then
        then = nil
        go?()
    }
}
