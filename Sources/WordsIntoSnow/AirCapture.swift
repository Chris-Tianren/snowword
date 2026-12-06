import AppKit
import AVFoundation
import CoreImage
import Vision

struct AirFrame {
    let hands: [AirHand]
    let size: CGSize
    let time: Double
    let preview: CGImage?
    var samplePTS: Double?
    var captureHostTime: Double?
    var analysisFinished: Double?
    var metrics = AirCaptureMetrics()
}

struct AirCaptureMetrics {
    var cameraFPS: Double?
    var visionFPS: Double?
    var inferenceMS: Double?
    var previewMS: Double?
    var systemDrops = 0
    var replaced = 0
    var pending = 0
}

struct AirRate {
    private var start: Double?
    private var count = 0
    private(set) var fps: Double?
    mutating func tick(_ time: Double) {
        guard let start else { self.start = time; return }
        count += 1
        if time-start >= 1 {
            fps = Double(count)/(time-start)
            self.start = time
            count = 0
        }
    }
}

protocol AirVideoSource: AnyObject {
    func start()
    func stop()
    func showPreview(_ enabled: Bool)
}

struct AirCameraAccess {
    var status = { AVCaptureDevice.authorizationStatus(for: .video) }
    var request: (@escaping (Bool) -> Void) -> Void = { reply in
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else {
            reply(false)
            return
        }
        AVCaptureDevice.requestAccess(for: .video, completionHandler: reply)
    }
    var create: (@escaping (AirFrame) -> Void, @escaping () -> Void) -> AirVideoSource = AirCapture.init
    var canStart: (NSWindow?) -> Bool = {
        NSApp.isActive && $0?.isVisible == true && $0?.occlusionState.contains(.visible) == true
    }
}

final class AirCapture: NSObject, AirVideoSource, AVCaptureVideoDataOutputSampleBufferDelegate {
    private static let sessionQueue = DispatchQueue(label: "SnowWord.camera.session")
    private let visionQueue = DispatchQueue(label: "SnowWord.camera.vision", qos: .userInitiated)
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let request = VNDetectHumanHandPoseRequest()
    private let captureQueue = DispatchQueue(label: "SnowWord.camera.frames", qos: .userInitiated)
    // Owned by captureQueue. At most one frame in Vision/main delivery and one replaceable frame.
    private var busy = false
    private var latest: CMSampleBuffer?
    private var cameraRate = AirRate()
    private var visionRate = AirRate()
    private var metrics = AirCaptureMetrics()
    private let lock = NSLock()
    private var cancelled = false
    private var observers: [NSObjectProtocol] = []
    private var previewEnabled = true
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    func showPreview(_ enabled: Bool) { visionQueue.async { self.previewEnabled = enabled } }
    let frame: (AirFrame) -> Void
    let failed: () -> Void

    init(frame: @escaping (AirFrame) -> Void, failed: @escaping () -> Void) {
        self.frame = frame
        self.failed = failed
        super.init()
        request.maximumHandCount = 2 // select one persistent hand, detect ambiguous acquisitions
    }

