import AppKit
import SwiftUI

final class FrostedCapsule: NSView {
    private let blur = NSVisualEffectView()
    private let liquidGlass: NSView?
    private let contour: CGPath?
    private let cornerRadius: CGFloat?
    private let finish: FrostFinish
    private let breathingRim: CAShapeLayer?
    private var materialFrame: CGRect = .zero
    private var clearMaterial = false
    private var hovered = false

    init(ice: Bool = false, contour: CGPath? = nil, cornerRadius: CGFloat? = nil,
         blendingMode: NSVisualEffectView.BlendingMode = .behindWindow) {
        self.contour = contour
        self.cornerRadius = cornerRadius
        liquidGlass = Self.makeLiquidGlass(contour: contour)
        finish = FrostFinish(ice: ice, contour: contour, cornerRadius: cornerRadius)
        breathingRim = ice ? CAShapeLayer() : nil
        super.init(frame: .zero)
        blur.material = .popover
        blur.blendingMode = blendingMode
        blur.state = .active
        blur.alphaValue = liquidGlass == nil ? 0.50 : 0.27
        blur.isHidden = ice && liquidGlass != nil
        for view in [blur, liquidGlass, finish].compactMap({ $0 }) {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        if let breathingRim {
            wantsLayer = true
            breathingRim.fillColor = nil
            breathingRim.strokeColor = CGColor(srgbRed: 0.80, green: 0.93, blue: 1, alpha: 1)
            breathingRim.lineWidth = 0.85
            breathingRim.opacity = 0
            layer?.addSublayer(breathingRim)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let view = super.hitTest(point), view !== self, view !== blur,
              !view.isDescendant(of: blur) else { return nil }
        if let liquidGlass, view === liquidGlass || view.isDescendant(of: liquidGlass) { return nil }
        return view
    }

    func setClear(_ clear: Bool, icy: Bool = false) {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), let glass = liquidGlass as? NSGlassEffectView, clearMaterial != clear {
            glass.style = clear ? .clear : .regular
        }
        #endif
        let strength: CGFloat = liquidGlass == nil ? (clear ? 0.24 : 0.50) : (clear ? 0.22 : 0.27)
        blur.animator().alphaValue = strength
        clearMaterial = clear
        finish.frostedCrystal = icy
        finish.animator().alphaValue = clear && !icy ? 0.18 : 1
    }

    func setCrystalHover(_ hovered: Bool, animated: Bool = true) {
        guard let layer, let rim = breathingRim else { return }
        let key = "crystalHover"
        guard hovered != self.hovered else {
            if !animated {
                layer.removeAnimation(forKey: key)
                rim.removeAnimation(forKey: key)
            }
            return
        }
        self.hovered = hovered
        let motion = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let currentScale = layer.presentation()?.value(forKeyPath: "transform.scale") as? NSNumber
        let currentLight = rim.presentation()?.opacity ?? rim.opacity
        layer.removeAnimation(forKey: key)
        rim.removeAnimation(forKey: key)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rim.opacity = hovered ? 0.34 : 0
        CATransaction.commit()
        guard motion else { return }

        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        let highlight = CAKeyframeAnimation(keyPath: "opacity")
        scale.values = hovered ? [currentScale?.doubleValue ?? 1, 1.085, 0.985, 1] : [currentScale?.doubleValue ?? 1, 1]
        highlight.values = hovered ? [currentLight, 0.65, 0.26, rim.opacity] : [currentLight, 0]
        for animation in [scale, highlight] {
            animation.keyTimes = hovered ? [0, 0.38, 0.72, 1] : [0, 1]
            animation.duration = hovered ? 0.38 : 0.17
            animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut),
                                              count: hovered ? 3 : 1)
        }
        layer.add(scale, forKey: key)
        rim.add(highlight, forKey: key)
    }

    override func layout() {
        super.layout()
        sizeMaterial()
    }

    private func sizeMaterial() {
        let skin = bounds
        guard skin != materialFrame, !skin.isEmpty else { return }
        materialFrame = skin
        blur.frame = skin
        liquidGlass?.frame = skin
        finish.frame = skin
        if let breathingRim {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            breathingRim.frame = skin
            let rim = skin.insetBy(dx: 1.1, dy: 1.1)
            breathingRim.path = rim.isEmpty ? nil : CGPath(ellipseIn: rim, transform: nil)
            CATransaction.commit()
        }
        let radius = min(cornerRadius ?? skin.height / 2, skin.width / 2, skin.height / 2)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), let glass = liquidGlass as? NSGlassEffectView {
            glass.cornerRadius = radius
        }
        #endif
        guard !blur.isHidden else { return }
        blur.maskImage = NSImage(size: skin.size, flipped: false) { [contour] rect in
            NSColor.white.setFill()
            if let contour, let context = NSGraphicsContext.current?.cgContext {
                context.addPath(contour)
                context.fillPath()
            } else {
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            }
            return true
        }
    }

    private static func makeLiquidGlass(contour: CGPath?) -> NSView? {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if let contour {
                return NSHostingView(rootView: Color.clear
                    .glassEffect(.clear, in: GlassContour(outline: Path(contour))))
            }
            return NSGlassEffectView()
        }
        #endif
        return nil
    }
}

