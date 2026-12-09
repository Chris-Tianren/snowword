import AppKit
import SwiftUI

/// Frost is rendered once per size/appearance. The compact control animates the
/// two cached layers independently so the crystals stay in place as they grow.
final class GlassEdgeFrost: NSView {
    enum Shape: Equatable {
        case mini, popover, card(radius: CGFloat)
    }

    static let formationDuration: CFTimeInterval = 6
    private let shape: Shape
    private let rim = CALayer()
    private let veil = CALayer()
    private var renderedSize: CGSize = .zero
    private var suspended = false
    private static let growthKey = "frostFormation"

    init(shape: Shape) {
        self.shape = shape
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(rim)
        layer?.addSublayer(veil)
        isHidden = shape == .mini
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rim.frame = bounds
        veil.frame = bounds
        CATransaction.commit()
        updateTexture()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        renderedSize = .zero
        updateTexture()
    }

    func beginFormation() {
        guard shape == .mini, isHidden else { return }
        isHidden = false
        updateTexture()
        let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        reveal(rim, values: [0, 0.28, 0.74, 1], times: [0, 0.21, 0.62, 1], animated: !reducedMotion)
        reveal(veil, values: [0, 0.06, 0.46, 1], times: [0, 0.33, 0.71, 1], animated: !reducedMotion)
    }

    func resetFormation() {
        guard shape == .mini, !isHidden else { return }
        isHidden = true
        rim.removeAnimation(forKey: Self.growthKey)
        veil.removeAnimation(forKey: Self.growthKey)
    }

    func setSuspended(_ suspended: Bool) {
        guard shape == .mini, let layer, self.suspended != suspended else { return }
        self.suspended = suspended
        let now = CACurrentMediaTime()
        if suspended {
            let time = layer.convertTime(now, from: nil)
            layer.speed = 0
            layer.timeOffset = time
        } else {
            let time = layer.timeOffset
            layer.speed = 1
            layer.timeOffset = 0
            layer.beginTime = 0
            layer.beginTime = layer.convertTime(now, from: nil) - time
        }
    }

    private func reveal(_ layer: CALayer, values: [Float], times: [NSNumber], animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = 1
        CATransaction.commit()
        guard animated else { return }
        let growth = CAKeyframeAnimation(keyPath: "opacity")
        growth.values = values
        growth.keyTimes = times
        growth.duration = Self.formationDuration
        growth.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut),
                                      count: times.count - 1)
        layer.add(growth, forKey: Self.growthKey)
    }

    private func updateTexture() {
        guard !isHidden, bounds.width > 2, bounds.height > 2 else { return }
        // Keep the same texture through the compact control's hover deformation.
        let size = shape == .mini ? CGSize(width: 46, height: 46) : bounds.size
        guard renderedSize != size else { return }
        renderedSize = size
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rim.contents = FrostTexture.image(size: size, shape: shape, dark: dark, band: .rim)
        veil.contents = FrostTexture.image(size: size, shape: shape, dark: dark, band: .veil)
        CATransaction.commit()
    }
}

struct PopoverEdgeFrost: NSViewRepresentable {
    func makeNSView(context: Context) -> GlassEdgeFrost {
        GlassEdgeFrost(shape: .popover)
    }

    func updateNSView(_ view: GlassEdgeFrost, context: Context) {}
}

private enum FrostTexture {
    enum Band { case rim, veil }

