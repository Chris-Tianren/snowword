import CoreGraphics
import XCTest
@testable import WordsIntoSnow

final class SnowSceneTests: XCTestCase {
    func testFirstLaunchPointerTipHitsTheDAscender() throws {
        let size = CGSize(width: 1000, height: 720)
        let scene = SnowScene(size: size)
        let words = try Lettering().makeLayout(for: "SnowWord", available: size,
                                               heightLimit: scene.letteringHeightLimit)
        scene.show(words, fadeDuration: 0, pointerGlyph: 8)
        let pointer = try XCTUnwrap(scene.childNode(withName: "//introduction-pointer"))
        let d = words.flatMap(\.masks).flatMap { $0.split(glyph: 8).struck }
        let ascender = try XCTUnwrap(d.max { $0.origin.y + $0.size.height < $1.origin.y + $1.size.height })
        let tip = pointer.position.offset(x: -ascender.origin.x, y: -ascender.origin.y)
        XCTAssertEqual(ascender.glyph(at: tip), 8)
        XCTAssertGreaterThan(tip.y, ascender.size.height * 0.75)
        let sculpture = try XCTUnwrap(pointer.parent)
        XCTAssertEqual(scene.hit(at: scene.convert(pointer.position, from: sculpture)), .sculpture)
    }

    func testFirstLaunchPointerMovesToRemainingSnowAndTheEditorWaits() throws {
        let scene = SnowScene(size: CGSize(width: 600, height: 440))
        let first = SnowMask(origin: CGPoint(x: -76, y: -8), width: 24, height: 16,
                             pixels: Array(repeating: 1, count: 384))
        let last = SnowMask(origin: CGPoint(x: 50, y: -8), width: 24, height: 16,
                            pixels: Array(repeating: 1, count: 384), glyphs: Array(repeating: 2, count: 384))
        var completed = 0
        scene.onLineCleared = { completed += 1 }
        scene.setIntroductionSnow(true)
        scene.show([SnowWord(masks: [first, last], row: 0)], fadeDuration: 0, pointerGlyph: 2)
        let pointer = try XCTUnwrap(scene.childNode(withName: "//introduction-pointer"))
        XCTAssertTrue(CGRect(origin: last.origin, size: last.size).contains(pointer.position))
        XCTAssertEqual(completed, 0)
        for frame in 0...90 { scene.update(Double(frame) / 30) }
        XCTAssertTrue(scene.children.contains { $0.zPosition == 2 })

        for _ in 0..<3 { scene.click(at: CGPoint(x: 362, y: 220)) }
        XCTAssertTrue(scene.hasSnowwords)
        XCTAssertLessThan(pointer.position.x, 0)
        XCTAssertEqual(completed, 0)

        for _ in 0..<3 { scene.click(at: CGPoint(x: 236, y: 220)) }
        XCTAssertFalse(scene.hasSnowwords)
        XCTAssertNil(pointer.parent)
        for frame in 91...160 { scene.update(Double(frame) / 30) }
        XCTAssertEqual(completed, 1)
    }

    func testAutomatedSweepAcceleratesCruisesAndBrakes() {
        let intervals = (0...20).map { Snowplow.sweepProgress(CGFloat($0) / 20) }
        let steps = zip(intervals, intervals.dropFirst()).map { $1 - $0 }
        XCTAssertEqual(intervals.first, 0)
        XCTAssertEqual(intervals.last, 1)
        XCTAssertTrue(steps.allSatisfy { $0 > 0 })
        XCTAssertLessThan(steps[0], steps[1])
        XCTAssertLessThan(steps[1], steps[8])
        XCTAssertEqual(steps[8], steps[10], accuracy: 0.0001)
        XCTAssertLessThan(steps[19], steps[18])
        XCTAssertEqual(steps[0], steps[19], accuracy: 0.0001)
    }