    private var active: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !cancelled
    }

    func start() {
        Self.sessionQueue.async { [self] in
            guard self.active else { return }
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
                  let camera = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: camera),
                  self.session.canAddInput(input) else { self.fail(); return }
            self.session.beginConfiguration()
            if self.session.canSetSessionPreset(.vga640x480) { self.session.sessionPreset = .vga640x480 }
            self.session.addInput(input)
            self.output.alwaysDiscardsLateVideoFrames = true
            self.output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            guard self.session.canAddOutput(self.output) else {
                self.session.commitConfiguration()
                self.fail()
                return
            }
            self.session.addOutput(self.output)
            if let connection = self.output.connection(with: .video), connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
            self.output.setSampleBufferDelegate(self, queue: self.captureQueue)
            self.session.commitConfiguration()
            let center = NotificationCenter.default
            for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
                self.observers.append(center.addObserver(forName: name, object: self.session, queue: nil) {
                    [weak self] _ in self?.fail()
                })
            }
            self.observers.append(center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification,
                                                     object: camera, queue: nil) { [weak self] _ in self?.fail() })
            guard self.active else { return }
            self.session.startRunning()
            if !self.session.isRunning { self.fail() }
        }
    }

    func stop() {
        lock.lock()
        let alreadyStopped = cancelled
        cancelled = true
        lock.unlock()
        guard !alreadyStopped else { return }
        Self.sessionQueue.async { [self] in
            self.output.setSampleBufferDelegate(nil, queue: nil)
            if self.session.isRunning { self.session.stopRunning() }
            self.observers.forEach(NotificationCenter.default.removeObserver)
            self.observers.removeAll()
        }
    }

    private func fail() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.active else { return }
            self.failed()
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard active else { return }
        cameraRate.tick(sample.presentationTimeStamp.seconds)
        if busy {
            if latest != nil { metrics.replaced += 1 }
            latest = sample
        } else { schedule(sample) }
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        cameraRate.tick(sampleBuffer.presentationTimeStamp.seconds)
        metrics.systemDrops += 1
    }

    private func schedule(_ sample: CMSampleBuffer) {
        busy = true
        let captured = session.synchronizationClock.map {
            CMSyncConvertTime(sample.presentationTimeStamp, from: $0, to: CMClockGetHostTimeClock()).seconds
        }.flatMap { $0.isFinite ? $0 : nil }
        let sampleTime = captured ?? ProcessInfo.processInfo.systemUptime
        visionQueue.async {
            guard self.active, var result = self.analyze(sample, time: sampleTime) else {
                self.captureQueue.async { self.advance() }
                return
            }
            result.captureHostTime = captured
            let analyzed = result
            self.captureQueue.async {
                self.visionRate.tick(ProcessInfo.processInfo.systemUptime)
                self.metrics.visionFPS = self.visionRate.fps
                self.metrics.cameraFPS = self.cameraRate.fps
                self.metrics.pending = self.latest == nil ? 0 : 1
                self.metrics.inferenceMS = analyzed.metrics.inferenceMS
                self.metrics.previewMS = analyzed.metrics.previewMS
                var measured = analyzed
                measured.metrics = self.metrics
                let delivery = measured
                DispatchQueue.main.async {
                    if self.active { self.frame(delivery) }
                    self.captureQueue.async { self.advance() }
                }
            }
        }
    }

    private func advance() {
        busy = false
        let next = latest
        latest = nil
        if active, let next { schedule(next) }
    }

    private func analyze(_ sample: CMSampleBuffer, time: Double) -> AirFrame? {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return nil }
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        var hands: [AirHand] = []
        let inferenceMS: Double
        do {
            let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
            let start = ProcessInfo.processInfo.systemUptime
            try handler.perform([request])
            inferenceMS = (ProcessInfo.processInfo.systemUptime-start)*1000
            for observation in request.results ?? [] {
                let joints = try observation.recognizedPoints(.all).mapValues {
                    AirLandmark(position: $0.location, confidence: $0.confidence)
                }
                hands.append(AirHand(joints: joints, chirality: observation.chirality,
                                     padContact: AirPinchContact.measure(in: buffer,joints: joints)))
            }
        } catch {
            fail()
            return nil
        }
        let previewStart = ProcessInfo.processInfo.systemUptime
        var image: CGImage?
        if previewEnabled {
            let source = CIImage(cvPixelBuffer: buffer)
            image = context.createCGImage(source, from: source.extent)
        }
        var result = AirFrame(hands: hands, size: size, time: time, preview: image)
        let finished = ProcessInfo.processInfo.systemUptime
        let pts = sample.presentationTimeStamp.seconds
        result.samplePTS = pts.isFinite ? pts : nil
        result.analysisFinished = finished
        result.metrics.previewMS = (finished-previewStart)*1000
        result.metrics.inferenceMS = inferenceMS
        return result
    }
}
