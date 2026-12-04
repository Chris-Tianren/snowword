import AppKit

enum GlassEdge {
    case left, right, bottom

    static let snapDistance: CGFloat = 84
    static let clearance: CGFloat = 12

    static func defaultCenter(in usableFrame: CGRect) -> CGPoint {
        CGPoint(x: usableFrame.midX, y: usableFrame.minY + usableFrame.height * 0.195)
    }

    static func hoveredMini(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX - 4, y: frame.minY - 5,
               width: frame.width + 8, height: frame.height + 5)
    }

    static func hammerCenter(in frame: CGRect) -> CGPoint {
        CGPoint(x: frame.maxX - min(30, frame.width / 2), y: frame.midY)
    }

    static func nearest(to frame: CGRect, in display: CGRect, threshold: CGFloat? = snapDistance) -> Self? {
        let distances: [(Self, CGFloat)] = [
            (.left, frame.minX - display.minX), (.right, display.maxX - frame.maxX),
            (.bottom, frame.minY - display.minY)
        ]
        guard let edge = distances.min(by: { $0.1 < $1.1 }) else { return nil }
        if let threshold, edge.1 > threshold { return nil }
        return edge.0
    }

    static func place(size: CGSize, around center: CGPoint, in display: CGRect, edge: Self? = nil) -> CGRect {
        let guide = display.insetBy(dx: 4, dy: 4)
        let bottom = size.width == size.height ? display.minY + 2 : guide.minY
        var x = max(guide.minX, min(guide.maxX - size.width, center.x - size.width / 2))
        var y = max(bottom, min(guide.maxY - size.height, center.y - size.height / 2))
        switch edge {
        case .left: x = display.minX + clearance
        case .right: x = max(guide.minX, display.maxX - size.width - clearance)
        case .bottom: y = display.minY + clearance
        case nil: break
        }
        if edge == .left || edge == .right {
            y = min(y, max(bottom, display.maxY - clearance - size.height))
        }
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    static func bottomRight(size: CGSize, in display: CGRect) -> CGRect {
        place(size: size, around: CGPoint(x: display.maxX - clearance - size.width / 2, y: display.minY),
              in: display, edge: .bottom)
    }
}

enum GlassSpring {
    static func interpolate(from start: CGFloat, to end: CGFloat, at time: CGFloat, recoil: CGFloat) -> CGFloat {
        let travel = 1 - pow(1 - time, 8)
        let reboundTime = max(0, time - 0.25)
        let rebound = sin(16.5 * reboundTime) * exp(-5.3 * reboundTime) * (1 - pow(time, 4))
        let distance = end - start
        // Keep the recoil local even if the glass travels across the display.
        let accent = max(-recoil, min(recoil, distance))
        return start + distance * travel + accent * rebound * 0.27
    }
}

struct GlassPeel {
    static let separation: CGFloat = 0.74
    let pane: CGRect
    let drop: CGRect
    let neck: CGFloat
    let opacity: CGFloat
    let iconOpacity: CGFloat

    init(progress: CGFloat, pane rest: CGRect, direction: CGFloat, room: CGFloat) {
        func ease(from start: CGFloat, to end: CGFloat) -> CGFloat {
            let t = max(0, min(1, (progress - start) / (end - start)))
            return t * t * (3 - 2 * t)
        }
        let tension = ease(from: 0, to: 0.33) * (1 - ease(from: 0.44, to: 0.94))
        let stretch = min(14, max(0, room - 2)) * tension
        let compression = 3.6 * tension
        pane = CGRect(x: rest.minX - (direction < 0 ? stretch : 0),
                      y: rest.minY + compression / 2, width: rest.width + stretch,
                      height: rest.height - compression)

        let bud = ease(from: 0.17, to: 0.64)
        let round = ease(from: 0.59, to: 1)
        let diameter = 4 + 17 * bud + 12 * round
        let pull = 4.8 * (ease(from: 0.26, to: 0.49) - ease(from: 0.54, to: 0.82))
        let width = diameter + pull
        let height = diameter - pull * 0.7
        let edge = direction < 0 ? rest.minX : rest.maxX
        let travel = -4 + 27 * ease(from: 0.14, to: 0.95)
        let center = edge + direction * min(travel, room - width / 2 - 2)
        drop = CGRect(x: center - width / 2, y: rest.midY - height / 2, width: width, height: height)
        neck = 7.2 * ease(from: 0.22, to: 0.39) * (1 - ease(from: 0.50, to: Self.separation))
        opacity = ease(from: 0.18, to: 0.39)
        iconOpacity = ease(from: 0.61, to: 0.92)
    }
}