    static func image(size: CGSize, shape: GlassEdgeFrost.Shape, dark: Bool, band: Band) -> CGImage? {
        let scale = 2.0
        let width = Int(ceil(size.width * scale))
        let height = Int(ceil(size.height * scale))
        let mini = shape == .mini
        let inset = mini ? 0.85 : 0.0
        let halfWidth = size.width / 2 - inset
        let halfHeight = size.height / 2 - inset
        let radius: Double
        switch shape {
        case .mini: radius = min(halfWidth, halfHeight)
        case .popover: radius = min(10, halfHeight)
        case .card(let corner): radius = min(corner, halfWidth, halfHeight)
        }
        let maximumDepth: Double = mini ? 19 : 45
        let opacityScale: Double = dark ? 1 : 0.82
        var pixels = [UInt8](repeating: 0, count: width * height * 4)

        for row in 0..<height {
            let y = (Double(row) + 0.5) / scale
            let dy = abs(y - size.height / 2) - (halfHeight - radius)
            for column in 0..<width {
                let x = (Double(column) + 0.5) / scale
                let dx = abs(x - size.width / 2) - (halfWidth - radius)
                let inner = radius - hypot(max(dx, 0), max(dy, 0)) - min(max(dx, dy), 0)
                guard inner >= 0, inner < maximumDepth else { continue }

                let corner = mini ? 0 : falloff(max(0, radius * 0.4 - min(dx, dy)) / (radius + 23))
                let coarse = noise(x / 8.4, y / 9.5, salt: 43)
                let patch = coarse * 0.69 + noise(x / 3.9, y / 3.5, salt: 18) * 0.31
                let fleck = unit(column, row, salt: 57)
                let alpha: Double
                switch band {
                case .rim:
                    let coverage = falloff(inner / (1.3 + patch * 2.0 + corner * 1.5))
                    let grains = 0.055 + patch * 0.29 + max(0, fleck - 0.55) * 0.28
                    // The native popover already draws a rim. Keep the powder
                    // soft enough that it doesn't show a second outline.
                    alpha = coverage * grains * (mini ? 1 : 0.44)
                case .veil:
                    let depth = (mini ? 5.2 : 8) + patch * (mini ? 14 : 22) + corner * 17
                    let cover = falloff(inner / depth)
                    let diagonal = noise((x + y * 0.78) * 0.39, y * 0.16, salt: 83)
                    let cross = noise((x - y * 0.68) * 0.43, y * 0.19, salt: 96)
                    let primary = falloff(abs(diagonal - 0.5) / 0.105)
                    let secondary = falloff(abs(cross - 0.5) / 0.105)
                    let direction = falloff((coarse - 0.42) / 0.17)
                    let needles = primary * direction + secondary * (1 - direction)
                    let crystal = needles * needles * falloff(1 - patch)
                    let powder = patch * (0.13 + 0.09 * corner + 0.09 * fleck)
                    alpha = cover * (powder + (mini ? 0.35 : 0.22) * crystal)
                }

                let a = alpha * opacityScale * min(1, inner * 1.8 + 0.25)
                guard a >= 1 / 255 else { continue }
                let index = (row * width + column) * 4
                let silver = (dark ? 0.83 : 0.68) + fleck * 0.13
                pixels[index] = UInt8(255 * a * silver)
                pixels[index + 1] = UInt8(255 * a * min(1, silver + 0.08))
                pixels[index + 2] = UInt8(255 * a * min(1, silver + 0.16))
                pixels[index + 3] = UInt8(255 * a)
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: colorSpace,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func falloff(_ distance: Double) -> Double {
        let t = max(0, min(1, distance))
        return 1 - t * t * (3 - 2 * t)
    }

    private static func noise(_ x: Double, _ y: Double, salt: Int) -> Double {
        let ix = Int(floor(x))
        let iy = Int(floor(y))
        let tx = 1 - falloff(x - Double(ix))
        let ty = 1 - falloff(y - Double(iy))
        let upper = unit(ix, iy, salt: salt) * (1 - tx) + unit(ix + 1, iy, salt: salt) * tx
        let lower = unit(ix, iy + 1, salt: salt) * (1 - tx) + unit(ix + 1, iy + 1, salt: salt) * tx
        return upper * (1 - ty) + lower * ty
    }

    private static func unit(_ x: Int, _ y: Int, salt: Int) -> Double {
        var seed = UInt32(truncatingIfNeeded: (x &* 73_856_093) ^ (y &* 19_349_663) ^ (salt &* 83_492_791))
        seed = (seed ^ (seed >> 16)) &* 0x7feb352d
        seed = (seed ^ (seed >> 15)) &* 0x846ca68b
        return Double((seed ^ (seed >> 16)) & 0xffff) / 65_535
    }
}
