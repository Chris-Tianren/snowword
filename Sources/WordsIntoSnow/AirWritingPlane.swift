import CoreGraphics
import Vision

/// Relative depth from the apparent size of the same bones at a user-chosen plane.
/// Measurements use units of camera image height, independent of the screen mapping.
struct AirWritingPlane {
    enum Pose { case pointing, other }
    enum State { case unset, calibrating, stepBack, tooFar, tooNear, uncertain, contact }
    private(set) var state = State.unset
    private(set) var relativeDistance: Double?
    private var reference: [Double?] = []
    private struct Sample {
        let time: Double
        let spans: [Double?]
        let reach: Double
    }
    private var samples: [Sample] = []
    private var lastTime: Double?
    private var calibratedSide = VNChirality.unknown
    private var mustStepBack = false
    private var referenceReach: Double?

    mutating func begin() {
        self = Self()
        state = .calibrating
    }

    mutating func interrupt() {
        samples.removeAll(keepingCapacity: true)
        relativeDistance = nil
        if !reference.isEmpty { state = mustStepBack ? .stepBack : .uncertain }
    }

    private static let spans: [(AirJoint, AirJoint)] = [
        (.wrist,.middleMCP), (.wrist,.indexMCP), (.indexMCP,.littleMCP),
        (.indexMCP,.ringMCP), (.indexMCP,.indexPIP), (.indexPIP,.indexDIP)
    ]

    private func lengths(_ hand: AirHand, aspect: Double, confidence: Double) -> [Double?] {
        Self.spans.map { a,b in
            length(a, b, hand: hand, aspect: aspect, confidence: confidence)
        }
    }

    private func length(_ a: AirJoint, _ b: AirJoint, hand: AirHand, aspect: Double, confidence: Double) -> Double? {
        guard let p = hand.joints[a], let q = hand.joints[b],
              Double(min(p.confidence,q.confidence)) >= confidence else { return nil }
        let d = hypot((p.position.x-q.position.x)*aspect,p.position.y-q.position.y)
        return d.isFinite && d > 0.015 ? d : nil
    }

    private func median(_ sorted: [Double]) -> Double {
        (sorted[(sorted.count-1)/2] + sorted[sorted.count/2])/2
    }

    private func typicalSpans(_ observations: [Sample]) -> [Double?] {
        Self.spans.indices.map { i in
            let values = observations.compactMap { $0.spans[i] }.sorted()
            return values.count*4 >= observations.count*3 ? median(values) : nil
        }
    }

    /// Only compare like-for-like spans. Require agreement across at least two
    /// measures, including a palm measurement, to avoid treating a folded finger as depth.
    private func estimate(_ current: [Double?], against base: [Double?]) -> Double? {
        let ratios = zip(base,current).map { a,b -> Double? in
            guard let a, let b else { return nil }
            return a/b
        }
        let values = ratios.compactMap { $0 }.sorted()
        guard values.count >= 2 else { return nil }
        let center = median(values)
        let agrees: (Double) -> Bool = { abs($0/center-1) <= 0.10 }
        let matching = values.filter(agrees)
        guard matching.count >= max(2, (values.count*2+2)/3),
              ratios.prefix(4).compactMap({ $0 }).contains(where: agrees) else { return nil }
        return median(matching)
    }

    mutating func evaluate(_ hand: AirHand, pose: Pose, camera: CGSize, time: Double, tuning: AirTuning) -> Bool {
        guard state != .unset else { return false }
        guard camera.height > 0, camera.width > 0, time.isFinite else { interrupt(); return false }
        if let lastTime, time <= lastTime || time-lastTime > tuning.maxGap { interrupt() }
        lastTime = time
        let aspect = camera.width/camera.height
        let lengths = lengths(hand, aspect: aspect, confidence: tuning.confidence)
        let reach = length(.indexMCP, .indexTip, hand: hand, aspect: aspect, confidence: tuning.confidence)
        if state == .calibrating {
            guard pose == .pointing, let reach, lengths.prefix(4).contains(where: { $0 != nil }),
                  lengths.compactMap({ $0 }).count >= 3 else { interrupt(); return false }
            samples.removeAll { time-$0.time > 0.75 }
            if samples.isEmpty || calibratedSide == .unknown { calibratedSide = hand.chirality }
            if calibratedSide != .unknown && hand.chirality != .unknown && hand.chirality != calibratedSide {
                interrupt()
                return false
            }
            samples.append(Sample(time: time, spans: lengths, reach: reach))
            guard let first = samples.first, time-first.time >= 0.55, samples.count >= 6 else { return false }
            // One jittery frame should neither define the surface nor restart the hold.
            let typical = typicalSpans(samples)
            let stable = samples.filter { sample in
                estimate(sample.spans, against: typical).map { abs($0-1) <= 0.035 } ?? false
            }
            guard stable.count >= 6, stable.count*5 >= samples.count*4,
                  let start = stable.first, stable.last?.time == time,
                  time-start.time >= 0.55 else { return false }
            reference = typicalSpans(stable)
            referenceReach = median(stable.map(\.reach).sorted())
            mustStepBack = true
            interrupt()
            return false
        }
        guard (hand.chirality == .unknown || calibratedSide == .unknown || calibratedSide == hand.chirality),
              let depth = estimate(lengths, against: reference) else {
            interrupt()
            return false
        }
        relativeDistance = depth
        let width = tuning.planeTolerance / 100
        if mustStepBack {
            if depth > 1+width+0.02 { mustStepBack = false; state = .tooFar }
            else { state = .stepBack }
            return false
        }
        let boundary = width + (state == .contact ? 0.02 : 0)
        if depth > 1+boundary { state = .tooFar }
        else if depth < 1-boundary { state = .tooNear }
        else if pose == .pointing, tuning.scheme == .bend || tuning.scheme == .openPalm,
                let referenceReach, let reach, abs(depth*reach/referenceReach-1) > 0.15 {
            // A foreshortened index can still look straight in 2D. A stationary palm
            // alone cannot establish contact when the pointing direction has changed.
            state = .uncertain
        } else { state = .contact }
        return state == .contact
    }
}