    func testSnowplowJumpsToTheSameLandingFromTheFloorOrFromHighUp() {
        let landing = CGPoint(x: 400, y: 65)
        for start in [CGPoint(x: 40, y: 65), CGPoint(x: 760, y: 440)] {
            let apex = max(start.y, landing.y) + 55
            let positions = (0...20).map {
                Snowplow.jumpPoint(from: start, to: landing, apex: apex, progress: CGFloat($0) / 20)
            }
            XCTAssertEqual(positions.first, start)
            XCTAssertEqual(positions.last, landing)
            XCTAssertGreaterThan(positions[4].y, start.y)
            XCTAssertGreaterThan(positions.map(\.y).max() ?? 0, start.y + 50)
            XCTAssertTrue(positions.allSatisfy { $0.y >= min(start.y, landing.y) })
        }
    }

    func testLongSweepLosesMomentumThenFinishesStrong() {
        let positions = (0...20).map { Snowplow.sweepProgress(CGFloat($0) / 20, regrouping: true) }
        let steps = zip(positions, positions.dropFirst()).map { $1 - $0 }
        XCTAssertEqual(positions.first, 0)
        XCTAssertEqual(positions.last, 1)
        XCTAssertTrue(steps.allSatisfy { $0 > 0 })
        XCTAssertGreaterThan(steps[4], steps[9] * 2)
        XCTAssertGreaterThan(steps[15], steps[9] * 2)
        XCTAssertLessThan(steps[19], steps[16])
    }

    func testFollowUpSweepRequiresMoreThanScatteredFreshFlakes() {
        let pile = SnowPile()
        pile.configure(CGRect(x: 0, y: 0, width: 1500, height: 1))
        for x in stride(from: 0, through: 1500, by: 150) { pile.deposit(82, at: CGFloat(x)) }
        XCTAssertFalse(pile.needsSnowplowPass)
        pile.deposit(380, at: 570)
        XCTAssertTrue(pile.needsSnowplowPass)
    }

    func testTurningSnowfallOffKeepsExistingFlakesAndMeltsTheShelf() {
        let scene = SnowScene(size: CGSize(width: 320, height: 460))
        scene.setShelf(frame: CGRect(x: 50, y: 100, width: 220, height: 60))
        scene.seedShelf()
        for frame in 0...90 { scene.update(Double(frame) / 30) }
        let flakes = Set(scene.children.filter { $0.zPosition == 2 }.map(ObjectIdentifier.init))
        XCTAssertFalse(flakes.isEmpty)
        scene.toggleSnowfall()
        XCTAssertFalse(scene.snowfallEnabled)
        XCTAssertEqual(scene.snowMeltRemaining, 60)
        XCTAssertEqual(scene.hit(at: CGPoint(x: 160, y: 160)), .shelfSnow)
        for frame in 91...104 { scene.update(Double(frame) / 30) }
        let remaining = Set(scene.children.filter { $0.zPosition == 2 }.map(ObjectIdentifier.init))
        XCTAssertFalse(remaining.isEmpty)
        XCTAssertTrue(remaining.isSubset(of: flakes))
        scene.update(63.1)
        XCTAssertEqual(scene.snowMeltRemaining, 0)
        XCTAssertNil(scene.hit(at: CGPoint(x: 160, y: 160)))
    }

    func testPlowCollectsTheTrackWithoutRemovingSnowOutsideIt() {
        let pile = SnowPile()
        pile.configure(CGRect(x: 0, y: 0, width: 640, height: 1))
        pile.deposit(600, at: 130)
        pile.deposit(600, at: 500)
        let initial = pile.snowArea
        let collected = pile.collectTrack(from: 0, to: 290, radius: 24)
        XCTAssertGreaterThan(collected, 0)
        XCTAssertGreaterThan(pile.snowArea, 0)
        XCTAssertEqual(initial, collected + pile.snowArea, accuracy: 0.001)
        XCTAssertGreaterThan(pile.collectTrack(from: 290, to: 640, radius: 24), 0)
        XCTAssertEqual(pile.snowArea, 0, accuracy: 0.001)
    }

