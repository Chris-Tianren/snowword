import AppKit
import AVFoundation
import Metal
import Vision
import XCTest
@testable import WordsIntoSnow

// Gesture-only unit tests supply contact explicitly. Integration tests use the real plane.
extension AirGesture {
    mutating func update(_ hands: [AirHand], time: Double, camera: CGSize, mapper: AirMapper, spaceHeld: Bool = false) {
        update(hands,time: time,camera: camera,mapper: mapper,spaceHeld: spaceHeld,contact: { _,_ in true })
    }
}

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

    private func hand(atDepth depth: Double, x: Double = 0.5) -> AirHand {
        let hand = pose()
        let joints = hand.joints.mapValues { joint in
            let p = joint.position
            return AirLandmark(position: CGPoint(x: x+(p.x-0.5)/depth, y: 0.42+(p.y-0.42)/depth),
                               confidence: joint.confidence)
        }
        return AirHand(joints: joints, chirality: hand.chirality)
    }

    private func pinchHand(x: Double, gap: Double, spread: Bool, scale: Double = 1,
                           side: VNChirality = .left, thumbConfidence: Float = 0.95) -> AirHand {
        var joints = pose().joints
        let tip = joints[.indexTip]!.position
        joints[.thumbTip] = AirLandmark(position: CGPoint(x: tip.x-gap*0.1,y: tip.y),confidence: thumbConfidence)
        if spread {
            for finger: [AirJoint] in [[.middleMCP,.middlePIP,.middleDIP,.middleTip],
                                       [.ringMCP,.ringPIP,.ringDIP,.ringTip],[.littleMCP,.littlePIP,.littleDIP,.littleTip]] {
                let base = joints[finger[0]]!.position
                for i in 1...3 {
                    let p = CGPoint(x: base.x,y: base.y+Double(i)*0.03)
                    joints[finger[i]] = AirLandmark(position: p,confidence: 0.95)
                }
            }
        }
        return AirHand(joints: joints.mapValues { joint in
            let dx = (joint.position.x-0.5)*scale
            let p = CGPoint(x: x+(side == .left ? dx : -dx), y: 0.42+(joint.position.y-0.42)*scale)
            return AirLandmark(position: p,confidence: joint.confidence)
        },chirality: side)
    }

    func testBothPinchShapesLiftThroughTravelAndRestartWithoutJoiningSnow() {
        for side: VNChirality in [.left,.right] {
            var g = AirGesture()
            XCTAssertEqual(g.tuning.scheme,.pinch)
            var brush = SnowfieldBrush(extent: size)
            var tick = 0
            func frame(_ x: Double, _ gap: Double, spread: Bool, confidence: Float = 0.95) {
                let hand = pinchHand(x: x,gap: gap,spread: spread,side: side,thumbConfidence: confidence)
                let writing = g.writing
                g.update([hand],time: Double(tick)/30,camera: size,mapper: mapper) { _,_ in
                    XCTFail("The default pinch must work before any calibration"); return false
                }
                if writing && !g.writing { brush.receive(.ended(nil)) }
                for (i,p) in g.samples.enumerated() { brush.receive(g.begins && i == 0 ? .began(p) : .moved(p)) }
                tick += 1
            }
            for _ in 0..<4 { frame(0.24,0.035,spread: true) }
            XCTAssertTrue(g.writing)
            frame(0.26,0.035,spread: false)
            XCTAssertTrue(g.writing)
            let first = brush.heights
            for i in 0...14 { frame(0.26+0.033*Double(i),0.45,spread: false) }
            XCTAssertFalse(g.writing)
            XCTAssertTrue(brush.heights == first)
            for _ in 0..<4 { frame(0.73,0.032,spread: false) }
            XCTAssertTrue(g.writing)
            XCTAssertTrue(brush.heights != first)
            XCTAssertTrue((0..<brush.height).allSatisfy { brush.heights[$0*brush.width+brush.width/2] == 0 })
            frame(0.74,0.05,spread: false,confidence: 0.1)
            XCTAssertFalse(g.writing)
            XCTAssertTrue(g.samples.isEmpty)
        }
    }

    func testVisibleGapLiftsImmediatelyWithEitherFingerPose() {
        for spread in [false,true] {
            var gesture = AirGesture()
            for i in 0..<13 {
                let touching = (4..<8).contains(i)
                let gap = touching ? 0.032 : 0.063
                let hand = pinchHand(x: 0.4+Double(i)*0.002,gap: gap,spread: spread)
                gesture.update([hand],time: Double(i)/30,camera: size,mapper: mapper)
                if !touching {
                    XCTAssertFalse(gesture.writing)
                    XCTAssertTrue(gesture.samples.isEmpty)
                } else if i == 7 { XCTAssertTrue(gesture.writing) }
            }
        }
    }

    func testClippedPalmAndOneMissingTipSampleDoNotSplitEdgeStroke() {
        var g = AirGesture()
        let visible: [AirJoint] = [.indexTip,.indexDIP,.indexPIP,.thumbTip]
        for i in 0..<18 {
            let hand = pinchHand(x: 0.14-Double(i)*0.001,gap: 0.03,spread: true)
            var joints = i < 4 ? hand.joints : hand.joints.filter { visible.contains($0.key) }
            if i == 16 { joints.removeValue(forKey: .thumbTip) }
            g.update([AirHand(joints: joints,chirality: hand.chirality)],time: Double(i)/30,camera: size,mapper: mapper)
            if (4..<16).contains(i) {
                XCTAssertTrue(g.writing)
                XCTAssertFalse(g.begins)
                XCTAssertEqual(g.samples.count,1)
            } else if i == 16 {
                XCTAssertFalse(g.writing)
                XCTAssertTrue(g.samples.isEmpty)
                XCTAssertTrue(g.strokeOpen)
            } else if i == 17 {
                XCTAssertTrue(g.writing)
                XCTAssertFalse(g.begins)
            }
        }
    }

    func testReportedSlightOpeningFromLabOverlayEndsActiveStroke() {
        // Read the labeled skeleton from the 3024 x 1964 Lab screenshot and
        // undo the mirrored viewport in the build that produced it.
        let marks: [AirJoint: CGPoint] = [.indexTip: CGPoint(x: 914,y: 973),.indexDIP: CGPoint(x: 1066,y: 890),
                                          .thumbTip: CGPoint(x: 887,y: 1023),.thumbIP: CGPoint(x: 1007,y: 1287),
                                          .indexMCP: CGPoint(x: 1357,y: 1055),.middleMCP: CGPoint(x: 1430,y: 968),
                                          .wrist: CGPoint(x: 1472,y: 1905)]
        let open = marks.mapValues { p in
            AirLandmark(position: CGPoint(x: 0.90-p.x*0.80/3024,y: 0.86-p.y*0.72/1964),confidence: 0.9)
        }
        let camera = CGSize(width: 1280,height: 720)
        let mapped = AirMapper(camera: camera,canvas: size,tuning: AirTuning())
        var g = AirGesture()
        var closed = open
        closed[.thumbTip] = closed[.indexTip]
        for i in 0..<9 {
            // Assume the most permissive appearance result: geometry alone must lift.
            g.update([AirHand(joints: i < 4 ? closed : open,chirality: .left,padContact: .joined)],
                     time: Double(i)/30,camera: camera,mapper: mapped)
            if i == 3 { XCTAssertTrue(g.writing) }
            if i >= 4 {
                XCTAssertEqual(g.pinchRatio ?? 0,0.063,accuracy: 0.004)
                XCTAssertTrue(g.samples.isEmpty)
                XCTAssertFalse(g.strokeOpen)
            }
        }
    }

    func testPinchStartsAtBottomRightWithOnlyThumbAndIndexInFrame() throws {
        var g = AirGesture()
        for i in 0..<14 {
            let opening = i >= 12
            let hand = pinchHand(x: 0.18-Double(i)*0.001,gap: opening ? 0.30 : 0.03,spread: false)
            let visible: [AirJoint] = [.indexPIP,.indexDIP,.indexTip,.thumbTip]
            var joints = hand.joints.filter { visible.contains($0.key) }.mapValues { j in
                AirLandmark(position: CGPoint(x: j.position.x,y: j.position.y-0.29),confidence: j.confidence)
            }
            let thumb = try XCTUnwrap(joints[.thumbTip]).position
            joints[.thumbIP] = AirLandmark(position: CGPoint(x: thumb.x-0.028,y: thumb.y-0.015),confidence: 0.95)
            joints[.thumbMP] = AirLandmark(position: CGPoint(x: thumb.x-0.055,y: thumb.y-0.040),confidence: 0.95)
            // The detector changes its chirality estimate while the same two digits move continuously.
            g.update([AirHand(joints: joints,chirality: i < 6 ? .left : .right)],
                     time: Double(i)/30,camera: size,mapper: mapper)
            if (3..<12).contains(i) {
                let position = try XCTUnwrap(g.mapped)
                XCTAssertGreaterThan(position.x,0.95)
                XCTAssertGreaterThan(position.y,0.95)
                XCTAssertTrue(g.writing)
                XCTAssertFalse(g.begins)
            } else if opening {
                XCTAssertFalse(g.strokeOpen)
                XCTAssertTrue(g.samples.isEmpty)
            }
        }
    }

    func testWeakTipMustFollowItsKnuckleAndExpiresWithoutFreshEvidence() {
        for jumps in [false,true] {
            var g = AirGesture()
            for i in 0..<12 {
                let hand = pinchHand(x: 0.20-Double(i)*0.001,gap: 0.03,spread: false)
                var joints = hand.joints
                if i >= 4, let tip = joints[.indexTip] {
                    joints[.indexTip] = AirLandmark(position: CGPoint(x: tip.position.x+(jumps ? 0.03 : 0),
                                                                       y: tip.position.y), confidence: 0.30)
                }
                g.update([AirHand(joints: joints,chirality: .left)],time: Double(i)/30,camera: size,mapper: mapper)
                if i == 3 || (!jumps && (4...7).contains(i)) {
                    XCTAssertTrue(g.writing)
                } else if i >= 4 {
                    XCTAssertFalse(g.writing)
                    XCTAssertTrue(g.samples.isEmpty)
                }
            }
        }
    }

    func testNearContactNeedsBothPadAppearanceAndSideContactGeometry() {
        // The reported frame has a 6.3%-of-palm gap with the two distal
        // phalanges pointing across the gap; other three fingers do not gate ink.
        for (appearance, parallel, expected) in [(AirPinchContact.joined,false,false),
                                                  (.uncertain,true,false),(.gap,true,false),(.joined,true,true)] {
            let hand = pinchHand(x: 0.5,gap: 0.063,spread: true)
            var joints = hand.joints
            let thumb = joints[.thumbTip]!.position
            joints[.thumbIP] = AirLandmark(position: CGPoint(x: thumb.x,y: thumb.y+(parallel ? -0.045 : 0.045)),
                                           confidence: 0.95)
            var g = AirGesture()
            for i in 0..<4 {
                g.update([AirHand(joints: joints,chirality: .left,padContact: appearance)],
                         time: Double(i)/30,camera: size,mapper: mapper)
            }
            XCTAssertEqual(g.writing,expected)
        }
    }

    func testBackdropGapCannotSplitAStationaryApertureAfterClosing() {
        var gesture = AirGesture()
        var starts = 0
        for i in 0..<22 {
            let opening = i < 4 || i >= 18
            let gap = opening ? (i < 4 ? 0.24 : 0.063) : 0.033
            let hand = pinchHand(x: 0.45 + Double(i) * 0.003, gap: gap, spread: true)
            var joints = hand.joints
            let thumb = joints[.thumbTip]!.position
            joints[.thumbIP] = AirLandmark(position: CGPoint(x: thumb.x - 0.035, y: thumb.y - 0.035),
                                                     confidence: 0.95)
            gesture.update([AirHand(joints: joints, chirality: hand.chirality, padContact: .gap)], time: Double(i) / 30, camera: size, mapper: mapper)
            if gesture.begins { starts += 1 }

            if opening {
                XCTAssertFalse(gesture.strokeOpen)
                XCTAssertTrue(gesture.samples.isEmpty)
            } else if i >= 7 {
                XCTAssertTrue(gesture.writing)
                XCTAssertFalse(gesture.samples.isEmpty)
            }
        }
        XCTAssertEqual(starts, 1)
    }

    func testCloseGeometryCanAcquireWhenTheCameraCannotClassifyPadColor() {
        var gesture = AirGesture()
        for i in 0..<9 {
            let gap = i < 2 ? 0.22 : 0.055
            let hand = pinchHand(x: 0.5, gap: gap, spread: true)
            var joints = hand.joints
            let thumb = joints[.thumbTip]!.position
            joints[.thumbIP] = AirLandmark(position: CGPoint(x: thumb.x - 0.035, y: thumb.y - 0.035),
                                                     confidence: 0.95)
            gesture.update([AirHand(joints: joints, chirality: hand.chirality)], time: Double(i) / 30, camera: size, mapper: mapper)
            if i < 4 { XCTAssertFalse(gesture.writing) }
            if i >= 5 { XCTAssertTrue(gesture.writing) }
        }
    }

    func testPadSamplingDistinguishesGapFromContinuousSurface() throws {
        let width = 96, height = 80
        var storage: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil,width,height,kCVPixelFormatType_32BGRA,nil,&storage),kCVReturnSuccess)
        let buffer = try XCTUnwrap(storage)
        let joints: [AirJoint: AirLandmark] = [.indexTip:(42,30),.thumbTip:(50,30),.indexDIP:(30,30),.thumbIP:(62,30)]
            .mapValues { x,y in AirLandmark(position: CGPoint(x: (Double(x)+0.5)/Double(width),
                                                              y: 1-(Double(y)+0.5)/Double(height)),confidence: 1) }
        // The central stripe is either skin, a dark contact crease, or the actual background.
        for stripe: UInt8 in [90,25,200] {
            CVPixelBufferLockBaseAddress(buffer,[])
            let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
            for y in 0..<height {
                for x in 0..<width {
                    let value: UInt8 = (26...34).contains(y) ? ((44...48).contains(x) ? stripe : 90) : 200
                    let offset = y*CVPixelBufferGetBytesPerRow(buffer)+x*4
                    for k in 0..<3 { bytes[offset+k] = value }
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer,[])
            let contact = AirPinchContact.measure(in: buffer,joints: joints)
            if stripe == 25 { XCTAssertNotEqual(contact,.gap) }
            else { XCTAssertEqual(contact,stripe == 200 ? .gap : .joined) }
        }
    }

    func testMovingFaceOnPinchKeepsOneStrokeThroughAnAmbiguousFrame() {
        var g = AirGesture()
        var starts = 0
        // A close approached from an open hand, then a stable offset like the
        // face-on pads in the recording. The two distal joints point into the gap.
        for i in 0..<15 {
            let releasing = i >= 12
            let ratio = i == 0 || releasing ? 0.22 : (i < 5 ? 0.065 : 0.07)
            let pose = pinchHand(x: 0.5+0.001*Double(i),gap: ratio,spread: true)
            var joints = pose.joints
            let index = joints[.indexTip]!.position, thumb = joints[.thumbTip]!.position
            joints[.indexDIP] = AirLandmark(position: CGPoint(x: index.x+0.025,y: index.y-0.024),confidence: 1)
            joints[.thumbIP] = AirLandmark(position: CGPoint(x: thumb.x-0.024,y: thumb.y-0.027),confidence: 1)
            let evidence: AirPinchContact = i == 7 ? .gap : (i < 5 ? .joined : .uncertain)
            g.update([AirHand(joints: joints,chirality: .left,padContact: evidence)],time: Double(i)/30,camera: size,mapper: mapper)
            if g.begins { starts += 1 }
            if i == 7 {
                XCTAssertTrue(g.strokeOpen)
                XCTAssertTrue(g.samples.isEmpty)
            } else if (4..<12).contains(i) {
                XCTAssertTrue(g.writing)
            } else if releasing {
                XCTAssertFalse(g.strokeOpen)
                XCTAssertTrue(g.samples.isEmpty)
            }
        }
        XCTAssertEqual(starts,1)
    }

    func testTwoHighConfidenceTipJumpsFreezeButCoherentOpeningLifts() {
        var gesture = AirGesture()
        var starts = 0
        for i in 0..<10 {
            let hand = pinchHand(x: 0.5 + Double(i) * 0.002, gap: i < 8 ? 0.033 : 0.27, spread: false)
            var joints = hand.joints
            let thumb = joints[.thumbTip]!.position
            joints[.thumbIP] = AirLandmark(position: CGPoint(x: thumb.x - 0.035, y: thumb.y - 0.035),
                                               confidence: 0.95)
            if i == 4 || i == 5 {
                let dip = joints[.indexDIP]!.position
                joints[.indexTip] = AirLandmark(position: CGPoint(x: dip.x + 0.020, y: dip.y + 0.025),
                                                    confidence: 0.95)
            }
            gesture.update([AirHand(joints: joints, chirality: hand.chirality)], time: Double(i) / 30, camera: size, mapper: mapper)
            if gesture.begins { starts += 1 }

            switch i {
            case 4...5:
                XCTAssertTrue(gesture.strokeOpen)
                XCTAssertTrue(gesture.samples.isEmpty)
            case 6...7:
                XCTAssertTrue(gesture.writing)
                XCTAssertFalse(gesture.begins)
            case 8...9:
                XCTAssertFalse(gesture.strokeOpen)
                XCTAssertTrue(gesture.samples.isEmpty)
            default:
                break
            }
        }
        XCTAssertEqual(starts, 1)
    }

    func testTurningPinchResumesAfterTipJumpAndTemporaryOcclusion() {
        var gesture = AirGesture()
        var starts = 0
        for i in 0...9 {
            let gap = i == 4 ? 0.145 : (i >= 8 ? 0.21 : 0.031)
            var hand = pinchHand(x: 0.5 + Double(i) * 0.004, gap: gap, spread: false)
            hand.padContact = i >= 8 ? .gap : .joined
            let observations: [AirHand]
            if i == 5 || i == 6 {
                var joints = hand.joints
                joints.removeValue(forKey: .indexTip)
                if i == 6 { joints.removeAll() }
                observations = [AirHand(joints: joints, chirality: hand.chirality)]
            } else {
                observations = [hand]
            }
            gesture.update(observations, time: Double(i) / 30, camera: size, mapper: mapper)
            if gesture.begins { starts += 1 }

            switch i {
            case 3:
                XCTAssertTrue(gesture.writing)
            case 4...6:
                XCTAssertTrue(gesture.strokeOpen)
                XCTAssertTrue(gesture.samples.isEmpty)
            case 7:
                XCTAssertTrue(gesture.writing)
                XCTAssertFalse(gesture.begins)
                XCTAssertEqual(gesture.samples.count, 1)
            case 8...9:
                XCTAssertFalse(gesture.strokeOpen)
                XCTAssertTrue(gesture.samples.isEmpty)
            default:
                break
            }
        }
        XCTAssertEqual(starts, 1)
    }

    func testSlowPalmSweepErasesItsFirstSegmentWithAnObscuredIndexTip() throws {
        var g = AirGesture()
        var brush = SnowfieldBrush(extent: size)
        var firstCenter: CGPoint?
        for i in 0..<14 {
            let hand = pinchHand(x: 0.4+Double(i)*0.001,gap: 1.3,spread: true)
            var joints = hand.joints
            joints.removeValue(forKey: .indexTip)
            g.update([AirHand(joints: joints,chirality: .left)],time: Double(i)/30,camera: size,mapper: mapper)
            XCTAssertTrue(g.samples.isEmpty)
            if i == 0 { XCTAssertNotEqual(g.state,.erasing) }
            if g.state == .erasing && firstCenter == nil {
                let start = try XCTUnwrap(g.eraseFrom)
                let end = try XCTUnwrap(g.position)
                XCTAssertGreaterThan(abs(end.x-start.x),0.005)
                firstCenter = start
                brush.receive(.began(start))
                brush.receive(.ended(nil))
                let pixel = Int(start.y*Double(brush.height))*brush.width + Int(start.x*Double(brush.width))
                let depth = abs(Float(brush.heights[pixel]))
                XCTAssertGreaterThan(depth,1)
                XCTAssertTrue(brush.erase(from: start,to: end,footprint: try XCTUnwrap(g.eraserFootprint)))
                XCTAssertLessThan(abs(Float(brush.heights[pixel])),depth*0.05)
            }
        }
        XCTAssertNotNil(firstCenter)
    }

    func testOneDistortedLandmarkFrameFreezesButAnActualReleaseEndsTheStroke() {
        for staysOpen in [false,true] {
            var g = AirGesture()
            for i in 0..<7 {
                let separated = i == 4 || (staysOpen && i > 4)
                let hand = pinchHand(x: 0.5,gap: separated ? 0.25 : 0.03,spread: true,
                                     thumbConfidence: i == 4 ? 0.52 : 0.95)
                var joints = hand.joints
                if i == 4, let tip = joints[.indexTip]?.position {
                    joints[.indexDIP] = AirLandmark(position: CGPoint(x: tip.x,y: tip.y-0.025),confidence: 0.9)
                }
                g.update([AirHand(joints: joints,chirality: .left)],time: Double(i)/30,camera: size,mapper: mapper)
                if i == 4 {
                    XCTAssertTrue(g.strokeOpen)
                    XCTAssertTrue(g.samples.isEmpty)
                } else if i > 4 {
                    XCTAssertEqual(g.writing,!staysOpen)
                    XCTAssertEqual(g.strokeOpen,!staysOpen)
                    XCTAssertFalse(g.begins)
                }
            }
        }
    }

    func testBottomRightStrokeFreezesForTwoFramesAndResumesOnce() {
        var g = AirGesture()
        for i in 0..<8 {
            let hand = pinchHand(x: 0.19-Double(i)*0.002,gap: 0.03,spread: true)
            var joints = hand.joints.mapValues { j in
                AirLandmark(position: CGPoint(x: j.position.x,y: j.position.y-0.28),confidence: j.confidence)
            }
            if i == 4 || i == 5 { joints.removeValue(forKey: .indexTip) }
            g.update([AirHand(joints: joints,chirality: .left)],time: Double(i)/30,camera: size,mapper: mapper)
            if i == 3 {
                XCTAssertGreaterThan(g.mapped!.x,0.95)
                XCTAssertGreaterThan(g.mapped!.y,0.95)
                XCTAssertTrue(g.writing)
            } else if i == 4 || i == 5 {
                XCTAssertTrue(g.samples.isEmpty)
                XCTAssertTrue(g.strokeOpen)
            } else if i >= 6 {
                XCTAssertTrue(g.writing)
                XCTAssertFalse(g.begins)
                XCTAssertEqual(g.samples.count,1)
            }
        }
    }

    func testDelayedCameraFramePausesOnlyAnEstablishedPinchAndRecoversNearby() {
        let contact = pinchHand(x: 0.48, gap: 0.03, spread: false)
        let nearby = pinchHand(x: 0.485, gap: 0.03, spread: false)
        let released = pinchHand(x: 0.485, gap: 0.35, spread: false)
        var gesture = AirGesture()
        for index in 0..<4 {
            gesture.update([contact], time: Double(index) / 30, camera: size, mapper: mapper)
        }
        XCTAssertTrue(gesture.writing)

        gesture.pauseForDelayedFrame(elapsed: 0.04)
        XCTAssertTrue(gesture.strokeOpen)
        XCTAssertFalse(gesture.writing)
        XCTAssertTrue(gesture.samples.isEmpty)
        gesture.update([nearby], time: 5.0 / 30, camera: size, mapper: mapper)
        XCTAssertTrue(gesture.writing)
        XCTAssertFalse(gesture.begins)
        XCTAssertEqual(gesture.samples.count, 1)

        var timedOut = gesture
        timedOut.pauseForDelayedFrame(elapsed: 0.17)
        XCTAssertFalse(timedOut.strokeOpen)

        gesture.pauseForDelayedFrame(elapsed: 0.04)
        gesture.update([released], time: 7.0 / 30, camera: size, mapper: mapper)
        XCTAssertFalse(gesture.strokeOpen)
        XCTAssertTrue(gesture.samples.isEmpty)
    }

    func testCornerRecoveryRequiresSameNearbyHandAndFreshContact() {
        let hand = pinchHand(x: 0.17,gap: 0.03,spread: false)
        for (next, tick) in [(pinchHand(x: 0.17,gap: 0.063,spread: false),5),
                             (pinchHand(x: 0.26,gap: 0.03,spread: false),5),
                             (pinchHand(x: 0.17,gap: 0.03,spread: false,side: .right),5),
                             (hand,9)] {
            var g = AirGesture()
            for i in 0..<4 { g.update([hand],time: Double(i)/30,camera: size,mapper: mapper) }
            XCTAssertTrue(g.writing)
            g.update([],time: 4.0/30,camera: size,mapper: mapper)
            XCTAssertTrue(g.samples.isEmpty)
            g.update([next],time: Double(tick)/30,camera: size,mapper: mapper)
            XCTAssertFalse(g.strokeOpen)
            XCTAssertTrue(g.samples.isEmpty)
        }
    }

    func testOpenHandSweepReachesAllFiveTipsAndLeavesSnowInFingerGap() throws {
        var gesture = AirGesture()
        let chains: [[AirJoint]] = [[.thumbCMC,.thumbMP,.thumbIP,.thumbTip],
                                    [.indexMCP,.indexPIP,.indexDIP,.indexTip],
                                    [.middleMCP,.middlePIP,.middleDIP,.middleTip],
                                    [.ringMCP,.ringPIP,.ringDIP,.ringTip],
                                    [.littleMCP,.littlePIP,.littleDIP,.littleTip]]
        var tips = [CGPoint]()
        for frame in 0..<8 {
            let x = 0.43+Double(frame)*0.012
            var joints = pose(x: x).joints
            tips = []
            for (i,chain) in chains.enumerated() {
                let base = joints[chain[0]]?.position ?? CGPoint(x: x-0.02,y: 0.38)
                for (k,key) in chain.enumerated() {
                    let t = Double(k)/3
                    let end = CGPoint(x: base.x+Double(i-2)*0.038*t,y: base.y+(i == 0 ? 0.067 : 0.14)*t)
                    joints[key] = AirLandmark(position: end,confidence: 0.95)
                    if k == 3 { tips.append(mapper.map(end)) }
                }
            }
            gesture.update([AirHand(joints: joints,chirality: .left)],time: Double(frame)/30,camera: size,mapper: mapper)
        }
        XCTAssertEqual(gesture.state,.erasing)
        let footprint = try XCTUnwrap(gesture.eraserFootprint)
        let center = try XCTUnwrap(gesture.position)
        let gap = CGPoint(x: (tips[1].x+tips[2].x)/2,y: tips[1].y)
        var brush = SnowfieldBrush(extent: size)
        for pt in tips + [gap] { brush.receive(.began(pt)) }
        func height(_ p: CGPoint) -> Float {
            abs(Float(brush.heights[Int(p.y*Double(brush.height))*brush.width+Int(p.x*Double(brush.width))]))
        }
        let before = tips.map(height)
        let gapBefore = height(gap)
        brush.erase(from: CGPoint(x: center.x,y: center.y+0.008),to: center,footprint: footprint)
        for (i,p) in tips.enumerated() { XCTAssertLessThan(height(p),before[i],"digit "+String(i)) }
        XCTAssertGreaterThan(gapBefore,0)
        XCTAssertEqual(height(gap),gapBefore)
    }

    func testOnlyAMovingOpenPalmErasesAndFootprintFollowsHandScale() throws {
        func sweep(scale: Double) throws -> SnowfieldPalmFootprint {
            var g = AirGesture()
            func frame(_ i: Int, offset: Double, gap: Double) {
                let hand = pinchHand(x: 0.3+offset,gap: gap,spread: true,scale: scale)
                g.update([hand],time: Double(i)/30,camera: size,mapper: mapper)
            }
            for i in 0..<5 { frame(i,offset: 0,gap: 1) }
            XCTAssertEqual(g.state,.hovering)
            for i in 5..<12 { frame(i,offset: Double(i-4)*0.015*scale,gap: 1) }
            XCTAssertEqual(g.state,.erasing)
            let footprint = try XCTUnwrap(g.eraserFootprint)
            frame(12,offset: 7*0.015*scale,gap: 1)
            XCTAssertEqual(g.state,.hovering)
            for i in 13..<19 { frame(i,offset: Double(i-5)*0.015*scale,gap: 0.035) }
            XCTAssertTrue(g.writing)
            XCTAssertNil(g.eraserFootprint)
            return footprint
        }
        let small = try sweep(scale: 0.8), large = try sweep(scale: 1.6)
        XCTAssertEqual(large.across.x,2*small.across.x,accuracy: 0.0001)
        XCTAssertEqual(large.along.y,2*small.along.y,accuracy: 0.0001)
        var brush = SnowfieldBrush(extent: size)
        brush.receive(.began(CGPoint(x: 0.2,y: 0.5)))
        brush.receive(.ended(CGPoint(x: 0.8,y: 0.5)))
        let original = brush.heights
        let from = CGPoint(x: 0.50,y: 0.47), to = CGPoint(x: 0.50,y: 0.53)
        let row = brush.height/2*brush.width
        // Inside the larger palm's half-width, beyond the smaller one's edge.
        let edge = row+Int((0.5+abs(small.across.x)*1.45)*Double(brush.width))
        brush.erase(from: from,to: to,footprint: small)
        XCTAssertEqual(original[edge],brush.heights[edge])
        brush.erase(from: from,to: to,footprint: large)
        XCTAssertLessThan(abs(brush.heights[edge]),abs(original[edge]))
        XCTAssertEqual(original[row+brush.width/4],brush.heights[row+brush.width/4])
    }

    func testPinchReachesAllCanvasEdgesWithCameraMarginAndAlignedPreview() {
        let camera = CGSize(width: 640,height: 480)
        for canvas in [CGSize(width: 1600,height: 900),CGSize(width: 900,height: 1600)] {
            for mirror in [true,false] {
                var tuning = AirTuning()
                tuning.mirror = mirror
                let mapper = AirMapper(camera: camera,canvas: canvas,tuning: tuning)
                let projection = AirProjection(camera: camera,canvas: canvas,mapper: mapper,aligned: false)
                XCTAssertEqual(projection.image.width/projection.image.height, camera.width/camera.height, accuracy: 1e-6)
                XCTAssertGreaterThan(mapper.region.minX,0)
                XCTAssertGreaterThan(mapper.region.minY,0)
                XCTAssertEqual(mapper.map(.zero),CGPoint(x: mirror ? 1 : 0,y: 1))
                XCTAssertEqual(mapper.map(CGPoint(x: 1,y: 1)),CGPoint(x: mirror ? 0 : 1,y: 0))
                for x in [mapper.region.minX,mapper.region.midX,mapper.region.maxX] {
                    for y in [mapper.region.minY,mapper.region.midY,mapper.region.maxY] {
                        let finger = CGPoint(x: x,y: y)
                        let mapped = mapper.map(finger)
                        XCTAssertEqual(projection.cameraPoint(finger).x, mapped.x*canvas.width, accuracy: 0.001)
                        XCTAssertEqual(projection.cameraPoint(finger).y, (1-mapped.y)*canvas.height, accuracy: 0.001)
                    }
                }
            }
        }
    }

    func testCompactReachMapsAnInteriorHandPositionToTheBottomRightWithAlignedPreview() {
        let camera = CGSize(width: 1280,height: 720)
        for mirror in [true,false] {
            var tuning = AirTuning()
            tuning.mirror = mirror
            let regular = AirMapper(camera: camera,canvas: size,tuning: tuning)
            let compact = AirMapper(camera: camera,canvas: size,tuning: tuning,compactReach: true)
            let corner = CGPoint(x: mirror ? compact.region.minX : compact.region.maxX,y: compact.region.minY)
            XCTAssertLessThan(regular.map(corner).x,0.9)
            XCTAssertLessThan(regular.map(corner).y,0.9)
            XCTAssertEqual(compact.map(corner).x,1,accuracy: 1e-6)
            XCTAssertEqual(compact.map(corner).y,1,accuracy: 1e-6)
            let preview = AirProjection(camera: camera,canvas: size,mapper: compact,aligned: false)
            XCTAssertEqual(preview.image.width/preview.image.height, camera.width/camera.height, accuracy: 1e-6)
            XCTAssertEqual(preview.cameraPoint(corner).x,size.width,accuracy: 1e-6)
            XCTAssertEqual(preview.cameraPoint(corner).y,0,accuracy: 1e-6)
        }
    }

    func testDepthBandAndUncertainMeasurementsRequireFreshContact() {
        var plane = AirWritingPlane()
        var tuning = AirTuning()
        tuning.scheme = .bend
        var time = 0.0
        func sample(_ hand: AirHand, extended: Bool = true) -> Bool {
            defer { time += 1.0/30 }
            return plane.evaluate(hand,pose: extended ? .pointing : .other,camera: size,time: time,tuning: tuning)
        }
        XCTAssertFalse(sample(pose()))
        plane.begin()
        for _ in 0..<10 { XCTAssertFalse(sample(pose())) }
        XCTAssertFalse(sample(pose(pointing: false),extended: false))
        for _ in 0..<10 { XCTAssertFalse(sample(pose())) }
        XCTAssertEqual(plane.state,.calibrating)
        for _ in 0..<12 { XCTAssertFalse(sample(pose())) }
        XCTAssertEqual(plane.state,.stepBack)
        XCTAssertFalse(sample(hand(atDepth: 1.12)))
        XCTAssertEqual(plane.state,.tooFar)
        XCTAssertTrue(sample(hand(atDepth: 1.02,x: 0.20)))
        XCTAssertTrue(sample(hand(atDepth: 1.07,x: 0.78)))
        XCTAssertFalse(sample(hand(atDepth: 1.09)))
        XCTAssertFalse(sample(hand(atDepth: 1.07)))
        XCTAssertTrue(sample(hand(atDepth: 1)))
        XCTAssertFalse(sample(hand(atDepth: 0.85)))
        XCTAssertEqual(plane.state,.tooNear)
        var joints = pose().joints
        joints[.indexTip] = joints[.indexDIP]
        XCTAssertFalse(sample(AirHand(joints: joints,chirality: .left)))
        XCTAssertEqual(plane.state,.uncertain)
        XCTAssertFalse(sample(pose(side: .right)))
        XCTAssertFalse(sample(AirHand(joints: joints.filter { $0.key == .wrist || $0.key == .indexMCP },chirality: .left)))
        XCTAssertNil(plane.relativeDistance)
        plane.begin()
        XCTAssertFalse(sample(pose()))
        XCTAssertEqual(plane.state,.calibrating)
    }

    func testRetreatTravelAndReentryNeverJoinStrokesOnSnow() {
        var plane = AirWritingPlane(), gesture = AirGesture()
        gesture.tuning.scheme = .bend
        var brush = SnowfieldBrush(extent: size)
        var tick = 0
        func frame(x: Double, depth: Double) {
            let time = Double(tick)/30
            tick += 1
            let wasWriting = gesture.writing
            let tuning = gesture.tuning
            gesture.update([hand(atDepth: depth,x: x)],time: time,camera: size,mapper: mapper) { hand, pose in
                plane.evaluate(hand,pose: pose,camera: size,time: time,tuning: tuning)
            }
            if wasWriting && !gesture.writing { brush.receive(.ended(nil)) }
            for (index,p) in gesture.samples.enumerated() {
                brush.receive(gesture.begins && index == 0 ? .began(p) : .moved(p))
            }
        }
        let blank = brush.heights
        plane.begin()
        for _ in 0..<22 { frame(x: 0.25,depth: 1) }
        XCTAssertTrue(brush.heights == blank)
        frame(x: 0.25,depth: 1.2)
        for _ in 0..<4 { frame(x: 0.25,depth: 1) }
        frame(x: 0.28,depth: 1)
        let first = brush.heights
        XCTAssertTrue(first != blank)
        for i in 0...15 { frame(x: 0.28+Double(i)*0.03,depth: 1.15) }
        XCTAssertTrue(first == brush.heights)
        for _ in 0..<4 { frame(x: 0.73,depth: 1) }
        XCTAssertTrue(gesture.writing)
        XCTAssertTrue(first != brush.heights)
        XCTAssertTrue((0..<brush.height).allSatisfy { brush.heights[$0*brush.width+brush.width/2] == 0 })
    }

    func testCalibrationRejectsAMovingHandAndToleratesOneNoisyFrame() {
        var plane = AirWritingPlane()
        plane.begin()
        let tuning = AirTuning()
        for i in 0...29 {
            let writing = plane.evaluate(hand(atDepth: 0.72+Double(i)*0.022),pose: .pointing,camera: size,
                                         time: Double(i)/30,tuning: tuning)
            XCTAssertFalse(writing)
        }
        XCTAssertEqual(plane.state,.calibrating)
        for i in 30...54 {
            let depth = i == 45 ? 1.16 : 1.0
            XCTAssertFalse(plane.evaluate(hand(atDepth: depth),pose: .pointing,camera: size,time: Double(i)/30,tuning: tuning))
        }
        XCTAssertEqual(plane.state,.stepBack)
    }

    func testAcquireLiftLossAndReplacementRequireNewConfirmation() {
        var g = AirGesture()
        g.tuning.scheme = .bend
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

    func testFoldedHandNeverErasesDuringMotion() {
        var g = AirGesture()
        for i in 0..<10 { g.update([pose(pointing: false)],time: Double(i)/30,camera: size,mapper: mapper) }
        XCTAssertEqual(g.state,.hovering)
        for i in 10...18 {
            g.update([pose(x: 0.5+0.009*Double(i-9),pointing: false)],time: Double(i)/30,camera: size,mapper: mapper)
        }
        XCTAssertNotEqual(g.state,.erasing)
        g.update([pose(x: 0.581,pointing: false)],time: 19.0/30,camera: size,mapper: mapper)
        XCTAssertEqual(g.state,.hovering)
    }

    func testMappingMirrorsAndPreservesCameraAspectAcrossRetinaScales() {
        let camera = CGSize(width: 640,height: 480)
        var tuning = AirTuning()
        tuning.fullFrame = false
        let a = AirMapper(camera: camera,canvas: CGSize(width: 1200,height: 750),tuning: tuning)
        let b = AirMapper(camera: camera,canvas: CGSize(width: 2400,height: 1500),tuning: tuning)
        XCTAssertEqual(a.region,b.region)
        XCTAssertEqual(a.region.width*640/(a.region.height*480),1.6,accuracy: 0.0001)
        XCTAssertEqual(a.map(CGPoint(x: 1,y: 1)),.zero)
        XCTAssertEqual(a.map(.zero),CGPoint(x: 1,y: 1))
    }

    func testJitterIsFilteredAndAGapStartsInHover() throws {
        var gesture = AirGesture()
        gesture.tuning.scheme = .bend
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
        let palm = SnowfieldPalmFootprint(across: CGPoint(x: 0.1,y: 0),along: CGPoint(x: 0,y: 0.1))
        brush.erase(from: a,to: a,footprint: palm)
        XCTAssertEqual(brush.heights,original)
        brush.erase(from: a,to: b,footprint: palm)
        let first = brush.heights
        brush.erase(from: b,to: a,footprint: palm)
        for i in indices {
            XCTAssertLessThan(abs(first[i]),abs(original[i]))
            XCTAssertLessThan(abs(brush.heights[i]),abs(first[i]))
            XCTAssertGreaterThan(abs(brush.heights[i]),0)
        }
        XCTAssertEqual(brush.heights[outside],original[outside])
    }

    func testGestureSchemesCandidateReplayAndImmediateInkFreeze() throws {
        var g = AirGesture()
        g.tuning.scheme = .bend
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
            tuning.fullFrame = false
            tuning.offsetY = 0.18
            tuning.sensitivityX = 1.4
            let m = AirMapper(camera: camera,canvas: canvas,tuning: tuning)
            let full = AirProjection(camera: camera,canvas: canvas,mapper: m,aligned: false)
            XCTAssertEqual(full.image, CGRect(x: 200,y: 0,width: 1200,height: 900))
            let crop = AirProjection(camera: camera,canvas: canvas,mapper: m,aligned: true)
            XCTAssertEqual(crop.image.width/crop.image.height, camera.width/camera.height, accuracy: 1e-6)
            XCTAssertTrue(crop.image.contains(CGRect(origin: .zero,size: canvas)))
            let center = CGPoint(x: m.region.midX,y: m.region.midY)
            XCTAssertEqual(crop.cameraPoint(center).x, canvas.width/2, accuracy: 0.001)
            XCTAssertEqual(crop.cameraPoint(center).y, canvas.height/2, accuracy: 0.001)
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

    func testOldPresetDefaultsAndNewPlaneParametersRoundTrip() throws {
        let store = AirPresetStore()
        var legacy = AirTuning()
        legacy.scheme = .bend
        legacy.pinchDistance = 0.34
        let v1 = try JSONEncoder().encode(AirPresetStore.File(version: 1,tuning: legacy))
        let old = try store.parse(v1)
        XCTAssertEqual(old.scheme,.bend)
        XCTAssertEqual(old.pinchDistance,AirTuning().pinchDistance)
        let id = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { prefs.removePersistentDomain(forName: id) }
        prefs.set(v1,forKey: "AirLab.current")
        XCTAssertEqual(AirPresetStore(prefs).current.scheme,.pinch)
        XCTAssertTrue(old.fullFrame)
        XCTAssertEqual(old.planeTolerance,6)
        var custom = old
        custom.fullFrame = false
        custom.planeTolerance = 4
        XCTAssertEqual(try store.parse(store.export(custom)),custom)
        custom.planeTolerance = 20
        XCTAssertThrowsError(try store.parse(store.export(custom)))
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
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Requires Metal") }
        let canvas = try SnowfieldCanvas(frame: CGRect(origin: .zero,size: size),material: SnowfieldMaterial())
        canvas.acceptsStrokes = true
        var receive: ((AirFrame) -> Void)?
        let access = AirCameraAccess(status: { .authorized }, request: { _ in XCTFail("Already authorized") },
                                     create: { frame, _ in receive = frame; return Camera() }, canStart: { _ in true })
        let suite = "AirDrawingTests." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let view = AirInputView(canvas: canvas, top: 0, devMode: true, access: access, preferences: preferences)
        let window = LocalWindow(contentRect: canvas.bounds,styleMask: [.borderless],backing: .buffered,defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { view.stop(); window.close() }
        view.setInteractive(true)
        func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
        let startCamera = try XCTUnwrap(views(view).compactMap { $0 as? NSButton }.first {
            $0.action == NSSelectorFromString("authorize") && !$0.isHiddenOrHasHiddenAncestor
        })
        startCamera.performClick(nil)
        view.toggleDebug()
        let tabs = try XCTUnwrap(views(view).compactMap { $0 as? NSPopUpButton }.first)
        tabs.selectItem(withTitle: "Gesture")
        _ = tabs.sendAction(tabs.action,to: tabs.target)
        let scheme = try XCTUnwrap(views(view).compactMap { $0 as? NSPopUpButton }.first { $0 !== tabs })
        scheme.selectItem(withTitle: AirScheme.space.rawValue)
        _ = scheme.sendAction(scheme.action,to: scheme.target)
        view.toggleDebug()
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

    func testEraseHintSlidesThroughTheRightEdgeAfterEightSeconds() throws {
        let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let canvas = NSView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        let card = EraseHintView(frame: CGRect(x: 346, y: 24, width: 230, height: 62))
        card.wantsLayer = true
        card.isHidden = true
        canvas.addSubview(card)
        XCTAssertNil(card.hitTest(CGPoint(x: 400, y: 40)))

        var completed = false
        card.onCompleted = { completed = true }
        let started = ProcessInfo.processInfo.systemUptime
        card.reveal()
        XCTAssertFalse(card.isHidden)
        XCTAssertFalse(completed)
        let slideKey = "eraseHintSlide"
        if !reducedMotion {
            let entrance = try XCTUnwrap(card.layer?.animation(forKey: slideKey) as? CAKeyframeAnimation)
            let offsets = try XCTUnwrap(entrance.values as? [NSNumber])
            XCTAssertEqual(offsets.map(\.doubleValue), [256, -9, 0])
        }

        var exitOffset: CGFloat?
        var exitTime: TimeInterval?
        while !card.isHidden && ProcessInfo.processInfo.systemUptime - started < 10 {
            if let exit = card.layer?.animation(forKey: slideKey) as? CABasicAnimation, exitTime == nil {
                exitOffset = (exit.toValue as? NSNumber).map { CGFloat($0.doubleValue) }
                exitTime = ProcessInfo.processInfo.systemUptime - started
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        XCTAssertTrue(card.isHidden)
        XCTAssertTrue(completed)
        XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - started, 8)
        if !reducedMotion {
            XCTAssertEqual(exitOffset, 256)
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(exitTime), 8.4)
        }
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
        var canStart = true
        let access = AirCameraAccess(status: { status }, request: { reply = $0 },
            create: { frame, failed in receive = frame; failure = failed; return camera }, canStart: { _ in canStart })
        let suite = "AirDrawingTests." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let view = AirInputView(canvas: canvas,top: 0,devMode: true,access: access,preferences: preferences)
        view.setInteractive(true)
        func views(_ root: NSView) -> [NSView] { [root]+root.subviews.flatMap(views) }
        XCTAssertFalse(views(view).contains { $0 is NSSegmentedControl })
        let cameraButton = try XCTUnwrap(views(view).compactMap { $0 as? NSButton }.first {
            $0.action == NSSelectorFromString("showCameraControls")
        })
        func clickCamera() {
            _ = cameraButton.sendAction(cameraButton.action, to: cameraButton.target)
        }
        func confirm() throws {
            let button = try XCTUnwrap(views(view).compactMap { $0 as? NSButton }.first {
                $0.action == NSSelectorFromString("authorize") && !$0.isHiddenOrHasHiddenAncestor
            })
            button.performClick(nil)
        }
        func deliver(_ granted: Bool) {
            let delivered = expectation(description: "permission result processed")
            reply?(granted)
            DispatchQueue.main.async { delivered.fulfill() }
            wait(for: [delivered],timeout: 2)
        }
        XCTAssertNil(reply)
        try confirm()
        view.stop()
        deliver(true)
        XCTAssertEqual(camera.starts,0)
        clickCamera()
        try confirm()
        deliver(false)
        XCTAssertEqual(camera.starts,0)
        status = .authorized
        canvas.receive(.began(CGPoint(x: 0.8, y: 0.8)))
        canvas.receive(.ended(nil))
        let mouseSnow = canvas.brush.heights
        clickCamera()
        XCTAssertEqual(camera.starts,1)
        XCTAssertFalse(views(view).compactMap { $0 as? NSButton }.contains {
            $0.action == NSSelectorFromString("authorize") && !$0.isHiddenOrHasHiddenAncestor
        })
        let eraseHint = try XCTUnwrap(views(view).compactMap { $0 as? NSTextField }.first {
            $0.stringValue == "Open palm, sweep!" || $0.stringValue == "张开手，扫一把！"
        })
        XCTAssertTrue(eraseHint.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(canvas.brush.heights, mouseSnow)
#if DEBUG
        view.toggleDebug()
        XCTAssertTrue(camera.preview)
        XCTAssertNotNil(views(view).first { $0 is AirDebugView })
        view.toggleDebug()
        XCTAssertTrue(camera.preview)
#endif
        var start = ProcessInfo.processInfo.systemUptime - 0.12
        for i in 0..<4 {
            receive?(AirFrame(hands: [pose()], size: size, time: start+Double(i)/30, preview: nil))
        }
        XCTAssertTrue(canvas.brush.heights == mouseSnow)
        let cursor = try XCTUnwrap(views(view).compactMap { $0 as? AirCursor }.first)
        XCTAssertFalse(cursor.isWriting)
        XCTAssertFalse(cursor.isHidden)
        XCTAssertNil(cursor.hitTest(cursor.frame.origin))
        start = ProcessInfo.processInfo.systemUptime
        canvas.receive(.began(CGPoint(x: 0.2, y: 0.85)))
        var pinched = pose().joints
        pinched[.thumbTip] = pinched[.indexTip]
        var sawWritingCursor = false
        for i in 0..<4 {
            receive?(AirFrame(hands: [AirHand(joints: pinched,chirality: .left)], size: size, time: start+Double(i)/30, preview: nil))
            if cursor.isWriting && !sawWritingCursor {
                sawWritingCursor = true
                XCTAssertFalse(cursor.isHidden)
                view.mouseDidTakeOver()
                XCTAssertTrue(cursor.isHidden)
                XCTAssertFalse(cursor.isWriting)
            }
        }
        let combinedSnow = canvas.brush.heights
        XCTAssertNotEqual(combinedSnow, mouseSnow)
        XCTAssertFalse(eraseHint.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(sawWritingCursor)
        let oldFrame = receive
        view.stop()
        XCTAssertFalse(cursor.isWriting)
        XCTAssertTrue(cursor.isHidden)
        XCTAssertEqual(canvas.brush.heights, combinedSnow)
        XCTAssertTrue(canvas.brush.heights[Int(0.85 * Double(canvas.brush.height)) * canvas.brush.width
                                          + Int(0.45 * Double(canvas.brush.width))] == 0)
        canvas.receive(.moved(CGPoint(x: 0.6, y: 0.85)))
        canvas.receive(.ended(nil))
        let sharedSnow = canvas.brush.heights
        XCTAssertNotEqual(sharedSnow, combinedSnow)
        clickCamera()
        oldFrame?(AirFrame(hands: [], size: size, time: start, preview: nil))
        XCTAssertEqual(canvas.brush.heights, sharedSnow)
        failure?()
        XCTAssertEqual(camera.stops,2)
        status = .notDetermined
        clickCamera()
        XCTAssertTrue(view.awaitingPermission)
        XCTAssertTrue(view.waitingForCameraConsent)
        status = .authorized
        canStart = false
        deliver(true)
        XCTAssertEqual(camera.starts,2)
        XCTAssertTrue(view.awaitingPermission)
        XCTAssertFalse(view.waitingForCameraConsent)
        canStart = true
        view.becameActive()
        XCTAssertEqual(camera.starts,3)
        XCTAssertFalse(view.awaitingPermission)
        XCTAssertEqual(canvas.brush.heights,sharedSnow)
        view.setInteractive(false)
        XCTAssertEqual(camera.stops,3)
    }

    func testEraseHintIsOnlyAutomaticOnFirstCameraStrokeAndHoverHelpRemainsAvailable() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Requires Metal") }
        let canvas = try SnowfieldCanvas(frame: CGRect(origin: .zero, size: size), material: SnowfieldMaterial())
        canvas.acceptsStrokes = true
        let suite = "AirDrawingTests." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        preferences.set(true, forKey: "SnowfieldWelcomeCompleted")
        preferences.set(true, forKey: "SnowfieldEraseHintSeen")
        var receive: ((AirFrame) -> Void)?
        let access = AirCameraAccess(status: { .authorized }, request: { _ in XCTFail("Already authorized") },
                                     create: { callback, _ in receive = callback; return Camera() }, canStart: { _ in true })

        func openSnowfield() -> AirInputView {
            let view = AirInputView(canvas: canvas, top: 0, devMode: false, access: access, preferences: preferences)
            view.setInteractive(true)
            return view
        }
        func draw() {
            var joints = pose().joints
            joints[.thumbTip] = joints[.indexTip]
            let start = ProcessInfo.processInfo.systemUptime - 0.11
            for index in 0..<4 {
                receive?(AirFrame(hands: [AirHand(joints: joints, chirality: .left)], size: size,
                                  time: start + Double(index) / 30, preview: nil))
            }
        }

        let first = openSnowfield()
        let hint = try XCTUnwrap(first.subviews.compactMap { $0 as? EraseHintView }.first)
        XCTAssertTrue(hint.isHidden)
        draw()
        XCTAssertFalse(hint.isHidden)
        first.setInteractive(false)

        let interrupted = openSnowfield()
        let retry = try XCTUnwrap(interrupted.subviews.compactMap { $0 as? EraseHintView }.first)
        draw()
        XCTAssertFalse(retry.isHidden)
        retry.onCompleted?()
        interrupted.setInteractive(false)

        let second = openSnowfield()
        let returningHint = try XCTUnwrap(second.subviews.compactMap { $0 as? EraseHintView }.first)
        draw()
        XCTAssertTrue(returningHint.isHidden)

        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        let button = try XCTUnwrap(views(second).compactMap { $0 as? NSButton }.first {
            $0.action == NSSelectorFromString("toggleGestureHelp")
        })
        XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
        let pinchText = try XCTUnwrap(views(second).compactMap { $0 as? NSTextField }.first {
            ["Pinch to write, let go to lift!", "捏一下就写，松开就抬笔！"].contains($0.stringValue)
        })
        XCTAssertTrue(pinchText.isHiddenOrHasHiddenAncestor)
        let hover = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1,
            trackingNumber: 1, userData: nil))
        button.mouseEntered(with: hover)
        XCTAssertFalse(pinchText.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(views(second).compactMap { $0 as? NSTextField }.contains {
            ["Open palm, sweep to erase!", "张开手，扫一把！"].contains($0.stringValue) && !$0.isHiddenOrHasHiddenAncestor
        })
        button.mouseExited(with: hover)
        XCTAssertTrue(pinchText.isHiddenOrHasHiddenAncestor)
        second.setInteractive(false)
    }

    func testFirstAuthorizedEntryStillShowsIntroductionUntilTheUserChooses() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Requires Metal") }
        let suite = "AirDrawingTests." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let canvas = try SnowfieldCanvas(frame: CGRect(origin: .zero,size: size),material: SnowfieldMaterial())
        var status = AVAuthorizationStatus.authorized
        let camera = Camera()
        let access = AirCameraAccess(status: { status }, request: { _ in XCTFail("Already authorized") },
                                     create: { _, _ in camera }, canStart: { _ in true })
        func hasIntroduction(_ root: NSView) -> Bool {
            if let button = root as? NSButton, button.action == NSSelectorFromString("authorize") {
                return !button.isHiddenOrHasHiddenAncestor
            }
            return root.subviews.contains(where: hasIntroduction)
        }

        let first = AirInputView(canvas: canvas,top: 0,devMode: false,access: access,preferences: preferences)
        preferences.set(true, forKey: "AirDrawingCameraWasAuthorized")
        preferences.set(true, forKey: "SnowfieldAirDrawingGuideSeen")
        first.setInteractive(true)
        XCTAssertEqual(camera.starts, 0)
        XCTAssertTrue(hasIntroduction(first))
        first.setInteractive(false)

        let next = AirInputView(canvas: canvas, top: 0, devMode: false, access: access, preferences: preferences)
        next.setInteractive(true)
        XCTAssertTrue(hasIntroduction(next))
        let card = try XCTUnwrap(next.subviews.first(where: hasIntroduction))
        func mouseButton(in view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.action == NSSelectorFromString("continueWithMouse") {
                return button
            }
            return view.subviews.lazy.compactMap(mouseButton).first
        }
        try XCTUnwrap(mouseButton(in: card)).performClick(nil)
        XCTAssertEqual(camera.starts, 0)
        XCTAssertFalse(hasIntroduction(next))

        let returning = AirInputView(canvas: canvas, top: 0, devMode: false, access: access, preferences: preferences)
        returning.setInteractive(true)
        XCTAssertEqual(camera.starts, 1)
        XCTAssertFalse(hasIntroduction(returning))
        returning.setInteractive(false)

        status = .denied
        let revoked = AirInputView(canvas: canvas, top: 0, devMode: false, access: access, preferences: preferences)
        revoked.setInteractive(true)
        XCTAssertEqual(camera.starts, 1)
        XCTAssertFalse(hasIntroduction(revoked))
    }
}
