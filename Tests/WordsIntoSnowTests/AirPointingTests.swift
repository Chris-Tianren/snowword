import XCTest
@testable import WordsIntoSnow

final class AirPointingTests: XCTestCase {
    private let camera = CGSize(width: 1280, height: 720)
    private let canvas = CGSize(width: 1512, height: 982)

    // Approximate positions of the visible skeletons, in the 3024 pixel-wide reference image.
    // The camera image spans y=132...1832. No photograph is needed for replay.
    private func pointing(low: Bool, wristConfidence: Float = 0.95) -> AirHand {
        var joints: [AirJoint: AirLandmark] = [:]
        func add(_ key: AirJoint, _ x: Double, _ y: Double, _ confidence: Float = 0.95) {
            joints[key] = AirLandmark(position: CGPoint(x: 1-x/3024, y: (1832-y)/1700), confidence: confidence)
        }
        if low {
            add(.indexTip,1303,1327)
            add(.indexDIP,1372,1427)
            add(.indexPIP,1443,1491)
            add(.indexMCP,1552,1598)
            add(.middleMCP,1659,1668)
            add(.wrist,1901,1832,wristConfidence)
        } else {
            add(.indexTip,1408,875)
            add(.indexDIP,1485,992)
            add(.indexPIP,1552,1070)
            add(.indexMCP,1633,1181)
            add(.middleMCP,1762,1152)
            add(.middlePIP,1673,1051)
            add(.middleDIP,1644,1084)
            add(.middleTip,1688,1328)
            add(.ringMCP,1886,1178)
            add(.ringPIP,1751,1142)
            add(.ringDIP,1722,1347)
            add(.ringTip,1788,1400)
            add(.littleMCP,1998,1236)
            add(.littlePIP,1850,1206)
            add(.littleDIP,1821,1344)
            add(.littleTip,1874,1379)
            add(.thumbTip,1644,1084)
            add(.wrist,1790,1678,wristConfidence)
        }
        return AirHand(joints: joints,chirality: .right)
    }

    private func frame(_ hand: AirHand, _ i: Int, _ g: inout AirGesture) {
        g.update([hand], time: Double(i)/28, camera: camera,
                 mapper: AirMapper(camera: camera,canvas: canvas,tuning: g.tuning))
    }

    func testForeshortenedStraightIndexWritesAtTheFingertip() throws {
        let h = pointing(low: false)
        for scheme: AirScheme in [.bend,.openPalm] {
            var g = AirGesture()
            g.tuning.scheme = scheme
            for i in 0...5 { frame(h,i,&g) }
            XCTAssertTrue(g.writing,scheme.rawValue)
            let mapper = AirMapper(camera: camera,canvas: canvas,tuning: g.tuning)
            XCTAssertEqual(g.position,try mapper.map(XCTUnwrap(h.joints[.indexTip]).position))
        }
    }

    func testCanStartLowAndKeepOneStrokeAsWristLeavesView() {
        for confidence: Float in [0.95,0.05] {
            var g = AirGesture()
            g.tuning.scheme = .bend
            for i in 0...8 {
                let h = pointing(low: true,wristConfidence: i < 4 ? confidence : 0.05)
                frame(h,i,&g)
                if i >= 3 {
                    XCTAssertTrue(g.writing)
                    XCTAssertFalse(g.begins)
                    XCTAssertNotNil(g.position)
                }
            }
        }
    }

    func testLowPointingActuallyCarvesTheSnowWithPartialLandmarks() throws {
        var g = AirGesture()
        g.tuning.scheme = .bend
        var brush = SnowfieldBrush(extent: canvas)
        let low = pointing(low: true,wristConfidence: 0)
        var joints = low.joints
        joints.removeValue(forKey: .wrist)
        joints.removeValue(forKey: .indexDIP)
        for i in 0..<12 {
            let translated = joints.mapValues {
                AirLandmark(position: CGPoint(x: $0.position.x+Double(i)*0.005, y: $0.position.y),confidence: $0.confidence)
            }
            frame(AirHand(joints: translated,chirality: .right),i,&g)
            for (j,p) in g.samples.enumerated() {
                brush.receive(g.begins && j == 0 ? .began(p) : .moved(p))
            }
        }
        let end = try XCTUnwrap(g.position)
        let index = Int(end.y*Double(brush.height))*brush.width + Int(end.x*Double(brush.width))
        XCTAssertLessThan(brush.heights[index],0)
        XCTAssertTrue(g.writing)
    }