struct GlassDragImpulse {
    let velocity: CGVector
    let change: CGVector
    let elapsed: CGFloat

    var slip: CGFloat {
        max(-20, min(20, -change.dx * 0.036 - velocity.dx * elapsed * 0.44))
    }

    var lift: CGFloat {
        max(0, min(0.28, (-change.dy - 105) * 0.00046 + max(0, -velocity.dy - 80) * elapsed * 0.056))
    }
}

final class GlassHandle: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class HoverHint {
    private var anchor: NSView?
    private var text: String?
    private var timer: Timer?
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }()

    func update(_ text: String?, over anchor: NSView?) {
        guard self.text != text || self.anchor !== anchor else { return }
        dismiss()
        guard let text, let anchor else { return }
        self.text = text
        self.anchor = anchor
        let timer = Timer(timeInterval: 0.6, repeats: false) { [weak self] _ in self?.show() }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func dismiss() {
        guard text != nil else { return }
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
        text = nil
        anchor = nil
    }

    private func show() {
        guard let text, let anchor, !anchor.isHiddenOrHasHiddenAncestor, let window = anchor.window,
              window.isVisible, let screen = window.screen else { return }
        let source = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .white
        label.sizeToFit()
        let width = label.frame.width + 18
        let height = label.frame.height + 10
        let content = NSView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        content.wantsLayer = true
        content.layer?.backgroundColor = CGColor(gray: 0.14, alpha: 0.94)
        content.layer?.cornerRadius = 7
        label.frame.origin = CGPoint(x: 9, y: 5)
        content.addSubview(label)
        panel.contentView = content
        let bounds = screen.visibleFrame
        let x = max(bounds.minX + 4, min(source.midX - width / 2, bounds.maxX - width - 4))
        let y = source.maxY + height + 9 <= bounds.maxY ? source.maxY + 7 : source.minY - height - 7
        panel.setFrame(CGRect(x: x, y: max(bounds.minY + 4, y), width: width, height: height), display: true)
        panel.orderFrontRegardless()
    }
}

final class SnowMagicPrompt: NSView {
    private static let message = "Here comes snow magic!"
    private let caption = NSAttributedString(string: SnowMagicPrompt.message, attributes: [
        .font: NSFont.systemFont(ofSize: 17),
        .foregroundColor: NSColor.white
    ])
    private let glyphs = CATextLayer()
    private let wave = CAGradientLayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.mask = glyphs
        layer?.addSublayer(wave)
        glyphs.string = caption
        glyphs.truncationMode = .end
        wave.startPoint = CGPoint(x: 0, y: 0.5)
        wave.endPoint = CGPoint(x: 1, y: 0.5)
        wave.locations = [0, 0.25, 0.52, 0.77, 1]
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityValue(Self.message)
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: CGSize {
        CGSize(width: ceil(caption.size().width) + 1, height: ceil(caption.size().height))
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glyphs.contentsScale = window?.backingScaleFactor ?? 2
        glyphs.frame = bounds
        wave.frame = CGRect(x: bounds.maxX, y: 0, width: bounds.width * 0.72, height: bounds.height)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    func reveal(over duration: TimeInterval, animated: Bool) {
        isHidden = false
        superview?.layoutSubtreeIfNeeded()
        layout()
        guard animated else { return }
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -wave.bounds.width / 2
        sweep.toValue = wave.position.x
        sweep.beginTime = wave.convertTime(CACurrentMediaTime(), from: nil) + 0.13
        sweep.duration = duration - 0.13
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        wave.add(sweep, forKey: "snowMagic")
    }

    func dismiss() {
        wave.removeAnimation(forKey: "snowMagic")
        isHidden = true
    }

    private func updateColors() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let colors: [NSColor]
        if dark {
            layer?.backgroundColor = NSColor(srgbRed: 0.61, green: 0.66, blue: 0.73, alpha: 0.94).cgColor
            colors = [
                .clear, NSColor(srgbRed: 0.49, green: 0.83, blue: 1, alpha: 1),
                NSColor(srgbRed: 0.95, green: 0.99, blue: 1, alpha: 1),
                NSColor(srgbRed: 0.77, green: 0.73, blue: 0.98, alpha: 1), .clear
            ]
        } else {
            layer?.backgroundColor = NSColor(srgbRed: 0.36, green: 0.42, blue: 0.50, alpha: 0.94).cgColor
            colors = [
                .clear, NSColor(srgbRed: 0.17, green: 0.49, blue: 0.66, alpha: 1),
                NSColor(srgbRed: 0.26, green: 0.56, blue: 0.75, alpha: 1),
                NSColor(srgbRed: 0.40, green: 0.37, blue: 0.67, alpha: 1), .clear
            ]
        }
        wave.colors = colors.map(\.cgColor)
    }
}

