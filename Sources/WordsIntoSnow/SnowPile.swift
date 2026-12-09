import SpriteKit

/// Stores snow mass above a fixed terrain profile.
final class SnowPile {
    static let dockDepthScale: CGFloat = 2.0 / 3.0

    struct Push {
        var displaced: CGFloat = 0
        var ejected: CGFloat = 0
    }

    enum Terrain: Equatable {
        case flat
        case capsule(radius: CGFloat)
        case dock(radius: CGFloat)

        var isDock: Bool {
            if case .dock = self { return true }
            return false
        }
    }

    let node = SKNode()
    private let paint = SnowBankLayer()
    var baseY: CGFloat { frame.minY }
    var minX: CGFloat { frame.minX }
    var maxX: CGFloat { frame.maxX }
    var snowArea: CGFloat { heights.reduce(0, +) * step }
    var needsSnowplowPass: Bool {
        // Sweep drifts and continuous layers without chasing isolated fresh flakes.
        heights.contains { $0 >= 3.5 } || snowArea >= max(280, frame.width * 1.2)
    }

    private var frame: CGRect = .zero
    private var terrain: Terrain = .flat
    private var heights: [CGFloat] = [0, 0]
    private var visibleHeights: [CGFloat] = [0, 0]
    private var driftProfile: [CGFloat] = [0.5, 0.5]
    private var foregroundGlass: CGRect?
    private(set) var isMoving = false
    private var terrainNeedsBody = true
    private var step: CGFloat = 9
    private var dirty = true

    init() {
        node.zPosition = 3
        node.addChild(paint.sprite)
    }

    @discardableResult
    func configure(_ newFrame: CGRect, terrain: Terrain = .flat, snowLimit: CGFloat? = nil,
                   preserveColumns: Bool = false) -> CGFloat {
        guard frame != newFrame || self.terrain != terrain || terrainNeedsBody else { return 0 }
        let previousFrame = frame
        let movingCapsule: Bool
        if case .capsule = terrain {
            movingCapsule = frame.size == newFrame.size && self.terrain == terrain && !terrainNeedsBody
        } else {
            movingCapsule = false
        }
        let previousStep = step
        let previous = heights
        let painted = visibleHeights
        let stationarySnow = self.terrain.isDock || terrain.isDock
        self.terrain = terrain
        frame = newFrame
        if previousFrame.width != frame.width || (stationarySnow && previousFrame.minX != frame.minX) {
            let intervals = preserveColumns ? heights.count - 1 : max(1, Int(ceil(frame.width / 9)))
            step = max(1, frame.width / CGFloat(intervals))
            func resize(_ profile: [CGFloat]) -> [CGFloat] {
                if stationarySnow {
                    return (0...intervals).map { index in
                        let x = frame.minX + CGFloat(index) * step
                        guard x >= previousFrame.minX, x <= previousFrame.maxX else { return 0 }
                        let offset = (x - previousFrame.minX) / previousStep
                        let lower = min(profile.count - 2, Int(offset))
                        let fraction = min(1, offset - CGFloat(lower))
                        return profile[lower] * (1 - fraction) + profile[lower + 1] * fraction
                    }
                }
                if preserveColumns { return profile.map { $0 * (previousStep / step) } }
                let samples = (0...intervals).map { index in
                    let oldIndex = CGFloat(index) / CGFloat(intervals) * CGFloat(profile.count - 1)
                    let first = min(profile.count - 2, Int(oldIndex))
                    let upper = oldIndex - CGFloat(first)
                    return profile[first] * (1 - upper) + profile[first + 1] * upper
                }
                let oldArea = profile.reduce(0, +) * previousStep
                let newArea = samples.reduce(0, +) * step
                if newArea > 0 { return samples.map { $0 * oldArea / newArea } }
                // A very narrow ledge can otherwise miss a shallow mound between samples.
                return Array(repeating: oldArea / (CGFloat(intervals + 1) * step), count: intervals + 1)
            }
            heights = resize(previous)
            visibleHeights = resize(painted)
        }
        var released: CGFloat = 0
        if let snowLimit {
            for index in heights.indices where heights[index] > snowLimit {
                released += (heights[index] - snowLimit) * step
                heights[index] = snowLimit
                visibleHeights[index] = min(visibleHeights[index], snowLimit)
            }
        }
        if movingCapsule {
            node.position = node.position.offset(x: frame.minX - previousFrame.minX, y: frame.minY - previousFrame.minY)
            if released > 0 { dirty = true }
            return released
        }
        node.position = .zero
        // Stable sheltered pockets and crests along the ledge.
        driftProfile = heights.indices.map { index in
            let x = CGFloat(index) * step
            return 0.5 + 0.25 * sin(x * 0.039 + 0.7) + 0.16 * cos(x * 0.094 - 0.6)
                + 0.09 * sin(x * 0.21 + 1.3)
        }
        terrainNeedsBody = true
        dirty = true
        refresh()
        return released
    }

