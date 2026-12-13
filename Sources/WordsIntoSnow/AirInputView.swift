import AppKit
import AVFoundation
import QuartzCore

private func airText(_ english: String, _ chinese: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("zh") == true ? chinese : english
}

final class EraseHintView: NSView {
    let illustration = NSImageView()
    var onCompleted: (() -> Void)?
    private var timer: Timer?
    private let slideKey = "eraseHintSlide"

    private var offscreenOffset: CGFloat {
        (superview?.bounds.maxX ?? frame.maxX) - frame.minX + 2
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func reveal() {
        guard isHidden else { return }
        superview?.layoutSubtreeIfNeeded()
        let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration: TimeInterval = reducedMotion ? 0 : 0.40
        isHidden = false
        illustration.animates = !reducedMotion
        if !reducedMotion {
            let slide = CAKeyframeAnimation(keyPath: "transform.translation.x")
            slide.values = [NSNumber(value: Double(offscreenOffset)), -9, 0]
            slide.keyTimes = [0, 0.77, 1]
            slide.timingFunctions = [CAMediaTimingFunction(name: .easeOut),
                                     CAMediaTimingFunction(name: .easeInEaseOut)]
            slide.duration = duration
            layer?.add(slide, forKey: slideKey)
        }
        schedule(after: duration + 8) {
            $0.onCompleted?()
            $0.slideOut()
        }
    }

    func dismiss() {
        timer?.invalidate()
        timer = nil
        illustration.animates = false
        layer?.removeAnimation(forKey: slideKey)
        isHidden = true
    }

    private func slideOut() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            dismiss()
            return
        }
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = NSNumber(value: 0)
        slide.toValue = NSNumber(value: Double(offscreenOffset))
        slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        slide.duration = 0.28
        slide.fillMode = .forwards
        slide.isRemovedOnCompletion = false
        layer?.add(slide, forKey: slideKey)
        schedule(after: slide.duration) { $0.dismiss() }
    }

    private func schedule(after delay: TimeInterval, _ action: @escaping (EraseHintView) -> Void) {
        timer?.invalidate()
        let next = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            if let self { action(self) }
        }
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }

    deinit { timer?.invalidate() }
}

