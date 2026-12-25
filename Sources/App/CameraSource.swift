import AVFoundation
import CoreImage

/// Delivers camera frames on `queue`. Frames live only in memory and are never written anywhere.
final class CameraSource: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum Failure: Error { case noCamera }
    let session = AVCaptureSession()
    private let queue: DispatchQueue
    private let setup = DispatchQueue(label: "camera.setup")
    private let onFrame: (CVPixelBuffer, Double) -> Void
    private var configured = false
    private lazy var power = LatestSwitch(queue: setup) { [unowned self] on in
        guard on else { if session.isRunning { session.stopRunning() }; return }
        if !configured { try configure(); configured = true }
        if !session.isRunning { session.startRunning() }
    }

    init(queue: DispatchQueue, onFrame: @escaping (CVPixelBuffer, Double) -> Void) { self.queue = queue; self.onFrame = onFrame }

    /// `completion` stays silent if the camera has been stopped again meanwhile.
    func start(completion: @escaping (Error?) -> Void) { power.set(true, done: completion) }
    /// Turns the camera off, and its light with it.
    func stop() { power.set(false) }

    private func configure() throws {
        guard let device = AVCaptureDevice.default(for: .video) else { throw Failure.noCamera }
        let input = try AVCaptureDeviceInput(device: device), output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input), session.canAddOutput(output) else { throw Failure.noCamera }
        session.addInput(input); session.addOutput(output)
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        onFrame(pixels, CMSampleBufferGetPresentationTimeStamp(buffer).seconds)
    }
}

#if DEBUG
/// Development only: plays a still photo with a gentle sway, so detection can be checked without a camera.
final class StillImageSource {
    private(set) var current: CGImage?
    private var timer: DispatchSourceTimer?
    private let context = CIContext()

    init?(path: String, queue: DispatchQueue, onFrame: @escaping (CVPixelBuffer, Double) -> Void) {
        guard let photo = CIImage(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        let size = CGSize(width: 1280, height: 720), scale = size.height / photo.extent.height * 1.1
        // Rendered up front, so playback costs no more than a real camera.
        let frames: [(CVPixelBuffer, CGImage)] = (0..<32).compactMap { i in
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
            let x = (size.width - photo.extent.width * scale) / 2 + sin(Double(i) / 32 * 2 * .pi) * 40
            let frame = photo.transformed(by: .init(scaleX: scale, y: scale)).transformed(by: .init(translationX: x, y: -30))
                .composited(over: CIImage(color: .gray)).cropped(to: CGRect(origin: .zero, size: size))
            guard let pb, let shown = context.createCGImage(frame, from: frame.extent) else { return nil }
            context.render(frame, to: pb)
            return (pb, shown)
        }
        guard !frames.isEmpty else { return nil }
        var index = 0
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1.0 / 30)
        t.setEventHandler { [weak self] in
            index = (index + 1) % frames.count
            let shown = frames[index].1
            DispatchQueue.main.async { self?.current = shown }
            onFrame(frames[index].0, CACurrentMediaTime())
        }
        t.resume(); timer = t
    }
}
#endif
