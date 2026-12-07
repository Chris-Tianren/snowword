import AppKit

final class Snowplow {
    private enum Phase { case arrival, bounce, sweep, turn, returnHome, fadeOut }

    private static let diameter: CGFloat = 46
    private let display: CGRect
    private weak var scene: SnowScene?
    private weak var input: InputPanel?
    private var temporaryPanel: NSPanel?
    private var home: CGPoint?
    private var timer: Timer?
    private var phase = Phase.arrival
    private var phaseStart: TimeInterval = 0
    private var duration: TimeInterval = 0
    private var origin = CGPoint.zero
    private var position = CGPoint.zero
    private var trackX: CGFloat = 0
    private var targetX: CGFloat = 0
    private var passes = 0
    private let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    var onFinish: (() -> Void)?

    init(display: CGRect, scene: SnowScene, input: InputPanel) {
        self.display = display
        self.scene = scene
        self.input = input
    }

    func start() {
        guard let scene else { stop(); return }
        scene.prepareSnowplow()
        let span = scene.snowplowSpan
        trackX = (span.lowerBound + span.upperBound) / 2
        if let frame = input?.beginSnowplow() {
            let saved = CGPoint(x: frame.midX - display.minX, y: frame.midY - display.minY)
            home = saved
            position = saved
        } else {
            let panel = makeTemporaryButton()
            temporaryPanel = panel
            panel.alphaValue = 0
            let floor = restingCenter(at: trackX)
            position = CGPoint(x: trackX, y: floor.y + display.height * 0.18)
            move(to: position)
            panel.orderFrontRegardless()
        }
        begin(.arrival, lasting: home == nil ? 0.56 : travelTime(to: restingCenter(at: trackX)),
              at: ProcessInfo.processInfo.systemUptime)
        let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.advance(at: ProcessInfo.processInfo.systemUptime)
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop(cancelled: Bool = true) {
        timer?.invalidate()
        timer = nil
        temporaryPanel?.orderOut(nil)
        temporaryPanel = nil
        if home != nil { input?.endSnowplow() }
        home = nil
        scene?.finishSnowplow(returnSnowAt: cancelled ? trackX : nil)
        let finish = onFinish
        onFinish = nil
        finish?()
    }

    private func advance(at now: TimeInterval) {
        guard let scene else { stop(); return }
        let t = CGFloat(max(0, min(1, (now - phaseStart) / duration)))
        switch phase {
        case .arrival:
            let target = restingCenter(at: trackX)
            if home != nil, !reducedMotion {
                let lift = min(100, 42 + abs(target.x - origin.x) * 0.10)
                let higherEnd = max(origin.y, target.y)
                let headroom = max(0, display.height - Self.diameter / 2 - 10 - higherEnd)
                let bow: CGFloat = abs(target.x - origin.x) < 12 ? -20 : 0
                move(alongFloor: Self.jumpPoint(from: origin, to: target, apex: higherEnd + min(lift, headroom),
                                                progress: t, bow: bow))
            } else {
                let progress = home == nil ? t * t : Self.smooth(t)
                move(alongFloor: interpolate(from: origin, to: target, progress: progress))
            }
            temporaryPanel?.alphaValue = Self.smooth(min(1, t * 1.4))
            if t == 1 {
                if reducedMotion { beginPass(at: now) }
                else { begin(.bounce, lasting: 0.25, at: now) }
            }
        case .bounce:
            let floor = restingCenter(at: trackX)
            move(to: CGPoint(x: floor.x, y: floor.y + 36 * t * (1 - t)))
            if t == 1 { beginPass(at: now) }
        case .sweep:
            let next = origin.x + (targetX - origin.x) * Self.sweepProgress(t, regrouping: passes == 1)
            move(to: restingCenter(at: next))
            scene.moveSnowplow(from: trackX, to: next)
            trackX = next
            if t == 1 {
                passes += 1
                if passes < 2 || (passes == 2 && scene.needsSnowplowPass) {
                    if reducedMotion { beginPass(at: now) }
                    else { begin(.turn, lasting: turnPause + 0.38, at: now) }
                } else if let home {
                    begin(.returnHome, lasting: travelTime(to: home), at: now)
                } else {
                    begin(.fadeOut, lasting: 0.24, at: now)
                }
            }
        case .turn:
            let progress = max(0, (t * duration - turnPause) / (duration - turnPause))
            let direction: CGFloat = passes.isMultiple(of: 2) ? -1 : 1
            let landing = restingCenter(at: origin.x + direction * 17)
            let apex = max(origin.y, landing.y) + 19
            move(alongFloor: Self.jumpPoint(from: origin, to: landing, apex: apex, progress: progress))
            if t == 1 {
                trackX = landing.x
                beginPass(at: now)
            }
        case .returnHome:
            guard let home else { stop(cancelled: false); return }
            var point = interpolate(from: origin, to: home, progress: Self.smooth(t))
            if !reducedMotion { point.y += 28 * sin(.pi * t) }
            move(alongFloor: point)
            if t == 1 { stop(cancelled: false) }
        case .fadeOut:
            temporaryPanel?.alphaValue = 1 - Self.smooth(t)
            if t == 1 { stop(cancelled: false) }
        }
    }

    private var turnPause: TimeInterval { passes == 1 ? 0.09 : 0.19 }

    private func beginPass(at now: TimeInterval) {
        let span = scene?.snowplowSpan ?? 0...display.width
        targetX = passes.isMultiple(of: 2) ? span.lowerBound : span.upperBound
        let pace: CGFloat
        switch passes {
        case 0: pace = 0.245
        case 1: pace = 0.198
        default: pace = 0.28
        }
        let speed = max(120, min(510, display.width * pace))
        begin(.sweep, lasting: max(0.62, abs(targetX - trackX) / speed), at: now)
        // The sweep track reaches the edge even if the visual button stops short of it.
        origin.x = trackX
    }

    private func begin(_ phase: Phase, lasting seconds: TimeInterval, at time: TimeInterval) {
        self.phase = phase
        phaseStart = time
        duration = seconds
        origin = position
    }

    static func sweepProgress(_ time: CGFloat, regrouping: Bool = false) -> CGFloat {
        // On the longer pass the button gathers speed, lets up, then pushes through to the edge.
        let cycle = 2 * CGFloat.pi
        let t = regrouping ? time + 0.57 * sin(cycle * time) / cycle : time
        let ramp: CGFloat = 0.22
        if t < ramp { return t * t / (2 * ramp * (1 - ramp)) }
        if t > 1 - ramp {
            let remaining = 1 - t
            return 1 - remaining * remaining / (2 * ramp * (1 - ramp))
        }
        return (t - ramp / 2) / (1 - ramp)
    }

    static func jumpPoint(from start: CGPoint, to end: CGPoint, apex: CGFloat,
                          progress t: CGFloat, bow: CGFloat = 0) -> CGPoint {
        let rise = max(0, apex - start.y)
        let fall = max(0, apex - end.y)
        let peak = max(0.28, min(0.62, sqrt(rise) / max(1, sqrt(rise) + sqrt(fall))))
        let y: CGFloat
        if t < peak {
            let remaining = 1 - t / peak
            y = apex - rise * remaining * remaining
        } else {
            let descent = (t - peak) / (1 - peak)
            y = apex - fall * descent * descent
        }
        let x = start.x + (end.x - start.x) * smooth(t) + bow * 4 * t * (1 - t)
        return CGPoint(x: x, y: y)
    }

    private static func smooth(_ t: CGFloat) -> CGFloat { t * t * (3 - 2 * t) }

    private func travelTime(to target: CGPoint) -> TimeInterval {
        let distance = hypot(target.x - position.x, target.y - position.y)
        return max(0.55, min(1.28, 0.50 + distance / 1250))
    }

    private func interpolate(from start: CGPoint, to end: CGPoint, progress: CGFloat) -> CGPoint {
        CGPoint(x: start.x + (end.x - start.x) * progress,
                y: start.y + (end.y - start.y) * progress)
    }

    private func restingCenter(at x: CGFloat) -> CGPoint {
        let radius = Self.diameter / 2
        let center = max(radius, min(display.width - radius, x))
        let floor = scene?.floorHeight(at: center) ?? 0
        return CGPoint(x: center, y: floor + radius + 2)
    }

    private func move(to center: CGPoint) {
        position = center
        if let temporaryPanel {
            let radius = Self.diameter / 2
            let frame = CGRect(x: center.x - radius, y: center.y - radius,
                               width: Self.diameter, height: Self.diameter)
            temporaryPanel.setFrameOrigin(CGPoint(x: display.minX + frame.minX, y: display.minY + frame.minY))
            scene?.positionTemporarySnowplow(frame)
        } else {
            input?.moveSnowplow(to: CGPoint(x: display.minX + center.x, y: display.minY + center.y))
        }
    }

    private func move(alongFloor point: CGPoint) {
        move(to: CGPoint(x: point.x, y: max(point.y, restingCenter(at: point.x).y)))
    }

    private func makeTemporaryButton() -> NSPanel {
        let bounds = CGRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter)
        let panel = NSPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let glass = FrostedCapsule()
        panel.contentView = glass
        glass.setClear(true)
        let icon = NSImageView(image: NSImage(systemSymbolName: "snowflake",
                                              accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .labelColor
        icon.symbolConfiguration = .init(pointSize: 19, weight: .medium)
        icon.frame = bounds
        glass.addSubview(icon)
        return panel
    }
}