    func animate(_ dt: CGFloat, responsive: Bool = false) {
        let blend = 1 - exp(-dt * (responsive ? 23 : 10))
        var moving = false
        for index in heights.indices {
            let delta = heights[index] - visibleHeights[index]
            guard abs(delta) > 0.005 else { continue }
            if abs(delta) < 0.022 {
                visibleHeights[index] = heights[index]
            } else {
                visibleHeights[index] += delta * blend
                moving = true
            }
            dirty = true
        }
        isMoving = moving
        refresh(updateCollision: false)
    }

    func setForegroundGlass(_ glass: CGRect?) {
        guard foregroundGlass != glass else { return }
        let painted = paint.sprite.frame
        if !paint.sprite.isHidden, foregroundGlass.map(painted.intersects) == true || glass.map(painted.intersects) == true {
            dirty = true
        }
        foregroundGlass = glass
    }

    func support(at x: CGFloat) -> CGFloat {
        switch terrain {
        case .flat: return baseY
        case .dock(let radius), .capsule(let radius):
            let edge = max(0, min(x - minX, maxX - x))
            let offset = max(0, radius - edge)
            return baseY - radius + sqrt(max(0, radius * radius - offset * offset))
        }
    }

    func contains(x: CGFloat) -> Bool {
        frame.width > 0 && x >= minX && x <= maxX
    }

    func surface(at x: CGFloat) -> CGFloat? {
        guard contains(x: x) else { return nil }
        return support(at: x) + layerHeight(at: x)
    }

    func containsSnow(at point: CGPoint) -> Bool {
        guard let height = surface(at: point.x), height - support(at: point.x) >= 0.8 else { return false }
        return point.y >= support(at: point.x) - 1 && point.y <= height + 4
    }

    private func layerHeight(at x: CGFloat) -> CGFloat {
        let offset = (x - minX) / step
        let index = min(heights.count - 2, max(0, Int(offset)))
        let fraction = max(0, min(1, offset - CGFloat(index)))
        let depth = visibleHeights[index] * (1 - fraction) + visibleHeights[index + 1] * fraction
        let edgeDistance: CGFloat
        let taper: CGFloat
        switch terrain {
        case .capsule(let radius) where radius > 0:
            edgeDistance = max(0, min(x - minX, maxX - x))
            taper = min(14, radius * 0.52)
        case .dock(let radius):
            // The snow crown breaks off on the shoulder. Leave the outer curve
            // of the Dock exposed instead of painting a long snow ramp over it.
            edgeDistance = max(0, min(x - minX, maxX - x) - radius * 0.28)
            taper = radius * 0.48
        default:
            return depth
        }
        let t = min(1, edgeDistance / taper)
        return depth * t * t * (3 - 2 * t)
    }

