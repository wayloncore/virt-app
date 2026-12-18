import AVFoundation
import UIKit
import Vision
import VirtCore
import VisionKit

/// Whether this phone can scan a friend's code (`kineticApp.scan`), and Virt's camera access as VirtCore's `ScanPlan`
/// reads it.
@MainActor enum ScanSupport {
    /// The test build's `-uitest-scan`: a stand-in scanner with no camera (the simulator has none). It shows the
    /// scanner's screen as it is and reads one fixed code through the same check (`ScannerController`).
    /// `VIRT_SCAN_CAMERA=off` stands in for camera access turned off.
    static var standIn: Bool {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-uitest") && args.contains("-uitest-scan")
        #else
        return false
        #endif
    }

    private static var known: Bool?

    /// VisionKit's scanner where this iPhone supports it, otherwise any camera (AVFoundation reads QR codes). Asks iOS
    /// for nothing: camera access is asked only when the page asks to scan.
    static var canScan: Bool {
        if standIn { return true }
        if let known { return known }
        let can = DataScannerViewController.isSupported || AVCaptureDevice.default(for: .video) != nil
        known = can
        return can
    }

    static var camera: ScanPlan.Camera {
        #if DEBUG
        if standIn { return ProcessInfo.processInfo.environment["VIRT_SCAN_CAMERA"] == "off" ? .denied : .allowed }
        #endif
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .allowed
        case .notDetermined: return .notAsked
        default: return .denied  // denied, restricted (Screen Time, a managed phone), or anything a later iOS adds
        }
    }
}

/// Virt's own scanner for a friend's code (Tyler, Dec 17, 2026: scanning a friend's code opened the website, not
/// Virt): full screen, black with a gold frame, one line ("Point at a friend's Virt code") and Cancel. QR codes only:
/// VisionKit's `DataScannerViewController` where this iPhone supports it, otherwise AVFoundation's QR reader.
///
/// Nothing from the camera is kept or sent anywhere: the camera's picture is only shown, and each code's text goes
/// through VirtCore's check (`FriendLink.path(fromScan:)`). Only a friend's code that passes ends the scan, and only its
/// checked path goes on, to the page that asked (`done`, a `kinetic:scan` event). Any other QR code is said once under
/// the frame, and scanning goes on.
final class ScannerController: UIViewController, DataScannerViewControllerDelegate, AVCaptureMetadataOutputObjectsDelegate {
    private let standIn: Bool
    private let done: (ScanAnswer) -> Void
    /// The page has its answer (exactly one per scan).
    private var answered = false
    private var visionScanner: DataScannerViewController?
    private var session: AVCaptureSession?
    private var preview: AVCaptureVideoPreviewLayer?
    private let sessionQueue = DispatchQueue(label: "com.tyleralocke.virt.scan")
    /// Where the frame is: the view finder's window, the line above it and the note under it.
    private let frameGuide = UILayoutGuide()
    private let viewfinder = ViewfinderView()
    private let line = UILabel()
    private let note = UILabel()
    /// The last code that wasn't a friend's, so it's said once, not on every frame.
    private var lastRefused: String?
    private var noteWork: DispatchWorkItem?
    #if DEBUG
    /// The stand-in reads its code on a launch's first scan only; a later one waits for Cancel (the UI test's).
    private static var standInScans = 0
    #endif

    init(standIn: Bool, done: @escaping (ScanAnswer) -> Void) {
        self.standIn = standIn
        self.done = done
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityIdentifier = "scanner"
        if !standIn { setUpCamera() }
        setUpChrome()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
        viewfinder.hole = frameGuide.layoutFrame
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if standIn { return readStandInSoon() }
        startCamera()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopCamera()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // taken away without an answer (a sign-out under it, say): the page hears cancelled, never nothing
        if !answered {
            answered = true
            done(.cancelled)
        }
    }

    // MARK: - The camera

    /// VisionKit's scanner where this iPhone supports it (and iOS lets Virt use the camera), otherwise AVFoundation's.
    private func setUpCamera() {
        guard DataScannerViewController.isSupported, DataScannerViewController.isAvailable else {
            _ = setUpCapture()
            return
        }
        let d = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
                                          recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: false,
                                          isPinchToZoomEnabled: true, isGuidanceEnabled: false, isHighlightingEnabled: false)
        d.delegate = self
        addChild(d)
        d.view.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(d.view, at: 0)
        NSLayoutConstraint.activate([
            d.view.topAnchor.constraint(equalTo: view.topAnchor), d.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            d.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), d.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        d.didMove(toParent: self)
        visionScanner = d
    }

