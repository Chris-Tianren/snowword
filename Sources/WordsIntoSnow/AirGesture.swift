import CoreGraphics
import Vision

struct AirTuning {
    var confidence: Float = 0.42
    var activeWidth = 0.60
    var activeHeight = 0.55
    var minCutoff = 1.7
    var beta = 8.0
    var confirmTime = 0.065
    var maxGap = 0.20
    var pointingStraightness = 0.90
    var foldedReach = 0.82
    var edgeWidth = 0.84
    var sweepSpeed = 0.95  // palm lengths per second
}

struct AirMapper {
    let region: CGRect // Vision coordinates, before mirroring
    init(camera: CGSize, canvas: CGSize, tuning: AirTuning) {
        let aspect = canvas.width / max(1, canvas.height) * camera.height / max(1, camera.width)
        let w = min(tuning.activeWidth, tuning.activeHeight * aspect)
        let h = w / max(0.001, aspect)
        region = CGRect(x: (1-w)/2, y: 0.46-h/2, width: w, height: h)
    }

    func map(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(1, max(0, (region.maxX-p.x)/region.width)),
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
        velocity = velocity.blend(delta, alpha(1))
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

    mutating func lose() {
        state = wrist == nil ? .searching : .trackingLost
        hand = nil
        position = nil
        previousTip = nil
        previousEdge = nil
        wasFist = false
        sweepVelocity = .zero
        filter = AirFilter()
        confirmations = 0
        pending = .hovering
    }

    mutating func update(_ hands: [AirHand], time: Double, camera: CGSize, mapper: AirMapper) {
        let aspect = camera.width / max(1, camera.height)
        func metric(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * aspect, y: p.y) }
        let dt = time - lastSeen
        let locked = wrist != nil && dt < 0.55
        let candidates = hands.compactMap { candidate -> (AirHand, CGPoint, Double)? in
            guard let w = candidate.joints[.wrist], w.confidence >= tuning.confidence else { return nil }
            if locked && side != .unknown && candidate.chirality != .unknown && candidate.chirality != side { return nil }
            let distance = metric(w.position).distance(metric(locked ? wrist! : CGPoint(x: 0.5,y: 0.46)))
            guard !locked || distance < 0.16 else { return nil }
            return (candidate, w.position, distance)
        }.sorted { $0.2 < $1.2 }
        guard let (selected, anchor, distance) = candidates.first,
              candidates.count == 1 || candidates[1].2-distance > 0.055 else { lose(); return }
        if dt > tuning.maxGap || dt <= 0 { lose() }
        func joint(_ j: AirJoint) -> CGPoint? {
            guard let p = selected.joints[j], p.confidence >= tuning.confidence else { return nil }
            return metric(p.position)
        }
        guard let base = joint(.middleMCP), let indexBase = joint(.indexMCP), let pinky = joint(.littleMCP),
              let tip = joint(.indexTip), let rawTip = selected.joints[.indexTip]?.position else { lose(); return }
        let palm = base.distance(metric(anchor))
        guard palm > 0.035 else { lose(); return }
        // Arc-to-chord ratio measures curvature in the camera plane independent of hand rotation.
        func finger(_ m: AirJoint, _ p: AirJoint, _ d: AirJoint, _ t: AirJoint) -> (straight: Double, reach: Double)? {
            guard let m = joint(m), let p = joint(p), let d = joint(d), let t = joint(t) else { return nil }
            let arc = m.distance(p) + p.distance(d) + d.distance(t)
            return (m.distance(t)/max(0.001,arc), m.distance(t)/palm)
        }
        guard let index = finger(.indexMCP,.indexPIP,.indexDIP,.indexTip) else { lose(); return }
        let others = [finger(.middleMCP,.middlePIP,.middleDIP,.middleTip),
                      finger(.ringMCP,.ringPIP,.ringDIP,.ringTip),
                      finger(.littleMCP,.littlePIP,.littleDIP,.littleTip)].compactMap { $0 }
        guard others.count >= 2 else { lose(); return }
        let folded = others.allSatisfy { $0.straight < 0.83 || $0.reach < tuning.foldedReach }
        let pointing = others.count == 3 && folded
            && index.straight > tuning.pointingStraightness - (state == .drawing ? 0.045 : 0)
            && index.reach > (state == .drawing ? 0.84 : 0.95)
        // Folding the finger can move its tip a full palm length while the wrist stays still.
        if let previousTip, tip.distance(previousTip) > max(0.10, palm * 1.25) {
            let interruptedStroke = state == .drawing && pointing
            lose()
            if interruptedStroke { return }
        }
        hand = selected
        wrist = anchor
        side = selected.chirality
        lastSeen = time
        previousTip = tip
        let thumbTucked = joint(.thumbTip).map { $0.distance(base) < palm * 1.15 } ?? false
        let fist = folded && index.reach < tuning.foldedReach && thumbTucked
            && indexBase.distance(pinky) < palm * tuning.edgeWidth
        let edge = metric(anchor).blend(pinky, 0.72)
        let moving = previousEdge.map { edge.distance($0) / (max(dt,0.005)*palm) } ?? 0
        if fist, wasFist, let previousEdge {
            let interval = max(dt, 0.005)
            let v = CGPoint(x: (edge.x-previousEdge.x)/(interval*palm), y: (edge.y-previousEdge.y)/(interval*palm))
            sweepVelocity = sweepVelocity.blend(v, 1-exp(-interval/0.06))
        } else { sweepVelocity = .zero }
        let threshold = tuning.sweepSpeed * (state == .erasing ? 0.62 : 1)
        let sweeping = fist && moving > threshold && sweepVelocity.distance(.zero) > threshold
        if fist != wasFist { filter = AirFilter() }
        wasFist = fist
        previousEdge = edge
        let target: AirState = pointing ? .drawing : sweeping ? .erasing : .hovering
        let raw = fist ? CGPoint(x: edge.x/aspect, y: edge.y) : rawTip
        guard mapper.region.insetBy(dx: -0.04, dy: -0.04).contains(raw) else { lose(); return }
        position = filter.sample(mapper.map(raw), dt: max(0.005,min(dt,0.1)), tuning: tuning)
        if pending != target || confirmations == 0 {
            pending = target
            since = time
            confirmations = 1
        } else { confirmations += 1 }
        state = confirmations >= 2 && time-since >= tuning.confirmTime ? target : .hovering
    }
}