    func testHammerDropsTheEntireSculptureWithOneStrike() {
        let scene = SnowScene(size: CGSize(width: 600, height: 440))
        let shape = CGPath(rect: CGRect(x: -12, y: -8, width: 24, height: 16), transform: nil)
        let first = SnowMask(paths: [shape])
        let second = SnowMask(paths: [CGPath(rect: CGRect(x: 15, y: -8, width: 24, height: 16), transform: nil)])
        scene.show([SnowWord(masks: [first], row: 0), SnowWord(masks: [second], row: 0)], fadeDuration: 0)
        var strikes = 0
        var cleared = 0
        scene.eventHandler = { if case .shattered = $0 { strikes += 1 } }
        scene.onLineCleared = { cleared += 1 }

        scene.shatterAll()
        XCTAssertFalse(scene.hasSnowwords)
        scene.shatterAll()
        XCTAssertEqual(strikes, 1)
        XCTAssertFalse(scene.children.filter { $0.name == "falling-letter" || $0.name == "impact-fragment" }.isEmpty)
        for index in 0...100 { scene.update(Double(index) / 60) }
        XCTAssertEqual(cleared, 1)
    }

    func testCutReleasesOnlyOneSideAndDoesNotSpendAClick() {
        let scene = SnowScene(size: CGSize(width: 600, height: 440))
        let bar = SnowMask(origin: CGPoint(x: -12, y: -4), width: 24, height: 8,
                           pixels: Array(repeating: 1, count: 192))
        scene.show([SnowWord(masks: [bar], row: 0)], fadeDuration: 0)
        var events: [String] = []
        scene.eventHandler = { event in
            switch event {
            case .cut: events.append("cut")
            case .cracked: events.append("cracked")
            case .loosened: events.append("loosened")
            case .shattered: events.append("shattered")
            default: break
            }
        }

        let center = CGPoint(x: 300, y: 220)
        let rightWing = center.offset(x: 10, y: 0)
        XCTAssertNotNil(scene.hit(at: rightWing))
        scene.cut(along: [center.offset(x: 6, y: 5), center.offset(x: 6, y: 0),
                          center.offset(x: 6, y: -5)])
        XCTAssertNil(scene.hit(at: rightWing))
        XCTAssertNotNil(scene.hit(at: center))

        scene.click(at: center)
        scene.click(at: center)
        scene.click(at: center)
        XCTAssertEqual(events, ["cut", "cracked", "loosened", "shattered"])
        XCTAssertNil(scene.hit(at: center))

        var reopened = false
        scene.onLineCleared = { reopened = true }
        for frame in 0..<110 { scene.update(TimeInterval(frame) / 60) }
        XCTAssertTrue(reopened)
    }

    func testSweepMovesThePileAndSpillsAcrossTheEdge() throws {
        let pile = SnowPile()
        pile.configure(CGRect(x: 0, y: 100, width: 180, height: 1))
        pile.deposit(270, at: 95)
        pile.animate(0.5)
        let center = try XCTUnwrap(pile.surface(at: 95))
        XCTAssertGreaterThan(center, 100)
        XCTAssertEqual(pile.sweep(from: 95, to: 130), 0)
        pile.animate(0.5)
        XCTAssertLessThan(try XCTUnwrap(pile.surface(at: 95)), center)
        XCTAssertGreaterThan(pile.sweep(from: 130, to: 190), 0)
    }

