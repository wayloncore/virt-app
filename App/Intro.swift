import SwiftUI
import UIKit
import VirtCore

/// The intro (Dec 2026 rebrand): a still, not a video. The video clips (Tyler's Kling clips, Nov 18) ended on the old
/// nested V and can't be remade here, so they're gone. The order of events is still VirtCore's `IntroFlow`, with the
/// same three stages; App/Cover.swift drives it and this plays it:
///
/// - `launch`: the flat cream VIRT wordmark (docs/brand/virt-wordmark-flat.svg, cropped only; the word since Dec 5,
///   the V alone before) fades in on pure black and holds
///   (`fadeIn` + `hold`, about 1.4 s; the hold is 0.9 s since Dec 5, Tyler: a moment longer so the word is seen, but 1.9 s was too long). A tap skips to the V, held.
/// - `unlock`: the V fades back to black (`fadeOut`), then Training fades in (`fadeToTraining`). About 1.8 s in all,
///   under half the video's.
///
/// Nothing waits for Face ID or the passcode: Virt has no lock of its own since Nov 28. No sound. With Reduce Motion
/// nothing plays: Virt opens straight into Training. The V alone is also the app switcher's cover.
@MainActor final class IntroPlayback {
    /// The V on black: the intro, and the app switcher's cover. The flat V is transparent; the black is the screen's (#000).
    /// The word, not the V alone (Tyler, Dec 5: "only shows the letter V ... I want to show the word").
    static let still = UIImage(named: "VirtWord")
    static let fadeIn: TimeInterval = 0.5
    static let hold: TimeInterval = 0.9
    static let fadeOut: TimeInterval = 0.4
    /// How long the intro's window takes to fade into Training after the V has gone.
    static let fadeToTraining: TimeInterval = 0.3
    /// The launch stage's length at normal speed.
    static var launchLength: TimeInterval { fadeIn + hold }

    let view = IntroStageView()
    var onLaunchEnded: (() -> Void)?
    var onUnlockEnded: (() -> Void)?

    /// Each play, skip or stop takes a new turn, so a stage's end from an older one never fires.
    private var turn = 0

    init() {
        view.mark.image = Self.still
        view.mark.alpha = 0
    }

    // MARK: - The launch stage: the V fades in and holds

    /// Fades the V in and holds it (or, in the test build, holds the picture `frozenAt` seconds in, or plays it at
    /// `rate`).
    func playLaunch(frozenAt: TimeInterval? = nil, rate: Float = 1) {
        turn += 1
        view.mark.layer.removeAllAnimations()
        if let t = frozenAt {
            view.mark.alpha = CGFloat(min(1, max(0, t / Self.fadeIn)))
            return
        }
        let r = TimeInterval(max(rate, 0.01))
        view.mark.alpha = 0
        UIView.animate(withDuration: Self.fadeIn / r, delay: 0, options: [.curveEaseOut], animations: {
            self.view.mark.alpha = 1
        }, completion: nil)
        after(Self.launchLength / r) { [weak self] in self?.onLaunchEnded?() }
    }

    /// A tap: straight to the V, held (the fade to black follows).
    func skipLaunch() {
        turn += 1
        view.mark.layer.removeAllAnimations()
        view.mark.alpha = 1
    }

    // MARK: - The unlock stage: the V fades to black

    /// Fades the V out (or, in the test build, holds the picture `frozenAt` seconds in).
    func playUnlock(frozenAt: TimeInterval? = nil) {
        turn += 1
        view.mark.layer.removeAllAnimations()
        if let t = frozenAt {
            view.mark.alpha = CGFloat(min(1, max(0, 1 - t / Self.fadeOut)))
            return
        }
        view.mark.alpha = 1
        UIView.animate(withDuration: Self.fadeOut, delay: 0, options: [.curveEaseIn], animations: {
            self.view.mark.alpha = 0
        }, completion: nil)
        after(Self.fadeOut) { [weak self] in self?.onUnlockEnded?() }
    }

    // MARK: - The still

    /// The V alone, with nothing playing: the app switcher's cover, Training opened straight in, or after the app went
    /// to the background mid-intro.
    func showStill() {
        turn += 1
        view.mark.layer.removeAllAnimations()
        view.mark.alpha = 1
    }

    /// Runs `run` after `seconds`, unless another play, skip or stop came first (the same shape as the video
    /// intro's safety nets, which built fine).
    private func after(_ seconds: TimeInterval, _ run: @escaping () -> Void) {
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.turn == mine else { return }
            run()
        }
    }
}

/// The intro's picture: the V, centered on pure black.
final class IntroStageView: UIView {
    let mark = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .introBlack
        isUserInteractionEnabled = false
        mark.contentMode = .scaleAspectFit
        mark.backgroundColor = .introBlack
        addSubview(mark)
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // the VIRT wordmark as the first screen draws it (cropped to 1819 x 437): the width less the first screen's
        // 24 pt margins, never wider than 440
        let w = min(bounds.width - 48, 440)
        let h = w * 437 / 1819
        mark.frame = CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }
}

/// The intro's picture in the intro window's SwiftUI view (App/Cover.swift).
struct IntroStage: UIViewRepresentable {
    let playback: IntroPlayback
    func makeUIView(context: Context) -> IntroStageView { playback.view }
    func updateUIView(_ uiView: IntroStageView, context: Context) {}
}

extension UIColor {
    /// The launch screen, the intro and the app switcher's cover: pure black, the black the cream V artwork sits on.
    /// The rest of the app is the brand's page black (`virtPage`, #09090A).
    static let introBlack = UIColor.black
}

extension Color {
    static let introBlack = Color.black
}
