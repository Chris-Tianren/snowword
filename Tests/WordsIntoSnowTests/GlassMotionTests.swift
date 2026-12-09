import AppKit
import XCTest
@testable import WordsIntoSnow

final class GlassMotionTests: XCTestCase {
    func testMiniModeHintStaysUntilCloseAndDoesNotReappearAfterDismissal() throws {
        guard let screen = NSScreen.main else { throw XCTSkip("Requires a display") }
        let suite = "MiniModeHint." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }

        let input = InputPanel(preferences: preferences)
        defer {
            input.setSurfaceSuspended(true)
            input.orderOut(nil)
        }

        func collapse() {
            input.configure(on: screen, reset: true)
            input.showEntry(focus: false)
            XCTAssertTrue(input.control(NSControl(), textView: NSTextView(),
                                doCommandBy: #selector(NSResponder.cancelOperation(_:))))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.03))
            XCTAssertTrue(input.isCompact)
        }
        func visibleHint() -> MiniModeHintPanel? {
            NSApp.windows.compactMap { $0 as? MiniModeHintPanel }.first(where: \.isVisible)
        }

        collapse()
        let hint = try XCTUnwrap(visibleHint())
        XCTAssertGreaterThan(hint.frame.minY, input.surfaceFrame.maxY)
        XCTAssertTrue(screen.visibleFrame.contains(hint.frame))
        XCTAssertFalse(hint.canBecomeKey)
        let material = try XCTUnwrap(hint.contentView)
        XCTAssertTrue(material.subviews.contains { $0 is GlassEdgeFrost })
        hint.updatePointer(at: CGPoint(x: hint.frame.midX, y: hint.frame.midY))
        XCTAssertTrue(hint.ignoresMouseEvents)

        // The previous card timed out after eight seconds.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 8.10))
        XCTAssertTrue(visibleHint() === hint)

        collapse()
        XCTAssertTrue(visibleHint() === hint)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let views = descendants(material)
        XCTAssertTrue(views.compactMap { $0 as? NSTextField }.contains { $0.stringValue == "Try it out!" })
        let close = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first {
            $0.action == NSSelectorFromString("closeHint")
        })
        let closeRect = hint.convertToScreen(close.convert(close.bounds, to: nil))
        hint.updatePointer(at: CGPoint(x: closeRect.midX, y: closeRect.midY))
        XCTAssertFalse(hint.ignoresMouseEvents)
        close.performClick(nil)
        XCTAssertNil(visibleHint())

        collapse()
        XCTAssertNil(visibleHint())
    }

    func testDefaultPlacementUsesTheLowerFifthOfTheUsableScreen() {
        let work = CGRect(x: -250, y: 64, width: 1512, height: 885)
        let center = GlassEdge.defaultCenter(in: work)
        XCTAssertEqual(center.x, work.midX)
        XCTAssertEqual(center.y, 236.575, accuracy: 0.01)
    }

    func testHammerStaysAtTheTrailingControlAndCentersOnTheCompactGlass() {
        let pane = CGRect(x: 550, y: 208, width: 410, height: 60)
        let hammer = GlassEdge.hammerCenter(in: pane)
        XCTAssertEqual(hammer, CGPoint(x: pane.maxX - 30, y: pane.midY))
        let compact = CGRect(x: hammer.x - 23, y: hammer.y - 23, width: 46, height: 46)
        XCTAssertEqual(GlassEdge.hammerCenter(in: compact), hammer)
    }

    func testDockingKeepsCircleAndExpandedPaneOnTheSelectedDisplay() {
        let display = CGRect(x: -900, y: -30, width: 900, height: 730)
        let drag = CGRect(x: -900, y: 275, width: 410, height: 60)
        let edge = GlassEdge.nearest(to: drag, in: display)
        XCTAssertEqual(edge, .left)
        let circle = GlassEdge.place(size: CGSize(width: 46, height: 46),
                                     around: CGPoint(x: drag.midX, y: drag.midY), in: display, edge: edge)
        let expanded = GlassEdge.place(size: drag.size, around: CGPoint(x: circle.midX, y: circle.midY),
                                       in: display, edge: edge)
        XCTAssertEqual(circle.minX, display.minX + GlassEdge.clearance)
        XCTAssertEqual(expanded.minX, circle.minX)
        XCTAssertTrue(display.contains(expanded))
        XCTAssertNil(GlassEdge.nearest(to: CGRect(x: -750, y: 250, width: 410, height: 60), in: display))
    }

