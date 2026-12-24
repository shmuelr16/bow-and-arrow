import CoreGraphics

/// Every point in the app is normalised (0...1), y down, and mirrored, so it matches what the player sees.
enum Side: Int, CaseIterable { case left, right
    var other: Side { self == .left ? .right : .left }
}

enum BodyJoint: Int, CaseIterable {
    case nose, leftEye, rightEye, leftEar, rightEar, neck, leftShoulder, rightShoulder
    case leftElbow, rightElbow, leftWrist, rightWrist, root, leftHip, rightHip
    case leftKnee, rightKnee, leftAnkle, rightAnkle

    static func wrist(_ side: Side) -> BodyJoint { side == .left ? .leftWrist : .rightWrist }
    static func elbow(_ side: Side) -> BodyJoint { side == .left ? .leftElbow : .rightElbow }

    static let bones: [(BodyJoint, BodyJoint)] = [
        (.nose, .leftEye), (.nose, .rightEye), (.leftEye, .leftEar), (.rightEye, .rightEar), (.nose, .neck),
        (.neck, .leftShoulder), (.neck, .rightShoulder),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist), (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.neck, .root), (.root, .leftHip), (.root, .rightHip),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle), (.rightHip, .rightKnee), (.rightKnee, .rightAnkle)]
}

/// Raw value order: wrist, then four joints per finger from palm to tip.
enum HandJoint: Int, CaseIterable {
    case wrist, thumbCMC, thumbMP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip, middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip, littleMCP, littlePIP, littleDIP, littleTip

    static let bones: [(HandJoint, HandJoint)] = stride(from: 1, to: 21, by: 4).flatMap { base -> [(HandJoint, HandJoint)] in
        let f = (0..<4).map { HandJoint(rawValue: base + $0)! }
        return [(.wrist, f[0]), (f[0], f[1]), (f[1], f[2]), (f[2], f[3])]
    }
}

struct TrackedPoint { var position: CGPoint; var confidence: Float }

/// Joints of one body or one hand. `confidence` always comes from Vision's own per-joint values.
struct Pose<Joint: Hashable> {
    static var minimumConfidence: Float { 0.3 }
    var joints: [Joint: TrackedPoint]

    /// The joint's position, when Vision is sure enough about it.
    func point(_ joint: Joint) -> CGPoint? {
        guard let p = joints[joint], p.confidence >= Self.minimumConfidence else { return nil }
        return p.position
    }
    var visible: [TrackedPoint] { joints.values.filter { $0.confidence >= Self.minimumConfidence } }

