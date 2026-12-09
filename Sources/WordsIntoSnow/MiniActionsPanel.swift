import AppKit

struct MiniActionsLayout {
    let frame: CGRect
    let outline: CGPath
    let keyboard: CGPoint
    let drawing: CGPoint

    init(mini: CGRect, in desktop: CGRect) {
        let center = CGPoint(x: mini.midX, y: mini.midY)
        let radius: CGFloat = 54
        let endRadius: CGFloat = 17
        let spread = CGFloat.pi / 8
        let inward: CGFloat = center.x < desktop.midX ? 1 : -1
        let sideDistance = min(center.x - desktop.minX, desktop.maxX - center.x)
        let angle: CGFloat
        let opensUp = sideDistance >= radius + endRadius + 8
        if opensUp {
            angle = .pi / 2
        } else {
            let vertical = (desktop.midY - center.y) / max(1, desktop.height / 2)
            let tilt = 0.90 * min(1, max(-1, vertical * 1.5))
            angle = inward > 0 ? tilt : .pi - tilt
        }
        func point(at angle: CGFloat) -> CGPoint {
            CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        }

        let buttonSpread = spread - 0.04
        let first = point(at: angle - buttonSpread)
        let last = point(at: angle + buttonSpread)
        let arc = CGMutablePath()
        arc.addArc(center: center, radius: radius, startAngle: angle - spread,
                   endAngle: angle + spread, clockwise: false)
        let shape = arc.copy(strokingWithWidth: 2 * endRadius, lineCap: .round, lineJoin: .round, miterLimit: 1)
        let natural = shape.boundingBoxOfPath.insetBy(dx: -3, dy: -3).integral
        let safe = desktop.insetBy(dx: 3, dy: 3)
        frame = CGRect(x: max(safe.minX, min(natural.minX, safe.maxX - natural.width)),
                       y: max(safe.minY, min(natural.minY, safe.maxY - natural.height)),
                       width: natural.width, height: natural.height)
        var local = CGAffineTransform(translationX: -natural.minX, y: -natural.minY)
        outline = shape.copy(using: &local) ?? shape
        // Keep the icon order stable as the arc tilts along the side of the screen.
        let keyboardFirst = opensUp || inward < 0
        keyboard = (keyboardFirst ? first : last).applying(local)
        drawing = (keyboardFirst ? last : first).applying(local)
    }
}

final class MiniActionsPanel: NSPanel {
    static let keyboardLabel = "create snowword"
    static let drawingLabel = "Draw in snowfield"