    /// AVFoundation's QR reader: the camera's picture behind the frame, and each QR code's text. Nothing else is taken
    /// from the camera.
    private func setUpCapture() -> Bool {
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device) else { return false }
        let s = AVCaptureSession()
        guard s.canAddInput(input) else { return false }
        s.addInput(input)
        let out = AVCaptureMetadataOutput()
        guard s.canAddOutput(out) else { return false }
        s.addOutput(out)
        guard out.availableMetadataObjectTypes.contains(.qr) else { return false }
        out.metadataObjectTypes = [.qr]
        out.setMetadataObjectsDelegate(self, queue: .main)
        let layer = AVCaptureVideoPreviewLayer(session: s)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.insertSublayer(layer, at: 0)
        preview = layer
        session = s
        return true
    }

    private func startCamera() {
        if let d = visionScanner {
            do {
                try d.startScanning()
                return
            } catch {
                // VisionKit said no after all: AVFoundation's reader instead
                d.willMove(toParent: nil)
                d.view.removeFromSuperview()
                d.removeFromParent()
                visionScanner = nil
                _ = setUpCapture()
            }
        }
        // no camera Virt may use: the page hears camera-off (and may offer Settings)
        guard let s = session else { return finish(.cameraOff) }
        sessionQueue.async { if !s.isRunning { s.startRunning() } }
    }

    private func stopCamera() {
        visionScanner?.stopScanning()
        if let s = session { sessionQueue.async { if s.isRunning { s.stopRunning() } } }
    }

    func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
        read(addedItems.compactMap { item -> String? in
            if case .barcode(let code) = item { return code.payloadStringValue }
            return nil
        })
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                                    from connection: AVCaptureConnection) {
        // on the main queue (setMetadataObjectsDelegate): only the codes' text goes on
        let texts = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        MainActor.assumeIsolated { self.read(texts) }
    }

    // MARK: - Reading

    /// Each code's text through the check: a friend's code answers the page; any other is said once, and scanning
    /// goes on.
    private func read(_ texts: [String]) {
        guard !answered, !texts.isEmpty else { return }
        for t in texts {
            if let p = FriendLink.path(fromScan: t) {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                return finish(.path(p))
            }
        }
        guard texts.first != lastRefused else { return }
        lastRefused = texts.first
        showNote(ScanWords.notAFriendCode)
    }

    private func finish(_ answer: ScanAnswer) {
        guard !answered else { return }
        answered = true
        stopCamera()
        done(answer)
        dismiss(animated: true)
    }

    /// The test build's stand-in (`-uitest-scan`, no camera): a launch's first scan reads a fixed code, with spaces
    /// and an extra query item around it, after VIRT_SCAN_AFTER seconds (2 by default), through the same check as a
    /// real one. A later scan waits for Cancel.
    private func readStandInSoon() {
        #if DEBUG
        Self.standInScans += 1
        guard Self.standInScans == 1 else { return }
        let after = Double(ProcessInfo.processInfo.environment["VIRT_SCAN_AFTER"] ?? "") ?? 2
        DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in
            self?.read([" https://app.virtstrength.com/f/TEST-1234?s=uitest_1&utm_source=qr\n"])
        }
        #endif
    }

    // MARK: - Looks (Brand: the page black, cream words, gold for the frame's lines)

    private func setUpChrome() {
        viewfinder.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(viewfinder)
        view.addLayoutGuide(frameGuide)

        line.text = ScanWords.line
        line.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 20, weight: .semibold))
        line.adjustsFontForContentSizeCategory = true
        line.textColor = .virtText
        line.textAlignment = .center
        line.numberOfLines = 0
        line.accessibilityIdentifier = "scan-line"

        note.font = .preferredFont(forTextStyle: .subheadline)
        note.adjustsFontForContentSizeCategory = true
        note.textColor = .virtMuted
        note.textAlignment = .center
        note.numberOfLines = 0
        note.alpha = 0
        note.accessibilityIdentifier = "scan-note"

        var c = UIButton.Configuration.plain()
        c.title = ScanWords.cancel
        c.baseForegroundColor = .virtText
        c.background.backgroundColor = .virtSurface2
        c.background.strokeColor = UIColor.virtMuted.withAlphaComponent(0.4)
        c.background.strokeWidth = 1
        c.cornerStyle = .capsule
        c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 18, weight: .semibold))
            return out
        }
        let cancel = UIButton(configuration: c, primaryAction: UIAction { [weak self] _ in self?.finish(.cancelled) })
        cancel.accessibilityIdentifier = "scan-cancel"

        for v in [line, note, cancel] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        NSLayoutConstraint.activate([
            viewfinder.topAnchor.constraint(equalTo: view.topAnchor),
            viewfinder.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            viewfinder.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            viewfinder.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            frameGuide.widthAnchor.constraint(equalToConstant: 260),
            frameGuide.heightAnchor.constraint(equalTo: frameGuide.widthAnchor),
            frameGuide.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            frameGuide.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -30),
            line.bottomAnchor.constraint(equalTo: frameGuide.topAnchor, constant: -28),
            line.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            line.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),
            note.topAnchor.constraint(equalTo: frameGuide.bottomAnchor, constant: 24),
            note.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            note.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),
            cancel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
            cancel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            cancel.widthAnchor.constraint(equalToConstant: 220),
            cancel.heightAnchor.constraint(greaterThanOrEqualToConstant: 52),
        ])
    }

    private func showNote(_ text: String) {
        note.text = text
        noteWork?.cancel()
        UIView.animate(withDuration: 0.2) { self.note.alpha = 1 }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            UIView.animate(withDuration: 0.3) { self.note.alpha = 0 }
            self.lastRefused = nil
        }
        noteWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }
}

