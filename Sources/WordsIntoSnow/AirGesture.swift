import CoreGraphics
import Vision

struct AirMapper {
    let region: CGRect // Vision coordinates, before mirroring
    let mirrored: Bool
    let fullFrame: Bool
    init(camera: CGSize, canvas: CGSize, tuning: AirTuning, compactReach: Bool = false) {
        mirrored = tuning.mirror
        fullFrame = tuning.fullFrame
        let aspect = max(1, canvas.width) / max(1, canvas.height)
            * max(1, camera.height) / max(1, camera.width)
        if fullFrame {
            // The detector still sees the whole sensor. Leave room beyond the
            // visible canvas for the knuckles and wrist at the end of a stroke.
            let sensor = CGRect(x: 0,y: 0,width: 1,height: 1)
            // At the lower corners the wrist extends below and beside the pinch.
            if tuning.scheme == .pinch {
                let writingArea = CGRect(x: 0.16,y: 0.27,width: 0.68,height: 0.64)
                let reach = compactReach ? writingArea.insetBy(dx: 0.10,dy: 0.09) : writingArea
                // Fit the canvas aspect inside comfortable reach so the camera and the brush
                // share a uniform scale without moving the center of the writing area.
                let width = min(reach.width, reach.height * aspect)
                let height = min(reach.height, reach.width / aspect)
                region = CGRect(x: reach.midX - width/2,y: reach.midY - height/2,
                                width: width,height: height)
            } else {
                region = sensor
            }
            return
        }
        let w = min(tuning.activeWidth, tuning.activeHeight * aspect)
        let h = w / max(0.001, aspect)
        let width = min(1, w / tuning.sensitivityX)
        let height = min(1, h / tuning.sensitivityY)
        region = CGRect(x: min(1-width, max(0, 0.5+tuning.offsetX-width/2)),
                        y: min(1-height, max(0, 0.5+tuning.offsetY-height/2)), width: width, height: height)
    }

    func mapVector(_ vector: CGPoint) -> CGPoint {
        CGPoint(x: (mirrored ? -vector.x : vector.x)/region.width, y: -vector.y/region.height)
    }

    func project(_ p: CGPoint) -> CGPoint {
        mapVector(CGPoint(x: p.x - (mirrored ? region.maxX : region.minX),y: p.y-region.maxY))
    }

    func map(_ p: CGPoint) -> CGPoint {
        let point = project(p)
        return CGPoint(x: min(1,max(0,point.x)),y: min(1,max(0,point.y)))
    }
}

private extension CGPoint {
    func distance(_ other: CGPoint) -> CGFloat { hypot(x-other.x, y-other.y) }
    /// Cosine of the turn at this joint. A straight, forward chain scores one.
    func alignment(from start: CGPoint, to end: CGPoint) -> CGFloat {
        let lengths = distance(start) * distance(end)
        guard lengths > 0 else { return 0 }
        return ((x-start.x)*(end.x-x) + (y-start.y)*(end.y-y)) / lengths
    }
    func blend(_ other: CGPoint, _ alpha: Double) -> CGPoint {
        CGPoint(x: x + alpha*(other.x-x), y: y + alpha*(other.y-y))
    }
}

private struct AirFilter {
    var raw: CGPoint?
    var value = CGPoint.zero
    var velocity = CGPoint.zero

    mutating func sample(_ point: CGPoint, dt: Double, tuning: AirTuning) -> CGPoint {
        defer { raw = point }
        guard let raw else { value = point; return point }
        func alpha(_ hz: Double) -> Double { 1 / (1 + 1 / (2 * .pi * hz * dt)) }
        let delta = CGPoint(x: (point.x-raw.x)/dt, y: (point.y-raw.y)/dt)
        velocity = velocity.blend(delta, alpha(tuning.derivativeCutoff))
        value = value.blend(point, alpha(tuning.minCutoff + tuning.beta * velocity.distance(.zero)))
        return value
    }
}

typealias AirJoint = VNHumanHandPoseObservation.JointName
struct AirLandmark {
    let position: CGPoint
    let confidence: Float
}
struct AirHand {
    let joints: [AirJoint: AirLandmark]
    let chirality: VNChirality
    var padContact: AirPinchContact = .uncertain
}