    private let keyboard = FloatingSnowButton()
    private let drawing = FloatingSnowButton()
    private let hint = HoverHint()
    private var layout: MiniActionsLayout?
    private var miniFrame: CGRect = .zero
    private var desktopFrame: CGRect = .zero
    private var leaveTimer: Timer?
    var onKeyboard: (() -> Void)?
    var onDrawing: (() -> Void)?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isFloatingPanel = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        configure(keyboard, label: Self.keyboardLabel, action: #selector(openKeyboard))
        keyboard.image = Self.keyboardIcon()
        configure(drawing, label: Self.drawingLabel, action: #selector(openDrawing))
        drawing.image = Self.drawingIcon()
    }

    func update(pointer: CGPoint, onMini: Bool, mini: CGRect, desktop: CGRect) {
        if onMini { show(near: mini, in: desktop) }
        guard isVisible, let layout else { return }
        let point = convertPoint(fromScreen: pointer)
        let inside = layout.outline.contains(point)
        ignoresMouseEvents = !inside
        let button = inside ? [drawing, keyboard].first { $0.frame.contains(point) } : nil
        keyboard.setHoverRing(button === keyboard)
        drawing.setHoverRing(button === drawing)
        hint.update(button?.accessibilityLabel(), over: button)
        if onMini || inside {
            leaveTimer?.invalidate()
            leaveTimer = nil
        } else if leaveTimer == nil {
            // Allow the pointer to cross the gap while the desktop stays click-through.
            let timer = Timer(timeInterval: 0.32, repeats: false) { [weak self] _ in self?.dismiss() }
            leaveTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func show(near mini: CGRect, in desktop: CGRect) {
        if layout == nil || mini != miniFrame || desktop != desktopFrame {
            miniFrame = mini
            desktopFrame = desktop
            let layout = MiniActionsLayout(mini: mini, in: desktop)
            self.layout = layout
            let glass = FrostedCapsule(contour: layout.outline)
            glass.frame = CGRect(origin: .zero, size: layout.frame.size)
            contentView = glass
            setFrame(layout.frame, display: false)
            glass.setClear(true, icy: true)
            keyboard.frame = buttonFrame(around: layout.keyboard)
            drawing.frame = buttonFrame(around: layout.drawing)
            glass.addSubview(keyboard)
            glass.addSubview(drawing)
            glass.layoutSubtreeIfNeeded()
        }
        guard !isVisible else { return }
        orderFrontRegardless()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.16
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        contentView?.wantsLayer = true
        contentView?.layer?.add(fade, forKey: "reveal")
    }

    func contains(_ point: CGPoint) -> Bool {
        isVisible && layout?.outline.contains(convertPoint(fromScreen: point)) == true
    }

    func dismiss() {
        guard isVisible else { return }
        leaveTimer?.invalidate()
        leaveTimer = nil
        hint.dismiss()
        ignoresMouseEvents = true
        orderOut(nil)
    }

    private func configure(_ button: NSButton, label: String, action: Selector) {
        button.isBordered = false
        button.focusRingType = .none
        button.imagePosition = .imageOnly
        button.contentTintColor = .labelColor
        button.target = self
        button.action = action
        button.setAccessibilityLabel(label)
        button.setAccessibilityHelp(label)
    }

    private func buttonFrame(around center: CGPoint) -> CGRect {
        CGRect(x: center.x - 15, y: center.y - 15, width: 30, height: 30)
    }

    @objc private func openKeyboard() {
        dismiss()
        onKeyboard?()
    }

    @objc private func openDrawing() {
        dismiss()
        onDrawing?()
    }

    private static func keyboardIcon() -> NSImage {
        outlineIcon { context in
            let frame = CGRect(x: 2.65, y: 5.45, width: 18.7, height: 13.1)
            context.addPath(CGPath(roundedRect: frame, cornerWidth: 2.65, cornerHeight: 2.65, transform: nil))
            for y in [9.05, 12.0] {
                for x in [7.1, 12.0, 16.9] {
                    context.move(to: CGPoint(x: x - 0.55, y: y))
                    context.addLine(to: CGPoint(x: x + 0.55, y: y))
                }
            }
            context.move(to: CGPoint(x: 9.05, y: 14.95))
            context.addLine(to: CGPoint(x: 14.95, y: 14.95))
        }
    }

    private static func drawingIcon() -> NSImage {
        outlineIcon { context in
            context.move(to: CGPoint(x: 2.5, y: 10.5))
            context.addCurve(to: CGPoint(x: 5.02, y: 8.54),
                             control1: CGPoint(x: 4.35, y: 10.60), control2: CGPoint(x: 4.98, y: 9.76))
            context.addCurve(to: CGPoint(x: 6.64, y: 5.83),
                             control1: CGPoint(x: 5.07, y: 7.04), control2: CGPoint(x: 5.46, y: 6.37))

            // Trace the upright hand, then tilt it toward the line at the fingertip.
            let hand = CGMutablePath()
            hand.move(to: CGPoint(x: 8.65, y: 14.3))
            hand.addLine(to: CGPoint(x: 8.65, y: 5.75))
            hand.addArc(center: CGPoint(x: 10.05, y: 5.75), radius: 1.4,
                        startAngle: .pi, endAngle: 2 * .pi, clockwise: false)
            hand.addLine(to: CGPoint(x: 11.45, y: 10.77))
            hand.addCurve(to: CGPoint(x: 14.18, y: 11.36),
                          control1: CGPoint(x: 12.18, y: 9.85), control2: CGPoint(x: 13.91, y: 9.95))
            hand.addLine(to: CGPoint(x: 14.21, y: 11.61))
            hand.addCurve(to: CGPoint(x: 16.78, y: 12.36),
                          control1: CGPoint(x: 14.98, y: 10.82), control2: CGPoint(x: 16.53, y: 11.04))
            hand.addLine(to: CGPoint(x: 16.82, y: 12.70))
            hand.addCurve(to: CGPoint(x: 19.09, y: 13.81),
                          control1: CGPoint(x: 17.65, y: 12.05), control2: CGPoint(x: 19.09, y: 12.54))
            hand.addLine(to: CGPoint(x: 19.09, y: 16.31))
            hand.addCurve(to: CGPoint(x: 14.77, y: 21.79),
                          control1: CGPoint(x: 19.09, y: 19.41), control2: CGPoint(x: 17.38, y: 21.56))
            hand.addLine(to: CGPoint(x: 12.67, y: 21.79))
            hand.addCurve(to: CGPoint(x: 8.94, y: 19.61),
                          control1: CGPoint(x: 11.14, y: 21.65), control2: CGPoint(x: 10.01, y: 20.80))
            hand.addLine(to: CGPoint(x: 5.65, y: 15.92))
            hand.addCurve(to: CGPoint(x: 5.70, y: 14.01),
                          control1: CGPoint(x: 5.16, y: 15.37), control2: CGPoint(x: 5.19, y: 14.54))
            hand.addCurve(to: CGPoint(x: 7.61, y: 13.93),
                          control1: CGPoint(x: 6.22, y: 13.49), control2: CGPoint(x: 7.05, y: 13.45))
            hand.addLine(to: CGPoint(x: 8.65, y: 14.88))
            hand.closeSubpath()

            var tilt = CGAffineTransform(translationX: 12.3, y: 12.8)
                .rotated(by: -.pi * 25 / 180)
                .translatedBy(x: -12.3, y: -12.8)
            if let tiltedHand = hand.copy(using: &tilt) {
                context.addPath(tiltedHand)
            }
        }
    }

    private static func outlineIcon(_ draw: @escaping (CGContext) -> Void) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let scale = rect.width / 24
            context.scaleBy(x: scale, y: scale)
            context.setStrokeColor(gray: 0, alpha: 1)
            context.setLineWidth(1.55)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            draw(context)
            context.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// A short introduction anchored to the compact snowflake without taking focus.
final class MiniModeHintPanel: NSPanel {
    private static let size = CGSize(width: 314, height: 150)
    private let closeButton = FloatingSnowButton()
    private var expansionTimer: Timer?
    private var isExpanding: Bool { expansionTimer != nil }
    private var destination: CGRect = .zero
    var onClose: (() -> Void)?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: CGRect(origin: .zero, size: Self.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let glass = FrostedCapsule(cornerRadius: 16)
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.wantsLayer = true
        contentView = glass
        let frost = GlassEdgeFrost(shape: .card(radius: 16))
        frost.frame = glass.bounds
        frost.autoresizingMask = [.width, .height]
        glass.addSubview(frost)

        let chinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
        let words = row(symbol: "keyboard", title: chinese ? "雪字" : "Snow Words",
                        description: chinese ? "输入文字，让它凝成雪。" : "Type words and watch them turn into snow.")
        let drawing = row(symbol: "hand.draw", title: chinese ? "雪原" : "Snowfield",
                          description: chinese ? "在雪地上画画。" : "Draw in a field of fresh snow.")
        let title = NSTextField(labelWithString: "Try it out!")
        title.font = .systemFont(ofSize: 18, weight: .semibold)
        title.textColor = .white
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let closeLabel = chinese ? "关闭提示" : "Close tip"
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: closeLabel)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        closeButton.imagePosition = .imageOnly
        closeButton.isBordered = false
        closeButton.contentTintColor = .white.withAlphaComponent(0.90)
        closeButton.setAccessibilityLabel(closeLabel)
        closeButton.toolTip = closeLabel
        closeButton.target = self
        closeButton.action = #selector(closeHint)
        let header = NSStackView(views: [title, spacer, closeButton])
        header.alignment = .centerY
        header.spacing = 8
        let stack = NSStackView(views: [header, words, drawing])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -14),
            stack.centerYAnchor.constraint(equalTo: glass.centerYAnchor),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 24),
            closeButton.heightAnchor.constraint(equalTo: closeButton.widthAnchor)
        ])
    }

    private func row(symbol: String, title: String, description: String) -> NSStackView {
        let image = NSImageView()
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
        image.contentTintColor = NSColor(srgbRed: 0.82, green: 0.92, blue: 1, alpha: 1)
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .white
        let detail = NSTextField(labelWithString: description)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .white.withAlphaComponent(0.84)
        let text = NSStackView(views: [label, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 3
        let row = NSStackView(views: [image, text])
        row.alignment = .centerY
        row.spacing = 10
        image.widthAnchor.constraint(equalToConstant: 22).isActive = true
        return row
    }

    func place(near mini: CGRect, in screen: CGRect, above actionsTop: CGFloat?) {
        destination = restingFrame(near: mini, in: screen, above: actionsTop)
        if !isExpanding, frame != destination { setFrame(destination, display: true) }
    }

    private func restingFrame(near mini: CGRect, in screen: CGRect, above actionsTop: CGFloat?) -> CGRect {
        let size = Self.size
        let x = max(screen.minX + 8, min(screen.maxX - size.width - 8, mini.maxX - size.width))
        let top = max(mini.maxY, actionsTop ?? mini.maxY)
        let y = max(screen.minY + 8, min(screen.maxY - size.height - 8, top + 10))
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    func present(near mini: CGRect, in screen: CGRect, above actionsTop: CGFloat?) {
        guard !isVisible else { return }
        destination = restingFrame(near: mini, in: screen, above: actionsTop)
        alphaValue = 1
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = contentView?.layer else {
            setFrame(destination, display: true)
            orderFrontRegardless()
            updatePointer(at: NSEvent.mouseLocation)
            return
        }

        // Move the transparent panel's center and scale its finished material
        // together so the glass expands out of the snowflake without relayout.
        let origin = CGRect(x: mini.midX - Self.size.width / 2, y: mini.midY - Self.size.height / 2,
                            width: Self.size.width, height: Self.size.height)
        setFrame(origin, display: false)
        alphaValue = 0.22
        orderFrontRegardless()
        let swell = CAKeyframeAnimation(keyPath: "transform.scale")
        swell.values = [0.11, 1.035, 1]
        swell.keyTimes = [0, 0.78, 1]
        swell.timingFunctions = [CAMediaTimingFunction(name: .easeOut),
                                  CAMediaTimingFunction(name: .easeInEaseOut)]
        swell.duration = 0.42
        layer.add(swell, forKey: "miniModeExpand")
        let duration = swell.duration
        let started = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let t = min(1, (ProcessInfo.processInfo.systemUptime - started) / duration)
            let eased = 1 - pow(1 - t, 3)
            self.setFrameOrigin(CGPoint(x: origin.minX + (self.destination.minX - origin.minX) * eased,
                                        y: origin.minY + (self.destination.minY - origin.minY) * eased))
            self.alphaValue = 0.22 + 0.78 * eased
            if t == 1 {
                timer.invalidate()
                self.expansionTimer = nil
                self.updatePointer(at: NSEvent.mouseLocation)
            }
        }
        expansionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func updatePointer(at point: CGPoint) {
        let buttonRect = convertToScreen(closeButton.convert(closeButton.bounds, to: nil))
        let hovered = isVisible && !isExpanding && buttonRect.contains(point)
        closeButton.setHoverRing(hovered)
        if ignoresMouseEvents == hovered { ignoresMouseEvents = !hovered }
    }

    @objc private func closeHint() {
        dismiss()
        onClose?()
    }

    // Suspend placement when the snowflake is hidden or moves to a new mode.
    func dismiss() {
        expansionTimer?.invalidate()
        expansionTimer = nil
        ignoresMouseEvents = true
        contentView?.layer?.removeAnimation(forKey: "miniModeExpand")
        orderOut(nil)
    }
}