    func deposit(_ area: CGFloat, at x: CGFloat) {
        guard frame.width > 0, area > 0, area.isFinite, !terrain.isDock || contains(x: x) else { return }
        let center = column(at: x)
        let isShelf: Bool
        if case .capsule = terrain { isShelf = true } else { isShelf = false }

        // Densely loaded snow widens into a low bank before it grows taller.
        let width = CGFloat(isShelf ? 3 : 4) + sqrt(area) / (isShelf ? 10 : 7.5)
        let reach = min(isShelf ? 11 : 24, Int(width.rounded(.up)))
        let range = max(0, center - reach)...min(heights.count - 1, center + reach)
        let weights = range.map { index in
            let offset = (minX + CGFloat(index) * step - x) / (CGFloat(reach + 1) * step)
            let distance = min(1, abs(offset) / (offset < 0 ? 0.91 : 1.08))
            return (1 + cos(.pi * distance)) * (0.42 + 0.16 * driftProfile[index])
        }
        let total = weights.reduce(0, +)
        var remaining = area
        for (index, weight) in zip(range, weights) {
            let amount = min(max(0, capacity(at: index, isShelf: isShelf) - heights[index]) * step, area * weight / total)
            heights[index] += amount / step
            remaining -= amount
        }
        // Compact only after available space around the impact is occupied.
        let broad = reach + (isShelf ? 4 : 13)
        for distance in 0...broad where remaining > 0.0001 {
            for index in (distance == 0 ? [center] : [center - distance, center + distance])
                where heights.indices.contains(index) {
                let amount = min(remaining, max(0, capacity(at: index, isShelf: isShelf) - heights[index]) * step)
                heights[index] += amount / step
                remaining -= amount
            }
        }
        dirty = true
    }

    func releaseSnow(near x: CGFloat, radius: CGFloat) -> CGFloat {
        guard frame.width > 0 else { return 0 }
        var released: CGFloat = 0
        for index in column(at: x - radius)...column(at: x + radius) {
            let center = minX + CGFloat(index) * step
            let fraction = max(0, 1 - abs(center - x) / radius) * 0.33
            let disturbed = heights[index] * fraction
            heights[index] -= disturbed
            released += disturbed * step
        }
        if released > 0 { dirty = true }
        return released
    }

    /// Move each column's load relative to the glass, without moving its collider.
    /// Material that loses support is returned to the scene as falling snow.
    func slide(by offset: CGFloat, lifting fraction: CGFloat) -> (left: CGFloat, right: CGFloat) {
        guard frame.width > 0, abs(offset) > 0.12 || fraction > 0.004,
              heights.contains(where: { $0 > 0.05 }) else { return (0, 0) }
        let shift = offset / step
        var redistributed = Array(repeating: CGFloat.zero, count: heights.count)
        var left: CGFloat = 0
        var right: CGFloat = 0
        func store(_ mass: CGFloat, in column: Int) {
            if column < 0 {
                left += mass * step
            } else if column >= heights.count {
                right += mass * step
            } else {
                redistributed[column] += mass
            }
        }
        for (index, height) in heights.enumerated() where height > 0 {
            let lifted = height * fraction
            if index < heights.count / 2 { left += lifted * step }
            else { right += lifted * step }
            let target = CGFloat(index) + shift
            let lower = Int(floor(target))
            let upperShare = target - CGFloat(lower)
            store((height - lifted) * (1 - upperShare), in: lower)
            store((height - lifted) * upperShare, in: lower + 1)
        }
        heights = redistributed
        dirty = true
        return (left, right)
    }

    func jostlePowder() -> (left: CGFloat, right: CGFloat) {
        let shaken = slide(by: 0, lifting: 0.16)
        guard shaken.left + shaken.right > 0 else { return shaken }
        for index in heights.indices where heights[index] > 0.12 {
            let lift = min(1.1, 0.32 + heights[index] * 0.25)
            visibleHeights[index] += index.isMultiple(of: 2) ? lift : lift * 0.50
        }
        dirty = true
        isMoving = true
        return shaken
    }

