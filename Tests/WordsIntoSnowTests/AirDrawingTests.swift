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

    func testGestureSchemesCandidateReplayAndImmediateInkFreeze() throws {
        var g = AirGesture()
        func sample(_ hand: AirHand?, _ t: Double, space: Bool = false) {
            g.update(hand.map { [$0] } ?? [], time: t, camera: size, mapper: mapper, spaceHeld: space)
        }
        g.tuning.liftTime = 0.10
        for i in 0...2 { sample(pose(x: 0.50+Double(i)*0.004), Double(i)/30) }
        XCTAssertTrue(g.begins)
        XCTAssertEqual(g.samples.count, 3)
        XCTAssertNotEqual(g.samples.first, g.samples.last)
        sample(pose(pointing: false), 0.10)
        XCTAssertFalse(g.writing)
        XCTAssertTrue(g.samples.isEmpty)
        sample(pose(pointing: false), 0.21)
        XCTAssertEqual(g.state,.hovering)

        g = AirGesture()
        g.tuning.scheme = .openPalm
        g.tuning.confirmTime = 0
        sample(pose(), 1)
        XCTAssertTrue(g.writing)
        var joints = pose().joints
        for keys: [AirJoint] in [[.middleMCP,.middlePIP,.middleDIP,.middleTip],
                                 [.ringMCP,.ringPIP,.ringDIP,.ringTip],[.littleMCP,.littlePIP,.littleDIP,.littleTip]] {
            let base = try XCTUnwrap(joints[keys[0]]).position
            for i in 1...3 {
                joints[keys[i]] = AirLandmark(position: CGPoint(x: base.x,y: base.y+0.05*Double(i)),confidence: 0.98)
            }
        }
        let open = AirHand(joints: joints, chirality: .left)
        sample(open, 1.04)
        XCTAssertFalse(g.writing)
        // An open palm holds the pen up in A, even with an extended index.
        g = AirGesture()
        g.tuning.scheme = .bend
        g.tuning.confirmTime = 0
        sample(open, 2)
        XCTAssertTrue(g.writing)

        g = AirGesture()
        g.tuning.scheme = .pinch
        g.tuning.confirmTime = 0
        joints[.thumbTip] = joints[.indexTip]
        sample(AirHand(joints: joints,chirality: .left),3)
        XCTAssertTrue(g.writing)
        sample(open, 3.03)
        XCTAssertFalse(g.writing)

        g = AirGesture()
        g.tuning.scheme = .space
        let tracking = AirHand(joints: pose().joints.filter { [.wrist,.middleMCP,.indexTip].contains($0.key) },chirality: .left)
        sample(tracking, 4)
        XCTAssertFalse(g.writing)
        sample(tracking, 4.03, space: true)
        XCTAssertTrue(g.begins)
        sample(nil, 4.06, space: true)
        XCTAssertFalse(g.writing)
        sample(tracking, 4.09)
        XCTAssertTrue(g.samples.isEmpty)
    }

    func testProjectionOfWholeImageAndMappedCropForBothMirrorDirections() {
        let camera = CGSize(width: 640,height: 480), canvas = CGSize(width: 1600,height: 900)
        for mirror in [true,false] {
            var tuning = AirTuning()
            tuning.mirror = mirror
            tuning.offsetY = 0.18
            tuning.sensitivityX = 1.4
            let m = AirMapper(camera: camera,canvas: canvas,tuning: tuning)
            let full = AirProjection(camera: camera,canvas: canvas,mapper: m,aligned: false)
            XCTAssertEqual(full.image, CGRect(x: 200,y: 0,width: 1200,height: 900))
            let crop = AirProjection(camera: camera,canvas: canvas,mapper: m,aligned: true)
            let p = CGPoint(x: m.region.minX+m.region.width*0.2,y: m.region.midY)
            XCTAssertEqual(crop.cameraPoint(p).x, m.map(p).x*canvas.width, accuracy: 0.001)
            XCTAssertEqual(crop.cameraPoint(p).y, (1-m.map(p).y)*canvas.height, accuracy: 0.001)
        }
    }

    func testSamplingSwitchAndMinimumTravelActOnSnow() {
        let a = CGPoint(x: 0.1,y: 0.5), b = CGPoint(x: 0.9,y: 0.5)
        var brush = SnowfieldBrush(extent: size)
        brush.interpolate = false
        brush.minMove = 10
        brush.receive(.began(a))
        let initial = brush.heights
        brush.receive(.moved(CGPoint(x: 0.11,y: 0.5)))
        XCTAssertEqual(brush.heights,initial)
        brush.receive(.moved(b))
        let middle = brush.height/2*brush.width+brush.width/2
        XCTAssertEqual(brush.heights[middle],0)
        brush.interpolate = true
        brush.receive(.began(a))
        brush.receive(.moved(b))
        XCTAssertLessThan(brush.heights[middle],0)
    }

