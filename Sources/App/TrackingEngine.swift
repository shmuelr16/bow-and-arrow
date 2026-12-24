import Accelerate
import AVFoundation
import QuartzCore

struct TrackingSnapshot {
    var time = 0.0
    var body: BodyPose?
    var hands: [Side: HandPose] = [:]
    var archery = ArcheryOutput(state: .searching)
    var cameraFPS = 0.0
    var visionFPS = 0.0
    var aspect: CGFloat = 16.0 / 9
    var calibrationStep: CalibrationStep?
    var calibrationProgress = 0.0
    var finishedCalibration: Calibration?
    /// False until Vision has answered once.
    var visionReady = false
}

/// Joins the camera, Vision, optical flow and the archery rules. All state lives on `queue`,
/// away from the main thread, so drawing never waits for detection.
final class TrackingEngine {
    let queue = DispatchQueue(label: "tracking", qos: .userInteractive)
    var onSnapshot: ((TrackingSnapshot) -> Void)?

    private let bodyDetector = VisionRequests.bodyDetector(), handDetector = VisionRequests.handDetector()
    private var history = FrameHistory(), frameIndex = 0
    private var body: BodyPose?, hands: [Side: HandPose] = [:]
    private var bodyMisses = 0, lastBodyTime = 0.0, handMisses: [Side: Int] = [:]
    private var lastHandTime = 0.0, wristSource: [Side: Bool] = [:]
    private var fingers: FingerReading?
    private var bodyFilters: [BodyJoint: OneEuroFilter] = [:]
    private var handFilters: [Side: [HandJoint: OneEuroFilter]] = [:]
    private var frameTimes: [Double] = [], bodyTimes: [Double] = []
    private var interpreter = ArcheryInterpreter(calibration: Calibration())
    private var session: CalibrationSession?
    #if DEBUG
    private var busy = 0.0
    #endif
    private var bodyReady = false, handsReady = false

