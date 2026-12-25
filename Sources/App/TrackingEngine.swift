import Accelerate
import AVFoundation
import QuartzCore

struct TrackingSnapshot {
    var time = 0.0
    var body: BodyPose?
    var hands: [Side: HandPose] = [:]
    /// Where each hand is, even when only the body model can tell.
    var palms: [Side: CGPoint] = [:]
    var bowSide = Side.left
    /// What the hands in the game copy.
    var bowMotion: HandMotion?, stringMotion: HandMotion?
    var archery = ArcheryOutput(state: .searching)
    var cameraFPS = 0.0
    var visionFPS = 0.0
    var aspect: CGFloat = 16.0 / 9
    /// The picture is too dark for reliable detection.
    var tooDark = false
    /// Mean of Vision's joint values for the clearer hand.
    var handConfidence: Float?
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
    private var lastHandTime = 0.0
    private var fingers: [Side: FingerReading] = [:]
    private var bodyFilters: [BodyJoint: OneEuroFilter] = [:]
    private var handFilters: [Side: [HandJoint: OneEuroFilter]] = [:]
    private var frameTimes: [Double] = [], mimics: [Side: HandMimic] = [:]
    private var interpreter = ArcheryInterpreter(), key = false, aimHelp = true, targets: [AimTarget] = [], bowSide = Side.left, palmOffset: [Side: CGPoint] = [:], handTimes: [Double] = [], bodyAskedAt = 0.0, brightness: Float = 128
    #if DEBUG
    private var busy = 0.0
    #endif
    private var bodyReady = false, handsReady = false
    /// Changes when everything is forgotten, so an answer about an older picture is thrown away.
    private var session = 0

    /// Loads Vision's models on a blank frame at launch. Without a Neural Engine this takes around 10 to
    /// 15 seconds every launch, and Vision blocks all detection meanwhile, even on another device.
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

    func set(key: Bool) { queue.async { self.key = key } }
    func set(aimHelp: Bool) { queue.async { self.aimHelp = aimHelp } }
    /// Where the targets are now, as aims.
    func set(targets: [AimTarget]) { queue.async { self.targets = targets } }
    func restart(swapped: Bool = false) { queue.async { self.bowSide = swapped ? .right : .left; self.interpreter = ArcheryInterpreter(); self.mimics = [:] } }

    /// Forgets the player: nothing seen before may be shown or shoot after the camera was off.
    func clear() {
        queue.async { [self] in
            session += 1; history = FrameHistory(); body = nil; hands = [:]; bodyMisses = 0; handMisses = [:]; fingers = [:]
            bodyFilters = [:]; handFilters = [:]; palmOffset = [:]; frameTimes = []; handTimes = []; bodyAskedAt = 0; brightness = 128
            interpreter = ArcheryInterpreter(); mimics = [:]; key = false
        }
    }

    /// Called on `queue` for every camera frame.
    func process(_ pixels: CVPixelBuffer, time: Double) {
        #if DEBUG
        let begun = CACurrentMediaTime()
        defer {
            busy += CACurrentMediaTime() - begun
            if frameIndex % 60 == 0 { NSLog("STATS camera %.1f fps, vision %.1f/s, tracking %.1f ms per frame", Self.rate(frameTimes), Self.rate(handTimes), busy / 60 * 1000); busy = 0 }
        }
        #endif
        frameIndex += 1
        let index = frameIndex, session = session, aspect = CGFloat(CVPixelBufferGetWidth(pixels)) / CGFloat(CVPixelBufferGetHeight(pixels))
        if let image = Self.luma(pixels) {
            if let last = history.latest {
                body = body.map { OpticalFlow.advance($0, from: last, to: image) }
                hands = hands.mapValues { OpticalFlow.advance($0, from: last, to: image) }
            }
            history.append(image, index: index)
            let small = image.levels.last!.pixels
            brightness += 0.1 * (vDSP.mean(small) - brightness)
        }
        // The body steadies the aim and stands in for a lost hand. It runs less often and leaves the time to the hands.
        if time - bodyAskedAt > 0.3 {
            bodyAskedAt = time
            bodyDetector.submit(pixels, replyOn: queue) { [weak self] in if self?.session == session { self?.received(bodies: $0, index: index, time: time, aspect: aspect) } }
        }
        handDetector.submit(pixels, replyOn: queue) { [weak self] in if self?.session == session { self?.received(hands: $0, index: index, time: time, aspect: aspect) } }
        if time - lastBodyTime > 1.2 { body = nil }
        if time - lastHandTime > 1.2 { hands = [:] }
        publish(time: time, aspect: aspect)
    }

