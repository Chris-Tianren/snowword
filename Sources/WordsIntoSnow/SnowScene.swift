import SpriteKit

/// A synthesizer or sound engine can subscribe later without participating in the simulation.
enum SnowEvent {
    case cracked(CGPoint)
    case loosened(CGPoint)
    case cut(CGPoint)
    case shattered(CGPoint)
    case landed(CGPoint)
    case swept(CGPoint)
}

final class SnowScene: SKScene, SKPhysicsContactDelegate {
    private final class Piece {
        var mask: SnowMask
        let node = SKNode()
        let relief: SKSpriteNode
        let word: Int
        var crack: [CGPoint] = []
        var clicks = 0
        private var roof: [Int]
        private var dust: [CGFloat]
        private let frosting = SoftSnowLayer()
        let attachment: CGPoint

        init(mask: SnowMask, position: CGPoint, word: Int) {
            self.mask = mask
            self.word = word
            roof = mask.topEdge()
            dust = Array(repeating: 0, count: mask.width)
            relief = SKSpriteNode(texture: mask.texture(bevelWidth: SnowMask.letteringBevelWidth),
                                  color: .clear, size: mask.reliefSize)
            relief.anchorPoint = .zero
            let pad = CGFloat(SnowMask.reliefPadding)
            relief.position = CGPoint(x: -pad, y: -pad)
            node.addChild(relief)
            frosting.sprite.zPosition = 1
            node.addChild(frosting.sprite)
            node.position = position
            node.zPosition = 8
            let center = CGPoint(x: mask.size.width * 0.5, y: mask.size.height * 0.4)
            attachment = mask.occupiedPoint(near: center) ?? center
        }

        func redraw(geometryChanged: Bool = false) {
            relief.texture = mask.texture(bevelWidth: SnowMask.letteringBevelWidth)
            if geometryChanged {
                roof = mask.topEdge()
                drawFrosting()
            }
        }

        func catches(from start: CGPoint, to end: CGPoint) -> CGFloat? {
            guard end.x >= 0, end.x < mask.size.width,
                  start.y >= 0, end.y <= mask.size.height + 4, end.y < start.y else { return nil }
            let column = Int(end.x)
            guard roof[column] >= 0 else { return nil }
            let surface = CGFloat(roof[column]) + dust[column]
            return start.y >= surface && end.y <= surface ? surface : nil
        }

        func collect(_ amount: CGFloat, at x: CGFloat) {
            let column = Int(x.rounded(.down))
            guard roof.indices.contains(column), roof[column] >= 0 else { return }
            for neighbor in max(0, column - 9)...min(roof.count - 1, column + 9) {
                guard roof[neighbor] >= 0, abs(roof[neighbor] - roof[column]) < 8 else { continue }
                let weight = max(0, 1 - CGFloat(abs(neighbor - column)) / 10)
                dust[neighbor] = min(4.3, dust[neighbor] + weight * amount / 19)
            }
            drawFrosting()
        }

        func carryFrost(from old: Piece, offset: CGPoint) {
            for index in roof.indices {
                let source = Int(offset.x) + index
                if old.roof.indices.contains(source), roof[index] >= 0,
                   abs(roof[index] + Int(offset.y) - old.roof[source]) <= 1 {
                    dust[index] = old.dust[source]
                }
            }
            drawFrosting()
        }

        private func drawFrosting() {
            let path = CGMutablePath()
            var start = 0
            while start < roof.count {
                guard roof[start] >= 0, dust[start] > 0.17 else { start += 1; continue }
                var end = start + 1
                while end < roof.count, roof[end] >= 0, dust[end] > 0.17,
                      abs(roof[end] - roof[end - 1]) <= 4 { end += 1 }
                if end - start >= 2 {
                    path.move(to: CGPoint(x: CGFloat(start), y: CGFloat(roof[start]) - 0.9))
                    for column in start..<end {
                        path.addLine(to: CGPoint(x: CGFloat(column) + 0.5,
                                                 y: CGFloat(roof[column]) + dust[column]))
                    }
                    for column in (start..<end).reversed() {
                        path.addLine(to: CGPoint(x: CGFloat(column) + 0.5, y: CGFloat(roof[column]) - 0.8))
                    }
                    path.closeSubpath()
                }
                start = end
            }
            guard !path.isEmpty else { frosting.hide(); return }
            let bounds = CGRect(x: -2, y: -2, width: mask.size.width + 4, height: mask.size.height + 9)
            frosting.paint(in: bounds) { context in
                context.setFillColor(red: 0.94, green: 0.98, blue: 1, alpha: 0.91)
                context.addPath(path)
                context.fillPath()
            }
        }
    }

    private struct Flake {
        var sprite: SKSpriteNode
        var speed: CGVector
        var depositedArea: CGFloat
        var accelerates: Bool
        var spin: CGFloat
        var phase: CGFloat
        let flutter: CGFloat
        var bypassesShelf: Bool
    }

    private struct Fragment {
        let sprite: SKSpriteNode
        let area: CGFloat
        let solidSize: CGSize
        let intactMask: SnowMask?
        var age: CGFloat = 0
        var quiet: CGFloat = 0
        var previousProbe: CGPoint?
    }

    private enum Deposit {
        case pile(SnowPile)
        case lettering(Piece, localX: CGFloat)
    }

    private struct Landing {
        let sprite: SKSpriteNode
        let destination: Deposit
        let point: CGPoint
        let initial: CGPoint
        let alpha: CGFloat
        let scale: CGFloat
        let mass: CGFloat
        let recycled: Bool
        let duration: CGFloat
        let shelfFraction: CGFloat?
        var elapsed: CGFloat = 0
        var delivered: CGFloat = 0
    }

    enum Hit { case sculpture, shelfSnow }

    var eventHandler: ((SnowEvent) -> Void)?
    var onLineCleared: (() -> Void)?
    var onHitGeometryChanged: (() -> Void)?

    private let sculpture = SKNode()
    private var introductionPointer: SKSpriteNode?
    private var introductionPointerGlyph: UInt8?
    private let edgePowder = SKNode()
    private let bottom = SnowPile()
    private let shelf = SnowPile()
    private let plowBank = SnowBankLayer()
    private var plowLoad: CGFloat = 0
    private var snowplowActive = false
    private var introductionSnow = false
    private(set) var snowMeltRemaining: CGFloat = 0
    private var pieces: [Piece] = []
    private var flakes: [Flake] = []
    private var availableSprites: [SKSpriteNode] = []
    private var fragments: [Fragment] = []
    private var landings: [Landing] = []
    private var impactContacts: [ObjectIdentifier: (SnowPile, CGPoint)] = [:]
    private var glassFrame: CGRect?
    private var shelfVisible: Bool { glassFrame != nil }
    private var compactShelf = false
    private var plowRecovery: CGFloat = 0
    private var lastEdgeDischarge: [CGFloat: TimeInterval] = [:]
    private var leftDockSpill = DockSpill()
    private var rightDockSpill = DockSpill()
    private var dragSpillTime: TimeInterval = -.infinity
    private var acceptsHits = false
    private var collapsePending = false
    private var collapseTime: CGFloat = 0
    private var previousTime: TimeInterval?
    private var snowRate: CGFloat = 0
    private var nextFlake: CGFloat = 0
    private var windTime: CGFloat = 0
    private var pileClock: CGFloat = 0
    private var stress: CGFloat = 0
    private var displayPaused = false
    private(set) var idleRendering = false
    private var lastFrameAt = ProcessInfo.processInfo.systemUptime
    private var visibleArea: CGRect?
    private var dockSpan: CGRect?
    private var sweepActive = false
    private var spillClock: CGFloat = 0
    private(set) var snowfallEnabled = true
    private var lastSweepEvent: TimeInterval = 0
    private var overflowLeft: CGFloat = 0
    private var overflowRight: CGFloat = 0
    private let fragmentLimit = 60
    private let flakeLimit = 64
    private var letteringBand: ClosedRange<CGFloat> {
        let upper = visibleArea?.maxY ?? frame.maxY
        let lower = visibleArea?.minY ?? frame.minY
        guard let glassFrame else { return lower...max(lower, upper) }
        let above = max(lower, min(upper, glassFrame.maxY))
        let below = max(lower, min(upper, glassFrame.minY))
        if upper - above < min(230, (upper - lower) * 0.36), below - lower > upper - above {
            return lower...below
        }
        return above...max(above, upper)
    }