#if DEBUG
    func testSavedAndNamedPresetsRoundTripAndInvalidImportIsRejected() throws {
        let id = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let store = AirPresetStore(defaults)
        var t = AirTuning()
        t.scheme = .space
        try store.save("A",tuning: t)
        try store.saveCurrent(t)
        t.sensitivityX = 1.75
        try store.save("B",tuning: t)
        XCTAssertEqual(try store.parse(XCTUnwrap(store.named["B"])),t)
        XCTAssertNotEqual(store.current,t)
        XCTAssertEqual(try store.parse(XCTUnwrap(store.named["A"])),store.current)
        t.spacing = 0
        XCTAssertThrowsError(try store.parse(store.export(t)))
        XCTAssertThrowsError(try store.parse(Data("{}".utf8)))
    }
#endif

    private final class Camera: AirVideoSource {
        var starts = 0, stops = 0
        func start() { starts += 1 }
        func stop() { stops += 1 }
        var preview = false
        func showPreview(_ enabled: Bool) { preview = enabled }
    }

#if DEBUG
    private final class LocalWindow: NSWindow {
        var focused = true
        override var isKeyWindow: Bool { focused }
    }

    func testLocalSpaceKeyEdgesFocusAndRepeatWithSyntheticFrames() throws {
        let saved = UserDefaults.standard.object(forKey: "AirDrawingGuideSeen")
        UserDefaults.standard.set(true, forKey: "AirDrawingGuideSeen")
        defer { UserDefaults.standard.set(saved, forKey: "AirDrawingGuideSeen") }
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Requires Metal") }
        let canvas = try SnowfieldCanvas(frame: CGRect(origin: .zero,size: size),material: SnowfieldMaterial())
        canvas.acceptsStrokes = true
        var receive: ((AirFrame) -> Void)?
        let access = AirCameraAccess(status: { .authorized }, request: { _ in XCTFail("Already authorized") },
                                     create: { frame, _ in receive = frame; return Camera() }, canStart: { _ in true })
        let view = AirInputView(canvas: canvas,top: 0,devMode: true,access: access)
        let window = LocalWindow(contentRect: canvas.bounds,styleMask: [.borderless],backing: .buffered,defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { view.stop(); window.close() }
        view.setInteractive(true)
        view.toggleDebug()
        func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
        let tabs = try XCTUnwrap(views(view).compactMap { $0 as? NSPopUpButton }.first)
        tabs.selectItem(withTitle: "Gesture")
        _ = tabs.sendAction(tabs.action,to: tabs.target)
        let scheme = try XCTUnwrap(views(view).compactMap { $0 as? NSPopUpButton }.first { $0 !== tabs })
        scheme.selectItem(withTitle: AirScheme.space.rawValue)
        _ = scheme.sendAction(scheme.action,to: scheme.target)
        view.toggleDebug()
        let picker = try XCTUnwrap(views(view).compactMap { $0 as? NSSegmentedControl }.first)
        picker.selectedSegment = 1
        _ = picker.sendAction(picker.action,to: picker.target)
        let start = ProcessInfo.processInfo.systemUptime-0.15
        func key(_ type: NSEvent.EventType, at t: Double, repeated: Bool = false) throws -> Bool {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: type,location: .zero,modifierFlags: [],timestamp: start+t,
                windowNumber: 0,context: nil,characters: " ",charactersIgnoringModifiers: " ",isARepeat: repeated,keyCode: 49))
            return view.handleSpace(event)
        }
        func frame(_ x: Double, _ t: Double) {
            receive?(AirFrame(hands: [pose(x: x)],size: size,time: start+t,preview: nil))
        }
        let initial = canvas.brush.heights
        window.focused = false
        XCTAssertFalse(try key(.keyDown,at: 0))
        frame(0.50,0.02)
        XCTAssertEqual(initial,canvas.brush.heights)
        window.focused = true
        XCTAssertTrue(try key(.keyDown,at: 0.03))
        frame(0.51,0.04)
        XCTAssertNotEqual(initial,canvas.brush.heights)
        XCTAssertTrue(try key(.keyUp,at: 0.05))
        let lifted = canvas.brush.heights
        frame(0.56,0.06)
        XCTAssertEqual(lifted,canvas.brush.heights)
        XCTAssertTrue(try key(.keyDown,at: 0.07))
        view.releaseSpace()
        XCTAssertTrue(try key(.keyDown,at: 0.08,repeated: true))
        frame(0.60,0.11)
        XCTAssertEqual(lifted,canvas.brush.heights)
    }
#endif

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
        XCTAssertTrue(camera.preview)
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