/// The scanner's frame: the camera dimmed outside a rounded window, and the window's four corners in gold lines.
final class ViewfinderView: UIView {
    var hole: CGRect = .zero { didSet { if hole != oldValue { setNeedsLayout() } } }
    private let dim = CAShapeLayer()
    private let cornerLines = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        dim.fillRule = .evenOdd
        dim.fillColor = UIColor.black.withAlphaComponent(0.55).cgColor
        cornerLines.strokeColor = UIColor.virtGold.cgColor
        cornerLines.fillColor = UIColor.clear.cgColor
        cornerLines.lineWidth = 4
        cornerLines.lineCap = .round
        cornerLines.lineJoin = .round
        layer.addSublayer(dim)
        layer.addSublayer(cornerLines)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        dim.frame = bounds
        cornerLines.frame = bounds
        guard hole.width > 0 else { return }
        let radius: CGFloat = 22
        let p = UIBezierPath(rect: bounds)
        p.append(UIBezierPath(roundedRect: hole, cornerRadius: radius))
        dim.path = p.cgPath
        cornerLines.path = Self.cornerPath(hole, length: 40, radius: radius).cgPath
    }

    /// The four corners of a rounded rectangle, each a short line, the curve, and another short line.
    static func cornerPath(_ r: CGRect, length: CGFloat, radius: CGFloat) -> UIBezierPath {
        let p = UIBezierPath()
        // top left
        p.move(to: CGPoint(x: r.minX, y: r.minY + length))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + radius))
        p.addArc(withCenter: CGPoint(x: r.minX + radius, y: r.minY + radius), radius: radius, startAngle: .pi, endAngle: 1.5 * .pi, clockwise: true)
        p.addLine(to: CGPoint(x: r.minX + length, y: r.minY))
        // top right
        p.move(to: CGPoint(x: r.maxX - length, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - radius, y: r.minY))
        p.addArc(withCenter: CGPoint(x: r.maxX - radius, y: r.minY + radius), radius: radius, startAngle: 1.5 * .pi, endAngle: 2 * .pi, clockwise: true)
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + length))
        // bottom right
        p.move(to: CGPoint(x: r.maxX, y: r.maxY - length))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - radius))
        p.addArc(withCenter: CGPoint(x: r.maxX - radius, y: r.maxY - radius), radius: radius, startAngle: 0, endAngle: 0.5 * .pi, clockwise: true)
        p.addLine(to: CGPoint(x: r.maxX - length, y: r.maxY))
        // bottom left
        p.move(to: CGPoint(x: r.minX + length, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + radius, y: r.maxY))
        p.addArc(withCenter: CGPoint(x: r.minX + radius, y: r.maxY - radius), radius: radius, startAngle: 0.5 * .pi, endAngle: .pi, clockwise: true)
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - length))
        return p
    }
}