enum AirState: String { case searching, hovering, drawing, erasing, trackingLost }

struct AirGesture {
    var tuning = AirTuning()
    private(set) var state = AirState.searching
    private(set) var position: CGPoint?
    private(set) var hand: AirHand?
    // Match corresponding anatomical points even when the frame clips the wrist.
    private var anchors: [AirJoint: CGPoint] = [:]
    private var side = VNChirality.unknown
    private var lastSeen = -Double.infinity
    private var recentPalm: (length: Double, time: Double, indexBone: CGFloat?)?
    private var lastStrongPinch: (time: Double, scale: Double)?
    private var previousTip: CGPoint?
    private var pausedForTip = false
    var strokeOpen: Bool { writing || pausedForTip }
    private var previousPalm: (center: CGPoint, time: Double, side: VNChirality)?
    private var filter = AirFilter()
    private var pending = AirState.hovering
    private var since = 0.0
    private var confirmations = 0
    private var sweepOrigin: CGPoint?
    private(set) var eraseFrom: CGPoint?
    private var lastOpenPinch = -Double.infinity
    private var contactAperture: Double?
    private(set) var eraserFootprint: SnowfieldPalmFootprint?
    private(set) var pinchRatio: Double?

    private var candidate: [CGPoint] = []
    private(set) var samples: [CGPoint] = []
    private(set) var begins = false
    private(set) var writing = false
    private(set) var mapped: CGPoint?
    private(set) var transitionTime: Double?
    private(set) var intent = AirState.searching
    private var liftSince: Double?

    private(set) var outsideWritingArea = false
    private(set) var lastInterruption: String?

    mutating func lose(_ reason: String? = nil) {
        outsideWritingArea = false
        if let reason { lastInterruption = reason }
        state = anchors.isEmpty ? .searching : .trackingLost
        hand = nil
        mapped = nil
        intent = state
        transitionTime = nil
        liftSince = nil
        candidate.removeAll(keepingCapacity: true)
        samples.removeAll(keepingCapacity: true)
        begins = false
        writing = false
        position = nil
        pausedForTip = false
        lastStrongPinch = nil
        recentPalm = nil
        previousTip = nil
        previousPalm = nil
        eraserFootprint = nil
        pinchRatio = nil
        sweepOrigin = nil
        eraseFrom = nil
        lastOpenPinch = -.infinity
        contactAperture = nil
        filter = AirFilter()
        confirmations = 0
        pending = .hovering
    }

    private var pinchRecoveryTime: Double { min(0.16, tuning.maxGap) }

    mutating func pauseForDelayedFrame(elapsed: Double) {
        samples.removeAll(keepingCapacity: true)
        begins = false
        missingTip("摄像头样本延迟", elapsed: elapsed)
    }

    /// Freeze a short interruption without emitting any ink. Only a nearby
    /// pinch on the same hand can resume the stroke.
    private mutating func missingTip(_ reason: String, elapsed: Double) {
        guard tuning.scheme == .pinch, strokeOpen, elapsed <= pinchRecoveryTime else {
            let palm = previousPalm
            lose(reason)
            if elapsed <= min(0.18,tuning.maxGap) { previousPalm = palm }
            return
        }
        pausedForTip = true
        writing = false
        position = nil
        hand = nil
        pinchRatio = nil
        state = .trackingLost
        intent = state
        lastInterruption = reason
    }

