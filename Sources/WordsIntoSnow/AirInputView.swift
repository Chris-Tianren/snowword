import AppKit
import AVFoundation

private func airText(_ english: String, _ chinese: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("zh") == true ? chinese : english
}

private final class TipShadow: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let ink = NSColor(srgbRed: 0.23, green: 0.35, blue: 0.48, alpha: 0.34)
        NSGradient(colors: [ink, ink.withAlphaComponent(0)])?.draw(in: bounds, relativeCenterPosition: .zero)
    }
}

final class AirInputView: NSView {
    private enum Phase { case mouse, guide, authorizing, capturing }
    private var phase = Phase.mouse
    var awaitingPermission: Bool { phase == .authorizing }
    private weak var canvas: SnowfieldCanvas?
    private let access: AirCameraAccess
    private var capture: AirVideoSource?
    private var gesture = AirGesture()
    private var generation = 0
    private var watchdog: Timer?
    private var lastFrameTime = 0.0
    private var lastHandTime = 0.0
    private var awaitingActivation = false
    private var isInteractive = false
    private let picker = NSSegmentedControl(labels: [airText("Mouse Drawing","鼠标书写"), airText("Air Drawing","空中书写")],
                                             trackingMode: .selectOne, target: nil, action: nil)
    private let help = NSButton(title: "?", target: nil, action: nil)
    private let card = NSVisualEffectView()
    private let message = NSTextField(wrappingLabelWithString: "")
    private let primary = NSButton()
    private let secondary = NSButton()
    private let tip = TipShadow(frame: CGRect(x: 0,y: 0,width: 26,height: 26))
    private let hint = NSTextField(labelWithString: "")
    private let guide = airText("Hold one hand in front of the camera. Extend only your index finger to write. Relax it to lift. Sweep the little-finger side of a closed fist to smooth snow. Choose Mouse Drawing to stop the camera. Video is processed live on this Mac and is never saved or uploaded.",
                                "将一只手放在摄像头前。单独伸出食指书写，收回食指即可移笔。握拳，用小指侧来回扫动抚平雪地。选「鼠标书写」即可关闭摄像头。画面仅在本机实时识别，不保存、不上传。")
#if DEBUG
    private var debug: AirDebugView?
    private let allowDebug: Bool
#endif

