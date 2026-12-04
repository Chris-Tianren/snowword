import CoreGraphics
import SpriteKit

struct SnowMask {
    struct Outline {
        let path: CGPath
        let glyph: UInt8
    }

    var origin: CGPoint
    let width: Int
    let height: Int
    var pixels: [UInt8]
    private let glyphs: [UInt8]

    init(origin: CGPoint = .zero, width: Int, height: Int, pixels: [UInt8], glyphs: [UInt8] = []) {
        self.origin = origin
        self.width = width
        self.height = height
        self.pixels = pixels
        self.glyphs = glyphs
    }

    init(paths: [CGPath]) {
        self.init(outlines: paths.map { Outline(path: $0, glyph: 1) })
    }

    init(outlines: [Outline]) {
        let bounds = outlines.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }.integral
        let valid = !bounds.isNull && !bounds.isEmpty
        origin = valid ? bounds.origin : .zero
        width = valid ? Int(bounds.width) : 1
        height = valid ? Int(bounds.height) : 1
        let columns = width
        let rows = height
        guard valid, let context = CGContext(data: nil, width: columns, height: rows,
                                             bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceGray(),
                                             bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else {
            pixels = Array(repeating: 0, count: columns * rows)
            glyphs = []
            return
        }
        context.setShouldAntialias(false)
        context.translateBy(x: -origin.x, y: -origin.y)
        for outline in outlines {
            context.setFillColor(gray: CGFloat(outline.glyph) / 255, alpha: 1)
            context.addPath(outline.path)
            context.fillPath()
        }
        let stride = context.bytesPerRow
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        let labels = (0..<(columns * rows)).map { index in
            bytes[(rows - 1 - index / columns) * stride + index % columns]
        }
        glyphs = labels
        pixels = labels.map { $0 == 0 ? 0 : 1 }
    }

    var area: Int { pixels.reduce(0) { $0 + ($1 == 0 ? 0 : 1) } }
    var size: CGSize { CGSize(width: width, height: height) }

    subscript(x: Int, y: Int) -> UInt8 {
        guard x >= 0, x < width, y >= 0, y < height else { return 0 }
        return pixels[y * width + x]
    }

    func contains(local point: CGPoint) -> Bool {
        self[Int(floor(point.x)), Int(floor(point.y))] != 0
    }

    func occupiedPoint(near point: CGPoint) -> CGPoint? {
        pixels.indices.lazy.filter { pixels[$0] != 0 }.min { a, b in
            let pa = center(of: a)
            let pb = center(of: b)
            return pa.distanceSquared(to: point) < pb.distanceSquared(to: point)
        }.map { center(of: $0) }
    }

    func upperStrokePoint(for glyph: UInt8?) -> CGPoint? {
        func matches(_ index: Int) -> Bool {
            pixels[index] != 0 && (glyph == nil || self.glyph(at: index) == glyph)
        }
        guard let first = pixels.indices.first(where: matches),
              let last = pixels.indices.last(where: matches) else { return nil }
        let top = last / width
        let depth = max(2, (top - first / width) / 7)
        // Step into the stroke from its cap, then center the tip across that row.
        for row in max(first / width, top - depth)...top {
            let start = row * width
            guard let right = (start..<(start + width)).last(where: matches) else { continue }
            var left = right
            while left > start, matches(left - 1) { left -= 1 }
            return center(of: (left + right) / 2)
        }
        return nil
    }

    @discardableResult
    mutating func mark(from start: CGPoint, to end: CGPoint, radius: CGFloat, value: UInt8) -> Bool {
        let minX = max(0, Int(floor(min(start.x, end.x) - radius)))
        let maxX = min(width - 1, Int(ceil(max(start.x, end.x) + radius)))
        let minY = max(0, Int(floor(min(start.y, end.y) - radius)))
        let maxY = min(height - 1, Int(ceil(max(start.y, end.y) + radius)))
        guard minX <= maxX, minY <= maxY else { return false }
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        var changed = false
        for y in minY...maxY {
            for x in minX...maxX {
                let index = y * width + x
                guard pixels[index] != 0, pixels[index] != value else { continue }
                let point = center(of: index)
                let along = (point.x - start.x) * dx + (point.y - start.y) * dy
                let t = lengthSquared == 0 ? 0 : max(0, min(1, along / lengthSquared))
                let nearest = CGPoint(x: start.x + t * dx, y: start.y + t * dy)
                if point.distanceSquared(to: nearest) <= radius * radius {
                    pixels[index] = value
                    changed = true
                }
            }
        }
        return changed
    }

