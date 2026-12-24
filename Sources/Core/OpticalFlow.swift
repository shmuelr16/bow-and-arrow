import CoreGraphics

/// A small greyscale image with half-size copies, for tracking points between camera frames.
final class LumaPyramid {
    struct Level { let width, height: Int; let pixels: [Float] }
    let levels: [Level]

    init(width: Int, height: Int, pixels: [Float], levelCount: Int = 3) {
        var all = [Level(width: width, height: height, pixels: pixels)]
        while all.count < levelCount, let l = all.last, l.width >= 40, l.height >= 40 {
            let w = l.width / 2, h = l.height / 2
            var out = [Float](repeating: 0, count: w * h)
            l.pixels.withUnsafeBufferPointer { s in
                for y in 0..<h { for x in 0..<w {
                    let i = 2 * y * l.width + 2 * x
                    out[y * w + x] = (s[i] + s[i + 1] + s[i + l.width] + s[i + l.width + 1]) * 0.25
                } }
            }
            all.append(Level(width: w, height: h, pixels: out))
        }
        levels = all
    }
}

/// Pyramidal Lucas-Kanade. Vision takes over 100 ms per result on Macs without a Neural Engine;
/// this carries its joints forward on every camera frame in between.
enum OpticalFlow {
    private static let radius = 7, side = 15

    @inline(__always)
    private static func sample(_ p: UnsafePointer<Float>, _ w: Int, _ h: Int, _ x: Float, _ y: Float) -> Float {
        let cx = min(max(x, 0), Float(w) - 1.001), cy = min(max(y, 0), Float(h) - 1.001)
        let ix = Int(cx), iy = Int(cy), fx = cx - Float(ix), fy = cy - Float(iy), i = iy * w + ix
        return (p[i] * (1 - fx) + p[i + 1] * fx) * (1 - fy) + (p[i + w] * (1 - fx) + p[i + w + 1] * fx) * fy
    }

    /// New position of one normalised point, or nil when it can't be followed.
    static func track(_ point: CGPoint, from a: LumaPyramid, to b: LumaPyramid) -> CGPoint? {
        guard a.levels.count == b.levels.count, (0...1).contains(point.x), (0...1).contains(point.y) else { return nil }
        let n = side * side
        return withUnsafeTemporaryAllocation(of: Float.self, capacity: n * 3) { t -> CGPoint? in
            var gx: Float = 0, gy: Float = 0, residual: Float = 0
            for li in stride(from: a.levels.count - 1, through: 0, by: -1) {
                let la = a.levels[li], lb = b.levels[li], w = la.width, h = la.height
                let px = Float(point.x) * Float(w) - 0.5, py = Float(point.y) * Float(h) - 0.5
                let ok: Bool = la.pixels.withUnsafeBufferPointer { ab in lb.pixels.withUnsafeBufferPointer { bb in
                    let ap = ab.baseAddress!, bp = bb.baseAddress!
                    var xx: Float = 0, xy: Float = 0, yy: Float = 0, k = 0
                    for dy in -radius...radius { for dx in -radius...radius {
                        let x = px + Float(dx), y = py + Float(dy)
                        let ix = (sample(ap, w, h, x + 1, y) - sample(ap, w, h, x - 1, y)) * 0.5
                        let iy = (sample(ap, w, h, x, y + 1) - sample(ap, w, h, x, y - 1)) * 0.5
                        t[k] = sample(ap, w, h, x, y); t[n + k] = ix; t[2 * n + k] = iy
                        xx += ix * ix; xy += ix * iy; yy += iy * iy; k += 1
                    } }
                    let det = xx * yy - xy * xy
                    let minEigen = (xx + yy - ((xx - yy) * (xx - yy) + 4 * xy * xy).squareRoot()) / 2 / Float(n)
                    // Too little texture at this scale: keep the coarser estimate. At full scale, give up.
                    guard minEigen > 0.4, det > 1e-3 else { return li > 0 }
                    for _ in 0..<8 {
                        var bx: Float = 0, by: Float = 0; k = 0; residual = 0
                        for dy in -radius...radius { for dx in -radius...radius {
                            let d = t[k] - sample(bp, w, h, px + gx + Float(dx), py + gy + Float(dy))
                            bx += d * t[n + k]; by += d * t[2 * n + k]; residual += abs(d); k += 1
                        } }
                        let vx = (yy * bx - xy * by) / det, vy = (xx * by - xy * bx) / det
                        gx += vx; gy += vy
                        if vx * vx + vy * vy < 0.0009 { break }
                    }
                    return true
                } }
                if !ok { return nil }
                if li > 0 { gx *= 2; gy *= 2 }
            }
            let l0 = a.levels[0]
            guard residual / Float(n) < 22, hypot(gx, gy) < Float(l0.width) * 0.2 else { return nil }
            let out = CGPoint(x: point.x + CGFloat(gx) / CGFloat(l0.width), y: point.y + CGFloat(gy) / CGFloat(l0.height))
            return (0...1).contains(out.x) && (0...1).contains(out.y) ? out : nil
        }
    }

    /// Moves every joint one frame forward. Joints that can't be followed move with their neighbours.
    static func advance<J>(_ pose: Pose<J>, from a: LumaPyramid, to b: LumaPyramid) -> Pose<J> {
        var out = pose, moved: [(from: CGPoint, delta: CGPoint)] = [], lost: [J] = []
        for (j, p) in pose.joints where p.confidence >= Pose<J>.minimumConfidence {
            if let q = track(p.position, from: a, to: b) {
                out.joints[j]!.position = q
                moved.append((p.position, CGPoint(x: q.x - p.position.x, y: q.y - p.position.y)))
            } else { lost.append(j) }
        }
        for j in lost {
            let p = pose.joints[j]!.position
            let near = moved.sorted { hypot($0.from.x - p.x, $0.from.y - p.y) < hypot($1.from.x - p.x, $1.from.y - p.y) }.prefix(3)
            guard near.count == 3 else { continue }
            out.joints[j]!.position = CGPoint(x: p.x + near.map(\.delta.x).sorted()[1], y: p.y + near.map(\.delta.y).sorted()[1])
        }
        return out
    }
}

/// Recent frames, so a late Vision result can be carried forward to the newest frame.
struct FrameHistory {
    private(set) var frames: [(index: Int, image: LumaPyramid)] = []
    var latest: LumaPyramid? { frames.last?.image }

    mutating func append(_ image: LumaPyramid, index: Int) {
        frames.append((index, image))
        if frames.count > 24 { frames.removeFirst() }
    }
    func catchUp<J>(_ pose: Pose<J>, from index: Int) -> Pose<J> {
        guard let start = frames.firstIndex(where: { $0.index == index }) else { return pose }
        var p = pose
        for i in start..<(frames.count - 1) { p = OpticalFlow.advance(p, from: frames[i].image, to: frames[i + 1].image) }
        return p
    }
}