private struct GlassContour: Shape {
    let outline: Path

    func path(in rect: CGRect) -> Path {
        outline.applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1,
                                                 tx: rect.minX, ty: rect.maxY))
    }
}

private final class FrostFinish: NSView {
    private let ice: Bool
    private let contour: CGPath?
    private let cornerRadius: CGFloat?
    var frostedCrystal = false {
        didSet { if oldValue != frostedCrystal { needsDisplay = true } }
    }

    init(ice: Bool, contour: CGPath?, cornerRadius: CGFloat?) {
        self.ice = ice
        self.contour = contour
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let pane = bounds.insetBy(dx: 0.9, dy: 0.9)
        guard pane.width > 0, pane.height > 0 else { return }

        context.saveGState()
        let radius = min(cornerRadius.map { max(0, $0 - 0.9) } ?? pane.height / 2,
                         pane.width / 2, pane.height / 2)
        let shape = contour ?? CGPath(roundedRect: pane, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.addPath(shape)
        context.clip()
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let tint: CGFloat = ice ? 1 : 0.76
        let frost = NSGradient(colors: dark ? [
            NSColor(srgbRed: 0.18, green: 0.20, blue: 0.23, alpha: 0.51 * tint),
            NSColor(srgbRed: 0.11, green: 0.13, blue: 0.16, alpha: 0.55 * tint),
            NSColor(srgbRed: 0.07, green: 0.09, blue: 0.11, alpha: 0.48 * tint)
        ] : [
            NSColor(srgbRed: 0.99, green: 0.99, blue: 0.98, alpha: 0.55 * tint),
            NSColor(srgbRed: 0.97, green: 0.98, blue: 0.98, alpha: 0.47 * tint),
            NSColor(srgbRed: 0.87, green: 0.90, blue: 0.93, alpha: 0.39 * tint)
        ])
        frost?.draw(in: pane, angle: -90)

        // A faint, fixed microtexture breaks up the broad specular finish.
        let count = Int(pane.width * pane.height / 11)
        var seed: UInt32 = 0x47d8c15b
        func sample() -> CGFloat {
            seed ^= seed << 13
            seed ^= seed >> 17
            seed ^= seed << 5
            return CGFloat(seed & 0xffff) / 65_535
        }
        for _ in 0..<count {
            let x = sample()
            let y = sample()
            let light = sample() > 0.67
            context.setFillColor(gray: light ? 1 : 0, alpha: light ? 0.15 : 0.065)
            context.fill(CGRect(x: pane.minX + x * pane.width, y: pane.minY + y * pane.height,
                                width: 0.36, height: 0.36))
        }
        if ice || frostedCrystal {
            context.setFillColor(gray: dark ? 0.82 : 1, alpha: dark ? 0.16 : 0.41)
            context.fill(pane)
        }
        if contour != nil || cornerRadius != nil {
            context.addPath(shape)
            context.setStrokeColor(gray: 1, alpha: dark ? 0.24 : 0.56)
            context.setLineWidth(1.4)
            context.strokePath()
        }
        context.restoreGState()
    }
}

/// A directional light in the frosted pane and a reflection along its glass rim.
final class CaretGlow: NSView {
    private let illumination = CALayer()
    private let beam = CALayer()
    private let rim = CALayer()
    private let upperReflection = CALayer()
    private let reflection = CALayer()
    private let rimMask = CALayer()
    private let rimStrokes = [(5.6, 0.18), (3.2, 0.31), (1.35, 0.84)].map { width, alpha in
        let stroke = CAShapeLayer()
        stroke.fillColor = nil
        stroke.strokeColor = CGColor(gray: 1, alpha: alpha)
        stroke.lineWidth = width
        return stroke
    }
    private static let restingOpacity: Float = 0.88
    private static let typingOpacity: Float = 0.94
    private static let beamSize = CGSize(width: 158, height: 85)
    private static let beamOrigin: Double = 23
    private static let reflectionSize = CGSize(width: 184, height: 32)
    private static let rimOrigin: Double = 66

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        illumination.opacity = 0
        layer?.addSublayer(illumination)