    /// Mean of the confidence Vision reported for the joints on screen. Vision's single whole-body
    /// value is always 1.0 for these requests, so it says nothing.
    var confidence: Float {
        let v = visible
        return v.isEmpty ? 0 : v.reduce(0) { $0 + $1.confidence } / Float(v.count)
    }
    func bounds(padding: CGFloat) -> CGRect? {
        let v = visible.map(\.position)
        guard v.count >= 3 else { return nil }
        let xs = v.map(\.x), ys = v.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            .insetBy(dx: -padding, dy: -padding).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}
typealias BodyPose = Pose<BodyJoint>
typealias HandPose = Pose<HandJoint>

extension CGPoint {
    /// Distance in units of frame height, so it is the same in every direction.
    func distance(to p: CGPoint, aspect: CGFloat) -> CGFloat { hypot((x - p.x) * aspect, y - p.y) }
}

/// How open a hand is: 0 is a fist or a hooked string grip, 1 is flat fingers.
struct FingerReading: Equatable { var openness: Double; var confidence: Double }

extension Pose where Joint == HandJoint {
    /// Compares how far each fingertip and that finger's middle joint are from the wrist. A folded finger brings the
    /// tip back. On photos, clear fists gave 0.9 or less and clear open hands 1.07 or more, even with unsure joints.
    func fingerReading(aspect: CGFloat) -> FingerReading? {
        func joint(_ j: HandJoint) -> TrackedPoint? { joints[j].flatMap { $0.confidence >= 0.1 ? $0 : nil } }
        guard let wrist = joint(.wrist) else { return nil }
        var ratios: [Double] = [], conf: [Double] = []
        for base in [HandJoint.indexMCP, .middleMCP, .ringMCP, .littleMCP] {
            guard let middle = joint(HandJoint(rawValue: base.rawValue + 1)!), let tip = joint(HandJoint(rawValue: base.rawValue + 3)!) else { continue }
            let reach = wrist.position.distance(to: middle.position, aspect: aspect)
            guard reach > 0.01 else { continue }
            ratios.append(Double(wrist.position.distance(to: tip.position, aspect: aspect) / reach))
            conf.append(Double(min(middle.confidence, tip.confidence)))
        }
        guard ratios.count >= 2 else { return nil }
        let ratio = ratios.reduce(0, +) / Double(ratios.count)
        return FingerReading(openness: min(max((ratio - 0.82) / 0.4, 0), 1), confidence: conf.reduce(0, +) / Double(conf.count))
    }
}

extension Pose where Joint == HandJoint {
    /// The middle of the palm. Averaging five joints is much steadier than the wrist alone.
    var palm: CGPoint? {
        let p = [HandJoint.wrist, .indexMCP, .middleMCP, .ringMCP, .littleMCP].compactMap { joints[$0] }.filter { $0.confidence >= 0.2 }
        guard p.count >= 2 else { return nil }
        return CGPoint(x: p.reduce(0) { $0 + $1.position.x } / Double(p.count), y: p.reduce(0) { $0 + $1.position.y } / Double(p.count))
    }
    /// Wrist to middle knuckle, in units of frame height.
    func size(aspect: CGFloat) -> Double? {
        guard let w = point(.wrist), let m = point(.middleMCP) else { return nil }
        return Double(w.distance(to: m, aspect: aspect))
    }
}

/// Decides which detected hand is which. Works without a body, for players sitting close to the camera.
/// Best evidence first: the body's wrist, where that hand was a moment ago, then Vision's left/right guess.
func assignHands(_ hands: [(pose: HandPose, guess: Side?)], body: BodyPose?, previous: [Side: HandPose] = [:], aspect: CGFloat) -> [Side: HandPose] {
    var pairs: [(side: Side, index: Int, cost: CGFloat)] = []
    for (i, hand) in hands.enumerated() {
        guard let wrist = hand.pose.joints[.wrist]?.position else { continue }
        for side in Side.allCases {
            if let bodyWrist = body?.point(.wrist(side)) {
                let d = wrist.distance(to: bodyWrist, aspect: aspect)
                if d < 0.2 { pairs.append((side, i, d)) }
            } else if let old = previous[side]?.joints[.wrist]?.position {
                let d = wrist.distance(to: old, aspect: aspect)
                if d < 0.3 { pairs.append((side, i, 0.2 + d)) }
            } else if hand.guess == side { pairs.append((side, i, 0.6)) }
        }
    }
    var result: [Side: HandPose] = [:], used = Set<Int>()
    for p in pairs.sorted(by: { $0.cost < $1.cost }) where result[p.side] == nil && !used.contains(p.index) {
        result[p.side] = hands[p.index].pose
        used.insert(p.index)
    }
    func place(_ h: HandPose) -> CGPoint? { h.palm ?? h.joints[.wrist]?.position }
    // A hand that was seen is never thrown away. It gets the free side: where it was last, or the half of the
    // picture it is in. Vision sometimes calls both hands "left", so its own guess comes last.
    for i in hands.indices where !used.contains(i) {
        let free = Side.allCases.filter { result[$0] == nil }
        guard let p = place(hands[i].pose), let first = free.first else { continue }
        var side = first
        if free.count == 2 {
            if let other = hands.indices.first(where: { $0 != i && !used.contains($0) }), let q = place(hands[other].pose) { side = p.x < q.x ? .left : .right }
            else if let l = previous[.left].flatMap(place), let r = previous[.right].flatMap(place) { side = p.distance(to: l, aspect: aspect) < p.distance(to: r, aspect: aspect) ? .left : .right }
            else if previous[.left] != nil { side = .left } else if previous[.right] != nil { side = .right }
            else { side = hands[i].guess ?? (p.x < 0.5 ? .left : .right) }
        }
        result[side] = hands[i].pose; used.insert(i)
    }
    return result
}