    func testRepeatedSweepingKeepsTheSnowLowAndConservesMass() throws {
        let pile = SnowPile()
        pile.configure(CGRect(x: 0, y: 100, width: 432, height: 1))
        for x in stride(from: 120, through: 270, by: 30) {
            pile.deposit(290, at: CGFloat(x))
        }
        for _ in 0..<8 {
            XCTAssertEqual(pile.sweep(from: 140, to: 295), 0)
            XCTAssertEqual(pile.sweep(from: 295, to: 140), 0)
            pile.settle(maxStep: 1.9)
        }
        pile.animate(0.5)
        let highest = (0...432).compactMap { pile.surface(at: CGFloat($0)) }.max()
        XCTAssertLessThan(try XCTUnwrap(highest), 114)
        XCTAssertEqual(pile.empty(), 1_740, accuracy: 0.001)
    }

    func testLandingRaisesTheRenderedPileAcrossMultipleFrames() throws {
        let pile = SnowPile()
        pile.configure(CGRect(x: 0, y: 20, width: 180, height: 1))
        pile.deposit(180, at: 90)
        XCTAssertEqual(pile.surface(at: 90), 20)
        pile.animate(1.0 / 60)
        let first = try XCTUnwrap(pile.surface(at: 90))
        pile.animate(1.0 / 60)
        let second = try XCTUnwrap(pile.surface(at: 90))
        pile.animate(0.8)
        let settled = try XCTUnwrap(pile.surface(at: 90))
        XCTAssertGreaterThan(first, 20)
        XCTAssertGreaterThan(second, first)
        XCTAssertGreaterThan(settled, second)
    }

    func testFloorFollowsDockInsets() {
        let display = CGSize(width: 1_500, height: 950)
        let bottomDock = CGRect(x: 0, y: 70, width: 1_500, height: 850)
        XCTAssertEqual(SnowScene.floorFrame(sceneSize: display, usable: bottomDock).minY, 70)
        let leftDock = CGRect(x: 65, y: 0, width: 1_435, height: 920)
        let floor = SnowScene.floorFrame(sceneSize: display, usable: leftDock)
        XCTAssertEqual(floor.minX, 0)
        XCTAssertEqual(floor.minY, 0)
    }

    func testSnowCanCoverOnlyTheLowerRimOfTheCompactGlass() throws {
        let glass = CGRect(x: 100, y: 60, width: 46, height: 46)
        let center = try XCTUnwrap(SnowBankLayer.glassOcclusion(glass, at: glass.midX))
        XCTAssertEqual(center.lowerBound, glass.minY + 3)
        XCTAssertEqual(center.upperBound, glass.maxY)
        let side = try XCTUnwrap(SnowBankLayer.glassOcclusion(glass, at: glass.minX + 1))
        XCTAssertGreaterThan(side.lowerBound, center.lowerBound)
        XCTAssertLessThan(side.upperBound, center.upperBound)
        XCTAssertNil(SnowBankLayer.glassOcclusion(glass, at: glass.maxX + 1))

        let pile = SnowPile()
        pile.configure(CGRect(x: 0, y: 55, width: 250, height: 1))
        pile.deposit(1_100, at: glass.midX)
        pile.animate(1)
        let area = pile.snowArea
        let surface = pile.surface(at: glass.midX)
        pile.setForegroundGlass(glass)
        pile.refresh()
        XCTAssertEqual(pile.snowArea, area)
        XCTAssertEqual(pile.surface(at: glass.midX), surface)
    }

    func testDisconnectedLettersInTheSameWordKeepTheirOwnClickCount() {
        let scene = SnowScene(size: CGSize(width: 600, height: 440))
        let left = SnowMask(origin: CGPoint(x: -35, y: 0), width: 18, height: 8,
                            pixels: Array(repeating: 1, count: 144))
        let right = SnowMask(origin: CGPoint(x: 13, y: 0), width: 18, height: 8,
                             pixels: Array(repeating: 1, count: 144))
        scene.show([SnowWord(masks: [left, right], row: 0)], fadeDuration: 0)
        let a = CGPoint(x: 274, y: 224)
        let b = CGPoint(x: 321, y: 224)
        scene.click(at: a)
        scene.click(at: b)
        scene.click(at: a)
        scene.click(at: a)
        XCTAssertNil(scene.hit(at: a))
        XCTAssertNotNil(scene.hit(at: b))
        scene.click(at: b)
        XCTAssertNotNil(scene.hit(at: b))
        scene.click(at: b)
        XCTAssertNil(scene.hit(at: b))
    }

