import AppKit
import SpriteKit

final class SnowView: SKView {
    private struct Gesture {
        let hit: SnowScene.Hit
        let start: CGPoint
        var previous: CGPoint
        var moved = false
    }

    var onGestureChanged: (() -> Void)?
    var gestureIsActive: Bool { gesture != nil }
    private var gesture: Gesture?
    private var cutPoints: [CGPoint] = []

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let snow = scene as? SnowScene else { return }
        let point = scenePoint(for: event, in: snow)
        guard let hit = snow.hit(at: point) else { return }
        gesture = Gesture(hit: hit, start: point, previous: point)
        onGestureChanged?()
    }

    override func mouseDragged(with event: NSEvent) {
        handleDrag(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard let snow = scene as? SnowScene, gesture != nil else { return }
        handleDrag(with: event)
        flushCut()
        if let gesture, !gesture.moved, gesture.hit == .sculpture {
            snow.click(at: gesture.start)
        }
        clearGesture()
    }

    func clearGesture() {
        if gesture?.hit == .shelfSnow { (scene as? SnowScene)?.endSweep() }
        gesture = nil
        cutPoints.removeAll(keepingCapacity: true)
        onGestureChanged?()
    }

    func flushCut() {
        guard cutPoints.count >= 2, let snow = scene as? SnowScene else { return }
        snow.cut(along: cutPoints)
        cutPoints.removeAll(keepingCapacity: true)
    }

    private func handleDrag(with event: NSEvent) {
        guard let snow = scene as? SnowScene, var gesture else { return }
        let point = scenePoint(for: event, in: snow)
        if !gesture.moved {
            guard point.distanceSquared(to: gesture.start) >= 16 else { return }
            gesture.moved = true
        }
        guard point.distanceSquared(to: gesture.previous) >= 0.01 else { return }
        switch gesture.hit {
        case .sculpture:
            if cutPoints.isEmpty { cutPoints.append(gesture.previous) }
            cutPoints.append(point)
        case .shelfSnow: snow.sweep(from: gesture.previous, to: point)
        }
        gesture.previous = point
        self.gesture = gesture
    }

    private func scenePoint(for event: NSEvent, in snow: SnowScene) -> CGPoint {
        snow.convertPoint(fromView: convert(event.locationInWindow, from: nil))
    }
}