    private func received(bodies: [BodyPose], index: Int, time: Double, aspect: CGFloat) {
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
        handTimes.append(time); handTimes.removeAll { time - $0 > 2 }
        let current = found.map { (pose: history.catchUp($0.pose, from: index), guess: $0.guess) }
        let assigned = assignHands(current, body: body, previous: hands, aspect: aspect)
        for side in Side.allCases {
            if let pose = assigned[side] { hands[side] = pose; handMisses[side] = 0 } else {
                handMisses[side, default: 0] += 1
                // Optical flow carries a missed hand for about a second.
                if handMisses[side]! >= 6 { hands[side] = nil; handFilters[side] = nil }
            }
            if let pose = assigned[side], let r = pose.fingerReading(aspect: aspect) { fingers[side] = r }
        }
    }

    /// Where a hand is: from the hand model, or from the body's wrist when the hand model can't see it.
    private func palm(_ side: Side) -> CGPoint? {
        let wrist = body?.point(.wrist(side))
        if let p = hands[side]?.palm {
            if let w = wrist, handMisses[side] == 0 {
                let o = CGPoint(x: p.x - w.x, y: p.y - w.y), old = palmOffset[side] ?? o
                if hypot(o.x, o.y) < 0.25 { palmOffset[side] = CGPoint(x: old.x + 0.2 * (o.x - old.x), y: old.y + 0.2 * (o.y - old.y)) }
            }
            return p
        }
        // The wrist is shifted to where the palm was, so the change isn't seen as a movement.
        guard let w = wrist, let o = palmOffset[side] else { return nil }
        return CGPoint(x: w.x + o.x, y: w.y + o.y)
    }

    private func publish(time: Double, aspect: CGFloat) {
        frameTimes.append(time); frameTimes.removeAll { time - $0 > 1 }
        var s = TrackingSnapshot(time: time, aspect: aspect)
        s.palms = [.left: palm(.left), .right: palm(.right)].compactMapValues { $0 }
        s.archery = interpreter.update(.init(time: time, bowHand: s.palms[bowSide], stringHand: s.palms[bowSide.other], bowFingers: fingers[bowSide], stringFingers: fingers[bowSide.other],
                                             torso: body?.point(.neck), playerVisible: body != nil, aspect: aspect, targets: aimHelp ? targets : [], key: key))
        s.bowSide = bowSide
        func motion(_ side: Side) -> HandMotion? { mimics[side, default: HandMimic()].update(pose: hands[side], palm: s.palms[side], side: side, aspect: aspect, time: time) }
        s.bowMotion = motion(bowSide); s.stringMotion = motion(bowSide.other)
        s.handConfidence = hands.values.map(\.confidence).max()
        s.tooDark = brightness < 45
        fingers = [:]
        s.body = body
        if let joints = body?.joints {
            for (j, p) in joints { s.body!.joints[j]!.position = bodyFilters[j, default: OneEuroFilter(minCutoff: 3, beta: 25)].filter(p.position, at: time) }
        }
        s.hands = hands
        for (side, pose) in hands { for (j, p) in pose.joints {
            s.hands[side]!.joints[j]!.position = handFilters[side, default: [:]][j, default: OneEuroFilter(minCutoff: 3, beta: 25)].filter(p.position, at: time)
        } }
        s.visionReady = bodyReady && handsReady
        s.cameraFPS = Self.rate(frameTimes); s.visionFPS = Self.rate(handTimes)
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
