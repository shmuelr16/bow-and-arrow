import Foundation
import simd

/// The shape and bending of the bow, in its own space: Y up, +Z toward the archer, grip at the origin.
enum BowShape {
    static let bones = 14, riser: Float = 0.10, bone: Float = 0.032
    static let nockY: Float = 0.052, travel: Float = 0.25
    /// The fingers hold a short straight piece of string this far above and below the arrow.
    static let above: Float = 0.026, below: Float = 0.046

    /// How far each limb bone leans toward the archer with the bow strung.
    static let lean: [Float] = (0..<bones).map {
        let t = (Float($0) + 0.5) / Float(bones)
        return 0.12 + 0.62 * sin(.pi * min(t * 1.1, 1)) - 0.95 * HandSurface.ramp(0.74, 1, t)
    }
    /// Joints of one limb as (height, depth), with every bone turned `bend` more than the one before.
    static func limb(_ bend: Float) -> [SIMD2<Float>] {
        var p = [SIMD2<Float>(riser, 0)]
        for i in 0..<bones { let a = lean[i] + bend * Float(i + 1); p.append(p[i] + SIMD2(cos(a), sin(a)) * bone) }
        return p
    }
    static let braceTip = limb(0)[bones], braceZ = braceTip.y

    /// The string doesn't get longer, so pulling it bends the limbs. Finds the bend for one limb.
    static func bend(draw: Float, upper: Bool) -> Float {
        let corner = upper ? nockY + above : below - nockY, whole = braceTip.x - corner, z = braceZ + draw * travel
        var lo: Float = -0.02, hi: Float = 0.12
        for _ in 0..<22 { let m = (lo + hi) / 2; if distance(limb(m)[bones], SIMD2(corner, z)) > whole { lo = m } else { hi = m } }
        return (lo + hi) / 2
    }
}

/// An arrow in the air.
struct Flight {
    static let gravity = V3(0, -9.81, 0), targetDistance: Float = 8.5, targetRadius: Float = 0.8
    enum End: Equatable { case target(id: Int, score: Int), missed }
    var position: V3, velocity: V3, wind: Float
    private(set) var end: End?
    /// Balloons the arrow went through. It flies on afterwards.
    private(set) var popped: [Int] = []

    static func speed(_ power: Float) -> Float { 22 + 26 * power }
    static func duration(_ from: V3, _ to: V3) -> Float { distance(from, to) / speed(1) }
    /// Sighted in at full power: weaker shots drop below the point aimed at. `wind` pushes sideways, in m/s².
    init(from start: V3, toward point: V3, power: Float, wind: Float = 0) {
        position = start; self.wind = wind
        let t = Self.duration(start, point)
        velocity = normalize(point - Self.gravity * 0.5 * t * t - start) * Self.speed(power)
    }
    /// A round target is hit where the arrow crosses its face, which looks toward +Z. `time` is the game's clock.
    mutating func step(_ dt: Float, marks: [Mark], time: Float) {
        guard end == nil else { return }
        let push = Self.gravity + V3(wind, 0, 0)
        var left = min(dt, 0.1), now = time
        while left > 0, end == nil {
            let h = min(left, 1 / 240), old = position; left -= h; now += h
            position += velocity * h + push * 0.5 * h * h; velocity += push * h
            for m in marks {
                let c = m.place(at: now)
                switch m.kind {
                case .round:
                    guard old.z > c.z, position.z <= c.z else { continue }
                    let hit = old + (position - old) * ((old.z - c.z) / (old.z - position.z)), r = distance(hit, c)
                    if r <= m.radius { position = hit; end = .target(id: m.id, score: Self.score(r / m.radius)) }
                case .balloon:
                    guard !popped.contains(m.id) else { continue }
                    let d = position - old, k = simd_clamp(dot(c - old, d) / max(dot(d, d), 1e-9), 0, 1)
                    if distance(old + d * k, c) <= m.radius { popped.append(m.id) }
                }
                if end != nil { break }
            }
            if end == nil, position.y < 0 { position.y = 0; end = .missed }
            if position.z < -70 { end = .missed }
        }
    }
    /// Plays the whole flight ahead of time.
    func foretold(marks: [Mark], time: Float) -> End? {
        var f = self, t = time
        for _ in 0..<240 where f.end == nil { f.step(1 / 60, marks: marks, time: t); t += 1 / 60 }
        return f.end
    }
    /// `r` is the distance from the middle, where 1 is the rim.
    static func score(_ r: Float) -> Int { r > 1 ? 0 : max(10 - Int(r * 10), 1) }
}

/// Where the player looks and where the sight sits on the screen.
enum Sight {
    static let yaw: Float = 22 * .pi / 180, pitch: Float = 13 * .pi / 180, follow: Float = 0.5, fov: Float = 52 * .pi / 180
    static func turn(_ aim: CGPoint, _ k: Float = 1) -> simd_quatf {
        simd_quatf(angle: -Float(aim.x) * yaw * k, axis: V3(0, 1, 0)) * simd_quatf(angle: -Float(aim.y) * pitch * k, axis: V3(1, 0, 0))
    }
    /// The aim that looks straight at a place, seen from the eye.
    static func aim(toward p: V3, eye: V3) -> CGPoint {
        let d = normalize(p - eye); return CGPoint(x: CGFloat(atan2(d.x, -d.z) / yaw), y: CGFloat(-asin(d.y) / pitch))
    }
    static func screen(_ aim: CGPoint, _ size: CGSize) -> CGPoint {
        let d = turn(aim, follow).inverse.act(turn(aim).act(V3(0, 0, -1))), k = CGFloat(1 / tan(fov / 2)) * size.height / 2
        return CGPoint(x: size.width / 2 + CGFloat(d.x / -d.z) * k, y: size.height / 2 - CGFloat(d.y / -d.z) * k)
    }
    /// The aim that puts the sight under a point on the screen.
    static func aim(at p: CGPoint, _ size: CGSize) -> CGPoint {
        var a = CGPoint.zero; let k = CGFloat(1 / tan(fov / 2)) * size.height / 2
        for _ in 0..<6 {
            let s = screen(a, size)
            a.x = min(max(a.x + (p.x - s.x) / k / CGFloat(yaw * (1 - follow)), -1), 1); a.y = min(max(a.y + (p.y - s.y) / k / CGFloat(pitch * (1 - follow)), -1), 1)
        }
        return a
    }
}
