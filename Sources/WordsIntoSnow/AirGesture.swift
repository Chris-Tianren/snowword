import CoreGraphics
import Vision

struct AirMapper {
    let region: CGRect // Vision coordinates, before mirroring
    let mirrored: Bool
    init(camera: CGSize, canvas: CGSize, tuning: AirTuning) {
        let aspect = canvas.width / max(1, canvas.height) * camera.height / max(1, camera.width)
        let w = min(tuning.activeWidth, tuning.activeHeight * aspect)
        let h = w / max(0.001, aspect)
        let width = min(1, w / tuning.sensitivityX)
        let height = min(1, h / tuning.sensitivityY)
        region = CGRect(x: min(1-width, max(0, 0.5+tuning.offsetX-width/2)),
                        y: min(1-height, max(0, 0.5+tuning.offsetY-height/2)), width: width, height: height)
        mirrored = tuning.mirror
    }

    func map(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(1, max(0, (mirrored ? region.maxX-p.x : p.x-region.minX)/region.width)),
                y: min(1, max(0, (region.maxY-p.y)/region.height)))
    }
}

private extension CGPoint {
    func distance(_ other: CGPoint) -> CGFloat { hypot(x-other.x, y-other.y) }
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
    private var wrist: CGPoint?
    private var side = VNChirality.unknown
    private var lastSeen = -Double.infinity
    private var previousTip: CGPoint?
    private var previousEdge: CGPoint?
    private var filter = AirFilter()
    private var pending = AirState.hovering
    private var since = 0.0
    private var confirmations = 0
    private var sweepVelocity = CGPoint.zero
    private var wasFist = false

    private var candidate: [CGPoint] = []
    private(set) var samples: [CGPoint] = []
    private(set) var begins = false
    private(set) var writing = false
    private(set) var mapped: CGPoint?
    private(set) var transitionTime: Double?
    private(set) var intent = AirState.searching
    private var liftSince: Double?

    private(set) var lastInterruption: String?

    mutating func lose(_ reason: String? = nil) {
        if let reason { lastInterruption = reason }
        state = wrist == nil ? .searching : .trackingLost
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
        previousEdge = nil
        wasFist = false
        sweepVelocity = .zero
        filter = AirFilter()
        confirmations = 0
        pending = .hovering
    }

