import CoreGraphics
import XCTest
@testable import WordsIntoSnow

final class SnowMaskTests: XCTestCase {
    func testCutOnlyDetachesWhenItCrossesTheStroke() {
        var mask = SnowMask(width: 12, height: 8, pixels: Array(repeating: 1, count: 96))
        XCTAssertTrue(mask.mark(from: CGPoint(x: 5.5, y: 8), to: CGPoint(x: 5.5, y: 4),
                                radius: 0.6, value: 0))
        XCTAssertEqual(mask.components().count, 1)
        XCTAssertTrue(mask.mark(from: CGPoint(x: 5.5, y: 4), to: CGPoint(x: 5.5, y: 0),
                                radius: 0.6, value: 0))
        XCTAssertEqual(mask.components().map(\.area).sorted(), [40, 48])
    }

    func testRingHoldsAfterOneCutAndSplitsAfterTwo() {
        let samples: [UInt8] = (0..<144).map { index in
            let x = index % 12
            let y = index / 12
            return x < 3 || x > 8 || y < 3 || y > 8 ? 1 : 0
        }
        var mask = SnowMask(width: 12, height: 12, pixels: samples)
        XCTAssertFalse(mask.contains(local: CGPoint(x: 6, y: 6)))
        mask.mark(from: CGPoint(x: 5.5, y: 9), to: CGPoint(x: 5.5, y: 12), radius: 0.6, value: 0)
        XCTAssertEqual(mask.components().count, 1)
        mask.mark(from: CGPoint(x: 5.5, y: 0), to: CGPoint(x: 5.5, y: 3), radius: 0.6, value: 0)
        XCTAssertEqual(mask.components().count, 2)
    }

    func testShatterPreservesTheOccupiedArea() {
        var mask = SnowMask(width: 24, height: 20, pixels: Array(repeating: 1, count: 480))
        mask.mark(from: CGPoint(x: 2, y: 10), to: CGPoint(x: 15, y: 10), radius: 1, value: 2)
        let fragments = mask.impactFragments(at: CGPoint(x: 2, y: 10))
        XCTAssertGreaterThan(fragments.count, 1)
        XCTAssertEqual(fragments.map(\.area).reduce(0, +), mask.area)
    }

    func testOnlyTheImpactedLetterIsSelectedInsideAConnectedSilhouette() throws {
        let left = CGPath(rect: CGRect(x: 0, y: 0, width: 20, height: 38), transform: nil)
        let right = CGPath(rect: CGRect(x: 20, y: 16, width: 24, height: 22), transform: nil)
        let merged = try XCTUnwrap(SnowMask(outlines: [.init(path: left, glyph: 1),
                                                      .init(path: right, glyph: 2)]).components().first)
        let hit = try XCTUnwrap(merged.glyph(at: CGPoint(x: 7, y: 12)))
        let split = merged.split(glyph: hit)
        XCTAssertEqual(split.struck.map(\.area), [760])
        XCTAssertEqual(split.attached.map(\.area), [528])
        let cracks = try XCTUnwrap(split.struck.first).impactFragments(at: CGPoint(x: 7, y: 12))
        XCTAssertGreaterThan(cracks.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(cracks.map(\.area).max()), 100)
        XCTAssertEqual(cracks.map(\.area).reduce(0, +), 760)
    }

    func testFallingClumpsStayCompactEvenWithALargeLoad() {
        for clump in SnowClump.allCases {
            for load: CGFloat in [5, 150, 800, 6_000] {
                let size = clump.fallSize(for: load)
                XCTAssertLessThanOrEqual(size.width, 24)
                XCTAssertGreaterThanOrEqual(size.height / size.width, 0.68)
            }
        }
        XCTAssertLessThan(SnowClump.round.fallSize(for: 9).width, 3.2)
    }

    func testSnowReliefKeepsANearlyWhiteCoreAndCoolerRim() throws {
        let mask = SnowMask(width: 24, height: 24, pixels: Array(repeating: 1, count: 576))
        let image = try XCTUnwrap(mask.reliefImage())
        let data = try XCTUnwrap(image.dataProvider?.data) as Data
        let middle = image.width / 2 * image.bytesPerRow
        let core = middle + image.width / 2 * 4
        XCTAssertGreaterThan(data[core], 232)
        XCTAssertGreaterThan(data[core + 2], data[core])
        let rim = middle + (SnowMask.reliefPadding - 1) * 4
        XCTAssertGreaterThan(Int(data[rim + 2]) - Int(data[rim]), 10)
    }

    func testRealFontAndSubmissionLimits() throws {
        let lettering = Lettering()
        let available = CGSize(width: 1_200, height: 800)
        let masks = try lettering.makeLayout(for: "  Hi, 雪 8!  ", available: available).flatMap(\.masks)
        XCTAssertGreaterThan(masks.count, 5)
        XCTAssertThrowsError(try lettering.makeLayout(for: " ", available: available))
        XCTAssertThrowsError(try lettering.makeLayout(for: String(repeating: "M", count: Lettering.maximumCharacters + 1),
                                                      available: available))
        XCTAssertThrowsError(try lettering.makeLayout(for: "one\ntwo\nthree\nfour\nfive", available: available))
        XCTAssertNoThrow(try lettering.makeLayout(for: "one\ntwo\nthree\nfour", available: available))
    }