    func testEdgeActivatesBeforeTouchingAndKeepsAnEdgeGap() {
        let display = CGRect(x: 0, y: 0, width: 1000, height: 800)
        XCTAssertEqual(GlassEdge.nearest(to: CGRect(x: 80, y: 200, width: 360, height: 60), in: display), .left)
        XCTAssertNil(GlassEdge.nearest(to: CGRect(x: 85, y: 200, width: 360, height: 60), in: display))
        let circle = GlassEdge.place(size: CGSize(width: 46, height: 46), around: .zero,
                                     in: display, edge: .right)
        XCTAssertEqual(display.maxX - circle.maxX, GlassEdge.clearance)
        XCTAssertLessThan(GlassSpring.interpolate(from: 410, to: 46, at: 0.39, recoil: 86), 46)
        XCTAssertEqual(GlassSpring.interpolate(from: 46, to: 410, at: 1, recoil: 86), 410)
    }

    func testMiniDocksToNearestEdgeEvenFarFromTheSnapBand() {
        let display = CGRect(x: -1512, y: 100, width: 1512, height: 982)
        let size = CGSize(width: 46, height: 46)
        let cases: [(CGPoint, GlassEdge)] = [
            (CGPoint(x: -1220, y: 530), .left),
            (CGPoint(x: -298, y: 530), .right),
            (CGPoint(x: -600, y: 1045), .right),
            (CGPoint(x: -765, y: 360), .bottom)
        ]
        for (center, expected) in cases {
            let circle = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                                width: size.width, height: size.height)
            XCTAssertNil(GlassEdge.nearest(to: circle, in: display))
            let edge = GlassEdge.nearest(to: circle, in: display, threshold: nil)
            XCTAssertEqual(edge, expected)
            let parked = GlassEdge.place(size: size, around: center, in: display, edge: edge)
            switch expected {
            case .left, .right: XCTAssertEqual(parked.midY, center.y)
            case .bottom: XCTAssertEqual(parked.midX, center.x)
            }
        }
    }

    func testDefaultMiniPositionUsesTheSavedRightEdgeAndUsableBottomOffset() {
        let display = CGRect(x: 0, y: 0, width: 1512, height: 949)
        let usable = CGRect(x: 0, y: 64, width: 1512, height: 885)
        let size = CGSize(width: 46, height: 46)
        let center = GlassEdge.defaultMiniCenter(size: size, in: usable)
        XCTAssertEqual(center, CGPoint(x: 1477, y: 90))
        let button = GlassEdge.place(size: size, around: center, in: display, edge: .right)
        XCTAssertEqual(button, CGRect(x: 1454, y: 67, width: 46, height: 46))
    }

    func testMiniReleasedAtTheTopParksOnTheSideWithTopClearance() {
        let display = CGRect(x: 0, y: 60, width: 1000, height: 800)
        let button = CGRect(x: 700, y: 810, width: 46, height: 46)
        let edge = GlassEdge.nearest(to: button, in: display, threshold: nil)
        XCTAssertEqual(edge, .right)
        let target = GlassEdge.place(size: button.size, around: CGPoint(x: button.midX, y: button.midY),
                                     in: display, edge: edge)
        XCTAssertEqual(target.maxX, display.maxX - GlassEdge.clearance)
        XCTAssertEqual(target.maxY, display.maxY - GlassEdge.clearance)
    }

    func testMiniActionsOpenInwardAndStayWithinTheUsableDisplay() {
        let desktop = CGRect(x: -1000, y: 60, width: 1000, height: 800)
        let size = CGSize(width: 46, height: 46)
        let cases: [(GlassEdge, CGPoint, CGFloat, CGFloat)] = [
            (.right, CGPoint(x: -34, y: 120), -1, 1),
            (.right, CGPoint(x: -34, y: 460), -1, 0),
            (.right, CGPoint(x: -34, y: 820), -1, -1),
            (.left, CGPoint(x: -965, y: 120), 1, 1),
            (.left, CGPoint(x: -965, y: 820), 1, -1),
            (.bottom, CGPoint(x: -500, y: 95), 0, 1)
        ]
        for (edge, center, horizontal, vertical) in cases {
            let mini = GlassEdge.place(size: size, around: center, in: desktop, edge: edge)
            let menu = MiniActionsLayout(mini: mini, in: desktop)
            XCTAssertTrue(desktop.contains(menu.frame))
            if horizontal != 0 {
                XCTAssertGreaterThan((menu.frame.midX - mini.midX) * horizontal, 25)
            }
            if vertical != 0 {
                XCTAssertGreaterThan((menu.frame.midY - mini.midY) * vertical, 25)
            }
            XCTAssertTrue(menu.outline.contains(menu.keyboard))
            XCTAssertTrue(menu.outline.contains(menu.drawing))
            XCTAssertFalse(menu.outline.contains(CGPoint(x: 1, y: 1)))
            XCTAssertFalse(menu.outline.contains(CGPoint(x: mini.midX - menu.frame.minX,
                                                         y: mini.midY - menu.frame.minY)))
        }
    }

    func testPeelDeformsThePaneAndTheDropBetweenRestingShapes() {
        let pane = CGRect(x: 0, y: 0, width: 410, height: 60)
        let before = GlassPeel(progress: 0, pane: pane, direction: 1, room: 43)
        let stretching = GlassPeel(progress: 0.2, pane: pane, direction: 1, room: 43)
        let joining = GlassPeel(progress: 0.52, pane: pane, direction: 1, room: 43)
        let detached = GlassPeel(progress: 0.8, pane: pane, direction: 1, room: 43)
        let after = GlassPeel(progress: 1, pane: pane, direction: 1, room: 43)
        XCTAssertEqual(before.pane, pane)
        XCTAssertEqual(before.opacity, 0)
        XCTAssertGreaterThan(before.drop.midX, pane.maxX - 5)
        XCTAssertGreaterThan(stretching.pane.maxX, pane.maxX + 8)
        XCTAssertGreaterThan(joining.neck, 0)
        XCTAssertGreaterThan(joining.drop.width, joining.drop.height)
        XCTAssertEqual(detached.neck, 0)
        XCTAssertGreaterThan(detached.drop.minX, detached.pane.maxX)
        XCTAssertEqual(after.pane, pane)
        XCTAssertGreaterThan(after.drop.width, detached.drop.width)
        XCTAssertEqual(after.drop.width, after.drop.height)
        XCTAssertLessThan(after.drop.maxX, pane.maxX + 43)
    }

    func testCompactFrostStartsOnceAndCanResetForTheNextAppearance() async throws {
        try await MainActor.run {
            let frost = GlassEdgeFrost(shape: .mini)
            frost.frame = CGRect(x: 0, y: 0, width: 46, height: 46)
            frost.layout()
            XCTAssertTrue(frost.isHidden)
            frost.beginFormation()
            XCTAssertFalse(frost.isHidden)
            let layers = try XCTUnwrap(frost.layer?.sublayers)
            XCTAssertTrue(layers.allSatisfy { $0.contents != nil })
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                for layer in layers {
                    let growth = try XCTUnwrap(layer.animation(forKey: "frostFormation") as? CAKeyframeAnimation)
                    XCTAssertEqual(growth.duration, 6)
                    XCTAssertEqual(growth.values?.first as? NSNumber, 0)
                    XCTAssertEqual(growth.values?.last as? NSNumber, 1)
                }
            }
            frost.resetFormation()
            XCTAssertTrue(frost.isHidden)
            XCTAssertTrue(layers.allSatisfy { $0.animationKeys()?.isEmpty ?? true })
            frost.beginFormation()
            XCTAssertFalse(frost.isHidden)
        }
    }

    func testPopoverFrostKeepsTheCenterClearAndIsDenserAtTheCorners() async throws {
        try await MainActor.run {
            let frost = GlassEdgeFrost(shape: .popover)
            frost.frame = CGRect(x: 0, y: 0, width: 298, height: 330)
            frost.layout()
            let layers = try XCTUnwrap(frost.layer?.sublayers)
            XCTAssertFalse(frost.isHidden)
            XCTAssertTrue(layers.allSatisfy { $0.animationKeys()?.isEmpty ?? true })
            let contents = try XCTUnwrap(layers.last?.contents)
            XCTAssertEqual(CFGetTypeID(contents as CFTypeRef), CGImage.typeID)
            let veil = contents as! CGImage
            let data = try XCTUnwrap(veil.dataProvider?.data) as Data
            func opacity(at x: Int, _ y: Int) -> Int {
                Int(data[y * veil.bytesPerRow + x * 4 + 3])
            }
            XCTAssertEqual(opacity(at: veil.width / 2, veil.height / 2), 0)
            let corner = (20..<48).reduce(0) { total, y in
                total + (20..<48).reduce(0) { $0 + opacity(at: $1, y) }
            }
            let straightEdge = (20..<48).reduce(0) { total, y in
                total + (284..<312).reduce(0) { $0 + opacity(at: $1, y) }
            }
            XCTAssertGreaterThan(corner, straightEdge)
        }
    }

    func testCrystalBouncesOnceOnHoverWithoutMovingItsFrame() async throws {
        try await MainActor.run {
            let crystal = FrostedCapsule(ice: true)
            let frame = CGRect(x: 420, y: 12, width: 33, height: 33)
            crystal.frame = frame
            let layer = try XCTUnwrap(crystal.layer)
            crystal.setCrystalHover(true)
            let animation = layer.animation(forKey: "crystalHover") as? CAKeyframeAnimation
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                XCTAssertNil(animation)
            } else {
                let pulse = try XCTUnwrap(animation)
                XCTAssertEqual(pulse.keyPath, "transform.scale")
                XCTAssertEqual(pulse.repeatCount, 0)
                XCTAssertFalse(pulse.autoreverses)
                XCTAssertEqual((pulse.values?.last as? NSNumber)?.doubleValue, 1)
                crystal.setCrystalHover(true)
                XCTAssertEqual(layer.animationKeys(), ["crystalHover"])
            }
            XCTAssertEqual(crystal.frame, frame)
            crystal.setCrystalHover(false, animated: false)
            XCTAssertNil(layer.animation(forKey: "crystalHover"))
        }
    }

    func testSnowFollowsThePeelingPaneAndTapersAtTheShoulder() throws {
        let pane = CGRect(x: 20, y: 90, width: 410, height: 60)
        let pile = SnowPile()
        func fit(_ frame: CGRect, preservingColumns: Bool = true) {
            pile.configure(CGRect(x: frame.minX, y: frame.maxY, width: frame.width, height: 1),
                           terrain: .capsule(radius: frame.height / 2), preserveColumns: preservingColumns)
        }
        fit(pane, preservingColumns: false)
        pile.deposit(900, at: pane.maxX - 8)
        pile.animate(1)
        let originalArea = pile.snowArea
        let stretched = GlassPeel(progress: 0.38, pane: pane, direction: 1, room: 43).pane
        fit(stretched)
        XCTAssertEqual(pile.snowArea, originalArea, accuracy: 0.001)
        XCTAssertEqual(pile.maxX, stretched.maxX)
        XCTAssertGreaterThan(try XCTUnwrap(pile.surface(at: stretched.maxX - 10)), pile.support(at: stretched.maxX - 10))
        XCTAssertEqual(try XCTUnwrap(pile.surface(at: stretched.maxX)), pile.support(at: stretched.maxX))
        fit(pane)
        XCTAssertEqual(pile.maxX, pane.maxX)
        XCTAssertEqual(pile.snowArea, originalArea, accuracy: 0.001)
    }

    func testHoverJostlesAndShedsOnlyPartOfTheSnow() throws {
        let pile = SnowPile()
        pile.configure(CGRect(x: 100, y: 210, width: 46, height: 1), terrain: .capsule(radius: 23))
        pile.deposit(170, at: 122)
        pile.animate(1)
        let initial = pile.snowArea
        let surface = try XCTUnwrap(pile.surface(at: 122))
        let dropped = pile.jostlePowder()
        XCTAssertGreaterThan(dropped.left + dropped.right, 0)
        XCTAssertGreaterThan(pile.snowArea, 0)
        XCTAssertEqual(pile.snowArea + dropped.left + dropped.right, initial, accuracy: 0.001)
        XCTAssertGreaterThan(try XCTUnwrap(pile.surface(at: 122)), surface)
        pile.animate(1)
        XCTAssertLessThan(try XCTUnwrap(pile.surface(at: 122)), surface)
    }

    func testExpandedHoverChangesTheSupportingProfileAndKeepsItsSnow() {
        let pile = SnowPile()
        let normal = CGRect(x: 120, y: 240, width: 46, height: 46)
        let hovered = GlassEdge.hoveredMini(normal)
        XCTAssertEqual(hovered.maxY, normal.maxY)
        XCTAssertGreaterThan(hovered.width, normal.width)
        pile.configure(CGRect(x: normal.minX, y: normal.maxY, width: normal.width, height: 1),
                       terrain: .capsule(radius: normal.height / 2))
        pile.deposit(145, at: normal.midX)
        let area = pile.snowArea
        XCTAssertNil(pile.surface(at: normal.minX - 2))
        let overflow = pile.configure(CGRect(x: hovered.minX, y: hovered.maxY, width: hovered.width, height: 1),
                                      terrain: .capsule(radius: hovered.height / 2), snowLimit: 8)
        XCTAssertNotNil(pile.surface(at: normal.minX - 2))
        XCTAssertEqual(pile.snowArea + overflow, area, accuracy: 0.001)
    }

    func testSuddenMovementShedsSnowInTheInertialDirection() {
        let pile = SnowPile()
        pile.configure(CGRect(x: 120, y: 200, width: 46, height: 1), terrain: .capsule(radius: 23))
        pile.deposit(175, at: 132)
        let total = pile.snowArea
        let accelerate = GlassDragImpulse(velocity: CGVector(dx: 500, dy: 0), change: CGVector(dx: 480, dy: 0),
                                          elapsed: 0.02)
        let released = pile.slide(by: accelerate.slip, lifting: accelerate.lift)
        XCTAssertGreaterThan(released.left, 0)
        XCTAssertEqual(released.right, 0)
        XCTAssertEqual(pile.snowArea + released.left, total, accuracy: 0.001)
        let dip = GlassDragImpulse(velocity: CGVector(dx: 0, dy: -270), change: CGVector(dx: 0, dy: -270),
                                   elapsed: 0.03)
        let lifted = pile.slide(by: dip.slip, lifting: dip.lift)
        XCTAssertGreaterThan(lifted.left + lifted.right, 0)
    }

    func testShrinkingGlassRetainsItsSnowAndShedsOnlyTheExcess() {
        let pile = SnowPile()
        pile.configure(CGRect(x: 0, y: 100, width: 410, height: 1), terrain: .capsule(radius: 30))
        pile.deposit(1_800, at: 180)
        let before = pile.snowArea
        let released = pile.configure(CGRect(x: 200, y: 210, width: 46, height: 1),
                                      terrain: .capsule(radius: 23), snowLimit: 8)
        XCTAssertGreaterThan(released, 0)
        XCTAssertGreaterThan(pile.snowArea, 0)
        XCTAssertEqual(pile.snowArea + released, before, accuracy: 0.001)
        pile.deposit(70, at: 224)
        XCTAssertGreaterThan(pile.snowArea + released, before)
    }

    func testSnowFollowsTheMovingGlassAndTheCrystalShedsLocalPowder() throws {
        let pile = SnowPile()
        let frame = CGRect(x: 100, y: 120, width: 410, height: 1)
        pile.configure(frame, terrain: .capsule(radius: 30))
        pile.deposit(570, at: 163)
        pile.deposit(520, at: 459)
        pile.animate(1)
        let collider = pile.node.physicsBody
        let before = pile.snowArea
        let farCrest = try XCTUnwrap(pile.surface(at: 163))
        let delta = CGPoint(x: 73, y: 45)
        pile.configure(frame.offsetBy(dx: delta.x, dy: delta.y), terrain: .capsule(radius: 30))
        XCTAssertTrue(pile.node.physicsBody === collider)
        XCTAssertEqual(pile.node.position, delta)
        let shed = pile.releaseSnow(near: pile.maxX - 17, radius: 47)
        pile.animate(1)
        XCTAssertGreaterThan(shed, 0)
        XCTAssertEqual(pile.snowArea + shed, before, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(pile.surface(at: 163 + delta.x)), farCrest + delta.y, accuracy: 0.02)
    }

    func testCirclePushesSnowIntoABankOnlyWhenItTouches() throws {
        let pile = SnowPile()
        pile.configure(CGRect(x: 0, y: 0, width: 400, height: 1))
        pile.deposit(1_100, at: 173)
        pile.animate(1)
        let before = pile.snowArea
        let crest = try XCTUnwrap(pile.surface(at: 173))
        let airborne = pile.press(from: CGPoint(x: 115, y: 75), to: CGPoint(x: 220, y: 75), radius: 23)
        XCTAssertEqual(airborne.displaced, 0)
        let pushed = pile.press(from: CGPoint(x: 115, y: 27), to: CGPoint(x: 220, y: 27), radius: 23)
        XCTAssertGreaterThan(pushed.displaced, 0)
        XCTAssertEqual(pushed.ejected, 0)
        pile.animate(1)
        XCTAssertLessThan(try XCTUnwrap(pile.surface(at: 173)), crest)
        XCTAssertGreaterThan(try XCTUnwrap(pile.surface(at: 260)), 0.7)
        XCTAssertEqual(pile.snowArea, before, accuracy: 0.001)
    }

    func testMiniPushClearsSnowOnlyOffTheApproachedEdge() {
        for direction: CGFloat in [-1, 1] {
            let pile = SnowPile()
            pile.configure(CGRect(x: 0, y: 0, width: 400, height: 1))
            let left = direction < 0
            pile.deposit(1_000, at: left ? 64 : 336)
            let before = pile.snowArea
            let start = CGPoint(x: left ? 125 : 275, y: 25)
            let end = CGPoint(x: left ? 27 : 373, y: 25)
            let push = pile.press(from: start, to: end, radius: 23)
            XCTAssertGreaterThan(push.ejected, 0)
            XCTAssertEqual(push.ejected, push.displaced, accuracy: 0.001)
            XCTAssertEqual(pile.snowArea + push.ejected, before, accuracy: 0.001)
        }
    }

    func testRepeatedMiniPushesKeepADenseBankShallowThroughoutTheDrag() {
        let pile = SnowPile()
        pile.configure(CGRect(x: 0, y: 0, width: 720, height: 1))
        for x in stride(from: 150.0, through: 570.0, by: 25) {
            pile.deposit(1_800, at: x)
        }
        for _ in 0..<4 { pile.settle(maxStep: 2.8) }
        pile.animate(1)
        let originalArea = pile.snowArea
        let points = stride(from: 160.0, through: 485.0, by: 13).map { CGPoint(x: $0, y: 25) }
        for (start, end) in zip(points, points.dropFirst()) {
            _ = pile.press(from: start, to: end, radius: 23)
            pile.animate(1)
            let profile = stride(from: end.x - 62, through: end.x + 115, by: 9).compactMap(pile.surface(at:))
            let steepest = zip(profile, profile.dropFirst()).map { abs($0 - $1) }.max() ?? 0
            XCTAssertLessThan(steepest, 4)
        }
        XCTAssertEqual(pile.snowArea, originalArea, accuracy: 0.001)
    }

    func testPaneAtTopLeavesRoomForSnowwordsBelow() {
        let scene = SnowScene(size: CGSize(width: 800, height: 600))
        scene.setShelf(frame: CGRect(x: 400, y: 526, width: 360, height: 60))
        XCTAssertGreaterThan(scene.letteringHeightLimit, 350)
    }
}