    var letteringHeightLimit: CGFloat {
        let band = letteringBand
        return max(0, band.upperBound - band.lowerBound - 54)
    }

    private var center: CGPoint {
        let band = letteringBand
        return CGPoint(x: frame.midX, y: (band.lowerBound + band.upperBound) / 2)
    }
    private lazy var flakeTextures = (0..<4).compactMap { SnowMask.flake(seed: $0).texture() }
    private lazy var snowfallTextures = Dictionary(uniqueKeysWithValues: FallingSnow.allCases.map { form in
        (form, (0..<5).compactMap { form.texture(seed: $0) })
    })
    private lazy var clumpTextures = Dictionary(uniqueKeysWithValues: SnowClump.allCases.map { shape in
        (shape, (0..<3).compactMap { SnowMask.clump(shape, seed: $0).texture() })
    })

    override init(size: CGSize) {
        super.init(size: size)
        scaleMode = .resizeFill
        backgroundColor = .clear
        physicsWorld.gravity = CGVector(dx: 0, dy: -9.8)
        physicsWorld.contactDelegate = self
        addChild(bottom.node)
        addChild(shelf.node)
        plowBank.sprite.zPosition = 4
        addChild(plowBank.sprite)
        addChild(sculpture)
        addChild(edgePowder)
        layoutSurfaces()
    }

    required init?(coder: NSCoder) { nil }

    override func didChangeSize(_ oldSize: CGSize) {
        layoutSurfaces()
    }

    private func layoutSurfaces() {
        guard size.width > 1 else { return }
        sculpture.position = center
        if let dockSpan {
            let ledge = CGRect(x: dockSpan.minX, y: dockSpan.maxY, width: dockSpan.width, height: 1)
            bottom.configure(ledge, terrain: .dock(radius: DockGeometry.cornerRadius(for: dockSpan)))
        } else {
            bottom.configure(Self.floorFrame(sceneSize: size, usable: visibleArea))
        }
    }

    func setFloor(visibleFrame: CGRect, dock: CGRect? = nil) {
        guard visibleArea != visibleFrame || dockSpan != dock else { return }
        visibleArea = visibleFrame
        let dockChanged = dockSpan != dock
        if dockChanged {
            leftDockSpill = DockSpill()
            rightDockSpill = DockSpill()
        }
        dockSpan = dock
        layoutSurfaces()
        if dockChanged { wakeRendering() }
    }

    static func floorFrame(sceneSize: CGSize, usable: CGRect?) -> CGRect {
        let display = CGRect(origin: .zero, size: sceneSize)
        let intersection = usable?.intersection(display) ?? display
        let available = intersection.isNull || intersection.width < 2 ? display : intersection
        let bottomInset = available.minY - display.minY
        return CGRect(x: display.minX, y: bottomInset >= DockGeometry.minimumReservedHeight ? available.minY : display.minY,
                      width: display.width, height: 1)
    }

    var snowplowSpan: ClosedRange<CGFloat> { bottom.minX...bottom.maxX }

    func floorHeight(at x: CGFloat) -> CGFloat {
        bottom.contains(x: x) ? bottom.support(at: x) : 0
    }

    func setShelf(frame: CGRect?, compact: Bool = false, pushing: Bool = false,
                  deforming: Bool = false) {
        let previous = glassFrame
        guard previous != frame || compactShelf != compact else { return }
        glassFrame = frame
        compactShelf = compact
        // The transparent shelf window sits beneath the snow overlay.
        let button = compact ? frame.flatMap { $0.width <= $0.height + 12 ? $0 : nil } : nil
        bottom.setForegroundGlass(button)
        if let frame {
            wakeRendering()
            let shed = shelf.configure(CGRect(x: frame.minX, y: frame.maxY - 0.6, width: frame.width, height: 1),
                                       terrain: .capsule(radius: min(frame.height / 2, frame.width / 2)),
                                       snowLimit: compact ? 8 : nil, preserveColumns: deforming)
            overflowLeft += shed / 2
            overflowRight += shed / 2
            if pushing, let previous {
                let start = CGPoint(x: previous.midX, y: previous.midY)
                let end = CGPoint(x: frame.midX, y: frame.midY)
                let push = bottom.press(from: start, to: end, radius: frame.width / 2)
                if push.displaced > 0 {
                    plowRecovery = 0.26
                }
                if push.ejected > 0 { showEdgeDischarge(push.ejected, direction: end.x < start.x ? -1 : 1) }
            }
            shelf.node.isHidden = false
            shelf.refresh()
        } else if previous != nil {
            let area = shelf.empty()
            overflowLeft += area / 2
            overflowRight += area / 2
            flushSpills(minimum: 0)
            shelf.node.isHidden = true
        }
        shelf.node.physicsBody?.categoryBitMask = shelfVisible ? 1 : 0
        if pieces.isEmpty { sculpture.position = center }
        onHitGeometryChanged?()
    }

    func setDisplayPaused(_ paused: Bool) {
        displayPaused = paused
        previousTime = nil
        lastFrameAt = ProcessInfo.processInfo.systemUptime
        if paused { view?.isPaused = true }
        else { wakeRendering() }
    }

    func recoverRendering() {
        // SpriteKit can restore a stale SKView pause state after the permission
        // dialog or a change in which app is active.
        guard !displayPaused, !idleRendering, let view else { return }
        if view.isPaused {
            previousTime = nil
            view.isPaused = false
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard view.window?.isVisible == true, now - lastFrameAt >= 1.25 else { return }
        // A view can be unpaused without delivering frames after it was covered.
        // Reattach the same scene so its particles, piles and current word are kept.
        lastFrameAt = now
        previousTime = nil
        view.presentScene(nil)
        view.presentScene(self)
        view.isPaused = false
    }

    private func wakeRendering() {
        idleRendering = false
        recoverRendering()
    }

    func setIntroductionSnow(_ enabled: Bool) {
        introductionSnow = enabled
        if enabled { wakeRendering() }
    }

    func show(_ words: [SnowWord], fadeDuration: TimeInterval, pointerGlyph: UInt8? = nil,
              onRevealed: (() -> Void)? = nil) {
        wakeRendering()
        collapsePending = false
        acceptsHits = false
        sculpture.removeAllActions()
        sculpture.removeAllChildren()
        introductionPointer = nil
        introductionPointerGlyph = pointerGlyph
        sculpture.alpha = fadeDuration > 0 ? 0 : 1
        sculpture.position = center
        pieces = words.enumerated().flatMap { word, layout in
            layout.masks.map { Piece(mask: $0, position: $0.origin, word: word) }
        }
        for piece in pieces { sculpture.addChild(piece.node) }
        let finishReveal = { [weak self] in
            guard let self else { return }
            self.acceptsHits = true
            if pointerGlyph != nil { self.addIntroductionPointer() }
            onRevealed?()
            self.onHitGeometryChanged?()
        }
        if fadeDuration > 0 {
            let reveal = SKAction.fadeIn(withDuration: fadeDuration)
            if pointerGlyph != nil { reveal.timingMode = .easeInEaseOut }
            sculpture.run(reveal, completion: finishReveal)
        } else {
            finishReveal()
        }
    }

    private func addIntroductionPointer() {
        let pointer = SKSpriteNode(texture: Self.introductionCursorTexture, color: .clear,
                                   size: CGSize(width: 48, height: 48))
        pointer.name = "introduction-pointer"
        pointer.anchorPoint = CGPoint(x: 18.0 / 48, y: 30.0 / 48)
        pointer.zPosition = 12
        pointer.alpha = 0.5
        sculpture.addChild(pointer)
        introductionPointer = pointer
        positionIntroductionPointer()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            pointer.alpha = 1
        } else {
            pointer.run(.repeatForever(.sequence([
                .fadeIn(withDuration: 0.28), .wait(forDuration: 0.42),
                .fadeAlpha(to: 0.5, duration: 0.42), .wait(forDuration: 0.15)
            ])))
        }
    }