    /// Displace the section of snow which intersects a moving round glass foot.
    @discardableResult
    func press(from start: CGPoint, to end: CGPoint, radius: CGFloat) -> Push {
        let horizontalMotion = end.x - start.x
        let distance = hypot(end.x - start.x, end.y - start.y)
        guard frame.width > 0, abs(horizontalMotion) > 0.2, radius > 0 else { return Push() }
        guard min(start.y, end.y) - radius < baseY + (heights.max() ?? 0) else { return Push() }
        let first = column(at: min(start.x, end.x) - radius)
        let last = column(at: max(start.x, end.x) + radius)
        let steps = max(1, Int(ceil(distance / max(4, radius * 0.45))))
        var displaced: CGFloat = 0
        for index in first...last {
            let x = minX + CGFloat(index) * step
            let base = support(at: x)
            let original = heights[index]
            guard original > 0.05 else { continue }
            var clearance = original
            for sample in 0...steps {
                let t = CGFloat(sample) / CGFloat(steps)
                let centerX = start.x + t * (end.x - start.x)
                let horizontal = abs(centerX - x)
                guard horizontal < radius else { continue }
                let centerY = start.y + t * (end.y - start.y)
                let underside = centerY - sqrt(radius * radius - horizontal * horizontal)
                guard centerY + radius > base else { continue }
                clearance = min(clearance, max(0.28, underside - base))
            }
            if clearance < original {
                heights[index] = clearance
                displaced += (original - clearance) * step
            }
        }
        guard displaced > 0 else { return Push() }
        dirty = true

        let direction = horizontalMotion > 0 ? 1 : -1
        let leading = end.x + CGFloat(direction) * radius
        let edgeDistance = direction > 0 ? maxX - leading : leading - minX
        if edgeDistance <= max(6, step * 0.68) {
            let edge = direction > 0 ? heights.count - 1 : 0
            let lip = heights[edge]
            let lipHeight = support(at: direction > 0 ? maxX : minX) + lip
            let canReachLip = end.y - radius < lipHeight
            let remaining = canReachLip ? max(0, lip - 0.28) : 0
            heights[edge] -= remaining
            let total = displaced + remaining * step
            settle(maxStep: 1.8, over: first...last)
            return Push(displaced: total, ejected: total)
        }

        let front = direction == 1 ? last + 1 : first - 1
        let bank = (0..<18).map { front + $0 * direction }.filter { heights.indices.contains($0) }
        // Widen the nose of the bank, then taper its toe into the untouched snow.
        let bankWeights = bank.indices.map { index -> CGFloat in
            let t = CGFloat(index) / CGFloat(bank.count)
            return (1 - t) * (1 - t) * (0.60 + 0.40 * min(1, t * 4))
        }
        let bankWeight = bankWeights.reduce(0, +)
        var residual = displaced
        for (column, weight) in zip(bank, bankWeights) {
            let bankLimit: CGFloat = terrain.isDock ? 30 * Self.dockDepthScale : 30
            let capacity = max(0, min(bankLimit - heights[column], 5)) * step
            let raised = min(displaced * weight / bankWeight, capacity)
            heights[column] += raised / step
            residual -= raised
        }
        if residual > 0 {
            // A full bank leaves a packed wake that tapers into the sides of the track.
            let span = CGFloat(last - first + 2)
            let wake = (first...last).map { sin(.pi * CGFloat($0 - first + 1) / span) }
            let wakeScale = residual / (wake.reduce(0, +) * step)
            for (column, weight) in zip(first...last, wake) { heights[column] += wakeScale * weight }
        }
        let affected = min(first, bank.last ?? first)...max(last, bank.last ?? last)
        for _ in 0..<3 { settle(maxStep: 1.8, over: affected) }
        return Push(displaced: displaced)
    }

