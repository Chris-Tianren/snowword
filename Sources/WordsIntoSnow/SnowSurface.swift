import SpriteKit

enum SnowClump: CaseIterable {
    case round, oval, ledge, slab

    fileprivate var aspect: CGFloat {
        switch self {
        case .round: return 0.96
        case .oval: return 0.78
        case .ledge: return 0.75
        case .slab: return 0.69
        }
    }

    private var sizeScale: CGFloat {
        switch self {
        case .round: return 1.02
        case .oval: return 1.12
        case .ledge: return 1.17
        case .slab: return 1.22
        }
    }

    func fallSize(for area: CGFloat) -> CGSize {
        let width = min(24, sqrt(max(0, area)) * sizeScale)
        return CGSize(width: width, height: width * aspect)
    }
}

struct DockSpill {
    struct Piece {
        let shape: SnowClump?
        let area: CGFloat

        var size: CGSize {
            if let shape { return shape.fallSize(for: area) }
            let width = min(4.4, max(2, sqrt(area) * 0.42))
            return CGSize(width: width, height: width * 0.75)
        }
    }

    private var mass: CGFloat = 0
    private var age: CGFloat = 0

    mutating func gather(_ amount: CGFloat, elapsed: CGFloat) -> CGFloat {
        mass += amount
        guard mass > 0 else { return 0 }
        age += elapsed
        // Gather scattered grains before releasing a small clump. A loaded
        // edge breaks away sooner, while a dusting can wait for more snow.
        guard (mass >= 170 && age >= 0.48) || (mass >= 48 && age >= 1.25) else { return 0 }
        let batch = mass
        self = DockSpill()
        return batch
    }

    static func pieces(for amount: CGFloat) -> [Piece] {
        switch amount {
        case ...8:
            return []
        case ..<75:
            return [Piece(shape: nil, area: amount * 0.22)]
        case ..<170:
            let shape: SnowClump = amount < 115 ? .round : .oval
            return [Piece(shape: shape, area: amount * 0.68),
                    Piece(shape: nil, area: amount * 0.09)]
        default:
            let ball: SnowClump = Bool.random() ? .round : .oval
            let block: SnowClump = Bool.random() ? .slab : .ledge
            var pieces = [
                Piece(shape: block, area: amount * (amount >= 360 ? 0.49 : 0.64)),
                Piece(shape: ball, area: amount * 0.28),
                Piece(shape: nil, area: min(amount * 0.055, 70))
            ]
            if amount >= 360 {
                pieces.append(Piece(shape: ball == .round ? .oval : .round, area: amount * 0.14))
                pieces.append(Piece(shape: nil, area: 18))
            }
            return pieces
        }
    }
}

extension SnowMask {
    static let reliefPadding = 4
    static let letteringBevelWidth = 8.8

    var reliefSize: CGSize {
        CGSize(width: width + 2 * Self.reliefPadding, height: height + 2 * Self.reliefPadding)
    }

    func texture(bevelWidth: Double = 6.6) -> SKTexture? {
        reliefImage(bevelWidth: bevelWidth).map { SKTexture(cgImage: $0) }
    }

