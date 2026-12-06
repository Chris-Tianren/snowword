import CoreGraphics
import Vision

struct AirMapper {
    let region: CGRect // Vision coordinates, before mirroring
    let mirrored: Bool
    let fullFrame: Bool
    init(camera: CGSize, canvas: CGSize, tuning: AirTuning) {
        mirrored = tuning.mirror
        fullFrame = tuning.fullFrame
        if fullFrame {
            region = CGRect(x: 0,y: 0,width: 1,height: 1)
            return
        }
        let aspect = canvas.width / max(1, canvas.height) * camera.height / max(1, camera.width)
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

    func map(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(1, max(0, (mirrored ? region.maxX-p.x : p.x-region.minX)/region.width)),
                y: min(1, max(0, (region.maxY-p.y)/region.height)))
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
    private var previousTip: CGPoint?
    private var previousPalm: CGPoint?
    private var filter = AirFilter()
    private var pending = AirState.hovering
    private var since = 0.0
    private var confirmations = 0
    private var sweepVelocity = CGPoint.zero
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
        previousTip = nil
        previousPalm = nil
        eraserFootprint = nil
        pinchRatio = nil
        sweepVelocity = .zero
        filter = AirFilter()
        confirmations = 0
        pending = .hovering
    }

    mutating func update(_ hands: [AirHand], time: Double, camera: CGSize, mapper: AirMapper, spaceHeld: Bool = false,
                         contact: (AirHand, AirWritingPlane.Pose) -> Bool) {
        samples.removeAll(keepingCapacity: true)
        begins = false
        let aspect = camera.width / max(1, camera.height)
        func metric(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * aspect, y: p.y) }
        let dt = time - lastSeen
        if dt <= 0 {
            lose("样本时间不连续")
            lastSeen = -.infinity
            anchors.removeAll()
            return
        }
        let locked = !anchors.isEmpty && dt < 0.55
        let identityKeys: [AirJoint] = [.indexMCP,.middleMCP,.ringMCP,.littleMCP,.wrist]
        let candidates = hands.compactMap { observation -> (AirHand, [AirJoint: CGPoint], Double)? in
            var current: [AirJoint: CGPoint] = [:]
            for key in identityKeys {
                if let p = observation.joints[key], Double(p.confidence) >= tuning.confidence {
                    current[key] = metric(p.position)
                }
            }
            guard let center = identityKeys.compactMap({ current[$0] }).first else { return nil }
            if !locked { return (observation, current, center.distance(metric(CGPoint(x: mapper.region.midX,y: mapper.region.midY)))) }
            if side != .unknown && observation.chirality != .unknown && observation.chirality != side { return nil }
            // A clipped or jittery wrist cannot outweigh several matching knuckles.
            let distances = current.compactMap { key, p in anchors[key].map { p.distance($0) } }.sorted()
            guard !distances.isEmpty else { return nil }
            let displacement = distances[distances.count / 2]
            guard displacement < 0.16 else { return nil }
            return (observation, current, displacement)
        }.sorted { $0.2 < $1.2 }
        guard let (selected, currentAnchors, distance) = candidates.first else {
            lose(hands.isEmpty ? "画面中未检出手" : "掌指关节不足或与上一只手不匹配")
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
        guard let tip = joint(.indexTip), let rawTip = selected.joints[.indexTip]?.position else { lose("食指尖置信度不足"); return }
        let base = joint(.middleMCP) ?? joint(.indexMCP) ?? joint(.ringMCP) ?? joint(.littleMCP)
        guard let base else { lose("掌部锚点置信度不足"); return }
        let wrist = joint(.wrist)
        let indexBase = joint(.indexMCP)
        let knuckle = joint(.indexPIP)
        let proximal = indexBase.flatMap { m in knuckle.map { m.distance($0) } }
        // Palm length is a scale for distances, never a prerequisite for recognizing
        // a straight index. The proximal phalanx remains visible near the camera edge.
        let measuredPalm = wrist.map { base.distance($0) } ?? 0
        let knuckleWidth = indexBase.flatMap { i in joint(.littleMCP).map { i.distance($0) } }
        let palm = measuredPalm > 0.035 ? measuredPalm : (knuckleWidth.map { $0 / 0.75 } ?? (proximal ?? 0) * 2)
        guard palm > 0.035 else { lose("可见手部尺度不足"); return }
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
        let thumb = joint(.thumbTip)
        pinchRatio = thumb.map { tip.distance($0)/palm }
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
            guard let pinchRatio else { lose("拇指尖置信度不足"); return }
            pointing = pinchRatio <= tuning.pinchDistance * (writing ? 1.25 : 1)
        case .space:
            pointing = spaceHeld
        }
        if let previousTip, tip.distance(previousTip) > palm * tuning.jump {
            let interruptedStroke = writing && pointing
            lose("指尖移动超过跳跃阈值")
            if interruptedStroke { return }
        }
        hand = selected
        anchors = currentAnchors
        if !locked || selected.chirality != .unknown { side = selected.chirality }
        lastSeen = time
        previousTip = tip
        // The thumb-index gap controls ink independently of the other fingers.
        // Erasing needs distinct positive evidence: an open, translating palm.
        // The little finger can be fully straight and shorter than the palm.
        let fingersSpread = others.count >= 2 && others.allSatisfy { $0.straight >= 0.86 && $0.reach > 0.48 }
        let spread = tuning.scheme != .space && extended && fingersSpread
            && (pinchRatio ?? 0) > max(0.65,tuning.pinchDistance*1.6)
        var center: CGPoint?
        var footprint: SnowfieldPalmFootprint?
        if spread, let wrist, let indexBase, let little = joint(.littleMCP) {
            let knuckles = indexBase.blend(little,0.5)
            let palmCenter = wrist.blend(knuckles,0.52)
            center = palmCenter
            let across = CGPoint(x: (little.x-indexBase.x)*0.61/aspect,y: (little.y-indexBase.y)*0.61)
            let along = CGPoint(x: (knuckles.x-wrist.x)*0.57/aspect,y: (knuckles.y-wrist.y)*0.57)
            footprint = SnowfieldPalmFootprint(across: mapper.mapVector(across),along: mapper.mapVector(along))
        }
        let interval = max(dt,0.005)
        let threshold = tuning.sweepSpeed * (state == .erasing ? 0.65 : 1)
        var sweeping = false
        if let center, let previousPalm {
            let velocity = CGPoint(x: (center.x-previousPalm.x)/(interval*palm),
                                   y: (center.y-previousPalm.y)/(interval*palm))
            sweepVelocity = sweepVelocity.blend(velocity,1-exp(-interval/0.06))
            sweeping = velocity.distance(.zero) > threshold && sweepVelocity.distance(.zero) > threshold
        } else { sweepVelocity = .zero }
        previousPalm = center
        let touchingPlane = !tuning.usesWritingPlane || contact(selected, extended ? .pointing : .other)
        let usePalm = sweeping && touchingPlane && footprint != nil
        if usePalm != (eraserFootprint != nil) { filter = AirFilter() }
        eraserFootprint = usePalm ? footprint : nil
        let target: AirState
        let raw: CGPoint
        if usePalm, let center {
            target = .erasing
            raw = CGPoint(x: center.x/aspect,y: center.y)
        } else {
            target = touchingPlane && pointing ? .drawing : .hovering
            if tuning.scheme == .pinch, let thumb {
                let midpoint = tip.blend(thumb,0.5)
                raw = CGPoint(x: midpoint.x/aspect,y: midpoint.y)
            } else { raw = rawTip }
        }
        guard mapper.region.insetBy(dx: -0.04, dy: -0.04).contains(raw) else {
            lose("控制点超出活动区")
            outsideWritingArea = true
            return
        }
        outsideWritingArea = false
        let point = mapper.map(raw)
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
        let filtered = tuning.smoothing ? filter.sample(point, dt: dt, tuning: tuning) : point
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
        let hold = tuning.scheme == .space ? 0 : tuning.confirmTime
        let confirmed = time-since >= hold && (hold == 0 || confirmations >= 2)
        if target == .drawing && !writing { candidate.append(filtered) }
        let next: AirState = target == .hovering || confirmed ? target : .hovering
        if next != state { transitionTime = time-since }
        state = next
        guard state == .drawing else { return }
        begins = !writing
        writing = true
        samples = begins ? candidate : [filtered]
        candidate.removeAll(keepingCapacity: true)
    }
}
