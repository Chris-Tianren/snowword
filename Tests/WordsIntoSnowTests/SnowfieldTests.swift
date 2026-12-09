import AppKit
import Metal
import XCTest
@testable import WordsIntoSnow

final class SnowfieldTests: XCTestCase {
    func testFastStrokeLeavesContinuousGrooveAndRaisedBanks() {
        var brush = SnowfieldBrush(extent: CGSize(width: 720, height: 400))
        _ = brush.takeDirtyRegion()
        brush.receive(.began(CGPoint(x: 0.1, y: 0.5)))
        brush.receive(.ended(CGPoint(x: 0.9, y: 0.5)))

        for x in stride(from: 0.11, through: 0.89, by: 0.01) {
            XCTAssertLessThan(height(in: brush, x: x, y: 0.5), -1.8)
            XCTAssertGreaterThan(height(in: brush, x: x, y: 0.5 - 10.0 / 400), 0.4)
            XCTAssertGreaterThan(height(in: brush, x: x, y: 0.5 + 10.0 / 400), 0.4)
        }
        let region = brush.takeDirtyRegion()
        XCTAssertLessThan(region.height, 45)
        XCTAssertGreaterThan(region.width, 750)
        XCTAssertTrue(brush.takeDirtyRegion().isNull)
    }

    func testMouseAndAirStrokesStayIndependentOnTheSameSnow() {
        var brush = SnowfieldBrush(extent: CGSize(width: 400, height: 400))
        brush.receive(.began(CGPoint(x: 0.1, y: 0.25)))
        brush.receive(.began(CGPoint(x: 0.1, y: 0.75)), from: .air)
        brush.receive(.moved(CGPoint(x: 0.5, y: 0.25)))
        brush.receive(.moved(CGPoint(x: 0.5, y: 0.75)), from: .air)
        brush.receive(.ended(CGPoint(x: 0.9, y: 0.25)))
        brush.receive(.moved(CGPoint(x: 0.9, y: 0.75)), from: .air)
        brush.receive(.ended(nil), from: .air)

        for x in [0.2, 0.5, 0.8] {
            XCTAssertLessThan(height(in: brush, x: x, y: 0.25), -1.8)
            XCTAssertLessThan(height(in: brush, x: x, y: 0.75), -1.8)
            XCTAssertEqual(height(in: brush, x: x, y: 0.5), 0)
        }
    }

    func testSeparateStrokesRetainTheirGapAndRetracingDeepensSnow() {
        var brush = SnowfieldBrush(extent: CGSize(width: 420, height: 300))
        brush.receive(.began(CGPoint(x: 0.25, y: 0.2)))
        brush.receive(.ended(CGPoint(x: 0.25, y: 0.8)))
        brush.receive(.began(CGPoint(x: 0.75, y: 0.2)))
        brush.receive(.ended(CGPoint(x: 0.75, y: 0.8)))
        XCTAssertEqual(height(in: brush, x: 0.5, y: 0.5), 0)
        let firstDepth = height(in: brush, x: 0.25, y: 0.5)

        brush.receive(.began(CGPoint(x: 0.25, y: 0.2)))
        brush.receive(.ended(CGPoint(x: 0.25, y: 0.8)))
        XCTAssertLessThan(height(in: brush, x: 0.25, y: 0.5), firstDepth)
        XCTAssertGreaterThan(firstDepth, -5.7)
        XCTAssertLessThan(firstDepth, -5.5)
        XCTAssertGreaterThan(height(in: brush, x: 0.25, y: 0.5), firstDepth - 0.7)
    }

    func testCrossingCutsTheOldBanksWithoutBridgingTheBed() {
        var brush = SnowfieldBrush(extent: CGSize(width: 400, height: 400))
        brush.receive(.began(CGPoint(x: 0.2, y: 0.5)))
        brush.receive(.ended(CGPoint(x: 0.8, y: 0.5)))
        let shoulderY = 0.5 + 11.0 / 400
        XCTAssertGreaterThan(height(in: brush, x: 0.5, y: shoulderY), 1)
        brush.receive(.began(CGPoint(x: 0.5, y: 0.2)))
        brush.receive(.ended(CGPoint(x: 0.5, y: 0.8)))
        for offset in -16...16 {
            let position = 0.5 + Double(offset) / 400
            XCTAssertLessThan(height(in: brush, x: 0.5, y: position), -5.4)
            XCTAssertLessThan(height(in: brush, x: position, y: 0.5), -5.4)
        }
    }

    func testClearRestoresAllHeightsAndEndsCurrentStroke() {
        var brush = SnowfieldBrush(extent: CGSize(width: 420, height: 300))
        brush.receive(.began(.zero))
        brush.receive(.moved(CGPoint(x: 1.2, y: 1)))
        XCTAssertLessThan(brush.heights.min() ?? 0, -1)
        brush.clear()
        brush.receive(.ended(CGPoint(x: 0.9, y: 0.9)))
        XCTAssertTrue(brush.heights.allSatisfy { $0 == 0 })
        XCTAssertEqual(brush.takeDirtyRegion(), CGRect(x: 0, y: 0, width: brush.width, height: brush.height))
    }

    func testDesktopPauseKeepsAccumulationAndDoesNotSpendMeltTime() {
        let scene = SnowScene(size: CGSize(width: 320, height: 460))
        scene.setShelf(frame: CGRect(x: 50, y: 100, width: 220, height: 60))
        scene.seedShelf()
        for frame in 0...90 { scene.update(Double(frame) / 30) }
        let contacts = stride(from: 55, through: 265, by: 5).map { CGPoint(x: $0, y: 160) }
        let before = contacts.map { scene.hit(at: $0) }
        XCTAssertTrue(before.contains(.shelfSnow))

        scene.toggleSnowfall()
        scene.setDisplayPaused(true)
        scene.update(120)
        scene.setDisplayPaused(false)
        scene.update(120)

        XCTAssertEqual(contacts.map { scene.hit(at: $0) }, before)
        XCTAssertFalse(scene.snowfallEnabled)
        XCTAssertEqual(scene.snowMeltRemaining, 60)
        scene.update(120.5)
        XCTAssertEqual(scene.snowMeltRemaining, 59.5)
    }

