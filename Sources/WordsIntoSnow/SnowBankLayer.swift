import SpriteKit

/// Shades the same height profile used for contact. Powder and grain are fixed
/// in scene space so the snow does not shimmer when the profile settles.
final class SnowBankLayer {
    let sprite = SKSpriteNode()

    // One unmasked raster per bank. Glass is applied only to the output copy.
    private var previous: [Column] = []
    private var origin = CGPoint.zero
    private var raw = Data()
    private var lastGlass: CGRect?
    private(set) var shadedColumns = 0
    var inspectRaster: ((Data) -> Void)?

    private struct Column: Equatable {
        let base: CGFloat
        let crest: CGFloat
        let light: CGFloat
        let compression: CGFloat
    }

    init() {
        sprite.anchorPoint = .zero
        sprite.isHidden = true
    }

    func hide() {
        sprite.isHidden = true
    }

    func paint(from left: CGFloat, through right: CGFloat, base: (CGFloat) -> CGFloat,
               height: (CGFloat) -> CGFloat, foregroundGlass: CGRect?) {
        let scale: CGFloat = 1.5
        // Align the raster to scene space even when its visible bounds expand.
        let firstX = Int(floor(left * scale))
        let width = Int(ceil(right * scale)) - firstX
        guard width > 0 else { hide(); return }

        let columns = (0..<width).map { index in
            let sample = (CGFloat(firstX + index) + 0.5) / scale
            let x = min(right, max(left, sample))
            let bottom = base(x)
            let depth = height(x)
            let a = max(left, x - 5)
            let b = min(right, x + 5)
            let slope = (base(b) + height(b) - base(a) - height(a)) / max(1, b - a)
            let grain = sin(x * 0.57 + 1.7) * 0.64 + sin(x * 1.49 - 1.1) * 0.36
            let crest = bottom + depth + min(0.48, depth * 0.12) * grain
            return Column(base: bottom, crest: crest, light: max(-0.38, min(0.38, slope)),
                          compression: min(1, depth / 11))
        }
        guard let lowest = columns.min(by: { $0.base < $1.base })?.base,
              let highest = columns.max(by: { $0.crest < $1.crest })?.crest else {
            hide()
            return
        }
        let firstY = Int(floor(lowest * scale))
        let rows = max(1, Int(ceil(highest * scale)) - firstY)
        let position = CGPoint(x: CGFloat(firstX) / scale, y: CGFloat(firstY) / scale)
        let reuse = position == origin && previous.count == width && raw.count == width * rows * 4
        shadedColumns = 0
        sprite.position = position
        if reuse && previous == columns && lastGlass == foregroundGlass && sprite.texture != nil {
            sprite.isHidden = false
            return
        }
        var pixels = reuse ? raw : Data(count: width * rows * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let bytes = buffer.bindMemory(to: UInt8.self)
            for (index, column) in columns.enumerated() {
                if reuse {
                    let old = previous[index]
                    if column == old { continue }
                    // Clear the old silhouette, including pixels exposed by melting.
                    let low = max(0, Int(floor(old.base * scale)) - firstY)
                    let high = min(rows, Int(ceil(old.crest * scale)) - firstY)
                    for row in low..<max(low, high) {
                        let offset = ((rows - 1 - row) * width + index) * 4
                        for channel in 0..<4 { bytes[offset + channel] = 0 }
                    }
                }
                shadedColumns += 1
                let depth = column.crest - column.base
                guard depth > 0.04 else { continue }
                let bottom = max(0, Int(floor(column.base * scale)) - firstY)
                let top = min(rows, Int(ceil(column.crest * scale)) - firstY)
                for row in bottom..<top {
                    let y = CGFloat(row + firstY) / scale
                    let covered = min(y + 1 / scale, column.crest) - max(y, column.base)
                    guard covered > 0 else { continue }
                    let belowCrest = max(0, column.crest - y - 0.5 / scale)
                    let grain = Self.grain(firstX + index, firstY + row)
                    // Diffuse light penetrates the powder. Thicker banks have
                    // a softly rounded face and a short contact shadow.
                    let falloff = min(1, belowCrest / max(3, depth * 0.68))
                    let diffuse = falloff * (2 - falloff)
                    let aboveBase = max(0, depth - belowCrest)
                    let contact = max(0, 1 - aboveBase / 2.7)
                    let shade = 250 + column.light * 15 - diffuse * (6 + 8 * column.compression)
                        - contact * contact * (2 + 5 * column.compression) + grain * 1.8
                    let fleck = max(0, grain - 0.86) * 37 * (1 - 0.62 * diffuse)
                    let warm = (max(0, column.light) * 4 + fleck * 0.23) * (1 - diffuse)
                    let cool = 2.2 + (2.1 + max(0, -column.light) * 4) * diffuse + contact
                    let powder = min(1, depth / 1.7)
                    let alpha = min(1, covered * scale) * (0.24 + 0.74 * powder)
                    let offset = ((rows - 1 - row) * width + index) * 4
                    bytes[offset] = UInt8(max(0, min(255, shade + fleck + warm - 1.35 * cool)) * alpha)
                    bytes[offset + 1] = UInt8(max(0, min(255, shade + fleck + warm * 0.2 - 0.15 * cool)) * alpha)
                    bytes[offset + 2] = UInt8(max(0, min(255, shade + fleck + cool - warm)) * alpha)
                    bytes[offset + 3] = UInt8(255 * alpha)
                }
            }
        }
        let unmasked = pixels
        if let glass = foregroundGlass {
            pixels.withUnsafeMutableBytes { buffer in
                let bytes = buffer.bindMemory(to: UInt8.self)
                // Only modify the handful of columns under the glass. Its lowermost rim stays in the snow.
                let begin = max(0, Int(floor(glass.minX * scale)) - firstX)
                let end = min(width, Int(ceil(glass.maxX * scale)) - firstX)
                for index in begin..<max(begin, end) {
                    let x = (CGFloat(firstX + index) + 0.5) / scale
                    guard let span = Self.glassOcclusion(glass, at: x) else { continue }
                    let lower = max(0, Int(floor(span.lowerBound * scale)) - firstY)
                    let upper = min(rows, Int(ceil(span.upperBound * scale)) - firstY)
                    for row in lower..<max(lower, upper) {
                        let y = CGFloat(row + firstY) / scale
                        let fraction = (min(y + 1 / scale, span.upperBound) - max(y, span.lowerBound)) * scale
                        let opacity = max(0, min(1, 1 - fraction))
                        let offset = ((rows - 1 - row) * width + index) * 4
                        for channel in 0..<4 { bytes[offset + channel] = UInt8(CGFloat(bytes[offset + channel]) * opacity) }
                    }
                }
            }
        }
        inspectRaster?(pixels)
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: width, height: rows, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { hide(); return }
        sprite.texture = SKTexture(cgImage: image)
        previous = columns
        origin = position
        raw = unmasked
        lastGlass = foregroundGlass
        sprite.size = CGSize(width: CGFloat(width) / scale, height: CGFloat(rows) / scale)
        sprite.isHidden = false
    }

    static func glassOcclusion(_ glass: CGRect, at x: CGFloat) -> ClosedRange<CGFloat>? {
        let radius = min(glass.height, glass.width) / 2
        let cap = max(glass.minX + radius, min(glass.maxX - radius, x))
        let offset = abs(cap - x)
        guard offset < radius else { return nil }
        let reach = sqrt(radius * radius - offset * offset)
        let low = max(glass.midY - reach, glass.minY + 3)
        let high = glass.midY + reach
        return low < high ? low...high : nil
    }

    private static func grain(_ x: Int, _ y: Int) -> CGFloat {
        var value = UInt32(truncatingIfNeeded: (x &* 73856093) ^ (y &* 19349663))
        value = (value ^ (value >> 16)) &* 0x7feb352d
        value = (value ^ (value >> 15)) &* 0x846ca68b
        return CGFloat((value ^ (value >> 16)) & 255) / 127.5 - 1
    }
}
