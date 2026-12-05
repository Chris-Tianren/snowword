import AppKit
import AVFoundation
import CoreImage
import Vision

struct AirFrame {
    let hands: [AirHand]
    let size: CGSize
    let time: Double
    let preview: CGImage?
}

protocol AirVideoSource: AnyObject {
    func start()
    func stop()
#if DEBUG
    func showPreview(_ enabled: Bool)
#endif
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
    private let delivery = DispatchSemaphore(value: 1)
    private let lock = NSLock()
    private var cancelled = false
    private var observers: [NSObjectProtocol] = []
    private var lastFrame = -Double.infinity
#if DEBUG
    private var previewEnabled = false
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    private var lastPreview = -Double.infinity
    func showPreview(_ enabled: Bool) { visionQueue.async { self.previewEnabled = enabled } }
#endif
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
            self.output.setSampleBufferDelegate(self, queue: self.visionQueue)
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
        let now = ProcessInfo.processInfo.systemUptime
        guard active, now-lastFrame >= 1/32, let buffer = CMSampleBufferGetImageBuffer(sample),
              delivery.wait(timeout: .now()) == .success else { return }
        lastFrame = now
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        var hands: [AirHand] = []
        do {
            try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([request])
            for observation in request.results ?? [] {
                let joints = try observation.recognizedPoints(.all).mapValues {
                    AirLandmark(position: $0.location, confidence: $0.confidence)
                }
                hands.append(AirHand(joints: joints, chirality: observation.chirality))
            }
        } catch {
            delivery.signal()
            fail()
            return
        }
        var image: CGImage?
#if DEBUG
        if previewEnabled, now-lastPreview > 0.09 {
            let source = CIImage(cvPixelBuffer: buffer).transformed(by: .init(scaleX: 0.5, y: 0.5))
            image = context.createCGImage(source, from: source.extent)
            lastPreview = now
        }
#endif
        let result = AirFrame(hands: hands, size: size, time: now, preview: image)
        DispatchQueue.main.async {
            defer { self.delivery.signal() }
            if self.active { self.frame(result) }
        }
    }
}