    init(canvas: SnowfieldCanvas, top: CGFloat, devMode: Bool, access: AirCameraAccess = AirCameraAccess()) {
        self.access = access
        self.canvas = canvas
#if DEBUG
        allowDebug = devMode
#endif
        super.init(frame: canvas.bounds)
        autoresizingMask = [.width,.height]
        picker.target = self
        picker.action = #selector(selectInput)
        picker.selectedSegment = 0
        picker.setAccessibilityLabel(airText("Drawing input","书写方式"))
        help.bezelStyle = .helpButton
        help.title = ""
        help.target = self
        help.action = #selector(showHelp)
        help.setAccessibilityLabel(airText("Air Drawing guide","空中书写指南"))
        let controls = NSStackView(views: [picker,help])
        controls.spacing = 8
        let glass = FrostedCapsule()
        addSubview(glass)
        glass.addSubview(controls)
        card.material = .popover
        card.blendingMode = .withinWindow
        card.state = .active
        card.wantsLayer = true
        card.layer?.cornerRadius = 15
        card.layer?.masksToBounds = true
        let buttons = NSStackView(views: [primary,secondary])
        for button in [primary,secondary] { button.target = self; button.bezelStyle = .rounded }
        let body = NSStackView(views: [message,buttons])
        body.orientation = .vertical
        body.spacing = 10
        body.alignment = .leading
        card.addSubview(body)
        addSubview(card)
        addSubview(hint)
        addSubview(tip, positioned: .below, relativeTo: glass)
        tip.alphaValue = 0
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 12)
        for view in [glass,controls,card,body,hint] { view.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor,constant: top),
            glass.centerXAnchor.constraint(equalTo: centerXAnchor),
            glass.heightAnchor.constraint(equalToConstant: 36),
            controls.centerYAnchor.constraint(equalTo: glass.centerYAnchor),
            controls.leadingAnchor.constraint(equalTo: glass.leadingAnchor,constant: 12),
            controls.trailingAnchor.constraint(equalTo: glass.trailingAnchor,constant: -12),
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.topAnchor.constraint(equalTo: glass.bottomAnchor,constant: 10),
            card.widthAnchor.constraint(equalToConstant: 360),
            body.topAnchor.constraint(equalTo: card.topAnchor,constant: 14),
            body.bottomAnchor.constraint(equalTo: card.bottomAnchor,constant: -14),
            body.leadingAnchor.constraint(equalTo: card.leadingAnchor,constant: 16),
            body.trailingAnchor.constraint(equalTo: card.trailingAnchor,constant: -16),
            message.widthAnchor.constraint(equalTo: body.widthAnchor),
            hint.centerXAnchor.constraint(equalTo: centerXAnchor),
            hint.topAnchor.constraint(equalTo: glass.bottomAnchor,constant: 8)
        ])
        card.isHidden = true
    }

    required init?(coder: NSCoder) { nil }
    deinit {
        watchdog?.invalidate()
        capture?.stop()
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self || hit === hint ? nil : hit
    }

    func setInteractive(_ enabled: Bool) {
        isInteractive = enabled
        picker.isEnabled = enabled
        help.isEnabled = enabled
        if !enabled { stop() }
    }

    @objc private func selectInput() {
        guard isInteractive else { return }
        if picker.selectedSegment == 0 { stop(); return }
        if phase != .mouse { return }
        canvas?.mouseDrawing = false
        if !UserDefaults.standard.bool(forKey: "AirDrawingGuideSeen") ||
            access.status() == .notDetermined {
            phase = .guide
            guideCard()
        } else { authorize() }
    }

    private func present(_ text: String, _ title: String, _ action: Selector, cancel: Bool = false) {
        hint.stringValue = ""
        message.stringValue = text
        primary.title = title
        primary.action = action
        secondary.isHidden = !cancel
        secondary.title = airText("Use mouse","使用鼠标")
        secondary.action = #selector(stop)
        card.isHidden = false
    }

    @objc private func showHelp() {
        if phase == .guide { guideCard(); return }
        present(guide, airText("Got it","知道了"), #selector(closeCard))
    }

    private func guideCard() {
        present(guide, airText("Enable camera","启用摄像头"), #selector(authorize), cancel: true)
    }

    @objc private func closeCard() { card.isHidden = true }

    @objc private func authorize() {
        guard isInteractive, phase == .guide || phase == .mouse else { return }
        phase = .authorizing
        UserDefaults.standard.set(true, forKey: "AirDrawingGuideSeen")
        closeCard()
        hint.stringValue = airText("Checking camera access…","正在检查摄像头权限…")
        let token = generation
        switch access.status() {
        case .authorized: startIfVisible()
        case .notDetermined:
            access.request { [weak self] allowed in
                DispatchQueue.main.async {
                    guard let self, self.generation == token else { return }
                    if allowed { self.startIfVisible() } else { self.denied() }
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
        if window?.occlusionState.contains(.visible) == true { becameActive() }
        else if phase == .capturing { stop() }
    }

    func becameActive() {
        if awaitingActivation { startIfVisible() }
    }

    private func startIfVisible() {
        guard phase == .authorizing, isInteractive, access.canStart(window) else {
            awaitingActivation = phase == .authorizing
            return
        }
        awaitingActivation = false
        phase = .capturing
        let token = generation
        let camera = access.create( { [weak self] frame in
            guard let self, self.generation == token else { return }
            self.consume(frame)
        }, { [weak self] in
            guard let self, self.generation == token else { return }
            self.cameraFailure()
        })
        capture = camera
        lastFrameTime = ProcessInfo.processInfo.systemUptime
        lastHandTime = lastFrameTime
        hint.stringValue = airText("Finding your hand…","正在寻找手部…")
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in self?.checkCapture() }
        camera.start()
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
            hint.stringValue = airText("Move one hand into view and keep the fingers visible.","将一只手移入镜头范围，让手指清晰可见。")
        }
    }

    @objc func stop() {
        generation &+= 1
        watchdog?.invalidate()
        watchdog = nil
        capture?.stop()
        capture = nil
        awaitingActivation = false
        breakStroke()
        gesture = AirGesture()
        phase = .mouse
        picker.selectedSegment = 0
        canvas?.mouseDrawing = true
        closeCard()
        hint.stringValue = ""
#if DEBUG
        debug?.removeFromSuperview()
        debug = nil
#endif
    }

    func breakStroke() {
        if gesture.state == .drawing { canvas?.receive(.ended(nil)) }
        gesture.lose()
        showTip(nil, opacity: 0)
    }

    private func denied() {
        stop()
        present(airText("Camera access is off. Mouse Drawing is ready. You can allow access in Privacy & Security → Camera.",
                        "摄像头权限未开启，已恢复鼠标书写。可在「隐私与安全性 → 摄像头」中授权。"),
                airText("System Settings","前往系统设置"), #selector(settings), cancel: true)
    }

    @objc private func settings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }

    private func unavailable() {
        stop()
        present(airText("Camera unavailable or interrupted. Mouse Drawing is ready.","摄像头不可用或采集中断。已恢复鼠标书写。"),
                airText("Continue","继续"), #selector(closeCard))
    }

    private func consume(_ frame: AirFrame) {
        guard phase == .capturing, let canvas else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now-frame.time < gesture.tuning.maxGap else { breakStroke(); return }
        let mapper = AirMapper(camera: frame.size, canvas: canvas.bounds.size, tuning: gesture.tuning)
        let previous = gesture.state
        let previousPosition = gesture.position
        gesture.update(frame.hands,time: frame.time,camera: frame.size,mapper: mapper)
        lastFrameTime = now
        if previous == .drawing && gesture.state != .drawing { canvas.receive(.ended(nil)) }
        if let p = gesture.position {
            lastHandTime = now
            hint.stringValue = ""
            switch gesture.state {
            case .drawing: canvas.receive(previous == .drawing ? .moved(p) : .began(p))
            case .erasing:
                if previous == .erasing, let previousPosition { canvas.erase(from: previousPosition, to: p) }
            default: break
            }
        }
        showTip(gesture.position, opacity: gesture.state == .drawing ? 0.23 : 1)
#if DEBUG
        debug?.update(frame, gesture: gesture, mapper: mapper, rendered: canvas.renderedFrames)
#endif
    }

    private func showTip(_ point: CGPoint?, opacity: CGFloat) {
        if let p = point {
            tip.setFrameOrigin(CGPoint(x: p.x*bounds.width-tip.frame.width/2,
                                       y: (1-p.y)*bounds.height-tip.frame.height/2))
        }
        let target = point == nil ? 0 : opacity
        if tip.alphaValue != target {
            NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.09; tip.animator().alphaValue = target }
        }
    }

#if DEBUG
    func toggleDebug() {
        guard allowDebug, phase == .capturing else { return }
        if let debug { debug.removeFromSuperview(); self.debug = nil; capture?.showPreview(false); return }
        let view = AirDebugView(frame: CGRect(x: 22,y: 20,width: 340,height: 418))
        view.configure(tuning: gesture.tuning) { [weak self] cutoff, confidence in
            self?.breakStroke()
            self?.gesture.tuning.minCutoff = cutoff
            self?.gesture.tuning.confidence = Float(confidence)
        }
        addSubview(view)
        debug = view
        capture?.showPreview(true)
    }
#endif
}
