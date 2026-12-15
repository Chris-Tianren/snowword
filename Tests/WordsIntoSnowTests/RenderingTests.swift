import SpriteKit
import XCTest
@testable import WordsIntoSnow

final class RenderingTests: XCTestCase {
    func testLocalMeltMatchesFullRaster() throws {
        let bank = SnowBankLayer()
        func draw(_ layer: SnowBankLayer, _ depth: CGFloat, _ glass: CGRect?) throws -> Data {
            var raster: Data?
            layer.inspectRaster = { raster = $0 }
            defer { layer.inspectRaster = nil }
            layer.paint(from: 0, through: 1440, base: { _ in 0 },
                        height: { abs($0 - 720) < 10 ? depth : 18 }, foregroundGlass: glass)
            return try XCTUnwrap(raster)
        }
        let glass = CGRect(x: 700, y: 0, width: 40, height: 40)
        _ = try draw(bank, 18, nil)
        let original = bank.sprite.texture
        bank.paint(from: 0, through: 1440, base: { _ in 0 }, height: { _ in 18 }, foregroundGlass: nil)
        XCTAssertTrue(original === bank.sprite.texture)
        for depth: CGFloat in [7, 0, 14] {
            let masked = try draw(bank, depth, glass)
            XCTAssertLessThan(bank.shadedColumns, 50)
            XCTAssertEqual(masked, try draw(SnowBankLayer(), depth, glass))
            XCTAssertEqual(try draw(bank, depth, nil), try draw(SnowBankLayer(), depth, nil))
        }
    }

    func testEmptyVisibleShelfCanSleepAndWake() {
        let scene = SnowScene(size: CGSize(width: 1000, height: 720))
        scene.setShelf(frame: CGRect(x: 50, y: 100, width: 220, height: 60))
        scene.toggleSnowfall()
        scene.update(1)
        XCTAssertTrue(scene.idleRendering)
        scene.toggleSnowfall()
        XCTAssertFalse(scene.idleRendering)
        scene.update(2)
        XCTAssertFalse(scene.idleRendering)
    }
}