final class FloatingSnowButton: NSButton {
    private var ringVisible = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        updateIconShadow()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateIconShadow()
    }

    func setHoverRing(_ visible: Bool) {
        guard visible != ringVisible else { return }
        ringVisible = visible
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if ringVisible {
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
            NSColor(calibratedWhite: dark ? 1 : 0, alpha: dark ? 0.13 : 0.09).setFill()
            circle.fill()
            NSColor(calibratedWhite: dark ? 1 : 0.35, alpha: 0.20).setStroke()
            circle.lineWidth = 0.7
            circle.stroke()
        }
        super.draw(dirtyRect)
    }

    private func updateIconShadow() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.shadowColor = CGColor(gray: dark ? 0.16 : 1, alpha: 1)
        layer?.shadowOpacity = dark ? 0.73 : 0.69
        layer?.shadowRadius = 1.15
        layer?.shadowOffset = CGSize(width: 0, height: -0.4)
    }
}

final class GlassTether: NSView {
    private var liquidPath: CGPath?
    private var strength: CGFloat = 0

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func reshape(shoulder: CGFloat, into drop: CGRect, neck: CGFloat, direction: CGFloat) {
        guard (drop.midX - shoulder) * direction > drop.width * 0.16, neck > 0.03 else {
            if liquidPath != nil { liquidPath = nil; needsDisplay = true }
            return
        }
        let y = drop.midY
        let attachment = drop.midX - direction * drop.width * 0.16
        let mid = shoulder + (attachment - shoulder) * 0.56
        let shoulderWidth = 10 + 0.3 * neck
        let dropWidth = min(drop.height * 0.31, neck * 1.27)
        let shoulderControlX = shoulder + (mid - shoulder) * 0.50
        let tipControlX = mid + (attachment - mid) * 0.46
        let contour = CGMutablePath()
        contour.move(to: CGPoint(x: shoulder, y: y + shoulderWidth))
        contour.addCurve(to: CGPoint(x: mid, y: y + neck),
                         control1: CGPoint(x: shoulderControlX, y: y + shoulderWidth),
                         control2: CGPoint(x: shoulderControlX, y: y + neck))
        contour.addCurve(to: CGPoint(x: attachment, y: y + dropWidth),
                         control1: CGPoint(x: tipControlX, y: y + neck),
                         control2: CGPoint(x: tipControlX, y: y + dropWidth))
        contour.addLine(to: CGPoint(x: attachment, y: y - dropWidth))
        contour.addCurve(to: CGPoint(x: mid, y: y - neck),
                         control1: CGPoint(x: tipControlX, y: y - dropWidth),
                         control2: CGPoint(x: tipControlX, y: y - neck))
        contour.addCurve(to: CGPoint(x: shoulder, y: y - shoulderWidth),
                         control1: CGPoint(x: shoulderControlX, y: y - neck),
                         control2: CGPoint(x: shoulderControlX, y: y - shoulderWidth))
        contour.closeSubpath()
        liquidPath = contour
        strength = min(1, neck / 1.8)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let path = liquidPath, let context = NSGraphicsContext.current?.cgContext else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        context.saveGState()
        context.addPath(path)
        context.clip()
        let gradient = NSGradient(colors: [
            NSColor(calibratedWhite: dark ? 0.67 : 1, alpha: 0.74 * strength),
            NSColor(calibratedWhite: dark ? 0.27 : 0.88, alpha: 0.65 * strength),
            NSColor(calibratedWhite: dark ? 0.40 : 0.97, alpha: 0.55 * strength)
        ])
        gradient?.draw(in: path.boundingBoxOfPath, angle: -90)
        context.restoreGState()
        context.setFillColor(gray: 1, alpha: (dark ? 0.33 : 0.56) * strength)
        let highlight = path.copy(strokingWithWidth: 0.8, lineCap: .round, lineJoin: .round, miterLimit: 2)
        // Only light the stretched glass; the two joined ends are inside the glass bodies.
        context.saveGState()
        context.clip(to: path.boundingBoxOfPath.insetBy(dx: 2, dy: 0))
        context.addPath(highlight)
        context.fillPath()
        context.restoreGState()
    }
}