    private static let introductionCursorTexture: SKTexture? = {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: 96, height: 96, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: 2, y: 2)
        let shade: [CGFloat] = [0.22, 0.25, 0.30]
        let stops = shade + [0.61] + shade + [0.28] + shade + [0]
        if let halo = CGGradient(colorSpace: space, colorComponents: stops, locations: [0, 0.43, 1], count: 3) {
            let center = CGPoint(x: 24, y: 24)
            context.drawRadialGradient(halo, startCenter: center, startRadius: 0,
                                       endCenter: center, endRadius: 21, options: [])
        }

        // The rounded tip sits at the sprite anchor so it lands inside the letter.
        context.translateBy(x: 18, y: 30)
        context.scaleBy(x: 1.16, y: 1.16)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 1.5, y: -0.3))
        path.addQuadCurve(to: CGPoint(x: 0.2, y: -1.8), control: CGPoint(x: -0.5, y: 0.5))
        path.addLine(to: CGPoint(x: 4.0, y: -12.5))
        path.addQuadCurve(to: CGPoint(x: 6.1, y: -12.6), control: CGPoint(x: 5.0, y: -14.6))
        path.addLine(to: CGPoint(x: 8.1, y: -9.0))
        path.addQuadCurve(to: CGPoint(x: 9.2, y: -7.9), control: CGPoint(x: 8.5, y: -8.3))
        path.addLine(to: CGPoint(x: 12.6, y: -6.1))
        path.addQuadCurve(to: CGPoint(x: 12.4, y: -4.1), control: CGPoint(x: 14.7, y: -5.0))
        path.closeSubpath()
        context.setLineJoin(.round)
        context.saveGState()
        let haloColor = CGColor(srgbRed: 0.43, green: 0.73, blue: 1, alpha: 0.95)
        context.setShadow(offset: .zero, blur: 5, color: haloColor)
        context.setStrokeColor(red: 0.51, green: 0.77, blue: 1, alpha: 0.84)
        context.setLineWidth(3.4)
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
        context.setFillColor(red: 0.45, green: 0.58, blue: 0.75, alpha: 0.3)
        context.setStrokeColor(red: 0.98, green: 0.99, blue: 1, alpha: 0.99)
        context.setLineWidth(1.9)
        context.addPath(path)
        context.drawPath(using: .fillStroke)
        return context.makeImage().map { SKTexture(cgImage: $0) }
    }()

    private func positionIntroductionPointer() {
        guard let pointer = introductionPointer, let glyph = introductionPointerGlyph else { return }
        let target = pieces.compactMap { piece in
            piece.mask.upperStrokePoint(for: glyph).map { piece.node.convert($0, to: sculpture) }
        }.max { $0.y < $1.y }
        if let target {
            pointer.position = target
        } else if let last = pieces.max(by: { $0.node.position.x + $0.mask.size.width
            < $1.node.position.x + $1.mask.size.width }), let point = last.mask.upperStrokePoint(for: nil) {
            pointer.position = last.node.convert(point, to: sculpture)
        }
    }

    func hit(at point: CGPoint) -> Hit? {
        if acceptsHits && piece(at: point) != nil { return .sculpture }
        if shelfVisible && shelf.containsSnow(at: point) { return .shelfSnow }
        return nil
    }

    func click(at point: CGPoint) {
        guard acceptsHits, let hit = piece(at: point) else { return }
        if introductionPointerGlyph != nil {
            dropIntroductionWord(hit.word, at: point)
            return
        }
        hit.clicks += 1
        let local = hit.node.convert(point, from: self)
        switch hit.clicks {
        case 1:
            hit.crack = crack(from: local, in: hit.mask)
            trace(hit, radius: 0.75, value: 2)
            eventHandler?(.cracked(point))
        case 2:
            extendCrack(on: hit)
            loosen(hit)
            eventHandler?(.loosened(point))
        default:
            shatter(hit, at: point, local: local)
        }
        onHitGeometryChanged?()
    }

    private func dropIntroductionWord(_ word: Int, at point: CGPoint) {
        for part in pieces where part.word == word {
            release(part.mask, from: part, impulseAt: point, intact: true)
            part.node.removeFromParent()
        }
        pieces.removeAll { $0.word == word }
        eventHandler?(.shattered(point))
        if pieces.isEmpty { beginCollapse() } else { positionIntroductionPointer() }
        onHitGeometryChanged?()
    }

    var hasSnowwords: Bool { !pieces.isEmpty }

    func shatterAll() {
        guard hasSnowwords else { return }
        sculpture.removeAllActions()
        let impact = sculpture.position
        for piece in pieces {
            let chunks = piece.mask.area >= 240 ? piece.mask.impactFragments(at: piece.attachment) : [piece.mask]
            for fragment in chunks {
                release(fragment, from: piece, impulseAt: impact, intact: chunks.count == 1)
            }
        }
        beginCollapse()
        eventHandler?(.shattered(impact))
        onHitGeometryChanged?()
    }

    func cut(along points: [CGPoint]) {
        guard acceptsHits, points.count >= 2, let end = points.last else { return }
        var detached = false
        var changed = false
        for piece in pieces {
            let local = points.map { piece.node.convert($0, from: self) }
            var touchedPiece = false
            for (a, b) in zip(local, local.dropFirst()) {
                if piece.mask.mark(from: a, to: b, radius: 1.35, value: 0) { touchedPiece = true }
            }
            guard touchedPiece else { continue }
            changed = true
            let regions = piece.mask.components()
            if regions.count == 1 {
                piece.redraw(geometryChanged: true)
            } else {
                replaceAfterCut(piece, regions: regions)
                detached = detached || regions.count > 1
            }
        }
        if detached { eventHandler?(.cut(end)) }
        if pieces.isEmpty, changed { beginCollapse() }
        if changed {
            positionIntroductionPointer()
            onHitGeometryChanged?()
        }
    }

    func reset() {
        wakeRendering()
        sculpture.removeAllActions()
        sculpture.removeAllChildren()
        introductionPointer = nil
        introductionPointerGlyph = nil
        introductionSnow = false
        pieces.removeAll()
        edgePowder.removeAllChildren()
        lastEdgeDischarge.removeAll()
        leftDockSpill = DockSpill()
        rightDockSpill = DockSpill()
        for fragment in fragments { fragment.sprite.removeFromParent() }
        fragments.removeAll()
        impactContacts.removeAll()
        for landing in landings {
            landing.sprite.removeFromParent()
            if landing.recycled { availableSprites.append(landing.sprite) }
        }
        landings.removeAll()
        for index in flakes.indices.reversed() { recycleFlake(at: index) }
        _ = bottom.empty()
        _ = shelf.empty()
        acceptsHits = false
        collapsePending = false
        sweepActive = false
        overflowLeft = 0
        overflowRight = 0
        snowRate = 0
        nextFlake = 0
        windTime = 0
        snowfallEnabled = true
        snowMeltRemaining = 0
        snowplowActive = false
        plowLoad = 0
        plowBank.hide()
        onHitGeometryChanged?()
    }

    func seedShelf() {
        wakeRendering()
        guard shelfVisible else { return }
        let width = shelf.maxX - shelf.minX
        for fraction: CGFloat in [0.14, 0.25, 0.32, 0.43, 0.64, 0.73, 0.80, 0.89] {
            let x = shelf.minX + width * fraction
            shelf.deposit(CGFloat.random(in: 210...380), at: x)
        }
        shelf.settle(maxStep: 1.5)
        shelf.refresh()
        onHitGeometryChanged?()
    }

    private func showEdgeDischarge(_ amount: CGFloat, direction: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        let available = 8 - edgePowder.children.count
        guard amount > 8, available > 0,
              now - (lastEdgeDischarge[direction] ?? -.infinity) > 0.1 else { return }
        lastEdgeDischarge[direction] = now
        let edge = direction > 0 ? bottom.maxX : bottom.minX
        if dockSpan != nil {
            let pieces = DockSpill.pieces(for: amount).prefix(available)
            for (index, piece) in pieces.enumerated() {
                let texture = piece.shape.flatMap { clumpTextures[$0]?.randomElement() } ?? flakeTextures.randomElement()
                let sprite = SKSpriteNode(texture: texture, size: piece.size)
                let x = edge - direction * CGFloat(7 + index % 3 * 3)
                let crest = bottom.surface(at: x) ?? bottom.support(at: x)
                sprite.position = CGPoint(x: x, y: crest + piece.size.height * 0.18)
                sprite.zRotation = .random(in: -0.35...0.35)
                sprite.zPosition = 5
                edgePowder.addChild(sprite)

                let duration = piece.shape == nil ? 0.44 : 0.53
                let travel = CGFloat.random(in: 16...24) + CGFloat(index * 3)
                let outward = SKAction.moveBy(x: direction * travel, y: 0, duration: duration)
                outward.timingMode = .easeOut
                let fall = SKAction.moveBy(x: 0, y: -max(36, sprite.position.y + piece.size.height),
                                           duration: duration)
                fall.timingMode = .easeIn
                let turn = SKAction.rotate(byAngle: direction * .random(in: 0.2...1.1), duration: duration)
                let fade = SKAction.sequence([.wait(forDuration: duration * 0.68),
                                              .fadeOut(withDuration: duration * 0.32)])
                sprite.run(.sequence([.group([outward, fall, turn, fade]), .removeFromParent()]))
            }
            return
        }

        let size = min(13, max(4, sqrt(amount) * 0.46))
        for index in 0..<min(available, amount > 32 ? 2 : 1) {
            let flake = SKSpriteNode(texture: flakeTextures.randomElement(),
                                     size: CGSize(width: size, height: size * 0.84))
            let x = edge - direction * CGFloat(7 + index * 6)
            let y = bottom.surface(at: x) ?? bottom.baseY
            flake.position = CGPoint(x: x, y: y + CGFloat(3 + index * 4))
            flake.zPosition = 5
            edgePowder.addChild(flake)
            let leave = SKAction.moveBy(x: direction * CGFloat(22 + index * 9), y: -4, duration: 0.20)
            leave.timingMode = .easeOut
            flake.run(.sequence([.group([leave, .fadeOut(withDuration: 0.20)]), .removeFromParent()]))
        }
    }

    func respondToGlassDrag(_ impulse: GlassDragImpulse, ended: Bool) {
        guard shelfVisible else { return }
        let loosened = shelf.slide(by: impulse.slip, lifting: impulse.lift)
        overflowLeft += loosened.left
        overflowRight += loosened.right
        let now = ProcessInfo.processInfo.systemUptime
        if ended || now - dragSpillTime > 0.10 {
            let threshold: CGFloat = ended ? 0 : compactShelf ? 8 : 16
            if flushSpills(minimum: threshold, carry: impulse.velocity) {
                dragSpillTime = now
            }
        }
    }

    func releaseMiniFrostSnow() {
        guard shelfVisible, compactShelf else { return }
        let shed = shelf.jostlePowder()
        overflowLeft += shed.left
        overflowRight += shed.right
        flushSpills(minimum: 0, carry: CGVector(dx: 0, dy: -26))
    }

    func releaseCrystalSnow(direction: CGFloat) {
        guard shelfVisible, !compactShelf else { return }
        let edge = direction > 0 ? shelf.maxX : shelf.minX
        let x = edge - direction * min(17, (shelf.maxX - shelf.minX) / 5)
        let released = shelf.releaseSnow(near: x, radius: 47)
        if released > 0 { spill(released, direction: direction) }
    }

    func toggleSnowfall() {
        snowfallEnabled.toggle()
        snowMeltRemaining = snowfallEnabled ? 0 : 60
        if !snowfallEnabled {
            snowRate = 0
            nextFlake = 0
        }
        wakeRendering()
    }

    func prepareSnowplow() {
        snowplowActive = true
        leftDockSpill = DockSpill()
        rightDockSpill = DockSpill()
        wakeRendering()
        guard shelfVisible, shelf.snowArea > 0 else { return }
        let x = (shelf.minX + shelf.maxX) / 2
        overflowLeft += shelf.collectTrack(from: shelf.minX, to: x, radius: 0)
        overflowRight += shelf.collectTrack(from: x, to: shelf.maxX, radius: 0)
        flushSpills(minimum: 0)
    }

    var needsSnowplowPass: Bool { bottom.needsSnowplowPass }

    func positionTemporarySnowplow(_ frame: CGRect) {
        bottom.setForegroundGlass(frame)
    }

    func moveSnowplow(from start: CGFloat, to end: CGFloat) {
        guard abs(end - start) > 0.01 else { return }
        let direction: CGFloat = end > start ? 1 : -1
        plowLoad += bottom.collectTrack(from: start, to: end, radius: 24)
        if plowLoad > 0 { plowRecovery = 0.26 }
        let front = end + direction * 18
        let edge = direction > 0 ? bottom.maxX : bottom.minX
        if (front - edge) * direction >= 0 {
            showEdgeDischarge(plowLoad, direction: direction)
            plowLoad = 0
        }
        let otherEnd = front + direction * 62
        let left = max(bottom.minX, min(front, otherEnd))
        let right = min(bottom.maxX, max(front, otherEnd))
        guard plowLoad > 0.1, right > left else { plowBank.hide(); return }
        let depth = min(16, sqrt(plowLoad) * 0.32)
        plowBank.paint(from: left, through: right, base: bottom.support(at:), height: { x in
            let position = min(1, abs(x - front) / 62)
            return depth * sin(.pi * position) * (1 - position * 0.5)
        }, foregroundGlass: nil)
    }

    func finishSnowplow(returnSnowAt x: CGFloat? = nil) {
        if let x, plowLoad > 0 { bottom.deposit(plowLoad, at: x) }
        plowLoad = 0
        snowplowActive = false
        bottom.setForegroundGlass(compactShelf ? glassFrame : nil)
        plowBank.hide()
    }

    func endSweep() {
        guard sweepActive else { return }
        sweepActive = false
        shelf.refresh()
        flushSpills(minimum: 0)
    }

    func sweep(from start: CGPoint, to end: CGPoint) {
        guard shelfVisible,
              min(abs(start.y - shelf.baseY), abs(end.y - shelf.baseY)) < 56 else { return }
        sweepActive = true
        let moved = shelf.sweep(from: start.x, to: end.x)
        if end.x >= start.x {
            overflowRight += moved
        } else {
            overflowLeft += moved
        }
        let now = ProcessInfo.processInfo.systemUptime
        if abs(end.x - start.x) > 1, now - lastSweepEvent >= 0.12 {
            lastSweepEvent = now
            eventHandler?(.swept(end))
        }
    }

    override func update(_ time: TimeInterval) {
        guard !displayPaused else { return }
        idleRendering = false
        lastFrameAt = ProcessInfo.processInfo.systemUptime
        // Rebuild an affected glyph once per frame even if the mouse samples faster.
        let snowView = view as? SnowView
        snowView?.flushCut()
        let interval = previousTime.map { max(0, time - $0) } ?? 0
        previousTime = time
        let dt = CGFloat(min(interval, 0.05))
        let active = collapsePending || !fragments.isEmpty || landings.contains { !$0.recycled } ||
            snowView?.gestureIsActive == true
        let expected = active ? 1.0 / 60 : 1.0 / 30
        if interval > 0.10 || interval == 0 {
            stress *= 0.85
        } else {
            stress = max(0, min(1, stress + (interval > expected * 1.5 ? dt : -dt * 0.65)))
        }
        let fps = active && stress < 0.65 ? 60 : 30
        if view?.preferredFramesPerSecond != fps { view?.preferredFramesPerSecond = fps }
        updateFlakes(dt)
        updateFragments(dt)
        updateLandings(dt)
        updatePiles(dt, elapsed: CGFloat(interval))
        plowRecovery = max(0, plowRecovery - dt)
        bottom.animate(dt, responsive: plowRecovery > 0)
        if shelfVisible { shelf.animate(dt, responsive: sweepActive) }
        if collapsePending {
            collapseTime += dt
            let clearY = center.y - 65
            let centerIsClear = fragments.allSatisfy { $0.sprite.position.y < clearY } &&
                flakes.allSatisfy { !$0.accelerates || $0.sprite.position.y < clearY }
            if collapseTime > 0.38 && (collapseTime > 1.5 || centerIsClear) {
                collapsePending = false
                onLineCleared?()
            }
        }
        let emptyShelf = !snowfallEnabled && !shelf.isMoving && shelf.snowArea == 0 &&
            overflowLeft == 0 && overflowRight == 0 && !sweepActive
        if (!shelfVisible || emptyShelf) && !introductionSnow && !snowplowActive && snowRate < 0.05 && flakes.isEmpty && fragments.isEmpty &&
            landings.isEmpty && edgePowder.children.isEmpty && !collapsePending && pieces.isEmpty &&
            !bottom.isMoving && !bottom.needsThinning(toward: bottomLimit) &&
            (snowfallEnabled || bottom.snowArea == 0) && plowLoad == 0 {
            bottom.refresh()
            idleRendering = true
            view?.isPaused = true
            previousTime = nil
        }
    }

    private func piece(at point: CGPoint) -> Piece? {
        pieces.reversed().first { $0.mask.contains(local: $0.node.convert(point, from: self)) }
    }

    private func crack(from point: CGPoint, in mask: SnowMask) -> [CGPoint] {
        let direction: CGFloat = point.x < mask.size.width / 2 ? 1 : -1
        let reach = min(17, max(5, mask.size.width * 0.5))
        return [point, point.offset(x: direction * reach * 0.4, y: 3),
                point.offset(x: direction * reach * 0.65, y: -2),
                point.offset(x: direction * reach, y: 2)]
    }

    private func extendCrack(on piece: Piece) {
        guard let first = piece.crack.first, let last = piece.crack.last else { return }
        let direction: CGFloat = last.x >= first.x ? 1 : -1
        piece.crack.append(last.offset(x: 7 * direction, y: -5))
        piece.crack.append(last.offset(x: 12 * direction, y: 1))
        trace(piece, radius: 1.25, value: 3)
    }

    private func trace(_ piece: Piece, radius: CGFloat, value: UInt8) {
        for (a, b) in zip(piece.crack, piece.crack.dropFirst()) {
            piece.mask.mark(from: a, to: b, radius: radius, value: value)
        }
        piece.redraw()
    }

    private func loosen(_ piece: Piece) {
        let mask = piece.mask
        guard let impact = piece.crack.first, mask.area > 65 else { return }
        // Look for a shallow wing near the hit. The same rule follows the outline
        // of a T crossbar, a C terminal, or another sufficiently narrow branch.
        let left = impact.x < mask.size.width / 2
        let direction: CGFloat = left ? -1 : 1
        let x = impact.x - direction * 7
        let a = CGPoint(x: x - 1.2, y: impact.y - 10)
        let b = CGPoint(x: x + 1.2, y: impact.y + 11)
        var candidate = mask
        guard candidate.mark(from: a, to: b, radius: 0.8, value: 0) else { return }
        let regions = candidate.components().sorted { $0.area > $1.area }
        guard let wing = regions.dropFirst().first(where: { $0.area > 14 }),
              let base = regions.first, wing.area < base.area / 2 else { return }

        replaceAfterCut(piece, regions: regions)
    }

    private func replaceAfterCut(_ piece: Piece, regions: [SnowMask]) {
        let original = piece.mask.origin
        let anchor = piece.attachment.offset(x: original.x, y: original.y)
        let main = regions.firstIndex { region in
            region.contains(local: anchor.offset(x: -region.origin.x, y: -region.origin.y))
        } ?? regions.indices.max { regions[$0].area < regions[$1].area }
        for (index, region) in regions.enumerated() {
            let offset = region.origin.offset(x: -original.x, y: -original.y)
            if main == index {
                let replacement = Piece(mask: region, position: piece.node.convert(offset, to: sculpture),
                                        word: piece.word)
                replacement.node.zRotation = piece.node.zRotation
                replacement.clicks = piece.clicks
                replacement.carryFrost(from: piece, offset: offset)
                replacement.crack = piece.crack.map { $0.offset(x: -offset.x, y: -offset.y) }
                pieces.append(replacement)
                sculpture.addChild(replacement.node)
            } else {
                release(region, from: piece, impulseAt: nil, intact: true)
            }
        }
        piece.node.removeFromParent()
        pieces.removeAll { $0 === piece }
    }

    private func shatter(_ piece: Piece, at impact: CGPoint, local: CGPoint) {
        guard let glyph = piece.mask.glyph(at: local) else { return }
        let strokeOrigin = piece.mask.origin.offset(x: local.x, y: local.y)
        let split = piece.mask.split(glyph: glyph)
        for hitRegion in split.struck {
            let contact = strokeOrigin.offset(x: -hitRegion.origin.x, y: -hitRegion.origin.y)
            let fallen = hitRegion.contains(local: contact)
                ? hitRegion.impactFragments(at: contact) : [hitRegion]
            for fragment in fallen.sorted(by: { $0.area > $1.area }) {
                release(fragment, from: piece, impulseAt: impact, intact: fallen.count == 1)
            }
        }
        for region in split.attached {
            release(region, from: piece, impulseAt: nil, intact: true)
        }

        // Dots and other small, detached marks of this same letter fall intact.
        let area = piece.mask.area
        let companions = pieces.filter {
            $0 !== piece && $0.word == piece.word && $0.mask.area <= min(250, max(16, area / 5)) &&
                $0.mask.belongsOnly(to: glyph)
        }
        for companion in companions { release(companion.mask, from: companion, impulseAt: nil, intact: true) }
        let removed = [piece] + companions
        for part in removed { part.node.removeFromParent() }
        pieces.removeAll { item in removed.contains { $0 === item } }
        eventHandler?(.shattered(impact))
        if pieces.isEmpty { beginCollapse() }
    }

    private func beginCollapse() {
        pieces.removeAll()
        sculpture.removeAllChildren()
        introductionPointer = nil
        introductionPointerGlyph = nil
        acceptsHits = false
        collapsePending = true
        collapseTime = 0
    }

    private func release(_ mask: SnowMask, from piece: Piece, impulseAt point: CGPoint?, intact: Bool) {
        let area = CGFloat(mask.area)
        let offset = mask.origin.offset(x: -piece.mask.origin.x + mask.size.width / 2,
                                        y: -piece.mask.origin.y + mask.size.height / 2)
        let location = piece.node.convert(offset, to: self)
        let direction = point.map { CGVector(dx: location.x - $0.x, dy: location.y - $0.y) } ?? .zero
        let distance = max(5, hypot(direction.dx, direction.dy))
        let force = point == nil ? 0 : min(54, max(12, 360 / sqrt(area)))
        let velocity = CGVector(dx: direction.dx / distance * force + (intact ? 0 : .random(in: -5...5)),
                                dy: -24 + direction.dy / distance * force * 0.42)
        let shortSide = max(1, min(mask.size.width, mask.size.height))
        let longSide = max(mask.size.width, mask.size.height)
        let splinter = !intact && longSide > 14 && longSide / shortSide > 2.8
        guard !splinter, area >= 20, fragments.count < fragmentLimit,
              let texture = mask.texture(bevelWidth: SnowMask.letteringBevelWidth) else {
            spawnFlake(at: location, area: area, velocity: velocity, heavy: true,
                       diameter: splinter ? min(18, max(5, sqrt(area) * 0.72)) : nil)
            return
        }
        let sprite = SKSpriteNode(texture: texture, size: mask.reliefSize)
        sprite.position = location
        sprite.zPosition = 6
        sprite.name = intact ? "falling-letter" : "impact-fragment"
        sprite.zRotation = piece.node.zRotation
        let hull = collisionHull(for: mask)
        let body = hull.map { SKPhysicsBody(polygonFrom: $0) } ??
            SKPhysicsBody(circleOfRadius: max(1.3, sqrt(area / .pi) * 0.7))
        body.mass = max(0.008, area / 2400)
        body.friction = 0.94
        body.restitution = 0
        body.linearDamping = 0.42
        body.angularDamping = 0.51
        body.categoryBitMask = 2
        body.collisionBitMask = 1
        body.contactTestBitMask = 1
        body.usesPreciseCollisionDetection = true
        sprite.physicsBody = body
        addChild(sprite)
        body.velocity = velocity
        body.angularVelocity = intact ? .random(in: -0.62...0.62) : .random(in: -1.9...1.9)
        fragments.append(Fragment(sprite: sprite, area: area, solidSize: mask.size,
                                  intactMask: intact ? mask : nil))
    }

    private func collisionHull(for mask: SnowMask) -> CGPath? {
        let outline: [CGPoint] = (0..<8).compactMap { side in
            let angle = CGFloat(side) * .pi / 4
            let dx = cos(angle)
            let dy = sin(angle)
            var farthest: CGPoint?
            var score = -CGFloat.infinity
            for index in mask.pixels.indices where mask.pixels[index] != 0 {
                let x = CGFloat(index % mask.width) + 0.5 - mask.size.width / 2
                let y = CGFloat(index / mask.width) + 0.5 - mask.size.height / 2
                let distance = x * dx + y * dy
                if distance > score {
                    farthest = CGPoint(x: x, y: y)
                    score = distance
                }
            }
            return farthest
        }
        var vertices: [CGPoint] = []
        for vertex in outline where !vertices.contains(vertex) { vertices.append(vertex) }
        guard vertices.count >= 3 else { return nil }
        var area: CGFloat = 0
        for (a, b) in zip(vertices, vertices.dropFirst() + [vertices[0]]) { area += a.x * b.y - b.x * a.y }
        guard area > 4 else { return nil }
        let path = CGMutablePath()
        path.addLines(between: vertices)
        path.closeSubpath()
        return path
    }

    private func spawnFlake(at point: CGPoint, area: CGFloat, velocity: CGVector, heavy: Bool,
                            diameter: CGFloat? = nil, form: FallingSnow? = nil, clump: SnowClump? = nil) {
        let limit = heavy ? flakeLimit + 28 : flakeLimit
        if flakes.count >= limit {
            if heavy {
                if clump == nil, shelfVisible, point.y >= shelf.baseY, shelf.surface(at: point.x) != nil {
                    shelf.deposit(area, at: point.x)
                } else {
                    bottom.deposit(area, at: point.x)
                }
            }
            return
        }
        let sprite = availableSprites.popLast() ?? SKSpriteNode()
        if let clump {
            sprite.texture = clumpTextures[clump]?.randomElement()
            sprite.size = clump.fallSize(for: area)
            sprite.zRotation = .random(in: -0.24...0.24)
        } else if let form, let diameter {
            sprite.texture = snowfallTextures[form]?.randomElement()
            let spread = diameter * 1.15
            sprite.size = CGSize(width: spread, height: spread)
            sprite.zRotation = .random(in: 0 ... .pi)
        } else {
            let spread = (diameter ?? min(16, max(5, sqrt(area) * 1.05))) * 1.52
            sprite.texture = flakeTextures.randomElement()
            sprite.size = CGSize(width: spread, height: spread)
            sprite.zRotation = .random(in: 0 ... .pi)
        }
        sprite.position = point
        sprite.alpha = form.map { CGFloat.random(in: $0.opacity) } ?? 0.96
        sprite.setScale(1)
        sprite.zPosition = heavy ? 5 : 2
        addChild(sprite)
        let spin: CGFloat = clump == nil ? .random(in: -0.36...0.36) : .random(in: -0.95...0.95)
        flakes.append(Flake(sprite: sprite, speed: velocity, depositedArea: area,
                            accelerates: heavy, spin: spin, phase: .random(in: 0 ... .pi * 2),
                            flutter: form?.flutter ?? 0, bypassesShelf: clump != nil))
    }

    private func updateFlakes(_ dt: CGFloat) {
        windTime += dt
        let breeze = 8 * sin(windTime * 0.25) + 3 * sin(windTime * 0.67)
        let goal: CGFloat = (shelfVisible || introductionSnow) && snowfallEnabled ? (stress < 0.5 ? 4.2 : 2.0) : 0
        snowRate += max(-dt * 2.8, min(dt * 2.1, goal - snowRate))
        if snowfallEnabled, snowRate > 0.05, size.width > 2 {
            nextFlake += dt * snowRate
            if nextFlake >= 1 {
                nextFlake -= .random(in: 0.45...1.55)
                let x = CGFloat.random(in: 0...size.width)
                let form = FallingSnow.sample()
                let diameter = CGFloat.random(in: form.diameter)
                let grains = min(12, diameter)
                spawnFlake(at: CGPoint(x: x, y: size.height + diameter / 2), area: grains * grains * 0.76,
                           velocity: CGVector(dx: .random(in: -6...6), dy: -CGFloat.random(in: form.fallSpeed)),
                           heavy: false, diameter: diameter, form: form)
            }
        }
        for index in flakes.indices.reversed() {
            var flake = flakes[index]
            let old = flake.sprite.position
            if flake.accelerates { flake.speed.dy = max(-480, flake.speed.dy - 260 * dt) }
            flake.phase += dt * 1.55
            flake.sprite.zRotation += flake.spin * dt
            let flutter = sin(flake.phase)
            flake.sprite.xScale = 1 - abs(flutter) * 0.32 * flake.flutter
            let drift = flake.accelerates ? 0 : breeze + flutter * (4 + 9 * flake.flutter)
            var next = old.offset(x: (flake.speed.dx + drift) * dt, y: flake.speed.dy * dt)
            if next.x < 0 || next.x > size.width {
                flake.speed.dx *= -1
                next.x = max(0, min(size.width, next.x))
            }
            let impact: (destination: Deposit, point: CGPoint, mass: CGFloat)
            if !flake.accelerates, let (destination, point) = letteringLanding(from: old, to: next) {
                impact = (destination, point, flake.depositedArea * 0.30)
            } else if !flake.bypassesShelf, shelfVisible, let surface = shelf.surface(at: next.x),
                      old.y >= surface, next.y <= surface {
                impact = (.pile(shelf), CGPoint(x: next.x, y: surface), flake.depositedArea)
            } else {
                if next.y < -flake.sprite.size.height {
                    recycleFlake(at: index)
                    continue
                }
                guard let floor = bottom.surface(at: next.x), next.y <= floor,
                      dockSpan == nil || old.y >= floor else {
                    flake.sprite.position = next
                    flakes[index] = flake
                    continue
                }
                impact = (.pile(bottom), CGPoint(x: next.x, y: floor), flake.depositedArea)
            }
            flakes.remove(at: index)
            startLanding(flake.sprite, at: impact.point, in: impact.destination, mass: impact.mass, recycled: true)
        }
    }

    private func recycleFlake(at index: Int) {
        let sprite = flakes.remove(at: index).sprite
        sprite.removeFromParent()
        availableSprites.append(sprite)
    }

    private func letteringLanding(from start: CGPoint, to end: CGPoint) -> (Deposit, CGPoint)? {
        guard acceptsHits else { return nil }
        let relativeY = end.y - sculpture.position.y
        let relativeX = end.x - sculpture.position.x
        var best: (Deposit, CGPoint)?
        for piece in pieces {
            guard relativeX >= piece.node.position.x, relativeX < piece.node.position.x + piece.mask.size.width,
                  relativeY >= piece.node.position.y - 6,
                  relativeY < piece.node.position.y + piece.mask.size.height + 8 else { continue }
            let localEnd = piece.node.convert(end, from: self)
            let localStart = piece.node.convert(start, from: self)
            if let height = piece.catches(from: localStart, to: localEnd) {
                let point = piece.node.convert(CGPoint(x: localEnd.x, y: height), to: self)
                if point.y > (best?.1.y ?? -.infinity) {
                    best = (.lettering(piece, localX: localEnd.x), point)
                }
            }
        }
        return best
    }

    func didBegin(_ contact: SKPhysicsContact) {
        for (terrain, falling) in [(contact.bodyA, contact.bodyB), (contact.bodyB, contact.bodyA)] {
            guard terrain.categoryBitMask == 1, falling.categoryBitMask == 2,
                  let sprite = falling.node as? SKSpriteNode else { continue }
            let target = terrain.node === shelf.node ? shelf : bottom
            let key = ObjectIdentifier(sprite)
            if impactContacts[key] == nil { impactContacts[key] = (target, contact.contactPoint) }
        }
    }

    private func updateFragments(_ dt: CGFloat) {
        for index in fragments.indices.reversed() {
            var fragment = fragments[index]
            let sprite = fragment.sprite
            let point = sprite.position
            let key = ObjectIdentifier(sprite)
            fragment.age += dt
            let speed = sprite.physicsBody?.velocity ?? .zero
            let lowerEdge = point.y - min(fragment.solidSize.height, fragment.solidSize.width) * 0.40
            let probe = CGPoint(x: point.x, y: lowerEdge)
            if let previous = fragment.previousProbe, fragment.age > 0.09,
               speed.dy < -88, fragment.area * abs(speed.dy) > 32_000,
               let contact = letteringLanding(from: previous, to: probe),
               case .lettering(let struck, _) = contact.0 {
                release(struck.mask, from: struck, impulseAt: nil, intact: true)
                struck.node.removeFromParent()
                pieces.removeAll { $0 === struck }
                sprite.physicsBody?.velocity = CGVector(dx: speed.dx * 0.78, dy: speed.dy * 0.62)
                if pieces.isEmpty { beginCollapse() }
                onHitGeometryChanged?()
            }
            let previousProbe = fragment.previousProbe
            fragment.previousProbe = probe
            let upper = shelfVisible ? shelf.surface(at: point.x) : nil
            let onShelf = upper.map { lowerEdge >= $0 - 8 && lowerEdge <= $0 + 21 } ?? false
            let nearBottom = bottom.surface(at: point.x).map { lowerEdge <= $0 + 15 } ?? false
            let resting = abs(speed.dy) < 31 && abs(speed.dx) < 36
            fragment.quiet = (onShelf || nearBottom) && resting ? fragment.quiet + dt : 0
            let terrainContact = impactContacts.removeValue(forKey: key)
            let snowContact = previousProbe.flatMap {
                pileContact(from: $0, to: probe, descending: speed.dy < 0)
            }
            if let contact = terrainContact ?? snowContact, fragment.age > 0.04 {
                absorb(fragment, at: contact.1, in: contact.0)
                fragments.remove(at: index)
            } else if fragment.quiet > 0.11 || point.y < (dockSpan == nil ? bottom.baseY : 0) - 32 || fragment.age > 8 {
                let pile = onShelf ? shelf : bottom
                let x = dockSpan == nil ? max(pile.minX, min(pile.maxX, point.x)) : point.x
                if let floor = pile.surface(at: x), dockSpan == nil || point.y >= floor - 15 {
                    absorb(fragment, at: CGPoint(x: x, y: floor), in: pile)
                } else {
                    sprite.removeFromParent()
                }
                fragments.remove(at: index)
            } else {
                fragments[index] = fragment
            }
        }
    }

    private func pileContact(from start: CGPoint, to end: CGPoint, descending: Bool) -> (SnowPile, CGPoint)? {
        guard descending, end.y < start.y else { return nil }
        let piles = shelfVisible ? [shelf, bottom] : [bottom]
        for pile in piles {
            guard let height = pile.surface(at: end.x), height - pile.support(at: end.x) > 0.65,
                  start.y >= height - 0.7, end.y <= height else { continue }
            return (pile, CGPoint(x: end.x, y: height))
        }
        return nil
    }

    private func absorb(_ fragment: Fragment, at point: CGPoint, in pile: SnowPile) {
        let sprite = fragment.sprite
        var mass = fragment.area
        if var intact = fragment.intactMask, fragment.area > 72 {
            let local = sprite.convert(point, from: self)
                .offset(x: intact.size.width / 2, y: intact.size.height / 2)
            if let mark = intact.occupiedPoint(near: local) {
                let inward: CGFloat = mark.y < intact.size.height / 2 ? 1 : -1
                let distance = min(20, intact.size.height * 0.34)
                let seam = mark.offset(x: 3, y: distance * inward * 0.6)
                intact.mark(from: mark, to: seam, radius: 0.95, value: 3)
                intact.mark(from: seam, to: seam.offset(x: -8, y: distance * inward * 0.4),
                            radius: 0.72, value: 2)
                sprite.texture = intact.texture(bevelWidth: SnowMask.letteringBevelWidth)
            }
            let chip = min(12, fragment.area * 0.026)
            for side: CGFloat in [-1, 1] {
                let x = max(pile.minX, min(pile.maxX, point.x + side * (5 + sqrt(fragment.area) * 0.54)))
                pile.deposit(chip, at: x)
            }
            mass -= chip * 2
        }
        if fragment.area > 30 { eventHandler?(.landed(point)) }
        startLanding(sprite, at: point, in: .pile(pile), mass: mass, recycled: false,
                     duration: fragment.intactMask != nil ? 0.34 : 0.24)
    }

    private func startLanding(_ sprite: SKSpriteNode, at point: CGPoint, in destination: Deposit,
                              mass: CGFloat, recycled: Bool, duration: CGFloat = 0.23) {
        sprite.physicsBody = nil
        guard landings.count < 64 else {
            deliver(mass, to: destination, at: point.x)
            sprite.removeFromParent()
            if recycled { availableSprites.append(sprite) }
            return
        }
        let shelfFraction: CGFloat?
        if case .pile(let pile) = destination, pile === shelf, shelf.maxX > shelf.minX {
            shelfFraction = (point.x - shelf.minX) / (shelf.maxX - shelf.minX)
        } else {
            shelfFraction = nil
        }
        landings.append(Landing(sprite: sprite, destination: destination, point: point, initial: sprite.position,
                                alpha: sprite.alpha, scale: sprite.yScale,
                                mass: mass, recycled: recycled, duration: duration, shelfFraction: shelfFraction))
    }

    private func updateLandings(_ dt: CGFloat) {
        for index in landings.indices.reversed() {
            var landing = landings[index]
            landing.elapsed += dt
            let t = min(1, landing.elapsed / landing.duration)
            let settle = ease(t)
            let opacity = ease(max(0, (t - 0.19) / 0.81))
            let sprite = landing.sprite
            sprite.xScale = 1 + settle * (landing.recycled ? 0.02 : 0.06)
            sprite.yScale = landing.scale * (1 - settle * (landing.recycled ? 0.10 : 0.24))
            var target = landing.point
            if let fraction = landing.shelfFraction, shelfVisible {
                target.x = shelf.minX + fraction * (shelf.maxX - shelf.minX)
                target.y = shelf.surface(at: target.x) ?? target.y
            }
            let shift = target.x - landing.point.x
            let floor = min(landing.initial.y, landing.point.y + min(2.5, sprite.size.height * 0.14))
            sprite.position = CGPoint(x: landing.initial.x + max(-7, min(7, landing.point.x - landing.initial.x)) * settle + shift,
                                      y: landing.initial.y + (floor - landing.initial.y) * settle + target.y - landing.point.y)
            sprite.alpha = landing.alpha * (1 - opacity)
            let deposit = landing.mass * settle
            deliver(deposit - landing.delivered, to: landing.destination, at: target.x)
            landing.delivered = deposit
            if t >= 1 {
                sprite.removeFromParent()
                if landing.recycled { availableSprites.append(sprite) }
                landings.remove(at: index)
            } else {
                landings[index] = landing
            }
        }
    }

    private func deliver(_ mass: CGFloat, to destination: Deposit, at x: CGFloat) {
        guard mass > 0 else { return }
        switch destination {
        case .pile(let pile):
            let target = pile === shelf && !shelfVisible ? bottom : pile
            target.deposit(mass, at: x)
        case .lettering(let piece, let localX):
            if piece.node.parent != nil {
                piece.collect(mass, at: localX)
            } else {
                bottom.deposit(mass, at: x)
            }
        }
    }

    private func ease(_ ratio: CGFloat) -> CGFloat {
        ratio * ratio * (3 - 2 * ratio)
    }

    private func updatePiles(_ dt: CGFloat, elapsed: CGFloat) {
        if !snowfallEnabled {
            let fraction = snowMeltRemaining > 0 ? min(1, elapsed / snowMeltRemaining) : 1
            bottom.melt(fraction: fraction)
            shelf.melt(fraction: fraction)
            snowMeltRemaining = max(0, snowMeltRemaining - elapsed)
            if snowMeltRemaining == 0 {
                overflowLeft = 0
                overflowRight = 0
            }
        }
        pileClock += dt
        spillClock += dt
        guard pileClock >= 0.16 else { return }
        if dockSpan != nil {
            let spill = bottom.releaseOverflow(above: bottomLimit, elapsed: pileClock)
            showEdgeDischarge(leftDockSpill.gather(spill.left, elapsed: pileClock), direction: -1)
            showEdgeDischarge(rightDockSpill.gather(spill.right, elapsed: pileClock), direction: 1)
        }
        bottom.thin(toward: bottomLimit, elapsed: pileClock)
        bottom.settle(maxStep: 3.1)
        // animate() paints the settled profile later in this same frame.
        if shelfVisible {
            let limit: CGFloat = compactShelf ? 7 : 13
            let extra = shelf.releaseOverflow(above: limit, elapsed: pileClock)
            overflowLeft += extra.left
            overflowRight += extra.right
            if spillClock >= (sweepActive ? 0.32 : 1.2) {
                flushSpills(minimum: sweepActive ? 110 : 90)
            }
            shelf.thin(toward: limit, elapsed: pileClock)
            shelf.settle(maxStep: 1.5)
            onHitGeometryChanged?()
        }
        pileClock = 0
    }

    private var bottomLimit: CGFloat {
        let limit = min(48, (size.height - bottom.baseY) * 0.06)
        return dockSpan == nil ? limit : limit * SnowPile.dockDepthScale
    }

    @discardableResult
    private func flushSpills(minimum: CGFloat, carry: CGVector = .zero) -> Bool {
        spillClock = 0
        let total = overflowLeft + overflowRight
        if total <= 80 {
            guard total > minimum else { return false }
            // A light dusting counts as one release even when it straddles the crown.
            spill(total, direction: overflowLeft > overflowRight ? -1 : 1, carry: carry)
            overflowLeft = 0
            overflowRight = 0
            return true
        }
        var released = false
        if overflowLeft > minimum {
            spill(overflowLeft, direction: -1, carry: carry)
            overflowLeft = 0
            released = true
        }
        if overflowRight > minimum {
            spill(overflowRight, direction: 1, carry: carry)
            overflowRight = 0
            released = true
        }
        return released
    }

    private func spill(_ mass: CGFloat, direction: CGFloat, carry: CGVector = .zero) {
        guard mass > 0 else { return }
        let edge = direction > 0 ? shelf.maxX : shelf.minX
        if mass < 1 {
            bottom.deposit(mass, at: edge)
            return
        }
        let startX = edge - direction * 9
        let count = min(6, max(1, Int(ceil(mass / 155))))
        let weights: [CGFloat] = (0..<count).map { index in
            index.isMultiple(of: 3) ? 1.22 : index.isMultiple(of: 2) ? 0.78 : 1
        }
        let total = weights.reduce(0, +)
        let mix: [SnowClump] = [.round, .oval, .ledge, .round, .slab, .oval]
        for index in 0..<count {
            let x = startX - direction * CGFloat(index % 3) * 4
            let start = CGPoint(x: x, y: shelf.support(at: x) + CGFloat(4 + (index % 2) * 5))
            let portion = mass * weights[index] / total
            let shape: SnowClump = portion < 48 ? .round : mix[index]
            let speed = CGVector(dx: direction * CGFloat(32 + index * 7) + max(-120, min(120, carry.dx * 0.23)),
                                 dy: -CGFloat(8 + index * 4) + max(-100, min(42, carry.dy * 0.18)))
            spawnFlake(at: start, area: portion, velocity: speed, heavy: true, clump: shape)
        }
    }
}