    mutating func update(_ hands: [AirHand], time: Double, camera: CGSize, mapper: AirMapper, spaceHeld: Bool = false,
                         contact: (AirHand, AirWritingPlane.Pose) -> Bool) {
        samples.removeAll(keepingCapacity: true)
        begins = false
        eraseFrom = nil
        let aspect = camera.width / max(1, camera.height)
        func metric(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * aspect, y: p.y) }
        let dt = time - lastSeen
        if dt <= 0 {
            lose("样本时间不连续")
            lastSeen = -.infinity
            anchors.removeAll()
            return
        }
        let reacquiring = tuning.scheme == .pinch && hands.count == 1 && !strokeOpen &&
            (hand == nil || (previousPalm != nil && dt < tuning.maxGap))
        let locked = !anchors.isEmpty && dt < 0.55 && !reacquiring
        let palmKeys: [AirJoint] = [.indexMCP,.middleMCP,.ringMCP,.littleMCP,.wrist]
        let fingerKeys: [AirJoint] = tuning.scheme == .pinch ? [.indexPIP,.indexDIP,.thumbIP,.thumbMP,.indexTip,.thumbTip] : []
        let identityKeys = palmKeys + fingerKeys
        let candidates = hands.compactMap { observation -> (AirHand, [AirJoint: CGPoint], Double)? in
            var current: [AirJoint: CGPoint] = [:]
            for key in identityKeys {
                if let p = observation.joints[key], Double(p.confidence) >= tuning.confidence {
                    current[key] = metric(p.position)
                }
            }
            guard let center = identityKeys.compactMap({ current[$0] }).first else { return nil }
            if !locked { return (observation, current, center.distance(metric(CGPoint(x: mapper.region.midX,y: mapper.region.midY)))) }
            // A clipped or jittery wrist cannot outweigh several matching knuckles.
            func displacements(_ keys: [AirJoint]) -> [Double] {
                keys.compactMap { key in current[key].flatMap { p in anchors[key].map { p.distance($0) } } }.sorted()
            }
            // Thumb and index remain available when the wrist and outer digits
            // leave the frame. Prefer corresponding joints on the writing pair.
            let local = displacements(fingerKeys)
            if side != .unknown && observation.chirality != .unknown && observation.chirality != side {
                // Vision can switch its left/right label while the outer fingers
                // disappear. Require an uninterrupted, anatomically matched pair.
                let stableDistance = (lastStrongPinch?.scale ?? 0)*0.22
                guard tuning.scheme == .pinch, hands.count == 1, hand != nil, dt < 0.115,
                      local.filter({ $0 < stableDistance }).count >= 4 else { return nil }
            }
            var distances = local.count >= 3 ? local : displacements(palmKeys)
            if distances.isEmpty {
                distances = displacements(fingerKeys)
                guard distances.count >= 2 else { return nil }
            }
            let displacement = distances[distances.count / 2]
            guard displacement < 0.16 else { return nil }
            return (observation, current, displacement)
        }.sorted { $0.2 < $1.2 }
        guard let (selected, currentAnchors, distance) = candidates.first else {
            if hands.isEmpty {
                missingTip("画面中未检出手",elapsed: dt)
            } else if tuning.scheme == .pinch, hands.count == 1,
                      side == .unknown || hands[0].chirality == .unknown || hands[0].chirality == side {
                missingTip("连续书写时暂时无法匹配掌指关节",elapsed: dt)
            } else {
                lose("掌指关节不足或与上一只手不匹配")
            }
            return
        }
        guard candidates.count == 1 || candidates[1].2-distance > 0.055 else {
            lose("两只手位置接近，暂停写入")
            return
        }
        if lastSeen.isFinite && dt > tuning.maxGap { lose("样本间隔超时") }
        func joint(_ j: AirJoint) -> CGPoint? {
            guard let p = selected.joints[j], Double(p.confidence) >= tuning.confidence else { return nil }
            return metric(p.position)
        }
        // During an established stroke, a moderately confident tip can still
        // be verified against the movement of its own adjoining knuckle.
        func pinchTip(_ key: AirJoint, knuckle: AirJoint) -> CGPoint? {
            if let p = joint(key) { return p }
            guard tuning.scheme == .pinch, strokeOpen, let lastStrongPinch, time-lastStrongPinch.time <= 0.16,
                  let landmark = selected.joints[key],
                  Double(landmark.confidence) >= tuning.confidence*0.62,
                  let base = joint(knuckle), let oldBase = anchors[knuckle],
                  let oldTip = anchors[key] else { return nil }
            let p = metric(landmark.position)
            let delta = CGPoint(x: p.x-oldTip.x-(base.x-oldBase.x),y: p.y-oldTip.y-(base.y-oldBase.y))
            return delta.distance(.zero) <= lastStrongPinch.scale*0.09 ? p : nil
        }
        let observedTip = pinchTip(.indexTip,knuckle: .indexDIP)
        // A sweep can be recognized from the palm and proximal joints during motion blur.
        // Only the measured fingertip is ever eligible to write.
        guard let tip = observedTip ?? (tuning.scheme == .pinch ? joint(.indexDIP) : nil) else { missingTip("食指尖置信度不足",elapsed: dt); return }
        let base = joint(.middleMCP) ?? joint(.indexMCP) ?? joint(.ringMCP) ?? joint(.littleMCP)
        let wrist = joint(.wrist)
        let indexBase = joint(.indexMCP)
        let knuckle = joint(.indexPIP)
        let proximal = indexBase.flatMap { m in knuckle.map { m.distance($0) } }
        // Palm length is a scale for distances, never a prerequisite for recognizing
        // a straight index. The proximal phalanx remains visible near the camera edge.
        let measuredPalm = wrist.flatMap { w in base.map { w.distance($0) } } ?? 0
        let knuckleWidth = indexBase.flatMap { i in joint(.littleMCP).map { i.distance($0) } }
        let indexBone = knuckle.flatMap { p in joint(.indexDIP).map { p.distance($0) } }
        let palm: Double
        if measuredPalm > 0.035 {
            palm = measuredPalm
            recentPalm = (palm,time,indexBone)
        } else if tuning.scheme == .pinch, locked, let recentPalm, time-recentPalm.time <= 0.22 {
            palm = recentPalm.length
        } else if tuning.scheme == .pinch, locked, let recentPalm,
                  let reference = recentPalm.indexBone, reference > 0.01, let indexBone,
                  (0.75...1.25).contains(indexBone/reference) {
            // The same visible phalanx provides scale while the wrist stays clipped.
            palm = recentPalm.length * indexBone/reference
        } else {
            if tuning.scheme == .pinch {
                // Same-hand scale even on first acquisition with the wrist and all
                // three uninvolved fingers clipped. Do not use the tip gap as scale.
                let thumbBone = joint(.thumbMP).flatMap { m in joint(.thumbIP).map { m.distance($0) } }
                let spans = [knuckleWidth.map { $0/0.75 },proximal.map { $0*2 },
                             indexBone.map { $0*3.3 },thumbBone.map { $0*2.4 }].compactMap { $0 }
                    .filter { $0 > 0.035 }.sorted()
                palm = spans.isEmpty ? 0 : (spans[(spans.count-1)/2]+spans[spans.count/2])/2
            } else {
                palm = knuckleWidth.map { $0 / 0.75 } ?? (proximal ?? 0) * 2
            }
        }
        guard palm > 0.035 else {
            if tuning.scheme == .pinch { missingTip("可见手部尺度不足",elapsed: dt) }
            else { lose("可见手部尺度不足") }
            return
        }
        // Arc-to-chord ratio measures curvature in the camera plane independent of hand rotation.
        func finger(_ m: AirJoint, _ p: AirJoint, _ d: AirJoint, _ t: AirJoint) -> (straight: Double, reach: Double)? {
            guard let m = joint(m), let p = joint(p), let t = joint(t) else { return nil }
            let distalArc = joint(d).map { p.distance($0) + $0.distance(t) } ?? p.distance(t)
            let arc = m.distance(p) + distalArc
            return (m.distance(t)/max(0.001,arc), m.distance(t)/palm)
        }
        let index = finger(.indexMCP,.indexPIP,.indexDIP,.indexTip)
        let others = [finger(.middleMCP,.middlePIP,.middleDIP,.middleTip),
                      finger(.ringMCP,.ringPIP,.ringDIP,.ringTip),
                      finger(.littleMCP,.littlePIP,.littleDIP,.littleTip)].compactMap { $0 }
        let folded = !others.isEmpty && others.allSatisfy { $0.straight < 0.83 || $0.reach < tuning.foldedReach }
        // Advancing beyond the PIP along the proximal bone distinguishes an
        // extended finger from one curled back over the palm, at any hand rotation.
        let extended: Bool
        if let index, let m = indexBase, let p = knuckle, let proximal, proximal > 0 {
            let advance = ((tip.x-p.x)*(p.x-m.x) + (tip.y-p.y)*(p.y-m.y)) / (proximal*proximal)
            extended = index.straight > tuning.pointingStraightness - (writing ? 0.045 : 0)
                && advance > (writing ? 0.20 : 0.35)
        } else { extended = false }
        let openPalm = others.count >= 2 && others.allSatisfy { $0.straight >= 0.88 && $0.reach > tuning.foldedReach }
        let thumb = pinchTip(.thumbTip,knuckle: .thumbIP)
        let priorRatio = pinchRatio
        pinchRatio = thumb.map { tip.distance($0)/palm }
        let sweepIndex = observedTip ?? joint(.indexDIP)
        let sweepThumb = thumb ?? joint(.thumbIP)
        let openGap = sweepIndex.flatMap { i in sweepThumb.map { i.distance($0)/palm } } ?? 0
        let longFingers = others.filter { $0.straight > 0.78 && $0.reach > 0.44 }.count
        let indexReaches = indexBase.map { tip.distance($0)/palm > 0.48 } ?? false
        let enoughFingers = longFingers >= 2 && (indexReaches || longFingers == 3)
        let spread = tuning.scheme != .space && enoughFingers &&
            openGap > (observedTip == nil || thumb == nil ? 0.82 : 0.55)
        let pointing: Bool
        switch tuning.scheme {
        case .bend:
            guard let root = indexBase, let pip = knuckle else { lose("食指关节置信度不足"); return }
            // A localized bend can leave the whole finger's chord almost as long
            // as its arc. Test the unsmoothed camera joints before emitting ink.
            var alignment = pip.alignment(from: root, to: tip)
            if let dip = joint(.indexDIP) {
                alignment = min(alignment, pip.alignment(from: root, to: dip),
                                dip.alignment(from: pip, to: tip))
            }
            let maxBendDegrees = writing ? 29.0 : 24.0
            pointing = extended && alignment >= cos(maxBendDegrees * .pi / 180)
        case .openPalm:
            guard index != nil, !others.isEmpty else { lose("判断张掌所需关节不足"); return }
            pointing = !openPalm && ((writing && others.count >= 2) || (extended && folded))
        case .pinch:
            if observedTip == nil || thumb == nil {
                guard spread else {
                    missingTip(observedTip == nil ? "食指尖置信度不足" : "拇指尖置信度不足",elapsed: dt)
                    return
                }
                pointing = false
                contactAperture = nil
                break
            }
            let pinchRatio = pinchRatio ?? .infinity
            // Compare the distal bones with the last trusted frame. A
            // landmark can jump away from the pinch while its own bone
            // suddenly shrinks, even when Vision reports high confidence.
            if strokeOpen, dt <= pinchRecoveryTime, selected.padContact == .uncertain,
               let aperture = contactAperture, pinchRatio - (priorRatio ?? aperture) > 0.08 {
                let bones: [(AirJoint,AirJoint)] = [(.thumbIP,.thumbTip),(.indexDIP,.indexTip)]
                let shorteningLimit = pausedForTip ? 0.85 : 0.75
                let shortenedAndJumped = bones.contains { base, key in
                    guard let oldBase = anchors[base], let oldTip = anchors[key],
                          let newBase = joint(base), let newTip = joint(key) else { return false }
                    let oldLength = oldBase.distance(oldTip)
                    let relativeMotion = CGPoint(x: (newTip.x-newBase.x)-(oldTip.x-oldBase.x),
                                                 y: (newTip.y-newBase.y)-(oldTip.y-oldBase.y))
                    return oldLength > 0.01 && newBase.distance(newTip) < oldLength*shorteningLimit
                        && relativeMotion.distance(.zero) > palm*0.08
                }
                let confidenceAndLengthJumped = dt < 0.07 && pinchRatio < 0.35 && bones.contains { base, key in
                    guard let old = hand?.joints[key], let new = selected.joints[key],
                          old.confidence-new.confidence > 0.20, new.confidence < 0.65,
                          let oldBase = anchors[base], let oldTip = anchors[key],
                          let newBase = joint(base), let newTip = joint(key) else { return false }
                    let oldLength = oldBase.distance(oldTip)
                    return oldLength > 0.01 && !(0.75...1.33).contains(newBase.distance(newTip)/oldLength)
                }
                if shortenedAndJumped || confidenceAndLengthJumped {
                    missingTip("指尖位置与指节长度瞬时跳变",elapsed: dt)
                    return
                }
            }
            if pinchRatio > max(0.15,tuning.pinchDistance*1.8) { lastOpenPinch = time }
            // Only the component of the tip separation ahead of *both* pads
            // represents air between opposing fingertips. Side contact can leave
            // a measurable offset between the two Vision landmarks.
            let tight = min(0.055,tuning.pinchDistance*0.55)
            var contactLikely = pinchRatio <= tight
            var almostCoincidentAfterClosing = false
            if let thumb, let dip = joint(.indexDIP), let ip = joint(.thumbIP) {
                let dx = thumb.x-tip.x, dy = thumb.y-tip.y
                let indexLength = tip.distance(dip), thumbLength = thumb.distance(ip)
                if min(indexLength,thumbLength) > 0.005 {
                    let aheadOfIndex = (dx*(tip.x-dip.x) + dy*(tip.y-dip.y))/indexLength
                    let aheadOfThumb = -(dx*(thumb.x-ip.x) + dy*(thumb.y-ip.y))/thumbLength
                    let gap = max(0.000001,tip.distance(thumb))
                    let facing = min(aheadOfIndex,aheadOfThumb)/gap > 0.38
                        && (aheadOfIndex+aheadOfThumb)/gap > 1.18
                    let lateral = min(aheadOfIndex,aheadOfThumb) < -0.35*gap
                    let axisCosine = ((tip.x-dip.x)*(thumb.x-ip.x) + (tip.y-dip.y)*(thumb.y-ip.y))/(indexLength*thumbLength)
                    let supported = (axisCosine > -0.70 || lateral) &&
                        (selected.padContact == .joined || strokeOpen || (lateral && pinchRatio <= tuning.pinchDistance))
                    let offsetLimit = tuning.pinchDistance*(strokeOpen ? 1.50 : 1.20)
                    // A closing movement followed by visible pad contact can acquire a
                    // face-on pinch. Once acquired, compare with the measured contact
                    // aperture for this stroke. A changing view angle alone needn't lift.
                    let shortestTip = min(indexLength,thumbLength)
                    let recentlyClosed = time-lastOpenPinch < 0.6
                    let observedContact = selected.padContact == .joined
                        && pinchRatio <= tuning.pinchDistance && gap <= shortestTip*0.48
                    let closeGeometry = selected.padContact == .uncertain
                        && pinchRatio <= min(0.06,tuning.pinchDistance*0.68) && gap <= shortestTip*0.32
                    let justClosed = recentlyClosed && (observedContact || closeGeometry)
                    almostCoincidentAfterClosing = recentlyClosed
                        && pinchRatio <= min(0.045,tuning.pinchDistance*0.50) && gap <= shortestTip*0.25
                    let holding = contactAperture.map {
                        pinchRatio <= min(tuning.pinchDistance*1.5,$0+0.027) && gap <= min(indexLength,thumbLength)*0.68
                    } ?? false
                    contactLikely = contactLikely || justClosed || holding || (supported && !facing && pinchRatio <= offsetLimit
                                                      && gap <= min(indexLength,thumbLength)*0.55)
                }
            }
            // A dark line at nearly coincident tips can come from the scene
            // behind the pads. Require measured opening before it can lift an
            // established tight pinch, and keep the original aperture as reference.
            let stillTightlyPinched = strokeOpen && contactAperture.map {
                pinchRatio <= min(tuning.pinchDistance*0.70,$0+0.012)
            } == true
            let appearanceAllowsInk = selected.padContact != .gap || stillTightlyPinched || almostCoincidentAfterClosing
            pointing = appearanceAllowsInk && (contactLikely || almostCoincidentAfterClosing)
            // A transient dark/background sample during a stable pinch gets no
            // ink. Retain only the endpoint until contact returns nearby.
            if !pointing, selected.padContact == .gap, strokeOpen, dt <= 0.075,
               let aperture = contactAperture, pinchRatio <= min(tuning.pinchDistance*1.2,aperture+0.022),
               priorRatio.map({ pinchRatio <= $0+0.016 }) ?? pausedForTip {
                missingTip("两指间出现短暂指缝",elapsed: dt)
                return
            }
            if !pointing, strokeOpen, selected.padContact == .joined, let aperture = contactAperture {
                // At a turn the reported tips can separate briefly while Vision
                // still sees touching pads. Keep the stroke open without drawing
                // from the uncertain positions.
                let nearContact = pinchRatio <= min(tuning.pinchDistance * 1.35, aperture + 0.04)
                let suddenOffset = pinchRatio <= tuning.pinchDistance * 1.9
                    && (priorRatio.map { pinchRatio - $0 > 0.08 } ?? false)
                if nearContact || suddenOffset {
                    missingTip("捏合转向时指尖位置短暂不稳",elapsed: dt)
                    return
                }
            }
            if pointing {
                if contactAperture == nil {
                    contactAperture = pinchRatio
                }
            } else {
                contactAperture = nil
            }
        case .space:
            pointing = spaceHeld
        }
        if pausedForTip {
            // The lock above rules out a different or ambiguous hand. Limit both
            // elapsed time and travel so reopening after a move starts a new stroke.
            let travelLimit = (lastStrongPinch?.scale ?? palm) * (0.30 + 1.5 * min(dt, pinchRecoveryTime))
            let nearbyAnchors = currentAnchors.filter { key, p in
                anchors[key].map { p.distance($0) <= travelLimit } ?? false
            }
            let previousContact = anchors[.indexTip].flatMap { index in
                anchors[.thumbTip].map { index.blend($0,0.5) }
            }
            if pointing, nearbyAnchors.count >= 2, dt <= pinchRecoveryTime,
               let previousContact, let thumb, tip.blend(thumb,0.5).distance(previousContact) <= travelLimit {
                pausedForTip = false
                writing = true
            } else {
                lose("追踪恢复后重新起笔")
            }
        }
        if let previousTip, tip.distance(previousTip) > palm * tuning.jump {
            let interruptedStroke = writing && pointing
            lose("指尖移动超过跳跃阈值")
            if interruptedStroke { return }
        }
        hand = selected
        anchors = currentAnchors
        if tuning.scheme == .pinch, observedTip != nil, let thumb {
            anchors[.indexTip] = tip
            anchors[.thumbTip] = thumb
            if joint(.indexTip) != nil && joint(.thumbTip) != nil { lastStrongPinch = (time,palm) }
        }
        if !locked || selected.chirality != .unknown { side = selected.chirality }
        lastSeen = time
        previousTip = tip
        // The thumb-index gap controls ink independently of the other fingers.
        // Erasing needs distinct positive evidence: an open, translating palm.
        // The little finger can be fully straight and shorter than the palm.
        var center: CGPoint?
        var footprint: SnowfieldPalmFootprint?
        if spread, let indexBase, let little = joint(.littleMCP) {
            let knuckles = indexBase.blend(little,0.5)
            let wrist: CGPoint
            if let measured = joint(.wrist) {
                wrist = measured
            } else if let pip = joint(.middlePIP), let base = joint(.middleMCP), base.distance(pip) > 0.012 {
                wrist = knuckles.blend(CGPoint(x: knuckles.x+base.x-pip.x,y: knuckles.y+base.y-pip.y),palm/base.distance(pip))
            } else {
                lose("无法定位掌根")
                return
            }
            let palmCenter = wrist.blend(knuckles,0.52)
            center = palmCenter
            let across = CGPoint(x: (little.x-indexBase.x)*0.61/aspect,y: (little.y-indexBase.y)*0.61)
            let along = CGPoint(x: (knuckles.x-wrist.x)*0.57/aspect,y: (knuckles.y-wrist.y)*0.57)
            var shape = SnowfieldPalmFootprint(across: mapper.mapVector(across),along: mapper.mapVector(along))
            let digits: [[AirJoint]] = [[.thumbCMC,.thumbMP,.thumbIP,.thumbTip],
                                        [.indexMCP,.indexPIP,.indexDIP,.indexTip],
                                        [.middleMCP,.middlePIP,.middleDIP,.middleTip],
                                        [.ringMCP,.ringPIP,.ringDIP,.ringTip],
                                        [.littleMCP,.littlePIP,.littleDIP,.littleTip]]
            func vector(_ x: Double, _ y: Double) -> CGPoint {
                mapper.mapVector(CGPoint(x: x/aspect,y: y))
            }
            let radius = min(palm * 0.10,indexBase.distance(little) * 0.13)
            for joints in digits {
                if let end = joints.last, let tip = joint(end), joint(joints[joints.count-2]) == nil {
                    shape.fingers.append(.init(offset: vector(tip.x-palmCenter.x,tip.y-palmCenter.y),
                                               across: vector(radius,0),along: vector(0,radius)))
                }
                for (root, end) in zip(joints,joints.dropFirst()) {
                    guard let a = joint(root), let b = joint(end) else { continue }
                    let length = a.distance(b)
                    guard length > 0.001 else { continue }
                    let dx = (b.x-a.x)/length, dy = (b.y-a.y)/length
                    let midpoint = a.blend(b,0.5)
                    let reach = length/2 + radius
                    shape.fingers.append(.init(offset: vector(midpoint.x-palmCenter.x,midpoint.y-palmCenter.y),
                                               across: vector(-dy*radius,dx*radius),along: vector(dx*reach,dy*reach)))
                }
            }
            footprint = shape
        }
        // Accumulate slow, deliberate travel as well as quick waves. Once moving,
        // emit the very first swept segment, including the movement that armed it.
        var sweepStart: CGPoint?
        if let center, let previousPalm, time-previousPalm.time <= min(tuning.maxGap,0.18),
           (previousPalm.side == selected.chirality || previousPalm.side == .unknown || selected.chirality == .unknown),
           center.distance(previousPalm.center) < palm*1.8 {
            let origin = sweepOrigin ?? previousPalm.center
            let threshold = max(0.025,0.075*tuning.sweepSpeed)*palm
            if state == .erasing && center.distance(previousPalm.center) > palm*0.005 {
                sweepStart = previousPalm.center
            } else if center.distance(origin) > threshold {
                sweepStart = origin
            }
            sweepOrigin = sweepStart == nil ? origin : center
        } else { sweepOrigin = center }
        previousPalm = center.map { ($0,time,selected.chirality) }
        let touchingPlane = !tuning.usesWritingPlane || contact(selected, extended ? .pointing : .other)
        let usePalm = sweepStart != nil && touchingPlane && footprint != nil
        if usePalm != (eraserFootprint != nil) { filter = AirFilter() }
        eraserFootprint = usePalm ? footprint : nil
        let target: AirState
        let raw: CGPoint
        if usePalm, let center {
            target = .erasing
            raw = CGPoint(x: center.x/aspect,y: center.y)
            if let sweepStart { eraseFrom = mapper.project(CGPoint(x: sweepStart.x/aspect,y: sweepStart.y)) }
        } else {
            target = touchingPlane && pointing ? .drawing : .hovering
            if tuning.scheme == .pinch, let thumb {
                let midpoint = tip.blend(thumb,0.5)
                raw = CGPoint(x: midpoint.x/aspect,y: midpoint.y)
            } else { raw = CGPoint(x: tip.x/aspect,y: tip.y) }
        }
        guard mapper.fullFrame || mapper.region.insetBy(dx: -0.04, dy: -0.04).contains(raw) else {
            lose("控制点超出活动区")
            outsideWritingArea = true
            return
        }
        outsideWritingArea = false
        let point = usePalm ? mapper.project(raw) : mapper.map(raw)
        mapped = point
        if pending != target || confirmations == 0 {
            pending = target
            since = time
            confirmations = 0
            candidate.removeAll(keepingCapacity: true)
            if target == .drawing { filter = AirFilter() }
        }
        confirmations += 1
        intent = target
        let filtered = tuning.smoothing && !usePalm ? filter.sample(point, dt: dt, tuning: tuning) : point
        position = filtered
        if target != .drawing {
            // Stop emitting as soon as a lift is suspected. Never bridge the frozen interval.
            writing = false
            if state == .drawing {
                if liftSince == nil { liftSince = time }
                if time - (liftSince ?? time) < tuning.liftTime { return }
            }
        }
        liftSince = nil
        let hold = tuning.scheme == .space || usePalm ? 0 : tuning.confirmTime
        let confirmed = time-since >= hold && (hold == 0 || confirmations >= 2)
        if target == .drawing && !writing { candidate.append(filtered) }
        let next: AirState = target == .hovering || confirmed ? target : .hovering
        if next != state { transitionTime = time-since }
        state = next
        guard state == .drawing else { return }
        begins = !writing
        if begins && tuning.scheme == .pinch { lastOpenPinch = -.infinity }
        writing = true
        samples = begins ? candidate : [filtered]
        candidate.removeAll(keepingCapacity: true)
    }
}