    func sweep(from start: CGFloat, to end: CGFloat, reach: CGFloat = 18) -> CGFloat {
        let dx = end - start
        guard abs(dx) > 0.18, frame.width > 0 else { return 0 }
        let left = min(start, end)
        let right = max(start, end)
        let direction = dx > 0 ? 1 : -1
        let first = column(at: left - reach)
        let last = column(at: right + reach)
        let fraction = min(1, abs(dx) / 7)
        var mass: CGFloat = 0
        for index in first...last {
            let x = minX + CGFloat(index) * step
            let distance = max(0, left - x, x - right)
            let influence = max(0, 1 - distance / reach)
            let moved = max(0, heights[index] - 0.15) * fraction * influence
            heights[index] -= moved
            mass += moved * step
        }
        guard mass > 0 else { return 0 }
        dirty = true

        let shoulder: CGFloat
        if case .capsule(let radius) = terrain { shoulder = radius * 0.5 } else { shoulder = 0 }
        let destination = end + CGFloat(direction) * reach
        guard destination > minX + shoulder, destination < maxX - shoulder else { return mass }

        // Move the snow into a shallow band ahead of the brush, with an outlet
        // toward the curved end if the nearby snow is already packed.
        let index = column(at: destination)
        let lip = column(at: direction > 0 ? maxX - shoulder : minX + shoulder)
        for next in stride(from: index, through: lip, by: direction) {
            let distance = abs(next - index)
            let cap = max(4.5, 9.6 - CGFloat(distance) * 0.38)
            let stored = min(mass, max(0, cap - heights[next]) * step)
            heights[next] += stored / step
            mass -= stored
            if mass <= 0.0001 { return 0 }
        }
        // A deep bank can hold more snow than the short run in front of a
        // mid-shelf pointer. Let that remainder fan out into a thin wake.
        let back = direction > 0 ? 0 : heights.count - 1
        for next in stride(from: index - direction, through: back, by: -direction)
            where heights.indices.contains(next) {
            let stored = min(mass, max(0, 8.2 - heights[next]) * step)
            heights[next] += stored / step
            mass -= stored
            if mass <= 0.0001 { return 0 }
        }
        let residual = mass / (CGFloat(heights.count) * step)
        for next in heights.indices { heights[next] += residual }
        return 0
    }

    func settle(maxStep: CGFloat, over columns: ClosedRange<Int>? = nil) {
        let lower = max(1, (columns?.lowerBound ?? 0) - 4)
        let upper = min(heights.count - 1, (columns?.upperBound ?? heights.count - 1) + 4)
        guard lower <= upper else { return }
        for index in lower...upper {
            levelStep(index - 1, index, maxStep: maxStep)
        }
        for index in (lower...upper).reversed() {
            levelStep(index - 1, index, maxStep: maxStep)
        }
    }

    private func capacity(at index: Int, isShelf: Bool) -> CGFloat {
        if isShelf { return 11.5 + driftProfile[index] * 5.5 }
        let depth = 26 + driftProfile[index] * 10
        return terrain.isDock ? depth * Self.dockDepthScale : depth
    }

    private func residualHeight(at index: Int, target: CGFloat) -> CGFloat {
        target * (0.64 + 0.21 * driftProfile[index])
    }

    func thin(toward target: CGFloat, elapsed: CGFloat) {
        guard target > 0 else { return }
        for index in heights.indices {
            let excess = heights[index] - residualHeight(at: index, target: target)
            guard excess > 0.005 else { continue }
            heights[index] -= min(excess, (excess / 24 + excess * excess / (target * 12)) * elapsed)
            dirty = true
        }
    }

    func melt(fraction: CGFloat) {
        guard fraction > 0, heights.contains(where: { $0 > 0 }) else { return }
        let remaining = max(0, 1 - fraction)
        for index in heights.indices {
            heights[index] *= remaining
            if remaining == 0 { visibleHeights[index] = 0 }
        }
        dirty = true
    }