    func components() -> [SnowMask] {
        var remaining = pixels
        var result: [SnowMask] = []
        for start in remaining.indices where remaining[start] != 0 {
            var queue = [start]
            remaining[start] = 0
            var head = 0
            while head < queue.count {
                let index = queue[head]
                head += 1
                let x = index % width
                let y = index / width
                // A diagonal point contact is too weak to hold a snow block.
                let neighbors = [
                    x > 0 ? index - 1 : -1,
                    x + 1 < width ? index + 1 : -1,
                    y > 0 ? index - width : -1,
                    y + 1 < height ? index + width : -1
                ]
                for neighbor in neighbors where neighbor >= 0 && remaining[neighbor] != 0 {
                    remaining[neighbor] = 0
                    queue.append(neighbor)
                }
            }
            result.append(crop(to: queue))
        }
        return result
    }

    func glyph(at point: CGPoint) -> UInt8? {
        guard contains(local: point) else { return nil }
        return glyph(at: Int(point.y.rounded(.down)) * width + Int(point.x.rounded(.down)))
    }

    func belongsOnly(to glyph: UInt8) -> Bool {
        pixels.indices.allSatisfy { pixels[$0] == 0 || self.glyph(at: $0) == glyph }
    }

    func split(glyph target: UInt8) -> (struck: [SnowMask], attached: [SnowMask]) {
        var struck: [Int] = []
        var attached: [Int] = []
        for index in pixels.indices where pixels[index] != 0 {
            if glyph(at: index) == target {
                struck.append(index)
            } else {
                attached.append(index)
            }
        }
        return (struck.isEmpty ? [] : crop(to: struck).components(),
                attached.isEmpty ? [] : crop(to: attached).components())
    }

    /// A small splintered zone at the blow, with uneven cracks reaching into larger lobes.
    func impactFragments(at contact: CGPoint) -> [SnowMask] {
        let occupied = pixels.indices.filter { pixels[$0] != 0 }
        guard occupied.count > 24, let hit = occupiedPoint(near: contact) else {
            return occupied.isEmpty ? [] : [self]
        }
        let average = occupied.reduce(CGPoint.zero) { sum, index in
            let point = center(of: index)
            return sum.offset(x: point.x, y: point.y)
        }
        let centroid = CGPoint(x: average.x / CGFloat(occupied.count),
                               y: average.y / CGFloat(occupied.count))
        let bearing = atan2(centroid.y - hit.y, centroid.x - hit.x)
        let radius = min(32, max(8, sqrt(CGFloat(occupied.count)) * 0.41))
        var groups = [[Int]](repeating: [], count: 7)
        for index in occupied {
            let point = center(of: index)
            let dx = point.x - hit.x
            let dy = point.y - hit.y
            let distance = hypot(dx, dy)
            let angle = atan2(sin(atan2(dy, dx) - bearing), cos(atan2(dy, dx) - bearing))
            let brokenEdge = radius * (0.91 + 0.19 * sin(angle * 3.2 + hit.x * 0.08))
            let group: Int
            if distance < brokenEdge {
                group = 1 + min(3, max(0, Int((angle + .pi) / (.pi / 2))))
            } else {
                let bend = sin(distance * 0.16 + hit.y * 0.08) * 0.11
                group = angle < -0.69 + bend ? 5 : angle > 0.62 + bend ? 6 : 0
            }
            groups[group].append(index)
        }
        return groups.flatMap { $0.isEmpty ? [] : crop(to: $0).components() }
    }

    func topEdge() -> [Int] {
        (0..<width).map { x in
            (0..<height).reversed().first { self[x, $0] != 0 }.map { $0 + 1 } ?? -1
        }
    }

    private func glyph(at index: Int) -> UInt8 {
        glyphs.isEmpty ? 1 : glyphs[index]
    }

    private func center(of index: Int) -> CGPoint {
        CGPoint(x: CGFloat(index % width) + 0.5, y: CGFloat(index / width) + 0.5)
    }

    private func crop(to indices: [Int]) -> SnowMask {
        var minX = width - 1
        var maxX = 0
        var minY = height - 1
        var maxY = 0
        for index in indices {
            let x = index % width
            let y = index / width
            minX = min(minX, x)
            maxX = max(maxX, x)
            minY = min(minY, y)
            maxY = max(maxY, y)
        }
        let columns = maxX - minX + 1
        let rows = maxY - minY + 1
        var cropped = [UInt8](repeating: 0, count: columns * rows)
        var labels = cropped
        for index in indices {
            let x = index % width - minX
            let y = index / width - minY
            cropped[y * columns + x] = pixels[index]
            labels[y * columns + x] = glyph(at: index)
        }
        return SnowMask(origin: CGPoint(x: origin.x + CGFloat(minX), y: origin.y + CGFloat(minY)),
                        width: columns, height: rows, pixels: cropped, glyphs: labels)
    }
}

extension CGPoint {
    func distanceSquared(to point: CGPoint) -> CGFloat {
        let dx = x - point.x
        let dy = y - point.y
        return dx * dx + dy * dy
    }

    func offset(x dx: CGFloat, y dy: CGFloat) -> CGPoint {
        CGPoint(x: x + dx, y: y + dy)
    }
}
