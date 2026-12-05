#if DEBUG
import AppKit

final class AirDebugView: NSView {
    private var preview: CGImage?
    private var hand: AirHand?
    private var area = CGRect.zero
    private var cameraAspect = 4.0/3
    private var intervalStart = ProcessInfo.processInfo.systemUptime
    private var observations = 0
    private var firstRender: Int?
    private var rates = "—"
    private var details = ""
    private static let chains: [[AirJoint]] = [
        [.wrist,.thumbCMC,.thumbMP,.thumbIP,.thumbTip],
        [.wrist,.indexMCP,.indexPIP,.indexDIP,.indexTip],
        [.wrist,.middleMCP,.middlePIP,.middleDIP,.middleTip],
        [.wrist,.ringMCP,.ringPIP,.ringDIP,.ringTip],
        [.wrist,.littleMCP,.littlePIP,.littleDIP,.littleTip]
    ]

    private var changed: ((Double, Double) -> Void)?
    private let cutoff = NSSlider()
    private let confidence = NSSlider()
    func configure(tuning: AirTuning, changed: @escaping (Double, Double) -> Void) {
        self.changed = changed
        for (slider, name, row) in [(cutoff,"Min cutoff",1),(confidence,"Confidence",0)] {
            let label = NSTextField(labelWithString: name)
            label.textColor = .white
            label.frame = CGRect(x: 12,y: 5+row*23,width: 95,height: 20)
            slider.frame = CGRect(x: 110,y: 5+row*23,width: 208,height: 22)
            slider.target = self
            slider.action = #selector(adjust)
            slider.setAccessibilityLabel(name)
            addSubview(label)
            addSubview(slider)
        }
        cutoff.minValue = 0.6
        cutoff.maxValue = 4
        cutoff.doubleValue = tuning.minCutoff
        confidence.minValue = 0.25
        confidence.maxValue = 0.85
        confidence.doubleValue = Double(tuning.confidence)
    }

    @objc private func adjust() { changed?(cutoff.doubleValue, confidence.doubleValue) }

    func update(_ frame: AirFrame, gesture: AirGesture, mapper: AirMapper, rendered: Int) {
        observations += 1
        if firstRender == nil { firstRender = rendered }
        let dt = frame.time - intervalStart
        if dt >= 1 {
            rates = String(format: "%.0f / %.0f",Double(observations)/dt,Double(rendered-(firstRender ?? rendered))/dt)
            observations = 0
            firstRender = rendered
            intervalStart = frame.time
        }
        guard let image = frame.preview else { return }
        preview = image
        hand = gesture.hand ?? frame.hands.first
        cameraAspect = frame.size.width/frame.size.height
        area = mapper.region
        func coords(_ p: CGPoint?) -> String {
            p.map { String(format: "%.2f, %.2f",$0.x,$0.y) } ?? "—"
        }
        let tuning = gesture.tuning
        let tip = hand?.joints[.indexTip]
        details = """
        \(gesture.state.rawValue)   Vision / render FPS   \(rates)
        Index confidence  \(String(format: "%.2f",tip?.confidence ?? 0))
        Raw (Vision)      \(coords(tip?.position))
        Filtered (canvas) \(coords(gesture.position))
        Cutoff \(tuning.minCutoff) Hz   β \(tuning.beta)   conf ≥ \(tuning.confidence)
        Extend \(tuning.pointingStraightness)   fold \(tuning.foldedReach)   side \(tuning.edgeWidth)
        Hold \(Int(tuning.confirmTime*1000)) ms   sweep \(tuning.sweepSpeed) palm/s
        """
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.08,alpha: 0.91).setFill()
        NSBezierPath(roundedRect: bounds,xRadius: 14,yRadius: 14).fill()
        let w = min(bounds.width-20, 225*cameraAspect)
        let rect = CGRect(x: (bounds.width-w)/2,y: bounds.maxY-10-w/cameraAspect,width: w,height: w/cameraAspect)
        if let preview, let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            ctx.translateBy(x: rect.maxX,y: rect.minY)
            ctx.scaleBy(x: -1,y: 1)
            ctx.draw(preview,in: CGRect(origin: .zero,size: rect.size))
            ctx.restoreGState()
        }
        func project(_ p: CGPoint) -> CGPoint {
            CGPoint(x: rect.maxX-p.x*rect.width,y: rect.minY+p.y*rect.height)
        }
        NSColor.systemYellow.setStroke()
        NSBezierPath(rect: CGRect(origin: project(CGPoint(x: area.maxX,y: area.minY)),
                                  size: CGSize(width: area.width*w,height: area.height*rect.height))).stroke()
        for chain in Self.chains {
            var previous: CGPoint?
            for joint in chain {
                guard let node = hand?.joints[joint], node.confidence > 0 else { previous = nil; continue }
                let p = project(node.position)
                let color = NSColor.systemTeal.withAlphaComponent(CGFloat(node.confidence))
                color.setStroke()
                if let previous { NSBezierPath.strokeLine(from: previous,to: p) }
                color.setFill()
                NSBezierPath(ovalIn: CGRect(x: p.x-2,y: p.y-2,width: 4,height: 4)).fill()
                previous = p
            }
        }
        (details as NSString).draw(in: CGRect(x: 12,y: 52,width: bounds.width-24,height: 126),
                                   withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 11,weight: .regular),
                                                    .foregroundColor: NSColor.white])
    }
}
#endif
