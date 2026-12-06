import AppKit
import MetalKit

final class SnowfieldCanvas: MTKView, MTKViewDelegate {
    var mouseDrawing = true {
        didSet {
            guard oldValue != mouseDrawing else { return }
            brush.receive(.ended(nil))
            window?.invalidateCursorRects(for: self)
        }
    }
    private(set) var lastSubmitTime: Double?
    private(set) var sampleToSubmitMS: Double?
    var pendingCaptureTime: Double?
    func configureStroke(_ tuning: AirTuning) {
        brush.spacing = tuning.spacing
        brush.interpolate = tuning.interpolate
        brush.minMove = tuning.minMove
    }
    private(set) var renderedFrames = 0
    private let material: SnowfieldMaterial
    private let relief: MTLTexture
    private(set) var brush: SnowfieldBrush
    private var frameInFlight = false
    private var redrawPending = false
    var acceptsStrokes = false {
        didSet {
            if !acceptsStrokes { brush.receive(.ended(nil)) }
        }
    }

    private static let fingertip = NSCursor(image: NSImage(size: CGSize(width: 20, height: 20), flipped: false) { _ in
        let ring = NSBezierPath(ovalIn: CGRect(x: 6, y: 6, width: 8, height: 8))
        ring.lineWidth = 2.2
        NSColor.white.withAlphaComponent(0.70).setStroke()
        ring.stroke()
        ring.lineWidth = 0.85
        NSColor(srgbRed: 0.25, green: 0.42, blue: 0.58, alpha: 0.37).setStroke()
        ring.stroke()
        return true
    }, hotSpot: CGPoint(x: 10, y: 10))

    init(frame: CGRect, material: SnowfieldMaterial) throws {
        self.material = material
        let brush = SnowfieldBrush(extent: frame.size)
        self.brush = brush
        let texture = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float,
            width: brush.width, height: brush.height, mipmapped: false)
        texture.usage = .shaderRead
        guard let relief = material.device.makeTexture(descriptor: texture) else {
            throw SnowfieldMaterial.SetupError.unavailable
        }
        self.relief = relief
        super.init(frame: frame, device: material.device)
        colorPixelFormat = SnowfieldMaterial.pixelFormat
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        isPaused = true
        enableSetNeedsDisplay = true
        delegate = self
        setAccessibilityLabel("Snowfield")
    }

    required init(coder: NSCoder) { fatalError("Use init(frame:material:)") }

    override var isFlipped: Bool { true }

    override func resetCursorRects() {
        if mouseDrawing { addCursorRect(bounds, cursor: Self.fingertip) }
    }

    override func mouseDown(with event: NSEvent) {
        if mouseDrawing { receive(.began(position(for: event))) }
    }
    override func mouseDragged(with event: NSEvent) {
        if mouseDrawing { receive(.moved(position(for: event))) }
    }
    override func mouseUp(with event: NSEvent) {
        if mouseDrawing { receive(.ended(position(for: event))) }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func position(for event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x / bounds.width, y: point.y / bounds.height)
    }

    func receive(_ sample: SnowfieldStrokeSample, captured: Double? = nil) {
        guard acceptsStrokes, brush.receive(sample) else { return }
        pendingCaptureTime = captured
        needsDisplay = true
    }

    func erase(from start: CGPoint, to end: CGPoint, footprint: SnowfieldPalmFootprint, captured: Double? = nil) {
        guard acceptsStrokes, brush.erase(from: start, to: end, footprint: footprint) else { return }
        pendingCaptureTime = captured
        needsDisplay = true
    }

    func smoothSnow() {
        guard acceptsStrokes else { return }
        pendingCaptureTime = nil
        brush.clear()
        needsDisplay = true
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        needsDisplay = true
    }

    func draw(in view: MTKView) {
        guard !frameInFlight else { redrawPending = true; return }
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let buffer = material.queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }

        // Upload only the affected region, after the preceding GPU read has completed.
        let dirty = brush.takeDirtyRegion()
        if !dirty.isNull {
            let x = Int(dirty.minX)
            let y = Int(dirty.minY)
            brush.heights.withUnsafeBufferPointer { heights in
                relief.replace(region: MTLRegionMake2D(x, y, Int(dirty.width), Int(dirty.height)),
                               mipmapLevel: 0, withBytes: heights.baseAddress! + y * brush.width + x,
                               bytesPerRow: brush.width * MemoryLayout<Float16>.stride)
            }
        }
        material.encode(in: encoder, relief: relief, extent: brush.extent)
        encoder.endEncoding()
        frameInFlight = true
        buffer.addCompletedHandler { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.frameInFlight = false
                if self.redrawPending, self.delegate != nil {
                    self.redrawPending = false
                    self.needsDisplay = true
                }
            }
        }
        buffer.present(drawable)
        buffer.commit()
        let submitted = ProcessInfo.processInfo.systemUptime
        lastSubmitTime = submitted
        sampleToSubmitMS = pendingCaptureTime.map { (submitted-$0)*1000 }
        pendingCaptureTime = nil
        renderedFrames &+= 1
    }

    func tearDown() {
        acceptsStrokes = false
        delegate = nil
        releaseDrawables()
    }
}