    mutating func update(_ hands: [AirHand], time: Double, camera: CGSize, mapper: AirMapper, spaceHeld: Bool = false) {
        samples.removeAll(keepingCapacity: true)
        begins = false
        let aspect = camera.width / max(1, camera.height)
        func metric(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * aspect, y: p.y) }
        let dt = time - lastSeen
        let locked = wrist != nil && dt < 0.55
        let candidates = hands.compactMap { candidate -> (AirHand, CGPoint, Double)? in
            guard let w = candidate.joints[.wrist], Double(w.confidence) >= tuning.confidence else { return nil }
            if locked && side != .unknown && candidate.chirality != .unknown && candidate.chirality != side { return nil }
            let distance = metric(w.position).distance(metric(locked ? wrist! : CGPoint(x: 0.5,y: 0.46)))
            guard !locked || distance < 0.16 else { return nil }
            return (candidate, w.position, distance)
        }.sorted { $0.2 < $1.2 }
        guard let (selected, anchor, distance) = candidates.first,
              candidates.count == 1 || candidates[1].2-distance > 0.055 else {
            lose(hands.isEmpty ? "画面中未检出手" : "手腕置信度或身份匹配不足")
            return
        }
        if dt <= 0 {
            lose("样本时间不连续")
            lastSeen = -.infinity
            wrist = nil
            return
        }
        if lastSeen.isFinite && dt > tuning.maxGap { lose("样本间隔超时") }
        func joint(_ j: AirJoint) -> CGPoint? {
            guard let p = selected.joints[j], Double(p.confidence) >= tuning.confidence else { return nil }
            return metric(p.position)
        }
        guard let tip = joint(.indexTip), let rawTip = selected.joints[.indexTip]?.position else { lose("食指尖置信度不足"); return }
        let base = joint(.middleMCP) ?? joint(.indexMCP)
        guard let base else { lose("掌部锚点置信度不足"); return }
        let palm = base.distance(metric(anchor))
        guard palm > 0.035 else { lose("掌长投影过小"); return }
        // Arc-to-chord ratio measures curvature in the camera plane independent of hand rotation.
        func finger(_ m: AirJoint, _ p: AirJoint, _ d: AirJoint, _ t: AirJoint) -> (straight: Double, reach: Double)? {
            guard let m = joint(m), let p = joint(p), let d = joint(d), let t = joint(t) else { return nil }
            let arc = m.distance(p) + p.distance(d) + d.distance(t)
            return (m.distance(t)/max(0.001,arc), m.distance(t)/palm)
        }
        let index = finger(.indexMCP,.indexPIP,.indexDIP,.indexTip)
        let others = [finger(.middleMCP,.middlePIP,.middleDIP,.middleTip),
                      finger(.ringMCP,.ringPIP,.ringDIP,.ringTip),
                      finger(.littleMCP,.littlePIP,.littleDIP,.littleTip)].compactMap { $0 }
        let folded = others.count >= 2 && others.allSatisfy { $0.straight < 0.83 || $0.reach < tuning.foldedReach }
        let extended = index.map {
            $0.straight > tuning.pointingStraightness - (writing ? 0.045 : 0) && $0.reach > (writing ? 0.84 : 0.95)
        } ?? false
        let openPalm = others.count >= 2 && others.allSatisfy { $0.straight >= 0.88 && $0.reach > tuning.foldedReach }
        let thumb = joint(.thumbTip)
        let pointing: Bool
        switch tuning.scheme {
        case .bend:
            guard index != nil else { lose("食指关节置信度不足"); return }
            pointing = extended
        case .openPalm:
            guard index != nil, others.count >= 2 else { lose("判断张掌所需关节不足"); return }
            pointing = !openPalm && (writing || (extended && folded))
        case .pinch:
            guard let thumb else { lose("拇指尖置信度不足"); return }
            pointing = tip.distance(thumb)/palm < tuning.pinchDistance * (writing ? 1.25 : 1)
        case .space:
            pointing = spaceHeld
        }
        if let previousTip, tip.distance(previousTip) > palm * tuning.jump {
            let interruptedStroke = writing && pointing
            lose("指尖移动超过跳跃阈值")
            if interruptedStroke { return }
        }
        hand = selected
        wrist = anchor
        if selected.chirality != .unknown { side = selected.chirality }
        lastSeen = time
        previousTip = tip
        let pinky = joint(.littleMCP)
        let sideWidth = pinky.flatMap { p in joint(.indexMCP).map { $0.distance(p)/palm } }
        let fist = tuning.scheme != .space && folded && (index?.reach ?? .infinity) < tuning.foldedReach
            && (thumb?.distance(base) ?? .infinity) < palm * 1.15 && (sideWidth ?? .infinity) < tuning.edgeWidth
        let edge = metric(anchor).blend(pinky ?? base, 0.72)
        let moving = previousEdge.map { edge.distance($0) / (max(dt,0.005)*palm) } ?? 0
        if fist, wasFist, let previousEdge {
            let interval = max(dt, 0.005)
            let v = CGPoint(x: (edge.x-previousEdge.x)/(interval*palm), y: (edge.y-previousEdge.y)/(interval*palm))
            sweepVelocity = sweepVelocity.blend(v, 1-exp(-interval/0.06))
        } else { sweepVelocity = .zero }
        let threshold = tuning.sweepSpeed * (state == .erasing ? 0.62 : 1)
        let sweeping = fist && moving > threshold && sweepVelocity.distance(.zero) > threshold
        let useEdge = fist && !(tuning.scheme == .pinch && pointing)
        if useEdge != wasFist { filter = AirFilter() }
        wasFist = useEdge
        previousEdge = edge
        let target: AirState = useEdge && sweeping ? .erasing : pointing && !useEdge ? .drawing : .hovering
        let raw = useEdge ? CGPoint(x: edge.x/aspect, y: edge.y) : rawTip
        guard mapper.region.insetBy(dx: -0.04, dy: -0.04).contains(raw) else { lose("控制点超出活动区"); return }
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