    func testDesktopRenderingRecoversFromAStaleViewPauseWithoutWakingAnIdleScene() {
        let size = CGSize(width: 320, height: 460)
        let view = SnowView(frame: CGRect(origin: .zero, size: size))
        let scene = SnowScene(size: size)
        view.presentScene(scene)

        scene.update(1)
        XCTAssertTrue(view.isPaused)
        scene.recoverRendering()
        XCTAssertTrue(view.isPaused)

        scene.setShelf(frame: CGRect(x: 50, y: 100, width: 220, height: 60))
        XCTAssertFalse(view.isPaused)
        scene.setDisplayPaused(true)
        scene.recoverRendering()
        XCTAssertTrue(view.isPaused)

        scene.setDisplayPaused(false)
        scene.toggleSnowfall()
        scene.update(2)
        view.isPaused = true // SpriteKit restores the state it saved during the dialog.
        scene.recoverRendering()
        XCTAssertFalse(view.isPaused)
        scene.update(20)
        XCTAssertEqual(scene.snowMeltRemaining, 60)
    }

    func testBorderlessSnowfieldWindowCanBeConstructedOnScreen() throws {
        guard let screen = NSScreen.main, MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("A display and Metal device are required")
        }
        let window = try SnowfieldWindow(screen: screen, material: SnowfieldMaterial())
        defer {
            window.canvas.tearDown()
            window.close()
        }
        XCTAssertEqual(window.frame, screen.frame)
        XCTAssertTrue(window.canBecomeKey)
        XCTAssertFalse(window.canvas.acceptsStrokes)

        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        let back = try XCTUnwrap(views(window.field).compactMap { $0 as? NSButton }.first {
            $0.action == NSSelectorFromString("leaveSnowfield")
        })
        XCTAssertEqual(back.title, "")
        XCTAssertEqual(back.imagePosition, .imageOnly)
        XCTAssertNotNil(back.image)
        XCTAssertTrue(back.toolTip?.hasSuffix("(Esc)") == true)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        var exitRequests = 0
        window.onExit = { exitRequests += 1 }
        window.sendEvent(escape)
        XCTAssertEqual(exitRequests, 1)
    }

    func testMetalMaterialRendersBaseTextureAndRelief() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("A Metal device is required") }
        let material = try SnowfieldMaterial()
        let size = CGSize(width: 256, height: 256)
        var brush = SnowfieldBrush(extent: size)
        let reliefDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r16Float, width: brush.width, height: brush.height, mipmapped: false)
        let relief = try XCTUnwrap(material.device.makeTexture(descriptor: reliefDescriptor))
        let targetDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: SnowfieldMaterial.pixelFormat, width: 256, height: 256, mipmapped: false)
        targetDescriptor.storageMode = .private
        targetDescriptor.usage = .renderTarget
        let target = try XCTUnwrap(material.device.makeTexture(descriptor: targetDescriptor))
        let bytesPerRow = 256 * 4
        let bytes = try XCTUnwrap(material.device.makeBuffer(length: bytesPerRow * 256, options: .storageModeShared))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store

        func rasterize() throws -> [UInt8] {
            brush.heights.withUnsafeBytes {
                relief.replace(region: MTLRegionMake2D(0, 0, brush.width, brush.height), mipmapLevel: 0,
                               withBytes: $0.baseAddress!, bytesPerRow: brush.width * MemoryLayout<Float16>.stride)
            }
            let commands = try XCTUnwrap(material.queue.makeCommandBuffer())
            let encoder = try XCTUnwrap(commands.makeRenderCommandEncoder(descriptor: pass))
            material.encode(in: encoder, relief: relief, extent: size)
            encoder.endEncoding()
            let blit = try XCTUnwrap(commands.makeBlitCommandEncoder())
            blit.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                      sourceSize: MTLSize(width: 256, height: 256, depth: 1), to: bytes, destinationOffset: 0,
                      destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: bytes.length)
            blit.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            XCTAssertEqual(commands.status, .completed, String(describing: commands.error))
            return Array(UnsafeBufferPointer(start: bytes.contents().assumingMemoryBound(to: UInt8.self),
                                             count: bytes.length))
        }

        let fresh = try rasterize()
        let redChannel = stride(from: 2, to: fresh.count, by: 4).map { fresh[$0] }
        XCTAssertGreaterThan(Int(redChannel.max() ?? 0) - Int(redChannel.min() ?? 0), 10)

        brush.receive(.began(CGPoint(x: 0.1, y: 0.32)))
        brush.receive(.ended(CGPoint(x: 0.9, y: 0.32)))
        let written = try rasterize()
        let track = (82 * 256 + 128) * 4 + 2
        XCTAssertLessThan(Int(written[track]), Int(fresh[track]) - 10)
        XCTAssertEqual(written[(170 * 256 + 128) * 4 + 2], fresh[(170 * 256 + 128) * 4 + 2])

        brush.clear()
        XCTAssertEqual(try rasterize(), fresh)
    }

    private func height(in brush: SnowfieldBrush, x: Double, y: Double) -> Float {
        Float(brush.heights[Int(y * Double(brush.height)) * brush.width + Int(x * Double(brush.width))])
    }
}