    func collectTrack(from start: CGFloat, to end: CGFloat, radius: CGFloat) -> CGFloat {
        let left = min(start, end) - radius
        let right = max(start, end) + radius
        guard right >= minX, left <= maxX else { return 0 }
        let range = column(at: left)...column(at: right)
        var collected: CGFloat = 0
        for index in range {
            collected += heights[index] * step
            heights[index] = 0
        }
        dirty = dirty || collected > 0
        return collected
    }

    func needsThinning(toward target: CGFloat) -> Bool {
        target > 0 && heights.indices.contains {
            heights[$0] > residualHeight(at: $0, target: target) + 0.05
        }
    }

    func releaseOverflow(above height: CGFloat, elapsed: CGFloat) -> (left: CGFloat, right: CGFloat) {
        guard frame.width > 0 else { return (0, 0) }
        var left: CGFloat = 0
        var right: CGFloat = 0
        for index in heights.indices {
            var capacity = height
            if case .dock(let radius) = terrain {
                let distance = CGFloat(min(index, heights.count - 1 - index)) * step
                capacity *= min(1, 0.10 + distance / (radius * 0.78))
            }
            let excess = heights[index] - capacity
            guard excess > 0 else { continue }
            // A loaded Dock shoulder lets go faster, while thin overflow still drifts away.
            let rate = terrain.isDock ? 0.65 + min(2.9, excess / 5) : 0.55
            let amount = excess * min(1, elapsed * rate)
            heights[index] -= amount
            if index < heights.count / 2 {
                left += amount * step
            } else {
                right += amount * step
            }
            dirty = true
        }
        return (left, right)
    }

    func empty() -> CGFloat {
        let area = snowArea
        heights = heights.map { _ in 0 }
        visibleHeights = heights
        isMoving = false
        dirty = true
        refresh()
        return area
    }

    func refresh(updateCollision: Bool = true) {
        let rebuildBody = updateCollision && terrainNeedsBody
        guard dirty || rebuildBody else { return }
        dirty = false
        if rebuildBody {
            var columns = (0...((heights.count - 1) * 2)).map { minX + CGFloat($0) * step / 2 }
            if case .dock(let radius) = terrain {
                for offset in stride(from: CGFloat(1), through: radius, by: 1) {
                    columns.append(minX + offset)
                    columns.append(maxX - offset)
                }
                columns += [minX + radius, maxX - radius]
                columns = Set(columns).sorted()
            }

            let surface = CGMutablePath()
            surface.addLines(between: columns.map { CGPoint(x: $0, y: support(at: $0)) })
            node.physicsBody = SKPhysicsBody(edgeChainFrom: surface)
            node.physicsBody?.categoryBitMask = 1
            node.physicsBody?.friction = 0.94
            node.physicsBody?.restitution = 0
            terrainNeedsBody = false
        }

        guard let first = visibleHeights.firstIndex(where: { $0 > 0.08 }),
              let last = visibleHeights.lastIndex(where: { $0 > 0.08 }) else {
            paint.hide()
            return
        }
        let left = minX + CGFloat(max(0, first - 1)) * step
        let right = min(maxX, minX + CGFloat(last + 1) * step)
        paint.paint(from: left, through: right, base: support(at:), height: layerHeight(at:), foregroundGlass: foregroundGlass)
        paint.sprite.position = paint.sprite.position.offset(x: -node.position.x, y: -node.position.y)
    }

    private func column(at x: CGFloat) -> Int {
        min(heights.count - 1, max(0, Int(((x - minX) / step).rounded())))
    }

    private func levelStep(_ left: Int, _ right: Int, maxStep: CGFloat) {
        let difference = heights[left] - heights[right]
        let excess = max(0, abs(difference) - maxStep) * 0.41
        guard excess > 0.001 else { return }
        let transfer = difference > 0 ? excess : -excess
        dirty = true
        heights[left] -= transfer
        heights[right] += transfer
    }
}
