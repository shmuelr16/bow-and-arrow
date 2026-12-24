import Accelerate
import Vision

/// Runs one Vision request at a time on its own queue, always on the newest frame.
final class VisionDetector<Result> {
    private let queue: DispatchQueue
    private let work: (CVPixelBuffer) -> Result
    /// Touched only on the engine queue.
    private var busy = false

    init(label: String, work: @escaping (CVPixelBuffer) -> Result) {
        queue = DispatchQueue(label: label, qos: .userInitiated); self.work = work
    }
    func submit(_ pixels: CVPixelBuffer, replyOn engine: DispatchQueue, reply: @escaping (Result) -> Void) {
        guard !busy else { return }
        busy = true
        queue.async { [self] in
            let result = autoreleasepool { work(pixels) }
            engine.async { self.busy = false; reply(result) }
        }
    }
}

enum VisionRequests {
    /// Intel Macs have no Neural Engine, so both detectors and the 3D view would share the graphics chip.
    /// With the body on the processor, hands are found about 30% more often and loading takes less than half the time.
    private static func leaveGraphicsFree(_ request: VNRequest) {
        #if arch(x86_64)
        guard let stages = try? request.supportedComputeStageDevices else { return }
        for (stage, devices) in stages {
            if let cpu = devices.first(where: { if case .cpu = $0 { return true }; return false }) { request.setComputeDevice(cpu, for: stage) }
        }
        #endif
    }

    /// Vision uses y up on the raw image. The app uses y down on the mirrored one.
    private static func convert(_ p: VNRecognizedPoint) -> TrackedPoint {
        TrackedPoint(position: CGPoint(x: 1 - p.location.x, y: 1 - p.location.y), confidence: p.confidence)
    }

    static func bodyDetector() -> VisionDetector<[BodyPose]> {
        let request = VNDetectHumanBodyPoseRequest(), handler = VNSequenceRequestHandler()
        leaveGraphicsFree(request)
        let names: [VNHumanBodyPoseObservation.JointName: BodyJoint] = [
            .nose: .nose, .leftEye: .leftEye, .rightEye: .rightEye, .leftEar: .leftEar, .rightEar: .rightEar, .neck: .neck,
            .leftShoulder: .leftShoulder, .rightShoulder: .rightShoulder, .leftElbow: .leftElbow, .rightElbow: .rightElbow,
            .leftWrist: .leftWrist, .rightWrist: .rightWrist, .root: .root, .leftHip: .leftHip, .rightHip: .rightHip,
            .leftKnee: .leftKnee, .rightKnee: .rightKnee, .leftAnkle: .leftAnkle, .rightAnkle: .rightAnkle]
        return VisionDetector(label: "vision.body") { pixels in
            try? handler.perform([request], on: pixels)
            return (request.results ?? []).map { o in
                var joints: [BodyJoint: TrackedPoint] = [:]
                for (name, p) in (try? o.recognizedPoints(.all)) ?? [:] where p.confidence > 0 {
                    if let j = names[name] { joints[j] = convert(p) }
                }
                return BodyPose(joints: joints)
            }
        }
    }

    /// A third of the size, slightly blurred. Positions are relative, so they need no conversion.
    private static func smoothed(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        guard CVPixelBufferGetPlaneCount(source) == 2 else { return nil }
        let w = CVPixelBufferGetWidth(source) / 6 * 2, h = CVPixelBufferGetHeight(source) / 6 * 2
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, CVPixelBufferGetPixelFormatType(source), [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        guard let made else { return nil }
        CVPixelBufferLockBaseAddress(source, .readOnly); CVPixelBufferLockBaseAddress(made, [])
        defer { CVPixelBufferUnlockBaseAddress(made, []); CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        func plane(_ b: CVPixelBuffer, _ i: Int) -> vImage_Buffer {
            vImage_Buffer(data: CVPixelBufferGetBaseAddressOfPlane(b, i), height: vImagePixelCount(CVPixelBufferGetHeightOfPlane(b, i)), width: vImagePixelCount(CVPixelBufferGetWidthOfPlane(b, i)), rowBytes: CVPixelBufferGetBytesPerRowOfPlane(b, i))
        }
        var light = plane(source, 0), color = plane(source, 1), lightOut = plane(made, 0), colorOut = plane(made, 1)
        var bytes = [UInt8](repeating: 0, count: w * h)
        let failed = bytes.withUnsafeMutableBytes { raw -> Bool in
            var small = vImage_Buffer(data: raw.baseAddress!, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
            return vImageScale_Planar8(&light, &small, nil, vImage_Flags(kvImageNoFlags)) != kvImageNoError
                || vImageTentConvolve_Planar8(&small, &lightOut, nil, 0, 0, 3, 3, 0, vImage_Flags(kvImageEdgeExtend)) != kvImageNoError
                || vImageScale_CbCr8(&color, &colorOut, nil, vImage_Flags(kvImageNoFlags)) != kvImageNoError
        }
        return failed ? nil : made
    }

    static func handDetector() -> VisionDetector<[(pose: HandPose, guess: Side?)]> {
        let request = VNDetectHumanHandPoseRequest(), handler = VNSequenceRequestHandler()
        request.maximumHandCount = 2
        let order: [VNHumanHandPoseObservation.JointName] = [
            .wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip, .indexMCP, .indexPIP, .indexDIP, .indexTip,
            .middleMCP, .middlePIP, .middleDIP, .middleTip, .ringMCP, .ringPIP, .ringDIP, .ringTip,
            .littleMCP, .littlePIP, .littleDIP, .littleTip]
        var turn = 0
        return VisionDetector(label: "vision.hands") { pixels in
            // Every other picture is smoothed first. Weak cameras are noisy, and Vision misses many hands in noise;
            // in a clean picture it sometimes sees more without smoothing. Tracking joins the two.
            turn += 1
            try? handler.perform([request], on: turn % 2 == 0 ? smoothed(pixels) ?? pixels : pixels)
            return (request.results ?? []).map { o in
                let points = (try? o.recognizedPoints(.all)) ?? [:]
                var joints: [HandJoint: TrackedPoint] = [:]
                for (i, name) in order.enumerated() {
                    if let p = points[name], p.confidence > 0 { joints[HandJoint(rawValue: i)!] = convert(p) }
                }
                let guess: Side? = o.chirality == .left ? .left : o.chirality == .right ? .right : nil
                return (HandPose(joints: joints), guess)
            }
        }
    }
}
