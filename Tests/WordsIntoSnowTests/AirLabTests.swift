#if DEBUG
import AppKit
import XCTest
@testable import WordsIntoSnow

final class AirLabTests: XCTestCase {
    func testPanelControlsApplyLiveAndAllPagesRemainReachable() throws {
        var tuning = AirTuning()
        var layers = AirLayers()
        var closed = false
        let panel = AirDebugView(frame: CGRect(x: 0,y: 0,width: 350,height: 500),tuning: tuning,layers: layers,
                                 changed: { tuning = $0 },visibility: { layers = $0 },close: { closed = true })
        func contents(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(contents) }
        let tabs = try XCTUnwrap(contents(panel).compactMap { $0 as? NSPopUpButton }.first)
        func select(_ section: String) {
            tabs.selectItem(withTitle: section)
            _ = tabs.sendAction(tabs.action,to: tabs.target)
        }
        func button(_ title: String) throws -> NSButton {
            try XCTUnwrap(contents(panel).compactMap { $0 as? NSButton }.first { $0.title == title })
        }
        for section in ["Filter","Gesture","Mapping","Stroke"] {
            select(section)
            let sliders = contents(panel).compactMap { $0 as? NSSlider }
            XCTAssertEqual(sliders.count,AirTuning.dials.filter { $0.section == section }.count)
            for slider in sliders {
                let dial = AirTuning.dials[slider.tag]
                slider.doubleValue = dial.range.lowerBound
                _ = slider.sendAction(slider.action,to: slider.target)
                XCTAssertEqual(tuning[keyPath: dial.key],dial.range.lowerBound,accuracy: 0.000001)
            }
        }
        select("Gesture")
        let scheme = try XCTUnwrap(contents(panel).compactMap { $0 as? NSPopUpButton }.first { $0 !== tabs })
        scheme.selectItem(withTitle: AirScheme.space.rawValue)
        _ = scheme.sendAction(scheme.action,to: scheme.target)
        XCTAssertEqual(tuning.scheme,.space)
        select("Layers")
        try button("显示全屏摄像头底图").performClick(nil)
        XCTAssertFalse(layers.camera)
        try button("原始映射轨迹").performClick(nil)
        XCTAssertTrue(layers.rawTrace)
        select("Presets")
        let preset = try XCTUnwrap(contents(panel).compactMap { $0 as? NSPopUpButton }.first { $0 !== tabs })
        preset.selectItem(withTitle: "Stability First")
        _ = preset.sendAction(preset.action,to: preset.target)
        XCTAssertEqual(tuning,AirTuning.experiments[0].1)
        try button("恢复默认参数").performClick(nil)
        XCTAssertEqual(tuning,AirTuning())
        try button("关闭").performClick(nil)
        XCTAssertTrue(closed)
    }

    func testBackdropRetainsOnlyCurrentImageAndMirrorsRealLayer() throws {
        let size = CGSize(width: 640,height: 480)
        let backdrop = AirCameraBackdrop(frame: CGRect(origin: .zero,size: size))
        let bitmap = try XCTUnwrap(CGContext(data: nil,width: 4,height: 2,bitsPerComponent: 8,bytesPerRow: 16,
                                             space: CGColorSpaceCreateDeviceRGB(),bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        bitmap.setFillColor(NSColor.systemRed.cgColor)
        bitmap.fill(CGRect(x: 0,y: 0,width: 2,height: 2))
        let image = try XCTUnwrap(bitmap.makeImage())
        let camera = CGSize(width: image.width,height: image.height)
        let m = AirMapper(camera: camera,canvas: size,tuning: AirTuning())
        let projection = AirProjection(camera: camera,canvas: size,mapper: m,aligned: false)
        backdrop.display(image,projection: projection)
        let video = try XCTUnwrap(backdrop.layer?.sublayers?.first)
        XCTAssertNotNil(video.contents)
        XCTAssertEqual(video.affineTransform().a,-1)
        XCTAssertEqual(video.frame.minX,projection.image.minX,accuracy: 0.001)
        XCTAssertEqual(video.frame.minY,projection.image.minY,accuracy: 0.001)
        XCTAssertEqual(video.frame.size,projection.image.size)
        XCTAssertEqual(video.frame.width/video.frame.height, camera.width/camera.height, accuracy: 1e-6)
        XCTAssertTrue(video.frame.contains(backdrop.bounds))
        backdrop.clear()
        XCTAssertNil(video.contents)
    }
}
#endif
