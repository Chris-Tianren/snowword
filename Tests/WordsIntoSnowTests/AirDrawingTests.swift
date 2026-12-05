import AppKit
import AVFoundation
import Metal
import Vision
import XCTest
@testable import WordsIntoSnow

final class AirDrawingTests: XCTestCase {
    private let size = CGSize(width: 400,height: 400)
    private var mapper: AirMapper { AirMapper(camera: size,canvas: size,tuning: AirTuning()) }
    private func pose(x: Double = 0.5, pointing: Bool = true, side: VNChirality = .left) -> AirHand {
        var joints: [AirJoint: AirLandmark] = [:]
        func add(_ key: AirJoint, _ dx: Double, _ y: Double) {
            joints[key] = AirLandmark(position: CGPoint(x: x+dx,y: y),confidence: 0.95)
        }
        add(.wrist,0,0.32)
        add(.thumbTip,0.01,0.42)
        let fingers: [[AirJoint]] = [[.indexMCP,.indexPIP,.indexDIP,.indexTip],
                                     [.middleMCP,.middlePIP,.middleDIP,.middleTip],
                                     [.ringMCP,.ringPIP,.ringDIP,.ringTip],
                                     [.littleMCP,.littlePIP,.littleDIP,.littleTip]]
        for (i, finger) in fingers.enumerated() {
            let dx = Double(i-1)*0.02
            add(finger[0],dx,0.42)
            let extended = i == 0 && pointing
            add(finger[1],dx,0.48)
            add(finger[2],dx+0.005,extended ? 0.52 : 0.46)
            add(finger[3],dx+0.006,extended ? 0.57 : 0.43)
        }
        return AirHand(joints: joints,chirality: side)
    }

    func testAcquireLiftLossAndReplacementRequireNewConfirmation() {
        var g = AirGesture()
        func sample(_ hands: [AirHand], _ t: Int) {
            g.update(hands,time: Double(t)/30,camera: size,mapper: mapper)
        }
        let left = pose()
        sample([left],0)
        XCTAssertEqual(g.state,.hovering)
        sample([left],1)
        sample([left],2)
        XCTAssertEqual(g.state,.drawing)
        sample([pose(x: 0.8,side: .right),left],3)
        XCTAssertEqual(g.state,.drawing)
        XCTAssertEqual(g.hand?.chirality,.left)
        sample([pose(pointing: false)],4)
        XCTAssertEqual(g.state,.hovering)
        var bad = left.joints
        bad[.indexTip] = AirLandmark(position: .zero,confidence: 0.1)
        sample([AirHand(joints: bad,chirality: .left)],5)
        XCTAssertEqual(g.state,.trackingLost)
        XCTAssertNil(g.position)
        sample([pose(x: 0.7,side: .right)],6)
        XCTAssertEqual(g.state,.trackingLost)
        for i in 25...27 { sample([pose(x: 0.65,side: .right)],i) }
        XCTAssertEqual(g.state,.drawing)
        sample([],28)
        sample([pose(x: 0.65,side: .right)],29)
        XCTAssertEqual(g.state,.hovering)
    }

    func testSideFistRequiresSustainedMotionAndStopsImmediately() {
        var g = AirGesture()
        for i in 0..<10 { g.update([pose(pointing: false)],time: Double(i)/30,camera: size,mapper: mapper) }
        XCTAssertEqual(g.state,.hovering)
        for i in 10...18 {
            g.update([pose(x: 0.5+0.009*Double(i-9),pointing: false)],time: Double(i)/30,camera: size,mapper: mapper)
        }
        XCTAssertEqual(g.state,.erasing)
        g.update([pose(x: 0.581,pointing: false)],time: 19.0/30,camera: size,mapper: mapper)
        XCTAssertEqual(g.state,.hovering)
    }

    func testMappingMirrorsAndPreservesCameraAspectAcrossRetinaScales() {
        let camera = CGSize(width: 640,height: 480)
        let a = AirMapper(camera: camera,canvas: CGSize(width: 1200,height: 750),tuning: AirTuning())
        let b = AirMapper(camera: camera,canvas: CGSize(width: 2400,height: 1500),tuning: AirTuning())
        XCTAssertEqual(a.region,b.region)
        XCTAssertEqual(a.region.width*640/(a.region.height*480),1.6,accuracy: 0.0001)
        XCTAssertEqual(a.map(CGPoint(x: 1,y: 1)),.zero)
        XCTAssertEqual(a.map(.zero),CGPoint(x: 1,y: 1))
    }

    func testJitterIsFilteredAndAGapStartsInHover() throws {
        var gesture = AirGesture()
        var positions: [Double] = []
        for i in 0..<20 {
            let x = i.isMultiple(of: 2) ? 0.498 : 0.502
            gesture.update([pose(x: x)], time: Double(i)/30, camera: size, mapper: mapper)
            if i > 10 { positions.append(try XCTUnwrap(gesture.position).x) }
        }
        XCTAssertEqual(gesture.state, .drawing)
        let range = try XCTUnwrap(positions.max()) - XCTUnwrap(positions.min())
        XCTAssertLessThan(range, 0.002)
        gesture.update([pose(x: 0.58)], time: 1.0, camera: size, mapper: mapper)
        XCTAssertEqual(gesture.state, .hovering)
    }

