import CoreGraphics
import Foundation

/// Positions are normalized, from (0, 0) at the top left to (1, 1).
enum SnowfieldStrokeSample {
    case began(CGPoint)
    case moved(CGPoint)
    case ended(CGPoint?)
}

enum SnowfieldInput { case pointer, air }

/// Half-width and half-length axes of the palm, in normalized canvas coordinates.
struct SnowfieldPalmFootprint {
    let across: CGPoint
    let along: CGPoint
    struct Patch {
        let offset: CGPoint
        let across: CGPoint
        let along: CGPoint
    }
    var fingers: [Patch] = []
    var patches: [Patch] { [Patch(offset: .zero,across: across,along: along)] + fingers }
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
    private struct Stroke {
        var id: UInt32 = 0
        var previous: CGPoint?
        var distanceToDab = 0.0
    }

    var airTuning = AirTuning()
    private var nextStrokeID: UInt32 = 0
    private var pointer = Stroke()
    private var air = Stroke()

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
    mutating func receive(_ sample: SnowfieldStrokeSample, from input: SnowfieldInput = .pointer) -> Bool {
        var stroke = input == .air ? air : pointer
        defer {
            switch input {
            case .pointer: pointer = stroke
            case .air: air = stroke
            }
        }
        let spacing = input == .air ? airTuning.spacing : self.spacing
        let interpolate = input == .air ? airTuning.interpolate : self.interpolate
        let minMove = input == .air ? airTuning.minMove : self.minMove
        switch sample {
        case .began(let position):
            guard let point = point(for: position) else { stroke.previous = nil; return false }
            nextStrokeID &+= 1
            if nextStrokeID == 0 {
                strokeIDs = .init(repeating: 0, count: width * height)
                nextStrokeID = 1
            }
            stroke = Stroke(id: nextStrokeID, previous: point, distanceToDab: spacing)
            dab(at: point, strokeID: stroke.id)
            return true
        case .moved(let position):
            guard let point = point(for: position) else { return false }
            return trace(to: point, stroke: &stroke, spacing: spacing, interpolate: interpolate, minMove: minMove)
        case .ended(let position):
            defer { stroke.previous = nil }
            guard let position, let point = point(for: position), stroke.previous != nil else { return false }
            trace(to: point, stroke: &stroke, spacing: spacing, interpolate: interpolate, minMove: minMove)
            dab(at: point, strokeID: stroke.id)
            return true
        }
    }

    /// Brush a soft swath into the existing relief, weighted by distance travelled.
    @discardableResult
    mutating func erase(from start: CGPoint, to end: CGPoint, footprint: SnowfieldPalmFootprint) -> Bool {
        guard start.x.isFinite, start.y.isFinite, end.x.isFinite, end.y.isFinite else { return false }
        var changed = false
        for patch in footprint.patches {
            let a = CGPoint(x: (start.x+patch.offset.x)*extent.width,y: (start.y+patch.offset.y)*extent.height)
            let b = CGPoint(x: (end.x+patch.offset.x)*extent.width,y: (end.y+patch.offset.y)*extent.height)
            if erasePatch(from: a,to: b,patch: patch) { changed = true }
        }
        return changed
    }

    private mutating func erasePatch(from a: CGPoint, to b: CGPoint, patch: SnowfieldPalmFootprint.Patch) -> Bool {
        let travel = hypot(b.x-a.x,b.y-a.y)
        let u = CGPoint(x: patch.across.x*extent.width,y: patch.across.y*extent.height)
        let v = CGPoint(x: patch.along.x*extent.width,y: patch.along.y*extent.height)
        let det = u.x*v.y-u.y*v.x
        guard travel > 0.1, det.isFinite, abs(det) > 1 else { return false }
        let rx = hypot(u.x,v.x), ry = hypot(u.y,v.y)
        let sx = Double(width)/extent.width, sy = Double(height)/extent.height
        let left = max(0,Int(floor((min(a.x,b.x)-rx)*sx)))
        let right = min(width-1,Int(ceil((max(a.x,b.x)+rx)*sx)))
        let top = max(0,Int(floor((min(a.y,b.y)-ry)*sy)))
        let bottom = min(height-1,Int(ceil((max(a.y,b.y)+ry)*sy)))
        guard left <= right, top <= bottom else { return false }
        // In palm coordinates the swept ellipse is a unit-radius capsule. Visit
        // each affected texel once, even when a quick wave spans many brush widths.
        func local(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: (v.y*x-v.x*y)/det,y: (u.x*y-u.y*x)/det)
        }
        let segment = local(b.x-a.x,b.y-a.y)
        let length2 = segment.x*segment.x+segment.y*segment.y
        // A confirmed wipe should flatten the snow even on a short sweep.
        // Keep a soft fringe at the perimeter of the palm and each finger.
        let strength = Float(max(0.97,1-exp(-travel/max(5,sqrt(abs(det))*0.36))))
        var changed = false
        for row in top...bottom {
            let y = (Double(row)+0.5)/sy-a.y
            for col in left...right {
                let i = row*width+col
                guard heights[i] != 0 else { continue }
                let q = local((Double(col)+0.5)/sx-a.x,y)
                let t = min(1,max(0,(q.x*segment.x+q.y*segment.y)/length2))
                let dx = q.x-t*segment.x, dy = q.y-t*segment.y
                let weight = Float(min(1,max(0,(1-dx*dx-dy*dy)/0.45)))
                guard weight > 0 else { continue }
                let flattened = Float16(Float(heights[i]) * (1-strength*weight))
                if heights[i] != flattened {
                    heights[i] = flattened
                    changed = true
                }
            }
        }
        if changed {
            dirtyRegion = dirtyRegion.union(CGRect(x: left,y: top,width: right-left+1,height: bottom-top+1))
        }
        return changed
    }

    mutating func endStrokes() {
        pointer.previous = nil
        air.previous = nil
    }

    mutating func clear() {
        endStrokes()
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
    private mutating func trace(to end: CGPoint, stroke: inout Stroke, spacing: Double,
                                interpolate: Bool, minMove: Double) -> Bool {
        guard let start = stroke.previous else { return false }
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0, length >= minMove else { return false }
        if !interpolate {
            dab(at: end, strokeID: stroke.id)
            stroke.previous = end
            return true
        }
        let sampled = stroke.distanceToDab <= length
        while stroke.distanceToDab <= length {
            let t = stroke.distanceToDab / length
            dab(at: CGPoint(x: start.x + dx * t, y: start.y + dy * t), strokeID: stroke.id)
            stroke.distanceToDab += spacing
        }
        stroke.distanceToDab -= length
        stroke.previous = end
        return sampled
    }

    private mutating func dab(at point: CGPoint, strokeID: UInt32) {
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