        beam.bounds.size = Self.beamSize
        beam.anchorPoint = CGPoint(x: Self.beamOrigin / Self.beamSize.width, y: 0.5)
        beam.contentsScale = 2
        illumination.addSublayer(beam)

        reflection.bounds.size = Self.reflectionSize
        reflection.anchorPoint = CGPoint(x: Self.rimOrigin / Self.reflectionSize.width, y: 0)
        reflection.contentsScale = 2
        rim.addSublayer(reflection)
        upperReflection.bounds.size = CGSize(width: Self.reflectionSize.width, height: 22)
        upperReflection.anchorPoint = CGPoint(x: reflection.anchorPoint.x, y: 0)
        upperReflection.setAffineTransform(CGAffineTransform(scaleX: 1, y: -1))
        upperReflection.opacity = 0.24
        rim.addSublayer(upperReflection)
        rim.mask = rimMask
        rimStrokes.forEach { rimMask.addSublayer($0) }
        illumination.addSublayer(rim)
        updateColor()
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let edge = bounds.insetBy(dx: 0.8, dy: 0.8)
        guard !edge.isEmpty else { return }
        let radius = edge.height / 2
        let contour = CGPath(roundedRect: edge, cornerWidth: radius, cornerHeight: radius, transform: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = bounds.height / 2
        illumination.frame = bounds
        rim.frame = bounds
        rimMask.frame = bounds
        for stroke in rimStrokes {
            stroke.frame = bounds
            stroke.path = contour
        }
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }

    func follow(_ point: CGPoint?, pulse: Bool = false) {
        let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let visible = illumination.opacity > 0
        let shown = illumination.presentation()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let point {
            move(beam, to: point, animated: visible && !reducedMotion)
            move(reflection, to: CGPoint(x: point.x, y: bounds.minY), animated: visible && !reducedMotion)
            move(upperReflection, to: CGPoint(x: point.x, y: bounds.maxY), animated: visible && !reducedMotion)
        }

        if visible != (point != nil) || (pulse && point != nil && !reducedMotion) {
            let current = shown?.opacity ?? illumination.opacity
            illumination.opacity = point == nil ? 0 : Self.restingOpacity
            if reducedMotion {
                illumination.removeAnimation(forKey: "light")
            } else if pulse && point != nil {
                let settle = CAKeyframeAnimation(keyPath: "opacity")
                settle.values = [current, Self.typingOpacity, Self.restingOpacity]
                settle.keyTimes = [0, 0.18, 1]
                settle.duration = 0.42
                let ease = CAMediaTimingFunction(name: .easeOut)
                settle.timingFunctions = [ease, ease]
                illumination.add(settle, forKey: "light")
            } else {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = current
                fade.duration = point == nil ? 0.20 : 0.26
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                illumination.add(fade, forKey: "light")
            }
        }
        CATransaction.commit()
    }

