import CoreGraphics
import XCTest
@testable import WordsIntoSnow

final class SnowSceneTests: XCTestCase {
    func testFirstLaunchPointerTipHitsTheDAscender() throws {
        let size = CGSize(width: 1000, height: 720)
        let scene = SnowScene(size: size)
        let words = try Lettering().makeIntroduction(available: size, heightLimit: scene.letteringHeightLimit)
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

    func testFirstLaunchDropsTwoConnectedGroupsInTwoClicks() throws {
        let size = CGSize(width: 1000, height: 720)
        let scene = SnowScene(size: size)
        let lettering = Lettering()
        for available in [size, CGSize(width: 360, height: 500)] {
            let layout = try lettering.makeIntroduction(available: available, heightLimit: scene.letteringHeightLimit)
            XCTAssertEqual(layout.map(\.row), [0, 0])
            XCTAssertEqual(layout.map { $0.masks.count }, [1, 1])
            for (group, glyphs) in zip(layout, [1...4, 5...8]) {
                let mask = try XCTUnwrap(group.masks.first)
                for glyph in glyphs {
                    XCTAssertFalse(mask.split(glyph: UInt8(glyph)).struck.isEmpty)
                }
            }
        }

        let words = try lettering.makeIntroduction(available: size, heightLimit: scene.letteringHeightLimit)
        scene.setIntroductionSnow(true)
        scene.show(words, fadeDuration: 0, pointerGlyph: 8)
        var completed = 0
        scene.onLineCleared = { completed += 1 }
        let pointer = try XCTUnwrap(scene.childNode(withName: "//introduction-pointer"))
        let sculpture = try XCTUnwrap(pointer.parent)
        let first = try XCTUnwrap(words.first?.masks.first)
        let last = try XCTUnwrap(words.last?.masks.first)
        XCTAssertLessThan(first.origin.x + first.size.width, last.origin.x)
        let gap = CGPoint(x: (first.origin.x + first.size.width + last.origin.x) / 2, y: 0)
        XCTAssertNil(scene.hit(at: scene.convert(gap, from: sculpture)))

        let word = scene.convert(pointer.position, from: sculpture)
        scene.click(at: word)
        XCTAssertNil(scene.hit(at: word))
        XCTAssertTrue(scene.hasSnowwords)
        XCTAssertLessThan(pointer.position.x, gap.x)
        XCTAssertEqual(completed, 0)

        scene.click(at: scene.convert(pointer.position, from: sculpture))
        XCTAssertFalse(scene.hasSnowwords)
        XCTAssertNil(pointer.parent)
        for frame in 0...95 { scene.update(Double(frame) / 30) }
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

    func testDockItemFrameUsesTheReservedEdgeForTheTopOfTheGlass() {
        let screen = CGRect(x: 0, y: 0, width: 1_512, height: 982)
        let items = CGRect(x: 81, y: 918, width: 1_350, height: 53)
        let dock = DockGeometry.spanForDockItems(items, in: screen, bottomInset: 64)
        XCTAssertEqual(dock, CGRect(x: 76, y: 3, width: 1_360, height: 60))
        let autoHidden = DockGeometry.spanForDockItems(items, in: screen, bottomInset: 4)
        XCTAssertEqual(autoHidden?.maxY, 72)
    }

    func testRoundedShelfAndNarrowDockHaveDifferentLocalSupports() {
        let screen = CGRect(x: 0, y: 0, width: 1_500, height: 960)
        XCTAssertNil(DockGeometry.localBottomSpan(screen, in: screen))
        let dock = DockGeometry.localBottomSpan(CGRect(x: 420, y: 899, width: 660, height: 60),
                                                in: screen)
        XCTAssertEqual(dock, CGRect(x: 420, y: 1, width: 660, height: 60))
        XCTAssertNil(DockGeometry.localBottomSpan(CGRect(x: 0, y: 899, width: 1_500, height: 60),
                                                  in: screen))
        let pile = SnowPile()
        let bounds = CGRect(x: 420, y: 1, width: 660, height: 60)
        let radius = DockGeometry.cornerRadius(for: bounds)
        pile.configure(CGRect(x: 420, y: 61, width: 660, height: 1), terrain: .dock(radius: radius))
        XCTAssertEqual(pile.support(at: 750), 61)
        XCTAssertNil(pile.surface(at: 419.9))
        XCTAssertNil(pile.surface(at: 1_080.1))
        XCTAssertEqual(pile.support(at: 420), 61 - radius, accuracy: 0.001)
        XCTAssertEqual(pile.support(at: 420 + radius), 61, accuracy: 0.001)
        XCTAssertGreaterThan(pile.support(at: 428), pile.support(at: 420))
        XCTAssertLessThan(pile.support(at: 428), 61)
        XCTAssertEqual(pile.support(at: 428), pile.support(at: 1_072), accuracy: 0.001)
        pile.deposit(2_000, at: 420)
        pile.animate(0.8)
        XCTAssertEqual(pile.surface(at: 420), pile.support(at: 420))
        XCTAssertGreaterThan(pile.surface(at: 430) ?? 0, pile.support(at: 430))
        XCTAssertNil(pile.surface(at: 410))
        pile.configure(CGRect(x: 0, y: 100, width: 400, height: 1), terrain: .capsule(radius: 30))
        XCTAssertEqual(pile.support(at: 0), 70)
        XCTAssertEqual(pile.support(at: 200), 100)
        XCTAssertGreaterThan(pile.support(at: 15), 92)
    }

    func testDockDropsOffEdgeDepositsAndShedsSnowAtBothEnds() {
        let pile = SnowPile()
        let frame = CGRect(x: 420, y: 61, width: 660, height: 1)
        pile.configure(CGRect(x: 0, y: 64, width: 1_500, height: 1))
        pile.deposit(500, at: 42)
        pile.deposit(500, at: 750)
        let original = pile.snowArea
        pile.configure(frame, terrain: .dock(radius: 17))
        let retained = pile.snowArea
        XCTAssertGreaterThan(retained, 0)
        XCTAssertLessThan(retained, original)
        pile.deposit(1_000, at: 419)
        pile.deposit(1_000, at: 1_081)
        XCTAssertEqual(pile.snowArea, retained)
        pile.deposit(1_000, at: 425)
        pile.deposit(1_000, at: 1_075)
        let beforeSpill = pile.snowArea
        let spill = pile.releaseOverflow(above: 45, elapsed: 1)
        XCTAssertGreaterThan(spill.left, 0)
        XCTAssertGreaterThan(spill.right, 0)
        XCTAssertEqual(pile.snowArea + spill.left + spill.right, beforeSpill, accuracy: 0.001)
        XCTAssertEqual(pile.collectTrack(from: 0, to: 390, radius: 24), 0)
    }

    func testOneAmbientFlakeDoesNotEmitRepeatedDockSpillParticles() {
        var spill = DockSpill()
        // The largest ambient flake contributes at most 12 × 12 × 0.76 square points.
        let charges: [CGFloat] = [24, 21, 18, 16, 13, 10, 7, 0, 0, 0, 0, 0]
        let batches = charges.map { spill.gather($0, elapsed: 0.16) }.filter { $0 > 0 }
        XCTAssertEqual(batches.count, 1)
        let pieces = batches.flatMap { DockSpill.pieces(for: $0) }
        XCTAssertEqual(pieces.filter { $0.shape != nil }.count, 1)
        XCTAssertLessThan(pieces.map { $0.size.width }.max() ?? .infinity, 11)
        XCTAssertTrue(pieces.contains { $0.shape == nil })
    }

    func testHeavyDockSpillIncludesABallABlockAndFineGrains() {
        var spill = DockSpill()
        let pile = SnowPile()
        pile.configure(CGRect(x: 100, y: 63, width: 600, height: 1), terrain: .dock(radius: 16))
        for _ in 0..<4 { pile.deposit(3_000, at: 107) }
        let batches = (0..<4).map { _ in
            let released = pile.releaseOverflow(above: 48 * SnowPile.dockDepthScale, elapsed: 0.16)
            pile.settle(maxStep: 3.1)
            return spill.gather(released.left, elapsed: 0.16)
        }.filter { $0 > 0 }
        XCTAssertEqual(batches.count, 1)
        let pieces = batches.flatMap { DockSpill.pieces(for: $0) }
        XCTAssertTrue(pieces.contains { $0.shape == .round || $0.shape == .oval })
        XCTAssertTrue(pieces.contains { $0.shape == .slab || $0.shape == .ledge })
        XCTAssertTrue(pieces.contains { $0.shape == nil && $0.size.width < 5 })
        XCTAssertGreaterThan(pieces.map { $0.size.width }.max() ?? 0, 12)
        XCTAssertTrue(pieces.allSatisfy { $0.size.width <= 24 })
    }

    func testDockSnowHasAShortLipAndTwoThirdsOfTheFlatDepth() {
        let frame = CGRect(x: 100, y: 64, width: 900, height: 1)
        let dock = SnowPile()
        dock.configure(frame, terrain: .dock(radius: 17))
        let flat = SnowPile()
        flat.configure(frame)
        for pile in [dock, flat] {
            for x in stride(from: frame.minX, through: frame.maxX, by: 18) {
                pile.deposit(10_000, at: x)
            }
            pile.animate(2)
        }
        func depth(_ pile: SnowPile, at x: CGFloat) -> CGFloat {
            (pile.surface(at: x) ?? 0) - pile.support(at: x)
        }
        XCTAssertEqual(depth(dock, at: frame.midX), depth(flat, at: frame.midX) * 2 / 3, accuracy: 0.01)
        XCTAssertEqual(depth(dock, at: frame.minX + 4), 0)
        XCTAssertGreaterThan(depth(dock, at: frame.minX + 13), 12)
        XCTAssertEqual(depth(dock, at: frame.maxX - 4), 0)
        XCTAssertGreaterThan(depth(dock, at: frame.maxX - 13), 12)
    }

    func testSnowplowUsesTheDockEdgesAndFallsBackToTheScreenEdges() {
        let scene = SnowScene(size: CGSize(width: 1_500, height: 960))
        let usable = CGRect(x: 0, y: 64, width: 1_500, height: 860)
        let dock = CGRect(x: 420, y: 1, width: 660, height: 60)
        scene.setFloor(visibleFrame: usable, dock: dock)
        XCTAssertEqual(scene.snowplowSpan, 420...1_080)
        XCTAssertEqual(scene.floorHeight(at: 419), 0)
        XCTAssertEqual(scene.floorHeight(at: 1_081), 0)
        XCTAssertEqual(scene.floorHeight(at: 750), 61)
        scene.setFloor(visibleFrame: usable)
        XCTAssertEqual(scene.snowplowSpan, 0...1_500)
        XCTAssertEqual(scene.floorHeight(at: 419), 64)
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
