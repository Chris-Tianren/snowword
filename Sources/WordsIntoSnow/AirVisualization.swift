import AppKit

struct AirLayers {
    var camera = true
    var opacity = 0.18
    var aligned = false
    var skeleton = true, raw = true, filtered = true
    var rawTrace = false, filteredTrace = false, state = true, region = true
}

/// Snow, the camera layer and the guides have equal bounds, measured in window points.
struct AirProjection {
    let image: CGRect
    let mirror: Bool
    init(camera: CGSize, canvas: CGSize, mapper: AirMapper, aligned: Bool) {
        mirror = mapper.mirrored
        if mapper.fullFrame || aligned {
            let region = mapper.region
            let scale = max(canvas.width / (camera.width * region.width),
                            canvas.height / (camera.height * region.height))
            let width = camera.width * scale, height = camera.height * scale
            let centerX = mirror ? 1 - region.midX : region.midX
            image = CGRect(x: canvas.width/2 - centerX * width, y: canvas.height/2 - region.midY * height,
                           width: width, height: height)
        } else {
            let scale = min(canvas.width/camera.width, canvas.height/camera.height)
            let w = camera.width*scale, h = camera.height*scale
            image = CGRect(x: (canvas.width-w)/2, y: (canvas.height-h)/2, width: w, height: h)
        }
    }
    func cameraPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: image.minX + (mirror ? 1-p.x : p.x)*image.width, y: image.minY+p.y*image.height)
    }
}

final class AirCameraBackdrop: NSView {
    private let video = CALayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(video)
        autoresizingMask = [.width,.height]
    }
    required init?(coder: NSCoder) { nil }
    func display(_ image: CGImage?, projection: AirProjection) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video.bounds = CGRect(origin: .zero, size: projection.image.size)
        video.position = CGPoint(x: projection.image.midX, y: projection.image.midY)
        video.setAffineTransform(CGAffineTransform(scaleX: projection.mirror ? -1 : 1, y: 1))
        video.contents = image
        CATransaction.commit()
    }
    func clear() { video.contents = nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

#if DEBUG
final class AirGuides: NSView {
    var options = AirLayers()
    private var hand: AirHand?
    private var projection: AirProjection?
    private var area = CGRect.zero
    private var raw: CGPoint?, filtered: CGPoint?
    private var palm: SnowfieldPalmFootprint?
    private var history: [(CGPoint, CGPoint)] = []
    private var status = ""
    private var previousState: AirState?
    private static let chains: [[AirJoint]] = [
        [.wrist,.thumbCMC,.thumbMP,.thumbIP,.thumbTip], [.wrist,.indexMCP,.indexPIP,.indexDIP,.indexTip],
        [.wrist,.middleMCP,.middlePIP,.middleDIP,.middleTip], [.wrist,.ringMCP,.ringPIP,.ringDIP,.ringTip],
        [.wrist,.littleMCP,.littlePIP,.littleDIP,.littleTip]
    ]
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func reset() {
        history.removeAll(keepingCapacity: true)
        hand = nil
        raw = nil
        filtered = nil
        palm = nil
        status = ""
        needsDisplay = true
    }
    func update(frame: AirFrame, gesture: AirGesture, mapper: AirMapper, projection: AirProjection) {
        self.projection = projection
        area = mapper.region
        hand = gesture.hand ?? frame.hands.first
        raw = gesture.mapped
        filtered = gesture.position
        palm = gesture.state == .erasing ? gesture.eraserFootprint : nil
        status = gesture.writing ? "↓ Drawing" : "↑ " + gesture.intent.rawValue
        if previousState != gesture.state || gesture.begins || gesture.position == nil { history.removeAll(keepingCapacity: true) }
        previousState = gesture.state
        if let raw, let filtered, options.rawTrace || options.filteredTrace {
            history.append((raw, filtered))
            if history.count > 90 { history.removeFirst() }
        }
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let projection else { return }
        func canvas(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x*bounds.width, y: (1-p.y)*bounds.height) }
        func line(_ points: [CGPoint], _ color: NSColor) {
            guard let first = points.first else { return }
            color.setStroke()
            let path = NSBezierPath()
            path.move(to: first)
            for point in points.dropFirst() { path.line(to: point) }
            path.lineWidth = 2
            path.stroke()
        }
        func dot(_ p: CGPoint, _ color: NSColor, _ radius: CGFloat) {
            color.setStroke()
            let path = NSBezierPath(ovalIn: CGRect(x: p.x-radius,y: p.y-radius,width: 2*radius,height: 2*radius))
            path.lineWidth = 2
            path.stroke()
        }
        if options.region {
            let p = projection.cameraPoint(CGPoint(x: area.minX,y: area.minY))
            let q = projection.cameraPoint(CGPoint(x: area.maxX,y: area.maxY))
            NSColor.systemIndigo.setStroke()
            NSBezierPath(rect: CGRect(x: min(p.x,q.x), y: p.y, width: abs(q.x-p.x), height: q.y-p.y).insetBy(dx: 1, dy: 1)).stroke()
        }
        if options.skeleton {
            for chain in Self.chains {
                var previous: CGPoint?
                for key in chain {
                    guard let node = hand?.joints[key], node.confidence > 0 else { previous = nil; continue }
                    let point = projection.cameraPoint(node.position)
                    let color = NSColor.systemBlue.withAlphaComponent(CGFloat(node.confidence))
                    if let previous { line([previous,point], color) }
                    dot(point,color,2)
                    previous = point
                }
            }
        }
        if options.rawTrace { line(history.map { canvas($0.0) }, .systemOrange) }
        if options.filteredTrace { line(history.map { canvas($0.1) }, .systemTeal) }
        if options.raw, let raw {
            dot(canvas(raw), .systemOrange, 8)
            if let tip = hand?.joints[.indexTip] { dot(projection.cameraPoint(tip.position), .systemOrange, 3) }
        }
        if options.filtered, let filtered {
            let center = canvas(filtered)
            dot(center, .systemTeal, 5)
            for patch in palm?.patches ?? [] {
                let outline = NSBezierPath(ovalIn: CGRect(x: -1,y: -1,width: 2,height: 2))
                outline.transform(using: AffineTransform(m11: patch.across.x*bounds.width,m12: -patch.across.y*bounds.height,
                                                         m21: patch.along.x*bounds.width,m22: -patch.along.y*bounds.height,
                                                         tX: center.x + patch.offset.x*bounds.width,
                                                         tY: center.y - patch.offset.y*bounds.height))
                NSColor.systemTeal.withAlphaComponent(0.65).setStroke()
                outline.lineWidth = 1.5
                outline.stroke()
            }
        }
        if options.state {
            (status as NSString).draw(at: CGPoint(x: 22,y: 18),
                withAttributes: [.foregroundColor: NSColor.labelColor,.font: NSFont.monospacedSystemFont(ofSize: 14,weight: .medium)])
        }
    }
}
#endif