    // Screen-space skeletons from the reported B-mode draw and lift frames.
    // A partially folded index can still have a nearly straight overall chord.
    private func reportedLiftPose(bent: Bool, offsetX: CGFloat = 0, skipDIP: Bool = false) -> AirHand {
        let keys: [AirJoint] = [.indexMCP, .indexPIP, .indexDIP, .indexTip, .middleMCP, .wrist]
        let pixels: [(CGFloat, CGFloat)] = bent
            ? [(1498,1102), (1472,1019), (1427,981), (1360,932), (1613,1092), (1666,1384)]
            : [(1379,1030), (1305,943), (1234,871), (1156,782), (1468,998), (1618,1387)]
        var joints: [AirJoint: AirLandmark] = [:]
        for (key, pixel) in zip(keys, pixels) where !(skipDIP && key == .indexDIP) {
            let location = CGPoint(x: 1-(pixel.0+offsetX)/3024, y: (1832-pixel.1)/1700)
            joints[key] = AirLandmark(position: location, confidence: 0.95)
        }
        return AirHand(joints: joints, chirality: .right)
    }

    func testBendDuringWritingStopsInkThroughTravelAndRestartsSeparately() throws {
        for skipDIP in [false, true] {
            var gesture = AirGesture()
            gesture.tuning.scheme = .bend
            gesture.tuning.liftTime = 0.15
            var snow = SnowfieldBrush(extent: canvas)
            func feed(_ i: Int, bent: Bool, offset: CGFloat = 0) {
                let wasWriting = gesture.writing
                frame(reportedLiftPose(bent: bent, offsetX: offset, skipDIP: skipDIP), i, &gesture)
                if wasWriting && !gesture.writing { snow.receive(.ended(nil)) }
                for (j, p) in gesture.samples.enumerated() {
                    snow.receive(gesture.begins && j == 0 ? .began(p) : .moved(p))
                }
            }
            for i in 0...4 { feed(i, bent: false) }
            XCTAssertTrue(gesture.writing)
            let first = try XCTUnwrap(gesture.position)
            let written = snow.heights
            feed(5, bent: true)
            XCTAssertFalse(gesture.writing)
            XCTAssertTrue(gesture.samples.isEmpty)
            for i in 6...18 { feed(i, bent: true, offset: CGFloat(i-5)*18) }
            XCTAssertFalse(gesture.writing)
            XCTAssertTrue(snow.heights == written, "Moving a lifted hand changed the snow")
            feed(19, bent: false, offset: 234)
            XCTAssertFalse(gesture.writing)
            feed(20, bent: false, offset: 234)
            feed(21, bent: false, offset: 234)
            XCTAssertTrue(gesture.begins)
            let second = try XCTUnwrap(gesture.position)
            func height(at p: CGPoint) -> Float16 {
                snow.heights[Int(p.y*Double(snow.height))*snow.width + Int(p.x*Double(snow.width))]
            }
            XCTAssertLessThan(height(at: first), 0)
            XCTAssertLessThan(height(at: second), 0)
            XCTAssertEqual(height(at: CGPoint(x: (first.x+second.x)/2, y: (first.y+second.y)/2)), 0)
        }
    }

    func testDistalCurlLiftsAndASingleStraightFrameDuringTravelCannotRestartInk() throws {
        let straight = reportedLiftPose(bent: false)
        var curled = straight.joints
        let dip = try XCTUnwrap(curled[.indexDIP])
        // Curl just the last segment, leaving the PIP aligned with the proximal bone.
        curled[.indexTip] = AirLandmark(position: CGPoint(x: dip.position.x, y: dip.position.y+0.055),
                                         confidence: dip.confidence)
        let lifted = AirHand(joints: curled, chirality: straight.chirality)
        var gesture = AirGesture()
        gesture.tuning.scheme = .bend
        for i in 0...4 { frame(straight, i, &gesture) }
        XCTAssertTrue(gesture.writing)
        for (i, hand) in [lifted, lifted, straight, lifted, lifted].enumerated() {
            frame(hand, i+5, &gesture)
            XCTAssertFalse(gesture.writing)
            XCTAssertTrue(gesture.samples.isEmpty)
        }
    }

    func testCurlingIndexLiftsAndAmbiguousPartialHandsCannotJoinStrokes() {
        var g = AirGesture()
        g.tuning.scheme = .bend
        let h = pointing(low: true,wristConfidence: 0)
        for i in 0...3 { frame(h,i,&g) }
        XCTAssertTrue(g.writing)
        var bent = h.joints
        bent[.indexTip] = bent[.indexMCP]
        frame(AirHand(joints: bent,chirality: .right),4,&g)
        XCTAssertFalse(g.writing)
        XCTAssertTrue(g.samples.isEmpty)

        let m = AirMapper(camera: camera,canvas: canvas,tuning: g.tuning)
        g.update([h,h],time: 5.0/28,camera: camera,mapper: m)
        XCTAssertEqual(g.state,.trackingLost)
        frame(h,6,&g)
        XCTAssertFalse(g.writing)
        for i in 7...9 { frame(h,i,&g) }
        XCTAssertTrue(g.writing)
        var missing = h.joints
        missing.removeValue(forKey: .indexTip)
        frame(AirHand(joints: missing,chirality: .right),10,&g)
        XCTAssertFalse(g.writing)
        XCTAssertNil(g.position)
    }
}
