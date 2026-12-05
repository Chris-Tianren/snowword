import CoreGraphics
import Foundation

/// Positions are normalized, from (0, 0) at the top left to (1, 1).
enum SnowfieldStrokeSample {
    case began(CGPoint)
    case moved(CGPoint)
    case ended(CGPoint?)
}

struct SnowfieldBrush {
    private static let radius = 15.0
    var spacing = 2.3
    var interpolate = true
    var minMove = 0.0
    let extent: CGSize
    let width: Int
    let height: Int
    private(set) var heights: [Float16]
    private var dirtyRegion: CGRect
    private var initial: [Float16]
    private var closest: [Float16]
    private var strokeIDs: [UInt32]
    private var strokeID: UInt32 = 0
    private var previous: CGPoint?
    private var distanceToDab = 2.3

    init(extent: CGSize) {
        self.extent = extent
        // Bound the height map independently of the Retina drawable.
        let scale = min(1.35, 2048 / max(extent.width, extent.height),
                        sqrt(2_200_000 / (extent.width * extent.height)))
        width = max(1, Int(ceil(extent.width * scale)))
        height = max(1, Int(ceil(extent.height * scale)))
        heights = .init(repeating: 0, count: width * height)
        initial = .init(repeating: 0, count: width * height)
        closest = .init(repeating: 0, count: width * height)
        strokeIDs = .init(repeating: 0, count: width * height)
        dirtyRegion = CGRect(x: 0, y: 0, width: width, height: height)
    }

    @discardableResult
    mutating func receive(_ sample: SnowfieldStrokeSample) -> Bool {
        switch sample {
        case .began(let position):
            guard let point = point(for: position) else { previous = nil; return false }
            strokeID &+= 1
            if strokeID == 0 {
                strokeIDs = .init(repeating: 0, count: width * height)
                strokeID = 1
            }
            previous = point
            distanceToDab = spacing
            dab(at: point)
            return true
        case .moved(let position):
            return point(for: position).map { trace(to: $0) } ?? false
        case .ended(let position):
            if let position, let point = point(for: position), previous != nil {
                trace(to: point)
                dab(at: point)
                previous = nil
                return true
            }
            previous = nil
            return false
        }
    }

    /// Brush a soft swath into the existing relief, weighted by distance travelled.
    @discardableResult
    mutating func erase(from start: CGPoint, to end: CGPoint) -> Bool {
        guard let a = point(for: start), let b = point(for: end) else { return false }
        let length = hypot(b.x-a.x, b.y-a.y)
        guard length > 0.1 else { return false }
        let count = max(1, Int(ceil(length / 8)))
        let strength = Float(1 - exp(-length / Double(count) / 18))
        let radius = 40.0
        let sx = Double(width) / extent.width, sy = Double(height) / extent.height
        for step in 0..<count {
            let t = (Double(step) + 0.5) / Double(count)
            let x = a.x + (b.x-a.x)*t, y = a.y + (b.y-a.y)*t
            let left = max(0, Int((x-radius)*sx)), right = min(width-1, Int((x+radius)*sx))
            let top = max(0, Int((y-radius)*sy)), bottom = min(height-1, Int((y+radius)*sy))
            for row in top...bottom {
                let dy = ((Double(row)+0.5)/sy-y)/radius
                for col in left...right {
                    let dx = ((Double(col)+0.5)/sx-x)/radius
                    let weight = Float(max(0, 1-dx*dx-dy*dy))
                    let i = row*width+col
                    heights[i] = Float16(Float(heights[i]) * (1-strength*weight*weight))
                }
            }
            dirtyRegion = dirtyRegion.union(CGRect(x: left,y: top,width: right-left+1,height: bottom-top+1))
        }
        return true
    }

    mutating func clear() {
        previous = nil
        heights = .init(repeating: 0, count: width * height)
        dirtyRegion = CGRect(x: 0, y: 0, width: width, height: height)
    }

    mutating func takeDirtyRegion() -> CGRect {
        defer { dirtyRegion = .null }
        return dirtyRegion
    }

    private func point(for position: CGPoint) -> CGPoint? {
        guard position.x.isFinite, position.y.isFinite else { return nil }
        return CGPoint(x: min(1, max(0, position.x)) * extent.width,
                       y: min(1, max(0, position.y)) * extent.height)
    }

    @discardableResult
    private mutating func trace(to end: CGPoint) -> Bool {
        guard let start = previous else { return false }
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0, length >= minMove else { return false }
        if !interpolate {
            dab(at: end)
            previous = end
            return true
        }
        let sampled = distanceToDab <= length
        while distanceToDab <= length {
            let t = distanceToDab / length
            dab(at: CGPoint(x: start.x + dx * t, y: start.y + dy * t))
            distanceToDab += spacing
        }
        distanceToDab -= length
        previous = end
        return sampled
    }

    private mutating func dab(at point: CGPoint) {
        let scaleX = CGFloat(width) / extent.width
        let scaleY = CGFloat(height) / extent.height
        let centerX = point.x * scaleX - 0.5
        let centerY = point.y * scaleY - 0.5
        let radiusX = Self.radius * scaleX
        let radiusY = Self.radius * scaleY
        let left = max(0, Int(floor(centerX - radiusX)))
        let right = min(width - 1, Int(ceil(centerX + radiusX)))
        let top = max(0, Int(floor(centerY - radiusY)))
        let bottom = min(height - 1, Int(ceil(centerY + radiusY)))
        let inverseX = Float(1 / radiusX)
        let inverseY = Float(1 / radiusY)
        for y in top...bottom {
            let dy = Float(CGFloat(y) - centerY) * inverseY
            for x in left...right {
                let dx = Float(CGFloat(x) - centerX) * inverseX
                let distance = Float16(dx * dx + dy * dy)
                guard distance < 1 else { continue }
                let index = y * width + x
                // Use the nearest dab of the current stroke. A later stroke can displace
                // the snow again even if it follows the same path.
                if strokeIDs[index] != strokeID {
                    strokeIDs[index] = strokeID
                    initial[index] = heights[index]
                } else if distance >= closest[index] {
                    continue
                }
                closest[index] = distance
                let original = Float(initial[index])
                let d = Float(distance)
                // Contact imposes a rounded floor relative to the untouched surface.
                // Only previously compacted snow yields a little farther under another pass.
                let contact = max(0, 1 - d / 0.59)
                let packed = min(1, max(0, -original / 6.0))
                let floor = -(5.65 + 0.65 * packed) * contact * contact
                let bed = min(original, floor)

                // Cut through an existing lip. Loose powder can bank up on the shoulders,
                // with progressively less available where a previous groove crosses them.
                let shoulder = Self.smooth(d, from: 0.25, to: 0.54) * (1 - Self.smooth(d, from: 0.54, to: 1))
                let loose = 1 - Self.smooth(-original, from: 0, to: 1.4)
                let oldBank = max(0, original) * Self.smooth(d, from: 0.34, to: 0.72)
                heights[index] = Float16(bed + max(oldBank, 1.45 * shoulder * loose))
            }
        }
        dirtyRegion = dirtyRegion.union(CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1))
    }

    private static func smooth(_ value: Float, from low: Float, to high: Float) -> Float {
        let t = min(1, max(0, (value - low) / (high - low)))
        return t * t * (3 - 2 * t)
    }
}