private final class GestureInfoButton: NSButton {
    var onHoverChanged: ((Bool) -> Void)?
    override init(frame: NSRect) {
        super.init(frame: frame)
        // The visible-rect option keeps the tracking area aligned through layout.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) { onHoverChanged?(true) }
    override func mouseExited(with event: NSEvent) { onHoverChanged?(false) }
}

final class AirCursor: NSView {
    var isWriting = false {
        didSet { if oldValue != isWriting { needsDisplay = true } }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let edge = NSColor(srgbRed: 0.22, green: 0.39, blue: 0.55, alpha: 0.90)
        guard isWriting else {
            // The open center keeps the target on the snow visible before contact.
            let ring = NSBezierPath(ovalIn: CGRect(x: center.x - 6.5, y: center.y - 6.5, width: 13, height: 13))
            ring.lineWidth = 2.7
            NSColor.white.withAlphaComponent(0.92).setStroke()
            ring.stroke()
            ring.lineWidth = 1.1
            edge.setStroke()
            ring.stroke()
            return
        }

        let tip = NSBezierPath()
        tip.move(to: CGPoint(x: center.x, y: center.y + 6.5))
        tip.line(to: CGPoint(x: center.x + 5.5, y: center.y + 2))
        tip.line(to: CGPoint(x: center.x + 4, y: center.y - 3.5))
        tip.line(to: CGPoint(x: center.x, y: center.y - 6.5))
        tip.line(to: CGPoint(x: center.x - 4, y: center.y - 3.5))
        tip.line(to: CGPoint(x: center.x - 5.5, y: center.y + 2))
        tip.close()
        tip.lineJoinStyle = .round

        let lower = NSColor(srgbRed: 0.60, green: 0.80, blue: 0.93, alpha: 1)
        NSGradient(starting: .white, ending: lower)?.draw(in: tip, angle: -90)
        tip.lineWidth = 2.8
        NSColor.white.withAlphaComponent(0.92).setStroke()
        tip.stroke()
        tip.lineWidth = 1.05
        edge.setStroke()
        tip.stroke()

        let facet = NSBezierPath()
        facet.move(to: CGPoint(x: center.x + 0.2, y: center.y + 4.2))
        facet.line(to: CGPoint(x: center.x - 2.8, y: center.y + 0.8))
        facet.line(to: CGPoint(x: center.x + 0.2, y: center.y - 3.4))
        facet.lineWidth = 1
        facet.lineCapStyle = .round
        NSColor.white.setStroke()
        facet.stroke()
    }
}

final class AirInputView: NSView {
    private enum Phase { case idle, guide, authorizing, settings, capturing }
    private var phase = Phase.idle
    var awaitingPermission: Bool { phase == .authorizing || phase == .settings }
    var waitingForCameraConsent: Bool {
        switch phase {
        case .authorizing: return !awaitingActivation
        case .settings: return access.status() != .authorized
        default: return false
        }
    }
    private weak var canvas: SnowfieldCanvas?
    private let access: AirCameraAccess
    private let preferences: UserDefaults
    private static let guideSeenKey = "SnowfieldWelcomeCompleted"
    private static let eraseHintSeenKey = "SnowfieldEraseTutorialCompleted"
    private var capture: AirVideoSource?
    private var gesture = AirGesture()
    private var plane = AirWritingPlane()
    private var compactReach = UserDefaults.standard.bool(forKey: "AirDrawingCompactReach")
    private var inputHint: String {
        guard gesture.tuning.usesWritingPlane else { return "" }
        switch plane.state {
        case .unset: return airText("Choose Set writing plane to place your canvas.","点击「设定书写面」，选择舒服的书写距离。")
        case .calibrating: return airText("Point at the desired distance and hold still for half a second.","在想书写的距离伸出食指，停稳半秒。")
        case .stepBack: return airText("Plane set. Pull your hand back once, then approach to write.","画布已定位。先向后收手一次，再靠近画布书写。")
        case .tooFar: return airText("Behind the plane · move closer to write","画布后方 · 向屏幕靠近可落笔")
        case .tooNear: return airText("Past the plane · draw back slightly","已越过画布 · 稍微收回手")
        case .uncertain: return airText("Show your pointing hand at the angle used to set the plane.","请保持设定时的手形，让食指和指根清晰可见。")
        case .contact: return gesture.writing || gesture.state == .erasing ? "" : airText("At the writing plane","已到书写面")
        }
    }
    let backdrop = AirCameraBackdrop(frame: .zero)
    private var layers = AirLayers()
    private var spaceStart: Double?
    private var generation = 0
    private var watchdog: Timer?
    private var lastFrameTime = 0.0
    private var lastFreshFrameTime = 0.0
    private var lastHandTime = 0.0
    private var handInFrame = false
    private var awaitingActivation = false
    private var isInteractive = false
    private let cameraControl = FrostedCapsule()
    private let cameraButton = NSButton()
    private let card = NSView()
    private let eraseHint = EraseHintView()
    private let gestureInfoGlass = FrostedCapsule(blendingMode: .withinWindow)
    private let gestureInfoButton = GestureInfoButton(frame: .zero)
    private let gestureHelp = NSView()
    private let gestureHelpPinchArt = NSImageView()
    private let gestureHelpEraseArt = NSImageView()
    private var hoveringGestureInfo = false
    private let title = NSTextField(wrappingLabelWithString: "")
    private let message = NSTextField(wrappingLabelWithString: "")
    private let primary = NSButton()
    private let secondary = NSButton()
    private let buttons = NSStackView()
    private var illustrationWidth: NSLayoutConstraint?
    private let tip = AirCursor(frame: CGRect(x: 0, y: 0, width: 26, height: 26))
    private var mouseHasPriority = false
    private var hidSystemCursor = false
    private let hint = NSTextField(labelWithString: "")
    private var guide: String {
        let instruction: String
        switch gesture.tuning.scheme {
        case .openPalm:
            instruction = airText("Point with your index to start and open your palm to lift.",
                                  "单独伸出食指起笔，张开手掌抬笔。")
        case .bend:
            instruction = airText("Extend your index to write and bend it to lift.",
                                  "伸直食指书写，弯曲食指移笔。")
        case .pinch:
            instruction = airText("Pinch to write. Let go to lift your pen.",
                                  "捏合落笔，松开抬笔。")
        case .space:
            instruction = airText("Aim with your index. Hold Space in Snowfield to write and release it to lift.",
                                  "用食指定位，在雪原中按住空格书写，松开移笔。")
        }
        var steps = [instruction]
        if gesture.tuning.usesWritingPlane {
            steps.insert(airText("Set the writing plane at a comfortable distance.", "先在舒适距离设定书写面。"), at: 0)
        }
        steps.append(airText("You can still draw with your mouse. Camera video stays on this Mac.",
                             "也可以随时用鼠标画。摄像头画面仅在本机处理。"))
        return steps.joined(separator: "\n\n")
    }
#if DEBUG
    private var debug: AirDebugView?
    private let guides = AirGuides()
    private let allowDebug: Bool
#endif

