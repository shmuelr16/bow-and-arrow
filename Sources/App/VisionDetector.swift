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
    /// Vision uses y up on the raw image. The app uses y down on the mirrored one.
    private static func convert(_ p: VNRecognizedPoint) -> TrackedPoint {
        TrackedPoint(position: CGPoint(x: 1 - p.location.x, y: 1 - p.location.y), confidence: p.confidence)
    }

    static func bodyDetector() -> VisionDetector<[BodyPose]> {
        let request = VNDetectHumanBodyPoseRequest(), handler = VNSequenceRequestHandler()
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

    static func handDetector() -> VisionDetector<[(pose: HandPose, guess: Side?)]> {
        let request = VNDetectHumanHandPoseRequest(), handler = VNSequenceRequestHandler()
        request.maximumHandCount = 2
        let order: [VNHumanHandPoseObservation.JointName] = [
            .wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip, .indexMCP, .indexPIP, .indexDIP, .indexTip,
            .middleMCP, .middlePIP, .middleDIP, .middleTip, .ringMCP, .ringPIP, .ringDIP, .ringTip,
            .littleMCP, .littlePIP, .littleDIP, .littleTip]
        return VisionDetector(label: "vision.hands") { pixels in
            try? handler.perform([request], on: pixels)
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
