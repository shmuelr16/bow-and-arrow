import CoreGraphics

/// Smooths strongly when still and barely when moving fast, so aiming is steady without lag.
struct OneEuroFilter {
    var minCutoff = 1.5
    var beta = 12.0
    private var last: (value: CGPoint, velocity: CGPoint, time: Double)?

    init(minCutoff: Double = 1.5, beta: Double = 12) { self.minCutoff = minCutoff; self.beta = beta }

    private func alpha(_ cutoff: Double, _ dt: Double) -> Double { let r = 2 * .pi * cutoff * dt; return r / (r + 1) }

    mutating func filter(_ p: CGPoint, at time: Double) -> CGPoint {
        guard let l = last, time > l.time, time - l.time < 0.5 else {
            if let l = last, time == l.time { return l.value }
            last = (p, .zero, time); return p
        }
        let dt = time - l.time, av = alpha(1, dt)
        let v = CGPoint(x: l.velocity.x + av * ((p.x - l.value.x) / dt - l.velocity.x),
                        y: l.velocity.y + av * ((p.y - l.value.y) / dt - l.velocity.y))
        let a = alpha(minCutoff + beta * hypot(v.x, v.y), dt)
        let out = CGPoint(x: l.value.x + a * (p.x - l.value.x), y: l.value.y + a * (p.y - l.value.y))
        last = (out, v, time)
        return out
    }
}