    func testRepeatedLocalSweepsRelaxBothBanksAndBedOnlyUnderTheHand() {
        var brush = SnowfieldBrush(extent: size)
        brush.receive(.began(CGPoint(x: 0.1,y: 0.5)))
        brush.receive(.ended(CGPoint(x: 0.9,y: 0.5)))
        let indices = [200,211].map { Int(Double($0)/400*Double(brush.height))*brush.width + brush.width/2 }
        let outside = brush.height/2*brush.width+brush.width/5
        let original = brush.heights
        let a = CGPoint(x: 0.45,y: 0.5), b = CGPoint(x: 0.55,y: 0.5)
        brush.erase(from: a,to: a)
        XCTAssertEqual(brush.heights,original)
        brush.erase(from: a,to: b)
        let first = brush.heights
        brush.erase(from: b,to: a)
        for i in indices {
            XCTAssertLessThan(abs(first[i]),abs(original[i]))
            XCTAssertLessThan(abs(brush.heights[i]),abs(first[i]))
            XCTAssertGreaterThan(abs(brush.heights[i]),0)
        }
        XCTAssertEqual(brush.heights[outside],original[outside])
    }

    private final class Camera: AirVideoSource {
        var starts = 0, stops = 0
        func start() { starts += 1 }
        func stop() { stops += 1 }
#if DEBUG
        var preview = false
        func showPreview(_ enabled: Bool) { preview = enabled }
#endif
    }

    func testPermissionCancellationDenialAndCaptureFailureRestoreMouse() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Requires Metal") }
        let canvas = try SnowfieldCanvas(frame: CGRect(origin: .zero,size: size),material: SnowfieldMaterial())
        canvas.acceptsStrokes = true
        var status = AVAuthorizationStatus.notDetermined
        var reply: ((Bool)->Void)?
        var failure: (() -> Void)?
        var receive: ((AirFrame) -> Void)?
        let camera = Camera()
        let access = AirCameraAccess(status: { status }, request: { reply = $0 },
            create: { frame, failed in receive = frame; failure = failed; return camera }, canStart: { _ in true })
        let view = AirInputView(canvas: canvas,top: 0,devMode: true,access: access)
        view.setInteractive(true)
        func views(_ root: NSView) -> [NSView] { [root]+root.subviews.flatMap(views) }
        let picker = try XCTUnwrap(views(view).compactMap { $0 as? NSSegmentedControl }.first)
        func selectAir() {
            picker.selectedSegment = 1
            _ = picker.sendAction(picker.action,to: picker.target)
        }
        func confirm() throws {
            let button = try XCTUnwrap(views(view).compactMap { $0 as? NSButton }.first {
                $0.action == NSSelectorFromString("authorize")
            })
            button.performClick(nil)
        }
        func deliver(_ granted: Bool) {
            let delivered = expectation(description: "permission result processed")
            reply?(granted)
            DispatchQueue.main.async { delivered.fulfill() }
            wait(for: [delivered],timeout: 2)
        }
        selectAir()
        XCTAssertNil(reply)
        try confirm()
        view.stop()
        deliver(true)
        XCTAssertEqual(camera.starts,0)
        selectAir()
        try confirm()
        deliver(false)
        XCTAssertTrue(canvas.mouseDrawing)
        status = .authorized
        canvas.receive(.began(CGPoint(x: 0.8, y: 0.8)))
        canvas.receive(.ended(nil))
        let mouseSnow = canvas.brush.heights
        selectAir()
        XCTAssertEqual(camera.starts,1)
        XCTAssertEqual(canvas.brush.heights, mouseSnow)
#if DEBUG
        view.toggleDebug()
        XCTAssertTrue(camera.preview)
        XCTAssertNotNil(views(view).first { $0 is AirDebugView })
        view.toggleDebug()
        XCTAssertFalse(camera.preview)
#endif
        let start = ProcessInfo.processInfo.systemUptime - 0.12
        for i in 0..<4 {
            receive?(AirFrame(hands: [pose()], size: size, time: start+Double(i)/30, preview: nil))
        }
        let sharedSnow = canvas.brush.heights
        XCTAssertNotEqual(sharedSnow, mouseSnow)
        let oldFrame = receive
        picker.selectedSegment = 0
        _ = picker.sendAction(picker.action, to: picker.target)
        XCTAssertEqual(canvas.brush.heights, sharedSnow)
        XCTAssertTrue(canvas.mouseDrawing)
        selectAir()
        oldFrame?(AirFrame(hands: [], size: size, time: start, preview: nil))
        XCTAssertEqual(canvas.brush.heights, sharedSnow)
        failure?()
        XCTAssertTrue(canvas.mouseDrawing)
        XCTAssertEqual(camera.stops,2)
        selectAir()
        view.setInteractive(false)
        XCTAssertEqual(camera.stops,3)
    }
}