    func testConnectedNeighborFallsAsAnIntactLetter() {
        let scene = SnowScene(size: CGSize(width: 600, height: 440))
        let left = CGPath(rect: CGRect(x: -24, y: -14, width: 24, height: 28), transform: nil)
        let right = CGPath(rect: CGRect(x: 0, y: -6, width: 25, height: 16), transform: nil)
        let masks = SnowMask(outlines: [.init(path: left, glyph: 1),
                                        .init(path: right, glyph: 2)]).components()
        XCTAssertEqual(masks.count, 1)
        scene.show([SnowWord(masks: masks, row: 0)], fadeDuration: 0)
        let a = CGPoint(x: 289, y: 221)
        let b = CGPoint(x: 313, y: 221)
        scene.click(at: a)
        scene.click(at: a)
        scene.click(at: a)
        XCTAssertNil(scene.hit(at: a))
        XCTAssertNil(scene.hit(at: b))
        XCTAssertEqual(scene.children.filter { $0.name == "falling-letter" }.count, 1)
        XCTAssertGreaterThan(scene.children.filter { $0.name == "impact-fragment" }.count, 1)
    }

    func testRoundedShelfAndNarrowDockHaveDifferentLocalSupports() {
        let screen = CGRect(x: 0, y: 0, width: 1_500, height: 960)
        XCTAssertNil(DockGeometry.localBottomSpan(screen, in: screen))
        let dock = DockGeometry.localBottomSpan(CGRect(x: 420, y: 899, width: 660, height: 60),
                                                in: screen)
        XCTAssertEqual(dock, CGRect(x: 420, y: 0, width: 660, height: 61))
        let pile = SnowPile()
        pile.configure(CGRect(x: 0, y: 0, width: 1_500, height: 1),
                       terrain: .dock(CGRect(x: 420, y: 0, width: 660, height: 61)))
        XCTAssertEqual(pile.support(at: 750), 61)
        XCTAssertEqual(pile.support(at: 320), 0)
        XCTAssertEqual(pile.support(at: 1_180), 0)
        XCTAssertGreaterThan(pile.support(at: 375), 0)
        XCTAssertLessThan(pile.support(at: 375), 61)
        XCTAssertEqual(pile.support(at: 375), pile.support(at: 1_125), accuracy: 0.01)
        XCTAssertLessThan(pile.support(at: 420) - pile.support(at: 419), 0.1)
        pile.configure(CGRect(x: 0, y: 100, width: 400, height: 1), terrain: .capsule(radius: 30))
        XCTAssertEqual(pile.support(at: 0), 70)
        XCTAssertEqual(pile.support(at: 200), 100)
        XCTAssertGreaterThan(pile.support(at: 15), 92)
    }

    func testHeavySnowCreatesALowBankWithoutReplacingTheCollider() throws {
        let pile = SnowPile()
        pile.configure(CGRect(x: 0, y: 0, width: 600, height: 1))
        let body = try XCTUnwrap(pile.node.physicsBody)
        for _ in 0..<4 { pile.deposit(7_000, at: 300) }
        pile.animate(0.8)
        pile.refresh()
        XCTAssertTrue(pile.node.physicsBody === body)
        XCTAssertEqual(body.restitution, 0)
        XCTAssertLessThanOrEqual(try XCTUnwrap(pile.surface(at: 300)), 36)
        XCTAssertGreaterThan(try XCTUnwrap(pile.surface(at: 220)), 5)
        XCTAssertGreaterThan(try XCTUnwrap(pile.surface(at: 380)), 5)
    }
}