    /// Rasterizes the same silhouette used by cuts, with directional shading and fine ice-grain detail.
    func reliefImage(bevelWidth: Double = 6.6) -> CGImage? {
        let pad = Self.reliefPadding
        let columns = width + pad * 2
        let rows = height + pad * 2
        var samples = [UInt8](repeating: 0, count: columns * rows)
        for y in 0..<height {
            let start = (y + pad) * columns + pad
            samples.replaceSubrange(start..<(start + width), with: pixels[(y * width)..<((y + 1) * width)])
        }
        let inside = distances(samples: samples, width: columns, height: rows, towardSnow: false)
        let outside = distances(samples: samples, width: columns, height: rows, towardSnow: true)
        var rgba = [UInt8](repeating: 0, count: columns * rows * 4)
        for y in 1..<(rows - 1) {
            for x in 1..<(columns - 1) {
                let index = y * columns + x
                let target = ((rows - 1 - y) * columns + x) * 4
                if samples[index] == 0 {
                    let rim = max(0, 1.7 - outside[index]) / 0.7
                    let shadeDistance = outside[min(rows - 1, y + 2) * columns + max(0, x - 1)]
                    let shadow = max(0, 2.25 - shadeDistance) * 10
                    let alpha = Int(min(1, rim) * 82 + shadow)
                    rgba[target] = UInt8(91 * alpha / 255)
                    rgba[target + 1] = UInt8(116 * alpha / 255)
                    rgba[target + 2] = UInt8(143 * alpha / 255)
                    rgba[target + 3] = UInt8(alpha)
                    continue
                }

                let depth = inside[index]
                let directional = inside[index + columns - 1] - inside[index - columns + 1]
                let edge = max(0, 1 - (depth - 1) / bevelWidth)
                let turn = max(-1, min(1, directional / 1.9))
                let drift = smoothNoise(x, y, scale: 13) * 4.5
                let small = smoothNoise(x, y, scale: 5) * 2.7 + noise(x, y) * 1.1
                let crystal = noise(x / 15 + 42, y / 17 - 13) > 0.88
                let facetX = x % 15 - 7
                let facetY = y % 17 - 8
                let glint = crystal && depth >= 3 && abs(facetX * 2 - facetY) <= 1 && abs(facetY) < 3 ? 8.0 : 0
                let fracture = samples[index] == 3 ? 78.0 : samples[index] == 2 ? 48.0 : 0
                let face = 246 + drift + small + glint - fracture
                let light = (turn * -15 - 11) * edge * (0.68 + 0.32 * edge)
                let alpha = depth <= 1.01 ? 235 : 255
                let cool = 0.16 + (0.30 + max(0, turn + 0.5)) * edge
                let warm = max(0, -turn - 0.35) * edge * 5 + glint * 0.34
                rgba[target] = UInt8(clamping: Int(face + light - 1 - cool * 7 + warm) * alpha / 255)
                rgba[target + 1] = UInt8(clamping: Int(face + light + 1) * alpha / 255)
                rgba[target + 2] = UInt8(clamping: Int(face + light + 3 + cool * 5 - warm * 0.9) * alpha / 255)
                rgba[target + 3] = UInt8(alpha)
            }
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: columns * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func flake(seed: Int) -> SnowMask {
        let size = 23
        let samples = (0..<(size * size)).map { index -> UInt8 in
            let x = Double(index % size - size / 2)
            let y = Double(index / size - size / 2)
            let angle = atan2(y, x)
            let phase = Double(seed)
            let radius = 8.7 + sin(angle * 3 + phase) * 1.1 + cos(angle * 5 - phase) * 0.75
                + sin(angle * 8 + phase) * 0.35
            return hypot(x, y) < radius ? 1 : 0
        }
        return SnowMask(width: size, height: size, pixels: samples)
    }

    static func clump(_ shape: SnowClump, seed: Int) -> SnowMask {
        let width = shape == .round ? 39 : shape == .oval ? 52 : 74
        let height = Int(Double(width) * Double(shape.aspect))
        let phase = Double(seed) * 1.75
        let samples = (0..<(width * height)).map { index -> UInt8 in
            let x = 2 * Double(index % width) / Double(width - 1) - 1
            let y = 2 * Double(index / width) / Double(height - 1) - 1
            if shape == .round || shape == .oval {
                let angle = atan2(y, x)
                let rim = 0.84 + 0.11 * sin(3 * angle + phase) + 0.044 * cos(5 * angle - phase)
                return hypot(x, y * 1.02) < rim ? 1 : 0
            }
            let shoulder = sqrt(max(0, 1 - pow(x / 0.95, 2)))
            let center = sin(x * 3.4 + phase) * (shape == .slab ? 0.23 : 0.12)
            let ridges = cos(x * 8.1 + phase) * 0.17 + sin(x * 14 - phase) * 0.07
            let crest = center + shoulder * (shape == .ledge ? 0.82 + ridges : 0.70 + ridges * 0.72)
            let foot = center - shoulder * (0.66 + sin(x * 5.5 + phase) * 0.11)
            return shoulder > 0 && y >= foot && y <= crest ? 1 : 0
        }
        return SnowMask(width: width, height: height, pixels: samples)
    }

    private func smoothNoise(_ x: Int, _ y: Int, scale: Int) -> Double {
        let gx = x / scale
        let gy = y / scale
        let fx = Double(x % scale) / Double(scale)
        let fy = Double(y % scale) / Double(scale)
        let u = fx * fx * (3 - 2 * fx)
        let v = fy * fy * (3 - 2 * fy)
        let near = noise(gx, gy) * (1 - u) + noise(gx + 1, gy) * u
        let far = noise(gx, gy + 1) * (1 - u) + noise(gx + 1, gy + 1) * u
        return near * (1 - v) + far * v
    }

    private func distances(samples: [UInt8], width: Int, height: Int, towardSnow: Bool) -> [Double] {
        var map: [Double] = samples.map { ($0 != 0) == towardSnow ? 0 : 12 }
        let diagonal = 1.414
        for y in 1..<height {
            for x in 1..<(width - 1) {
                let i = y * width + x
                map[i] = min(map[i], map[i - 1] + 1, map[i - width] + 1,
                             map[i - width - 1] + diagonal, map[i - width + 1] + diagonal)
            }
        }
        for y in stride(from: height - 2, through: 0, by: -1) {
            for x in stride(from: width - 2, through: 1, by: -1) {
                let i = y * width + x
                map[i] = min(map[i], map[i + 1] + 1, map[i + width] + 1,
                             map[i + width - 1] + diagonal, map[i + width + 1] + diagonal)
            }
        }
        return map
    }

    private func noise(_ x: Int, _ y: Int) -> Double {
        var value = UInt32(truncatingIfNeeded: (x &* 183_631_190) ^ (y &* 297_121_507))
        value = (value ^ (value >> 16)) &* 0x7feb352d
        value = (value ^ (value >> 15)) &* 0x846ca68b
        return Double((value ^ (value >> 16)) & 255) / 127.5 - 1
    }
}

/// Dendrites and plates catch the light like ice. Aggregates scatter light
/// through their grains. Defocused flakes represent snow outside the focal plane.
enum FallingSnow: CaseIterable {
    case dendrite, plate, aggregate, defocused

    static func sample() -> Self {
        switch Int.random(in: 0..<100) {
        case 0..<17: return .dendrite
        case 17..<26: return .plate
        case 26..<64: return .aggregate
        default: return .defocused
        }
    }

    var diameter: ClosedRange<CGFloat> {
        switch self {
        case .dendrite: return 7...13
        case .plate: return 4...8
        case .aggregate: return 5...12
        case .defocused: return 5...17
        }
    }

    var fallSpeed: ClosedRange<CGFloat> {
        switch self {
        case .dendrite: return 40...65
        case .plate: return 38...62
        case .aggregate: return 57...92
        case .defocused: return 43...87
        }
    }

    var opacity: ClosedRange<CGFloat> {
        switch self {
        case .dendrite, .plate: return 0.65...0.94
        case .aggregate: return 0.61...0.94
        case .defocused: return 0.53...0.83
        }
    }

    var flutter: CGFloat {
        switch self {
        case .dendrite, .plate: return 1
        case .aggregate: return 0.48
        case .defocused: return 0.30
        }
    }

    func texture(seed: Int) -> SKTexture? {
        let extent = 48
        guard let context = CGContext(data: nil, width: extent, height: extent,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let center = CGPoint(x: 24, y: 24)
        switch self {
        case .dendrite, .plate:
            drawCrystal(in: context, at: center, seed: seed)
        case .aggregate, .defocused:
            drawSoftFlake(in: context, at: center, seed: seed)
        }
        return context.makeImage().map { SKTexture(cgImage: $0) }
    }

    private func drawCrystal(in context: CGContext, at center: CGPoint, seed: Int) {
        let crystal = CGMutablePath()
        let angleOffset = CGFloat(seed) * 0.37
        for arm in 0..<6 {
            let angle = CGFloat(arm) * .pi / 3 + angleOffset
            let length = CGFloat(15 + ((seed + 2) * (arm + 3)) % 6)
            func along(_ distance: CGFloat) -> CGPoint {
                center.offset(x: cos(angle) * distance, y: sin(angle) * distance)
            }
            if self == .plate {
                if arm == 0 { crystal.move(to: along(length * 0.76)) }
                else { crystal.addLine(to: along(length * 0.76)) }
                continue
            }
            crystal.move(to: center)
            crystal.addLine(to: along(length))
            let forks: [CGFloat] = seed.isMultiple(of: 2) ? [0.48, 0.73] : [0.56]
            for fork in forks {
                let root = along(length * fork)
                for side: CGFloat in [-1, 1] {
                    let direction = angle + side * 0.89
                    let reach = length * (0.58 - fork * 0.49)
                    crystal.move(to: root)
                    crystal.addLine(to: root.offset(x: cos(direction) * reach, y: sin(direction) * reach))
                }
            }
        }
        if self == .plate {
            crystal.closeSubpath()
            context.setFillColor(red: 0.92, green: 0.97, blue: 1, alpha: 0.64)
            context.addPath(crystal)
            context.fillPath()
        }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(red: 0.32, green: 0.44, blue: 0.57, alpha: 0.47)
        context.setLineWidth(3.3)
        context.addPath(crystal)
        context.strokePath()
        context.setStrokeColor(red: seed.isMultiple(of: 3) ? 0.96 : 0.98, green: 0.99, blue: 1, alpha: 0.97)
        context.setLineWidth(self == .plate ? 2.25 : 1.85)
        context.addPath(crystal)
        context.strokePath()
    }

    private func drawSoftFlake(in context: CGContext, at center: CGPoint, seed: Int) {
        let soft = self == .defocused
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        func glow(at point: CGPoint, radius: CGFloat, color: [CGFloat], opacity: CGFloat) {
            let stops = color + [opacity] + color + [opacity * 0.58] + color + [0]
            guard let gradient = CGGradient(colorSpace: space, colorComponents: stops,
                                            locations: [0, 0.48, 1], count: 3) else { return }
            context.drawRadialGradient(gradient, startCenter: point, startRadius: 0,
                                       endCenter: point, endRadius: radius, options: [])
        }

        glow(at: center.offset(x: 1.8, y: -1.6), radius: soft ? 22 : 18,
             color: [0.39, 0.49, 0.61], opacity: soft ? 0.29 : 0.50)
        let grainCount = soft ? 3 : 7
        for grain in 0..<grainCount {
            let angle = CGFloat(grain) * 2.40 + CGFloat(seed) * 0.91
            let distance = CGFloat((grain * 7 + seed * 5) % 12)
            let point = center.offset(x: cos(angle) * distance, y: sin(angle) * distance)
            let radius = CGFloat((grain * 5 + seed * 3) % 8) + (soft ? 10 : 5)
            let highlight = grain == 0 && seed.isMultiple(of: 3)
            glow(at: point, radius: radius, color: highlight ? [0.99, 0.99, 1] : [0.93, 0.97, 1],
                 opacity: soft ? 0.37 : 0.83)
        }
    }
}

/// Paints a narrow moving snow layer into a bounded image. Replacing a texture
/// avoids retessellating nearly coincident edges in a live SpriteKit shape.
final class SoftSnowLayer {
    let sprite = SKSpriteNode()
    private var backing: CGContext?
    private var extent = CGSize.zero
    private let scale: CGFloat = 1.25

    init() {
        sprite.anchorPoint = .zero
        sprite.isHidden = true
    }

    func hide() {
        sprite.isHidden = true
    }

    func paint(in bounds: CGRect, draw: (CGContext) -> Void) {
        let bounds = bounds.integral
        guard bounds.width > 0, bounds.height > 0 else { hide(); return }
        if extent != bounds.size {
            extent = bounds.size
            backing = CGContext(data: nil, width: Int(ceil(bounds.width * scale)),
                                height: Int(ceil(bounds.height * scale)), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let context = backing else { hide(); return }
        context.clear(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.saveGState()
        context.scaleBy(x: CGFloat(context.width) / bounds.width, y: CGFloat(context.height) / bounds.height)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        draw(context)
        context.restoreGState()
        guard let image = context.makeImage() else { hide(); return }
        sprite.texture = SKTexture(cgImage: image)
        sprite.position = bounds.origin
        sprite.size = bounds.size
        sprite.isHidden = false
    }
}