    /// Loads Vision's models on a blank frame at launch. Without a Neural Engine this takes around 20 to
    /// 30 seconds every launch, and Vision blocks all detection meanwhile, even on another device.
    func warmUp() {
        var blank: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &blank)
        guard let blank else { return }
        let start = Date()
        queue.async { [self] in
            bodyDetector.submit(blank, replyOn: queue) { [weak self] _ in self?.bodyReady = true; NSLog("Body detector ready after %.1f s", -start.timeIntervalSinceNow) }
            handDetector.submit(blank, replyOn: queue) { [weak self] _ in self?.handsReady = true; NSLog("Hand detector ready after %.1f s", -start.timeIntervalSinceNow) }
        }
    }

    func use(_ calibration: Calibration) { queue.async { self.session = nil; self.interpreter.calibration = calibration } }
    func startCalibration(isRightHanded: Bool) { queue.async { self.session = CalibrationSession(isRightHanded: isRightHanded) } }

    /// Called on `queue` for every camera frame.
    func process(_ pixels: CVPixelBuffer, time: Double) {
        #if DEBUG
        let begun = CACurrentMediaTime()
        defer {
            busy += CACurrentMediaTime() - begun
            if frameIndex % 60 == 0 { NSLog("STATS camera %.1f fps, vision %.1f/s, tracking %.1f ms per frame", Self.rate(frameTimes), Self.rate(bodyTimes), busy / 60 * 1000); busy = 0 }
        }
        #endif
        frameIndex += 1
        let index = frameIndex, aspect = CGFloat(CVPixelBufferGetWidth(pixels)) / CGFloat(CVPixelBufferGetHeight(pixels))
        if let image = Self.luma(pixels) {
            if let last = history.latest {
                body = body.map { OpticalFlow.advance($0, from: last, to: image) }
                hands = hands.mapValues { OpticalFlow.advance($0, from: last, to: image) }
            }
            history.append(image, index: index)
        }
        bodyDetector.submit(pixels, replyOn: queue) { [weak self] in self?.received(bodies: $0, index: index, time: time, aspect: aspect) }
        handDetector.submit(pixels, replyOn: queue) { [weak self] in self?.received(hands: $0, index: index, time: time, aspect: aspect) }
        if time - lastBodyTime > 1.2 { body = nil }
        if time - lastHandTime > 1.2 { hands = [:] }
        publish(time: time, aspect: aspect)
    }

    private func received(bodies: [BodyPose], index: Int, time: Double, aspect: CGFloat) {
        bodyTimes.append(time); bodyTimes.removeAll { time - $0 > 2 }
        // With several people in view, follow the largest, and prefer whoever was followed before.
        let center = body?.bounds(padding: 0).map { CGPoint(x: $0.midX, y: $0.midY) }
        func score(_ b: CGRect) -> CGFloat {
            let far = center.map { hypot($0.x - b.midX, $0.y - b.midY) } ?? 0
            return b.width * b.height * (far < 0.15 ? 2 : 1)
        }
        let candidates = bodies.compactMap { b in b.bounds(padding: 0).map { (b, score($0)) } }
            .filter { $0.0.point(.neck) != nil || $0.0.point(.nose) != nil }
        guard let best = candidates.max(by: { $0.1 < $1.1 })?.0 else {
            bodyMisses += 1
            if bodyMisses >= 2 { body = nil; bodyFilters = [:] }
            return
        }
        bodyMisses = 0; lastBodyTime = time
        body = history.catchUp(best, from: index)
    }

    private func received(hands found: [(pose: HandPose, guess: Side?)], index: Int, time: Double, aspect: CGFloat) {
        lastHandTime = time
        let current = found.map { (pose: history.catchUp($0.pose, from: index), guess: $0.guess) }
        let assigned = assignHands(current, body: body, previous: hands, aspect: aspect)
        for side in Side.allCases {
            if let pose = assigned[side] { hands[side] = pose; handMisses[side] = 0 } else {
                handMisses[side, default: 0] += 1
                if handMisses[side]! >= 2 { hands[side] = nil; handFilters[side] = nil }
            }
        }
        fingers = assigned[interpreter.calibration.stringSide]?.fingerReading(aspect: aspect)
    }

    private func publish(time: Double, aspect: CGFloat) {
        frameTimes.append(time); frameTimes.removeAll { time - $0 > 1 }
        var s = TrackingSnapshot(time: time, aspect: aspect)
        // The hand model comes first: up close, the arms are often outside the picture.
        var sourceChanged = false
        func wrist(_ side: Side) -> CGPoint? {
            let fromHand = hands[side]?.point(.wrist)
            guard let p = fromHand ?? body?.point(.wrist(side)) else { return nil }
            if let old = wristSource[side], old != (fromHand != nil) { sourceChanged = true }
            wristSource[side] = fromHand != nil
            return p
        }
        let c = interpreter.calibration, bowHand = wrist(c.bowSide), stringHand = wrist(c.stringSide)
        let bothHandsSeen = Side.allCases.allSatisfy { hands[$0] != nil && handMisses[$0] == 0 }
        if var active = session {
            let bowSide = active.result.bowSide
            active.update(time: time, bowHand: wrist(bowSide), stringHand: wrist(bowSide.other), aspect: aspect)
            s.calibrationStep = active.step; s.calibrationProgress = active.progress
            if active.step == .done { s.finishedCalibration = active.result; interpreter.calibration = active.result; session = nil } else { session = active }
        } else {
            s.archery = interpreter.update(.init(time: time, bowHand: bowHand, stringHand: stringHand,
                                                 fingers: fingers, bodyVisible: bothHandsSeen || (body != nil && bodyMisses == 0),
                                                 aspect: aspect, sourceChanged: sourceChanged))
        }
        fingers = nil
        s.body = body
        if let joints = body?.joints {
            for (j, p) in joints { s.body!.joints[j]!.position = bodyFilters[j, default: OneEuroFilter(minCutoff: 3, beta: 25)].filter(p.position, at: time) }
        }
        s.hands = hands
        for (side, pose) in hands { for (j, p) in pose.joints {
            s.hands[side]!.joints[j]!.position = handFilters[side, default: [:]][j, default: OneEuroFilter(minCutoff: 3, beta: 25)].filter(p.position, at: time)
        } }
        s.visionReady = bodyReady && handsReady
        s.cameraFPS = Self.rate(frameTimes); s.visionFPS = Self.rate(bodyTimes)
        DispatchQueue.main.async { self.onSnapshot?(s) }
    }

    private static func rate(_ t: [Double]) -> Double {
        guard t.count > 1, let a = t.first, let b = t.last, b > a else { return 0 }
        return Double(t.count - 1) / (b - a)
    }

    /// Shrinks the brightness plane to 320 pixels wide and mirrors it.
    private static func luma(_ pixels: CVPixelBuffer) -> LumaPyramid? {
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { return nil }
        let w = CVPixelBufferGetWidthOfPlane(pixels, 0), h = CVPixelBufferGetHeightOfPlane(pixels, 0)
        let sw = 320, sh = max(h * 320 / max(w, 1), 40)
        var source = vImage_Buffer(data: base, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: CVPixelBufferGetBytesPerRowOfPlane(pixels, 0))
        var bytes = [UInt8](repeating: 0, count: sw * sh), mirrored = bytes, floats = [Float](repeating: 0, count: sw * sh)
        bytes.withUnsafeMutableBytes { a in mirrored.withUnsafeMutableBytes { b in
            var small = vImage_Buffer(data: a.baseAddress!, height: vImagePixelCount(sh), width: vImagePixelCount(sw), rowBytes: sw)
            var flipped = vImage_Buffer(data: b.baseAddress!, height: vImagePixelCount(sh), width: vImagePixelCount(sw), rowBytes: sw)
            vImageScale_Planar8(&source, &small, nil, vImage_Flags(kvImageNoFlags))
            vImageHorizontalReflect_Planar8(&small, &flipped, vImage_Flags(kvImageNoFlags))
        } }
        vDSP.convertElements(of: mirrored, to: &floats)
        return LumaPyramid(width: sw, height: sh, pixels: floats)
    }
}
