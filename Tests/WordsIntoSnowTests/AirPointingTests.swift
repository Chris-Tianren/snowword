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

    func testCurlingIndexLiftsAndAmbiguousPartialHandsCannotJoinStrokes() {
        var g = AirGesture()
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