    func testLongDraftFitsAndValidationUsesTheSameLayoutRules() throws {
        let lettering = Lettering()
        let screen = CGSize(width: 1512, height: 892)
        let example = "Grab some food, will be back soon"
        XCTAssertGreaterThan(example.count, 24)
        XCTAssertNoThrow(try lettering.validate(example, available: screen, heightLimit: 330))
        XCTAssertFalse(try lettering.makeLayout(for: example, available: screen, heightLimit: 330).isEmpty)

        let sentence = Array(repeating: "Soft snow falls", count: 3).joined(separator: " ") + " go"
        XCTAssertEqual(sentence.count, 50)
        let words = try lettering.makeLayout(for: sentence, available: screen, heightLimit: 400)
        XCTAssertEqual(words.count, 10)
        XCTAssertGreaterThan(Set(words.map(\.row)).count, 1)

        let chinese = String(repeating: "雪落在窗前", count: 10)
        XCTAssertGreaterThan(try lettering.makeLayout(for: chinese, available: screen, heightLimit: 410).count, 1)
        XCTAssertThrowsError(try lettering.validate(chinese + "雪", available: screen, heightLimit: 410))
    }

    func testCharacterLimitCountsComposedCharactersAndTypedSpaces() throws {
        let draft = String(repeating: "e\u{301}", count: 50)
        XCTAssertEqual(try Lettering.checkedText(draft), draft)
        XCTAssertThrowsError(try Lettering.checkedText(draft + " ")) { error in
            XCTAssertEqual(error.localizedDescription, "Maximum 50 characters.")
        }
    }

    func testCaveatJoinsSelectedPairsAndKeepsPenLifts() throws {
        let lettering = Lettering()
        let available = CGSize(width: 1_200, height: 800)
        let joined = try lettering.makeLayout(for: "me", available: available)
        let lifted = try lettering.makeLayout(for: "ll", available: available)
        XCTAssertEqual(joined.first?.masks.count, 1)
        XCTAssertEqual(lifted.first?.masks.count, 2)
    }

    func testHeavierCaveatStillKeepsTheCounterInO() throws {
        let word = try XCTUnwrap(Lettering().makeLayout(for: "O", available: CGSize(width: 1_200, height: 800)).first)
        let mask = try XCTUnwrap(word.masks.first)
        XCTAssertEqual(word.masks.count, 1)
        let y = mask.height / 2
        let row = mask.pixels[(y * mask.width)..<((y + 1) * mask.width)]
        XCTAssertGreaterThan(row.filter { $0 != 0 }.count, 16)
        XCTAssertEqual(mask.pixels[y * mask.width + mask.width / 2], 0)
    }

    func testTwoWordsStackAndLongLinesWrapAtWordBoundaries() throws {
        let lettering = Lettering()
        let available = CGSize(width: 1_200, height: 800)
        let words = try lettering.makeLayout(for: "Snowfall melt", available: available)
        XCTAssertEqual(words.map(\.row), [0, 1])
        let top = try XCTUnwrap(words.first?.masks.map(\.origin.y).min())
        let bottom = try XCTUnwrap(words.last?.masks.map { $0.origin.y + $0.size.height }.max())
        XCTAssertGreaterThan(top, bottom)
        let wrapped = try lettering.makeLayout(for: "snow falls very slowly",
                                               available: CGSize(width: 740, height: 800))
        XCTAssertEqual(wrapped.count, 4)
        XCTAssertEqual(Set(wrapped.map(\.row)), [0, 1])
        let manual = try lettering.makeLayout(for: "one two\nthree", available: available)
        XCTAssertEqual(manual.map(\.row), [0, 0, 1])
    }

    func testVectorMaskRetainsOrientationAndOpenCounters() {
        let shape = CGMutablePath()
        shape.addLines(between: [CGPoint(x: 0, y: 0), CGPoint(x: 8, y: 0), CGPoint(x: 8, y: 4),
                                 CGPoint(x: 2, y: 4), CGPoint(x: 2, y: 9), CGPoint(x: 0, y: 9)])
        shape.closeSubpath()
        let mask = SnowMask(paths: [shape])
        XCTAssertTrue(mask.contains(local: CGPoint(x: 6, y: 1)))
        XCTAssertFalse(mask.contains(local: CGPoint(x: 6, y: 7)))
        XCTAssertEqual(mask.topEdge()[1], 9)
        XCTAssertEqual(mask.topEdge()[6], 4)

        let ring = CGMutablePath()
        ring.addRect(CGRect(x: 0, y: 0, width: 10, height: 10))
        ring.addLines(between: [CGPoint(x: 2, y: 2), CGPoint(x: 2, y: 8),
                                CGPoint(x: 8, y: 8), CGPoint(x: 8, y: 2)])
        ring.closeSubpath()
        let stencil = SnowMask(paths: [ring])
        XCTAssertTrue(stencil.contains(local: CGPoint(x: 1, y: 1)))
        XCTAssertFalse(stencil.contains(local: CGPoint(x: 5, y: 5)))
    }
}