    private func move(_ layer: CALayer, to point: CGPoint, animated: Bool) {
        guard point != layer.position else { return }
        let previous = layer.presentation()?.position ?? layer.position
        layer.position = point
        if animated {
            let glide = CABasicAnimation(keyPath: "position")
            glide.fromValue = NSValue(point: previous)
            glide.duration = 0.19
            glide.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.75, 0.28, 1)
            layer.add(glide, forKey: "follow")
        } else {
            layer.removeAnimation(forKey: "follow")
        }
    }

    private func updateColor() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let textures = dark ? Self.night : Self.day
        beam.contents = textures.beam
        reflection.contents = textures.reflection
        upperReflection.contents = textures.reflection
    }

    private static let day = makeTextures(dark: false)
    private static let night = makeTextures(dark: true)

    private static func makeTextures(dark: Bool) -> (beam: CGImage?, reflection: CGImage?) {
        let haze: SIMD3<Double> = dark ? SIMD3(0.82, 0.74, 0.63) : SIMD3(0.72, 0.68, 0.62)
        let warmWhite = SIMD3<Double>(1, 0.96, 0.90)
        let beam = renderLight(size: beamSize, halo: haze, highlight: warmWhite) { x, y in
            let offset = x - beamOrigin
            let distance = max(0, offset)
            let reach = exp(-distance / 48) * fade((beamSize.width - beamOrigin - distance) / 58)
            let origin = gaussian(min(0, offset), width: 6)
            // The beam spreads as it travels. The frost scatters its bright core into a soft halo.
            let axis = beamSize.height / 2 + 0.031 * distance
            let height = y - axis
            let feather = fade(min(y, beamSize.height - y) / 13)
            let halo = reach * origin * feather * gaussian(height, width: 10.5 + 0.068 * distance)
            let core = origin * exp(-distance / 21) * gaussian(height + 0.6, width: 4.4 + 0.021 * distance)
            return (halo * (dark ? 0.64 : 0.53), core * (dark ? 0.76 : 0.58))
        }
        let reflection = renderLight(size: reflectionSize, halo: haze, highlight: warmWhite) { x, y in
            let offset = x - rimOrigin - 10
            let along = gaussian(offset, width: offset < 0 ? 22 : 40)
            let feather = fade(min(x, reflectionSize.width - x) / 24) * fade((reflectionSize.height - y) / 24)
            return (along * feather * (dark ? 0.71 : 0.65),
                    gaussian(offset - 9, width: 17) * feather * (dark ? 0.80 : 0.68))
        }
        return (beam, reflection)
    }

    private static func gaussian(_ distance: Double, width: Double) -> Double {
        let ratio = distance / width
        return exp(-0.5 * ratio * ratio)
    }

    private static func fade(_ fraction: Double) -> Double {
        let t = min(1, max(0, fraction))
        return t * t * (3 - 2 * t)
    }

    private static func renderLight(size: CGSize, halo: SIMD3<Double>, highlight: SIMD3<Double>,
                                    sample: (Double, Double) -> (Double, Double)) -> CGImage? {
        let width = Int(size.width * 2)
        let height = Int(size.height * 2)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            let y = (Double(height - row) - 0.5) / 2
            for column in 0..<width {
                let (outer, core) = sample((Double(column) + 0.5) / 2, y)
                let scattered = outer * (1 - core)
                let rgb = (halo * scattered + highlight * core) * 255
                let index = (row * width + column) * 4
                pixels[index] = UInt8(clamping: Int(rgb.x.rounded()))
                pixels[index + 1] = UInt8(clamping: Int(rgb.y.rounded()))
                pixels[index + 2] = UInt8(clamping: Int(rgb.z.rounded()))
                pixels[index + 3] = UInt8(clamping: Int(((scattered + core) * 255).rounded()))
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
