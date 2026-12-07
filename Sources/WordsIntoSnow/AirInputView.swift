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
    private var plane = AirWritingPlane()
    private let setPlane = NSButton(title: airText("Set writing plane","设定书写面"), target: nil, action: nil)
    private let compactReach = NSButton(checkboxWithTitle: airText("Compact reach","小范围书写"),target: nil,action: nil)
    private var hasUsedPinch = false
    private var inputHint: String {
        if gesture.tuning.scheme == .pinch && !hasUsedPinch {
            return airText("Pinch to write · Release to move · Sweep an open palm to erase",
                           "捏合书写 · 松开移笔 · 张掌挥动擦除")
        }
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
    private var lastHandTime = 0.0
    private var handInFrame = false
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
            instruction = airText("Pinch thumb and index to write. Separate them to move. Your other fingers can rest in any position.",
                                  "拇指与食指捏合书写，松开后可移到下一笔。其余三指可自由伸屈。")
        case .space:
            instruction = airText("Aim with your index. Hold Space in Snowfield to write and release it to lift.",
                                  "用食指定位，在雪原中按住空格书写，松开移笔。")
        }
        let erase = gesture.tuning.scheme == .space
            ? airText("Click Smooth Snow to clear.", "点击「抚平雪地」可重新开始。")
            : airText("Spread your fingers and sweep your palm to smooth the snow.", "五指张开，挥动手掌抚平经过的雪面。")
        var steps = [instruction, erase]
        if gesture.tuning.usesWritingPlane {
            steps.insert(airText("Set the writing plane at a comfortable distance.", "先在舒适距离设定书写面。"), at: 0)
        }
        steps.append(airText("Choose Mouse Drawing to stop the camera. Video stays on this Mac.",
                             "选择「鼠标书写」关闭摄像头。画面仅在本机实时处理。"))
        return steps.joined(separator: " ")
    }
#if DEBUG
    private var debug: AirDebugView?
    private let guides = AirGuides()
    private let labButton = NSButton(title: "Air Drawing Lab", target: nil, action: nil)
    private let allowDebug: Bool
#endif

    init(canvas: SnowfieldCanvas, top: CGFloat, devMode: Bool, access: AirCameraAccess = AirCameraAccess()) {
        self.access = access
        self.canvas = canvas
#if DEBUG
        allowDebug = devMode
        if devMode { gesture.tuning = AirPresetStore().current }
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
        setPlane.bezelStyle = .inline
        setPlane.target = self
        setPlane.action = #selector(placePlane)
        setPlane.isHidden = true
        controls.addArrangedSubview(setPlane)
        compactReach.target = self
        compactReach.action = #selector(changeReach)
        compactReach.state = UserDefaults.standard.bool(forKey: "AirDrawingCompactReach") ? .on : .off
        compactReach.toolTip = airText("Reach all four corners with your hand closer to the center of the camera.",
                                       "在镜头中央用较小的动作写满屏幕四角。")
        compactReach.isHidden = true
        controls.addArrangedSubview(compactReach)
#if DEBUG
        if allowDebug {
            labButton.bezelStyle = .inline
            labButton.target = self
            labButton.action = #selector(toggleDebug)
            labButton.toolTip = "Air Drawing Lab (⌘⇧G)"
            controls.addArrangedSubview(labButton)
            guides.frame = bounds
            guides.autoresizingMask = [.width,.height]
            guides.isHidden = true
            addSubview(guides)
        }
#endif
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
#if DEBUG
        labButton.isEnabled = enabled
#endif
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
        canvas?.configureStroke(gesture.tuning)
        camera.showPreview(layers.camera)
        lastFrameTime = ProcessInfo.processInfo.systemUptime
        lastHandTime = lastFrameTime
        handInFrame = false
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in self?.checkCapture() }
        setPlane.isHidden = !gesture.tuning.usesWritingPlane
        compactReach.isHidden = gesture.tuning.scheme != .pinch || !gesture.tuning.fullFrame
        hint.stringValue = inputHint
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
        UserDefaults.standard.set(compactReach.state == .on,forKey: "AirDrawingCompactReach")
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
        setPlane.isHidden = true
        compactReach.isHidden = true
        hasUsedPinch = false
        plane = AirWritingPlane()
        awaitingActivation = false
        breakStroke()
        let tuning = gesture.tuning
        gesture = AirGesture()
        gesture.tuning = tuning
        canvas?.pendingCaptureTime = nil
        canvas?.configureStroke(AirTuning())
        canvas?.alphaValue = 1
        backdrop.clear()
        phase = .mouse
        picker.selectedSegment = 0
        canvas?.mouseDrawing = true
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
        if gesture.strokeOpen { canvas?.receive(.ended(nil)) }
#if DEBUG
        guides.reset()
#endif
        gesture.lose()
        plane.interrupt()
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
        let mapper = AirMapper(camera: frame.size, canvas: canvas.bounds.size, tuning: gesture.tuning,
                               compactReach: compactReach.state == .on)
        let projection = AirProjection(camera: frame.size, canvas: canvas.bounds.size, mapper: mapper, aligned: layers.aligned)
        if layers.camera, let image = frame.preview {
            backdrop.display(image, projection: projection)
            canvas.alphaValue = 1-layers.opacity
        }
        lastFrameTime = now
        handInFrame = !frame.hands.isEmpty
        let previous = gesture.state
        let previousPosition = gesture.position
        let strokeWasOpen = gesture.strokeOpen
        if now-frame.time >= gesture.tuning.maxGap {
            breakStroke()
        } else {
            let sampleTime = frame.samplePTS ?? frame.time
            let tuning = gesture.tuning
            gesture.update(frame.hands,time: sampleTime,camera: frame.size,mapper: mapper,
                           spaceHeld: spaceStart.map { frame.time >= $0 } == true) { hand, pose in
                plane.evaluate(hand, pose: pose, camera: frame.size,time: sampleTime,tuning: tuning)
            }
            if gesture.position == nil { plane.interrupt() }
            if strokeWasOpen && !gesture.strokeOpen { canvas.receive(.ended(nil)) }
            if gesture.state == .trackingLost { spaceStart = nil }
            if gesture.position != nil {
                lastHandTime = now
                if gesture.tuning.scheme == .pinch && gesture.writing { hasUsedPinch = true }
                let nextHint = inputHint
                if hint.stringValue != nextHint { hint.stringValue = nextHint }
            }
            if !gesture.samples.isEmpty {
                for (index,p) in gesture.samples.enumerated() {
                    canvas.receive(gesture.begins && index == 0 ? .began(p) : .moved(p), captured: frame.captureHostTime)
                }
            } else if previous == .erasing, gesture.state == .erasing, let previousPosition, let p = gesture.position,
                      let footprint = gesture.eraserFootprint {
                canvas.erase(from: previousPosition,to: p,footprint: footprint,captured: frame.captureHostTime)
            }
        }
        showTip(gesture.position, opacity: gesture.writing ? 0.23 : 1)
#if DEBUG
        if let debug {
            guides.update(frame: frame, gesture: gesture, mapper: mapper, projection: projection)
            debug.update(frame: frame, gesture: gesture, canvas: canvas, received: now, plane: plane)
        }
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
            self.setPlane.isHidden = self.phase != .capturing || !tuning.usesWritingPlane
            self.compactReach.isHidden = self.phase != .capturing || tuning.scheme != .pinch || !tuning.fullFrame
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