    init(canvas: SnowfieldCanvas, top: CGFloat, devMode: Bool, access: AirCameraAccess = AirCameraAccess(),
         preferences: UserDefaults = .standard) {
        self.access = access
        self.preferences = preferences
        self.canvas = canvas
#if DEBUG
        allowDebug = devMode
        if devMode { gesture.tuning = AirPresetStore().current }
#endif
        super.init(frame: canvas.bounds)
        autoresizingMask = [.width,.height]
        configureCameraControl(top: top)
#if DEBUG
        if allowDebug {
            guides.frame = bounds
            guides.autoresizingMask = [.width,.height]
            guides.isHidden = true
            addSubview(guides, positioned: .below, relativeTo: cameraControl)
        }
#endif
        addSubview(tip, positioned: .below, relativeTo: cameraControl)
        tip.isHidden = true
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hint)
        NSLayoutConstraint.activate([
            hint.centerXAnchor.constraint(equalTo: centerXAnchor),
            hint.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -24),
            hint.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -48)
        ])
        configureCard()
        configureGestureHelp()
        configureEraseHint()
    }

    private func configureCameraControl(top: CGFloat) {
        cameraControl.translatesAutoresizingMaskIntoConstraints = false
        cameraButton.translatesAutoresizingMaskIntoConstraints = false
        cameraButton.isBordered = false
        cameraButton.target = self
        cameraButton.isEnabled = false
        cameraButton.action = #selector(showCameraControls)
        cameraButton.contentTintColor = NSColor(srgbRed: 0.23, green: 0.32, blue: 0.41, alpha: 1)
        addSubview(cameraControl)
        cameraControl.addSubview(cameraButton)
        let fallback = cameraControl.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24)
        fallback.priority = .defaultLow
        NSLayoutConstraint.activate([
            cameraControl.topAnchor.constraint(equalTo: topAnchor, constant: top),
            cameraControl.widthAnchor.constraint(equalToConstant: 36),
            cameraControl.heightAnchor.constraint(equalTo: cameraControl.widthAnchor),
            fallback,
            cameraButton.leadingAnchor.constraint(equalTo: cameraControl.leadingAnchor),
            cameraButton.trailingAnchor.constraint(equalTo: cameraControl.trailingAnchor),
            cameraButton.topAnchor.constraint(equalTo: cameraControl.topAnchor),
            cameraButton.bottomAnchor.constraint(equalTo: cameraControl.bottomAnchor)
        ])
        updateCameraButton()
    }

    func placeCameraControl(before view: NSView) {
        cameraControl.trailingAnchor.constraint(equalTo: view.leadingAnchor, constant: -8).isActive = true
    }

    private func updateCameraButton() {
        let live = phase == .capturing
        let label = live ? airText("Camera options", "摄像头选项") : airText("Air Drawing", "空中书写")
        cameraButton.image = NSImage(systemSymbolName: live ? "video.fill" : "video", accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        cameraButton.setAccessibilityLabel(label)
        cameraButton.toolTip = label
    }

    private func styleCard(_ view: NSView, radius: CGFloat) {
        view.appearance = NSAppearance(named: .darkAqua)
        view.wantsLayer = true
        let glass = FrostedCapsule(cornerRadius: radius, blendingMode: .withinWindow)
        let frost = GlassEdgeFrost(shape: .card(radius: radius))
        for material in [glass, frost] as [NSView] {
            material.frame = view.bounds
            material.autoresizingMask = [.width, .height]
            view.addSubview(material)
        }
    }

    private func illustration(named name: String, extension fileExtension: String) -> NSImage? {
        if let url = Bundle.main.url(forResource: name, withExtension: fileExtension) {
            return NSImage(contentsOf: url)
        }
        // Packaged builds install these illustrations directly in the app's Resources.
        // Bundle.module traps when the standalone SwiftPM resource bundle is absent.
        guard Bundle.main.bundleURL.pathExtension != "app" else { return nil }
        return Bundle.module.url(forResource: name, withExtension: fileExtension, subdirectory: "Branding")
            .flatMap { NSImage(contentsOf: $0) }
    }

    private func configureCard() {
        styleCard(card, radius: 22)
        let illustration = NSImageView()
        illustration.image = self.illustration(named: "AirDrawingGuide", extension: "png")
        illustration.imageScaling = .scaleProportionallyUpOrDown
        illustration.setAccessibilityLabel(airText("Hand making a pinch gesture", "捏合手势插画"))
        title.font = .systemFont(ofSize: 23, weight: .semibold)
        title.textColor = .white
        message.font = .systemFont(ofSize: 14)
        message.textColor = .white.withAlphaComponent(0.88)
        message.allowsDefaultTighteningForTruncation = false
        for button in [primary, secondary] {
            button.target = self
            button.bezelStyle = .rounded
            buttons.addArrangedSubview(button)
        }
        primary.bezelColor = NSColor(srgbRed: 0.19, green: 0.37, blue: 0.51, alpha: 1)
        buttons.spacing = 8
        let body = NSStackView(views: [title, message, buttons])
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 8
        body.setCustomSpacing(16, after: message)
        addSubview(card)
        card.addSubview(illustration)
        card.addSubview(body)
        for view in [card, illustration, body] { view.translatesAutoresizingMaskIntoConstraints = false }
        let width = card.widthAnchor.constraint(equalToConstant: 610)
        width.priority = .defaultHigh
        let illustrationWidth = illustration.widthAnchor.constraint(equalToConstant: 160)
        self.illustrationWidth = illustrationWidth
        NSLayoutConstraint.activate([
            width,
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 18),
            card.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18),
            card.heightAnchor.constraint(greaterThanOrEqualTo: illustration.heightAnchor, constant: 44),
            illustrationWidth,
            illustration.heightAnchor.constraint(equalTo: illustration.widthAnchor),
            illustration.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 22),
            illustration.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            body.leadingAnchor.constraint(equalTo: illustration.trailingAnchor, constant: 14),
            body.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -22),
            body.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            body.topAnchor.constraint(greaterThanOrEqualTo: card.topAnchor, constant: 22),
            body.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -22),
            title.widthAnchor.constraint(equalTo: body.widthAnchor),
            message.widthAnchor.constraint(equalTo: body.widthAnchor)
        ])
        card.isHidden = true
    }

    private func configureEraseHint() {
        styleCard(eraseHint, radius: 16)
        eraseHint.onCompleted = { [weak self] in
            self?.preferences.set(true, forKey: Self.eraseHintSeenKey)
        }
        let art = eraseHint.illustration
        configureEraseArt(art)
        let row = gestureRow(art: art, text: airText("Open palm, sweep!", "张开手，扫一把！"))
        eraseHint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(eraseHint, positioned: .below, relativeTo: card)
        eraseHint.addSubview(row)
        NSLayoutConstraint.activate([
            eraseHint.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            eraseHint.bottomAnchor.constraint(equalTo: gestureInfoGlass.topAnchor, constant: -10),
            row.leadingAnchor.constraint(equalTo: eraseHint.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: eraseHint.trailingAnchor, constant: -16),
            row.topAnchor.constraint(equalTo: eraseHint.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: eraseHint.bottomAnchor, constant: -6)
        ])
        eraseHint.isHidden = true
    }

    private func configureEraseArt(_ art: NSImageView) {
        art.image = illustration(named: "AirEraseGuide", extension: "gif")
            ?? illustration(named: "AirEraseGuide", extension: "png")
        art.setAccessibilityLabel(airText("An open palm sweeping a snow line away", "手掌扫去雪痕"))
    }

    private func gestureRow(art: NSImageView, text: String) -> NSStackView {
        art.imageScaling = .scaleProportionallyUpOrDown
        art.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            art.widthAnchor.constraint(equalToConstant: 88),
            art.heightAnchor.constraint(equalToConstant: 50)
        ])
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textColor = .white
        let row = NSStackView(views: [art, label])
        row.spacing = 8
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    private func configureGestureHelp() {
        let label = airText("Air drawing gestures", "空中书写手势")
        let icon = NSImage(systemSymbolName: "info", accessibilityDescription: label)
        gestureInfoButton.image = icon?.withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
        gestureInfoButton.isBordered = false
        gestureInfoButton.contentTintColor = .labelColor
        gestureInfoButton.setAccessibilityLabel(label)
        gestureInfoButton.target = self
        gestureInfoButton.action = #selector(toggleGestureHelp)
        gestureInfoButton.onHoverChanged = { [weak self] hovered in
            guard let self else { return }
            self.hoveringGestureInfo = hovered
            self.setGestureHelpVisible(hovered)
        }

        styleCard(gestureHelp, radius: 16)
        gestureHelpPinchArt.image = illustration(named: "AirDrawingGuide", extension: "gif")
            ?? illustration(named: "AirDrawingGuide", extension: "png")
        gestureHelpPinchArt.setAccessibilityLabel(airText("Hand making a pinch gesture", "捏合手势插画"))
        configureEraseArt(gestureHelpEraseArt)
        let drawRow = gestureRow(art: gestureHelpPinchArt, text: airText("Pinch to write, let go to lift!", "捏一下就写，松开就抬笔！"))
        let eraseRow = gestureRow(art: gestureHelpEraseArt, text: airText("Open palm, sweep to erase!", "张开手，扫一把！"))
        let rows = NSStackView(views: [drawRow, eraseRow])
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 4

        for view in [gestureInfoGlass, gestureInfoButton, gestureHelp, rows] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        addSubview(gestureInfoGlass, positioned: .below, relativeTo: card)
        addSubview(gestureHelp, positioned: .below, relativeTo: card)
        gestureInfoGlass.addSubview(gestureInfoButton)
        gestureHelp.addSubview(rows)
        NSLayoutConstraint.activate([
            gestureInfoGlass.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            gestureInfoGlass.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -24),
            gestureInfoGlass.widthAnchor.constraint(equalToConstant: 34),
            gestureInfoGlass.heightAnchor.constraint(equalTo: gestureInfoGlass.widthAnchor),
            gestureInfoButton.leadingAnchor.constraint(equalTo: gestureInfoGlass.leadingAnchor),
            gestureInfoButton.trailingAnchor.constraint(equalTo: gestureInfoGlass.trailingAnchor),
            gestureInfoButton.topAnchor.constraint(equalTo: gestureInfoGlass.topAnchor),
            gestureInfoButton.bottomAnchor.constraint(equalTo: gestureInfoGlass.bottomAnchor),
            gestureHelp.trailingAnchor.constraint(equalTo: gestureInfoGlass.trailingAnchor),
            gestureHelp.bottomAnchor.constraint(equalTo: gestureInfoGlass.topAnchor, constant: -10),
            rows.leadingAnchor.constraint(equalTo: gestureHelp.leadingAnchor, constant: 10),
            rows.trailingAnchor.constraint(equalTo: gestureHelp.trailingAnchor, constant: -16),
            rows.topAnchor.constraint(equalTo: gestureHelp.topAnchor, constant: 8),
            rows.bottomAnchor.constraint(equalTo: gestureHelp.bottomAnchor, constant: -8)
        ])
        gestureHelp.isHidden = true
        gestureInfoGlass.isHidden = true
    }

    @objc private func toggleGestureHelp() {
        setGestureHelpVisible(hoveringGestureInfo || gestureHelp.isHidden)
    }

    private func setGestureHelpVisible(_ visible: Bool) {
        guard visible, isInteractive else {
            gestureHelp.isHidden = true
            gestureHelpPinchArt.animates = false
            gestureHelpEraseArt.animates = false
            return
        }
        eraseHint.dismiss()
        revealCard(gestureHelp, duration: 0.18)
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        gestureHelpPinchArt.animates = animate
        gestureHelpEraseArt.animates = animate
    }

    private func showEraseHint() {
        guard gesture.tuning.scheme != .space, gestureHelp.isHidden,
              !preferences.bool(forKey: Self.eraseHintSeenKey) else { return }
        eraseHint.reveal()
    }

    private func revealCard(_ view: NSView, duration: TimeInterval) {
        guard view.isHidden else { return }
        view.isHidden = false
        let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        view.alphaValue = reducedMotion ? 1 : 0
        guard !reducedMotion else { return }
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [0.90, 1.025, 1.0]
        scale.keyTimes = [0, 0.74, 1]
        scale.duration = duration
        scale.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        view.layer?.add(scale, forKey: "cardPop")
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration * 0.75
            view.animator().alphaValue = 1
        }
    }

    override func layout() {
        let narrow = bounds.width < 535
        illustrationWidth?.constant = narrow ? 96 : 160
        buttons.orientation = narrow ? .vertical : .horizontal
        buttons.alignment = narrow ? .leading : .centerY
        super.layout()
    }

    required init?(coder: NSCoder) { nil }
    deinit {
        watchdog?.invalidate()
        capture?.stop()
        if hidSystemCursor { NSCursor.setHiddenUntilMouseMoves(false) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self || hit === hint || hit === gestureHelp || hit?.isDescendant(of: gestureHelp) == true
            ? nil : hit
    }

    func setInteractive(_ enabled: Bool) {
        guard enabled != isInteractive else { return }
        isInteractive = enabled
        cameraButton.isEnabled = enabled
        gestureInfoGlass.isHidden = !enabled
        if enabled {
            if !preferences.bool(forKey: Self.guideSeenKey) {
                guideCard()
            } else if access.status() == .authorized {
                authorize()
            }
        } else {
            hoveringGestureInfo = false
            setGestureHelpVisible(false)
            stop()
        }
    }

    @objc private func showCameraControls() {
        guard isInteractive else { return }
        switch phase {
        case .idle, .guide:
            if access.status() == .authorized {
                authorize()
            } else if preferences.bool(forKey: Self.guideSeenKey) {
                if access.status() == .notDetermined { authorize() }
                else { denied() }
            } else {
                guideCard()
            }
        case .authorizing, .settings: break
        case .capturing:
            let menu = NSMenu()
            func item(_ title: String, _ action: Selector) -> NSMenuItem {
                let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
                item.target = self
                return item
            }
            _ = item(airText("Stop camera", "关闭摄像头"), #selector(stop))
            if gesture.tuning.scheme == .pinch && gesture.tuning.fullFrame {
                item(airText("Compact reach","小范围书写"), #selector(changeReach)).state = compactReach ? .on : .off
            }
            if gesture.tuning.usesWritingPlane {
                _ = item(airText("Set writing plane","设定书写面"), #selector(placePlane))
            }
#if DEBUG
            if allowDebug { _ = item("Air Drawing Lab", #selector(toggleDebug)) }
#endif
            menu.popUp(positioning: nil, at: CGPoint(x: 0, y: cameraButton.bounds.minY), in: cameraButton)
        }
    }

    private func present(_ heading: String, _ text: String, _ buttonTitle: String, _ action: Selector,
                         cancel: Bool = false) {
        hint.stringValue = ""
        title.stringValue = heading
        message.stringValue = text
        primary.title = buttonTitle
        primary.action = action
        secondary.isHidden = !cancel
        secondary.title = airText("Continue with mouse","先用鼠标")
        secondary.action = #selector(continueWithMouse)
        revealCard(card, duration: 0.34)
    }

    private func guideCard() {
        phase = .guide
        let cameraTitle: String
        switch access.status() {
        case .authorized: cameraTitle = airText("Start air drawing", "开始空中书写")
        case .denied, .restricted: cameraTitle = airText("Set up camera", "设置摄像头")
        default: cameraTitle = airText("Enable camera", "启用摄像头")
        }
        present(airText("Draw in the snow","在雪地上写字"), guide,
                cameraTitle, #selector(authorize), cancel: true)
    }

    @objc private func continueWithMouse() {
        preferences.set(true, forKey: Self.guideSeenKey)
        stop()
    }

    @objc private func closeCard() { card.isHidden = true }

    @objc private func authorize() {
        guard isInteractive, phase == .guide || phase == .idle else { return }
        phase = .authorizing
        closeCard()
        hint.stringValue = airText("Checking camera access…","正在检查摄像头权限…")
        let token = generation
        switch access.status() {
        case .authorized: cameraAuthorized()
        case .notDetermined:
            access.request { [weak self] allowed in
                DispatchQueue.main.async {
                    guard let self, self.generation == token else { return }
                    if allowed { self.cameraAuthorized() } else { self.denied() }
                }
            }
        default: denied()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged),
                name: NSWindow.didChangeOcclusionStateNotification, object: window)
        } else { stop() }
    }

    @objc private func visibilityChanged() {
        if window?.occlusionState.contains(.visible) == true {
            if NSApp.isActive { becameActive() }
        } else if phase == .capturing { stop() }
    }

    func becameActive() {
        if phase == .settings {
            if access.status() == .authorized {
                phase = .authorizing
                cameraAuthorized()
            } else { denied() }
        } else if awaitingActivation {
            startIfVisible()
        }
    }

    private func cameraAuthorized() {
        preferences.set(true, forKey: Self.guideSeenKey)
        startIfVisible()
    }

    private func startIfVisible() {
        guard phase == .authorizing, isInteractive, access.canStart(window) else {
            awaitingActivation = phase == .authorizing
            return
        }
        awaitingActivation = false
        phase = .capturing
        updateCameraButton()
        let token = generation
        let camera = access.create( { [weak self] frame in
            guard let self, self.generation == token else { return }
            self.consume(frame)
        }, { [weak self] in
            guard let self, self.generation == token else { return }
            self.cameraFailure()
        })
        capture = camera
        canvas?.configureStroke(gesture.tuning)
        camera.showPreview(layers.camera)
        lastFrameTime = ProcessInfo.processInfo.systemUptime
        lastFreshFrameTime = lastFrameTime
        lastHandTime = lastFrameTime
        handInFrame = false
        mouseHasPriority = false
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in self?.checkCapture() }
        hint.stringValue = airText("Looking for your hand…", "正在定位手指…")
        camera.start()
    }

    @objc func placePlane() {
        guard phase == .capturing && gesture.tuning.usesWritingPlane else { return }
        breakStroke()
        plane.begin()
        hint.stringValue = inputHint
    }

    @objc private func changeReach() {
        breakStroke()
        compactReach.toggle()
        UserDefaults.standard.set(compactReach, forKey: "AirDrawingCompactReach")
    }

    private func cameraFailure() {
        if access.status() == .authorized { unavailable() } else { denied() }
    }

    private func checkCapture() {
        guard phase == .capturing else { return }
        guard window?.isVisible == true, window?.occlusionState.contains(.visible) == true, NSApp.isActive else {
            stop()
            return
        }
        guard access.status() == .authorized else { denied(); return }
        let now = ProcessInfo.processInfo.systemUptime
        if now-lastFrameTime > 4 { unavailable(); return }
        if now-lastFrameTime > gesture.tuning.maxGap { breakStroke() }
        if now-lastHandTime > 1.4, card.isHidden {
            if now-lastFrameTime > gesture.tuning.maxGap {
                hint.stringValue = airText("Waiting for a fresh camera frame…","正在等待新的摄像头画面…")
            } else if !handInFrame {
                hint.stringValue = airText("Move one hand into view.","将一只手移入镜头范围。")
            } else if gesture.outsideWritingArea {
                hint.stringValue = airText("Move your fingertip into the writing area.","将指尖移入书写区域。")
            } else {
                hint.stringValue = airText("Keep the writing hand’s fingertip and knuckles visible.",
                                           "请让书写手的食指尖和指根清晰可见。")
            }
        }
    }

    @objc func stop() {
        generation &+= 1
        watchdog?.invalidate()
        watchdog = nil
        capture?.stop()
        capture = nil
        eraseHint.dismiss()
        plane = AirWritingPlane()
        awaitingActivation = false
        breakStroke()
        let tuning = gesture.tuning
        gesture = AirGesture()
        gesture.tuning = tuning
#if DEBUG
        canvas?.pendingCaptureTime = nil
#endif
        canvas?.configureStroke(AirTuning())
        canvas?.alphaValue = 1
        backdrop.clear()
        phase = .idle
        updateCameraButton()
        closeCard()
        hint.stringValue = ""
#if DEBUG
        guides.isHidden = true
        debug?.removeFromSuperview()
        debug = nil
#endif
    }

    func breakStroke() {
        spaceStart = nil
        if gesture.strokeOpen { canvas?.receive(.ended(nil), from: .air) }
#if DEBUG
        guides.reset()
#endif
        gesture.lose()
        plane.interrupt()
        hideAirCursor()
    }

    func mouseDidTakeOver() {
        mouseHasPriority = true
        hideAirCursor()
    }

    private func hideAirCursor() {
        tip.isHidden = true
        tip.isWriting = false
        if hidSystemCursor {
            NSCursor.setHiddenUntilMouseMoves(false)
            hidSystemCursor = false
        }
    }

    private func denied() {
        stop()
        present(airText("Camera access is off","摄像头权限未开启"),
                airText("You can still draw with your mouse. To use your hand, allow SnowWord to use the camera in System Settings.",
                        "你仍然可以用鼠标画。要用手书写，请在系统设置中允许 SnowWord 使用摄像头。"),
                airText("System Settings","前往系统设置"), #selector(settings), cancel: true)
    }

    @objc private func settings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            phase = .settings
            closeCard()
            if !NSWorkspace.shared.open(url) { denied() }
        }
    }

    private func unavailable() {
        stop()
        present(airText("Camera unavailable","摄像头暂不可用"),
                airText("You can keep drawing with your mouse.","你可以继续用鼠标画。"),
                airText("Continue","继续"), #selector(closeCard))
    }

    private func consume(_ frame: AirFrame) {
        guard phase == .capturing, let canvas else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let mapper = AirMapper(camera: frame.size, canvas: canvas.bounds.size, tuning: gesture.tuning,
                               compactReach: compactReach)
        let projection = AirProjection(camera: frame.size, canvas: canvas.bounds.size, mapper: mapper, aligned: layers.aligned)
        if layers.camera, let image = frame.preview {
            backdrop.display(image, projection: projection)
            canvas.alphaValue = 1-layers.opacity
        }
        lastFrameTime = now
        handInFrame = !frame.hands.isEmpty
        let strokeWasOpen = gesture.strokeOpen
        if now-frame.time >= gesture.tuning.maxGap {
            if strokeWasOpen, gesture.tuning.scheme == .pinch {
                gesture.pauseForDelayedFrame(elapsed: now - lastFreshFrameTime)
                if !gesture.strokeOpen { canvas.receive(.ended(nil), from: .air) }
            } else {
                breakStroke()
            }
        } else {
            lastFreshFrameTime = now
            let sampleTime = frame.samplePTS ?? frame.time
            let tuning = gesture.tuning
            gesture.update(frame.hands,time: sampleTime,camera: frame.size,mapper: mapper,
                           spaceHeld: spaceStart.map { frame.time >= $0 } == true) { hand, pose in
                plane.evaluate(hand, pose: pose, camera: frame.size,time: sampleTime,tuning: tuning)
            }
            if gesture.position == nil { plane.interrupt() }
            if strokeWasOpen && !gesture.strokeOpen { canvas.receive(.ended(nil), from: .air) }
            if gesture.state == .trackingLost { spaceStart = nil }
            if gesture.position != nil {
                lastHandTime = now
                let nextHint = inputHint
                if hint.stringValue != nextHint { hint.stringValue = nextHint }
            }
            if !gesture.samples.isEmpty {
                if gesture.begins {
                    showEraseHint()
                    // Only a new stroke can take over after the mouse moves.
                    if NSEvent.pressedMouseButtons == 0 { mouseHasPriority = false }
                }
                for (index,p) in gesture.samples.enumerated() {
                    canvas.receive(gesture.begins && index == 0 ? .began(p) : .moved(p), from: .air, captured: frame.captureHostTime)
                }
            } else if gesture.state == .erasing, let previousPosition = gesture.eraseFrom, let p = gesture.position,
                      let footprint = gesture.eraserFootprint {
                canvas.erase(from: previousPosition,to: p,footprint: footprint,captured: frame.captureHostTime)
            }
        }
        showTip(gesture.position, writing: gesture.writing)
#if DEBUG
        if let debug {
            guides.update(frame: frame, gesture: gesture, mapper: mapper, projection: projection)
            debug.update(frame: frame, gesture: gesture, canvas: canvas, received: now, plane: plane)
        }
#endif
    }

    private func showTip(_ point: CGPoint?, writing: Bool) {
        guard let p = point else {
            hideAirCursor()
            return
        }
        guard !mouseHasPriority, NSEvent.pressedMouseButtons == 0 else { return }
        if !hidSystemCursor, window?.isKeyWindow == true {
            NSCursor.setHiddenUntilMouseMoves(true)
            hidSystemCursor = true
        }
        tip.isWriting = writing
        tip.setFrameOrigin(CGPoint(x: p.x*bounds.width-tip.frame.width/2,
                                   y: (1-p.y)*bounds.height-tip.frame.height/2))
        tip.isHidden = false
    }

#if DEBUG
    func releaseSpace() {
        if spaceStart != nil { breakStroke() }
    }

    func handleSpace(_ event: NSEvent) -> Bool {
        guard phase == .capturing, gesture.tuning.scheme == .space, event.keyCode == 49,
              event.type == .keyDown || event.type == .keyUp else { return false }
        if event.type == .keyUp {
            if spaceStart != nil { breakStroke(); return true }
            return false
        }
        guard event.modifierFlags.intersection([.control,.command,.option]).isEmpty,
              !(window?.firstResponder is NSText), window?.isKeyWindow == true else { return false }
        if !event.isARepeat { spaceStart = event.timestamp }
        return true
    }

    @objc func toggleDebug() {
        guard allowDebug, isInteractive else { return }
        if let debug {
            debug.removeFromSuperview()
            self.debug = nil
            guides.isHidden = true
            guides.reset()
            return
        }
        let height = min(550, max(210,bounds.height-110))
        let view = AirDebugView(frame: CGRect(x: max(0,bounds.width-370),y: max(4,bounds.height-height-82),
                                               width: min(350,bounds.width),height: height),
                                tuning: gesture.tuning,layers: layers,
                                changed: { [weak self] tuning in
            guard let self else { return }
            self.breakStroke()
            self.gesture.tuning = tuning
            if self.phase == .capturing { self.hint.stringValue = self.inputHint }
            if self.phase == .guide { self.guideCard() }
            if self.phase == .capturing { self.canvas?.configureStroke(tuning) }
        }, visibility: { [weak self] options in
            guard let self else { return }
            let cameraChanged = self.layers.camera != options.camera
            self.layers = options
            self.guides.options = options
            self.guides.reset()
            if cameraChanged { self.capture?.showPreview(options.camera) }
            if !options.camera { self.backdrop.clear(); self.canvas?.alphaValue = 1 }
        }, close: { [weak self] in self?.toggleDebug() })
        addSubview(view)
        debug = view
        guides.isHidden = false
        guides.options = layers
    }
#endif
}
