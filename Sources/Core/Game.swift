import Foundation
import simd

/// Something to shoot at. Its place is worked out from the time, so a flight can be foretold.
struct Mark: Equatable, Identifiable {
    enum Kind: Equatable { case round, balloon }
    var id: Int, kind: Kind, home: V3, radius: Float
    /// How far it moves to each side, and up and down, and how fast.
    var swing = V3.zero, pace: Float = 1, phase: Float = 0
    var tint = 0

    func place(at time: Float) -> V3 {
        home + swing * V3(sin(time * pace + phase), sin(time * pace * 1.3 + phase * 2), 0)
    }
    var moves: Bool { swing != .zero }
}

enum Mode: String, CaseIterable, Codable { case practice, sixty, levels
    var title: String { switch self { case .practice: "Practice"; case .sixty: "60 seconds"; case .levels: "Levels" } }
}

struct Level {
    var arrows: Int, goal: Int, marks: [Mark], wind: Float = 0

    private static func round(_ id: Int, _ x: Float, _ y: Float = 1.55, _ z: Float = -8.5, r: Float = 0.8, swing: Float = 0, pace: Float = 1) -> Mark {
        Mark(id: id, kind: .round, home: V3(x, y, z), radius: r, swing: V3(swing, 0, 0), pace: pace)
    }
    private static func balloon(_ id: Int, _ x: Float, _ y: Float, _ z: Float = -8, swing: V3 = V3(0, 0.08, 0), pace: Float = 1.2) -> Mark {
        Mark(id: id, kind: .balloon, home: V3(x, y, z), radius: 0.24, swing: swing, pace: pace, phase: Float(id), tint: id)
    }
    static let all: [Level] = [
        Level(arrows: 5, goal: 25, marks: [round(0, 0)]),
        Level(arrows: 5, goal: 20, marks: [balloon(1, -1.6, 1.9), balloon(2, 0, 2.3), balloon(3, 1.6, 1.8), balloon(4, 0.4, 1.2)]),
        Level(arrows: 6, goal: 38, marks: [round(0, 0, r: 0.6, swing: 1.3, pace: 0.7)]),
        Level(arrows: 6, goal: 40, marks: [round(0, -1.4, r: 0.6), balloon(1, 1.4, 2.1), balloon(2, 2.0, 1.4)], wind: 5),
        Level(arrows: 7, goal: 30, marks: (1...6).map { balloon($0, Float($0) * 0.8 - 2.8, 1.5 + 0.5 * Float($0 % 2), swing: V3(0.3, 0.2, 0), pace: 1.1) }),
        Level(arrows: 7, goal: 55, marks: [round(0, 0, 1.7, -12, r: 0.6, swing: 1.8, pace: 0.8)], wind: -6),
        Level(arrows: 8, goal: 60, marks: [round(0, 0, 1.5, -10, r: 0.5, swing: 1.6, pace: 1), balloon(1, -2.0, 2.3), balloon(2, 2.0, 2.3)], wind: 7),
        Level(arrows: 9, goal: 65, marks: [round(0, 0, 1.6, -13, r: 0.45, swing: 2.4, pace: 1.1), balloon(1, -1.5, 2.4, swing: V3(0.6, 0.2, 0)), balloon(2, 1.5, 2.4, swing: V3(0.6, 0.2, 0))], wind: -8)]
}

/// The rules of the three modes. Knows nothing about drawing or cameras.
struct Game {
    enum Outcome: Equatable { case finished, won, lost }
    /// What the screen shows.
    struct Board: Equatable { var mode = Mode.practice, score = 0, arrows: Int?, seconds: Int?, level = 0, goal: Int?, wind: Float = 0, outcome: Outcome? }

    static let balloonPoints = 5, length: Float = 60
    let mode: Mode, level: Int
    private(set) var marks: [Mark] = [], time: Float = 0, score = 0, arrows: Int?, left: Float?, outcome: Outcome?, wind: Float = 0
    private(set) var started = false
    private var flying = 0, coming: [(at: Float, tint: Int)] = [], nextID = 100, seed: UInt64

    init(_ mode: Mode, level: Int = 0, seed: UInt64 = 1) {
        self.mode = mode; self.level = min(max(level, 0), Level.all.count - 1); self.seed = seed
        switch mode {
        case .practice:
            marks = [Mark(id: 0, kind: .round, home: V3(0, 1.55, -8.5), radius: 0.8)]
            marks.append(balloon(at: V3(-2.0, 1.9, -8), tint: 1)); marks.append(balloon(at: V3(2.0, 1.9, -8), tint: 2))
        case .sixty:
            left = Self.length
            marks = [Mark(id: 0, kind: .round, home: V3(0, 1.45, -9.5), radius: 0.6, swing: V3(1.4, 0, 0), pace: 0.7)]
            marks.append(balloon(at: V3(-1.6, 2.4, -8), tint: 1)); marks.append(balloon(at: V3(1.6, 2.4, -8), tint: 2))
        case .levels:
            let l = Level.all[self.level]; marks = l.marks; arrows = l.arrows; wind = l.wind
        }
    }

    var board: Board { Board(mode: mode, score: score, arrows: arrows, seconds: left.map { Int($0.rounded(.up)) }, level: level, goal: mode == .levels ? Level.all[level].goal : nil, wind: wind, outcome: outcome) }
    var canShoot: Bool { outcome == nil && (arrows ?? 1) > 0 }

    /// The clock of the 60 second game starts with the first draw.
    mutating func begin() { started = true }

    mutating func tick(_ dt: Float, paused: Bool) {
        guard !paused else { return }
        time += dt
        if let l = left, started, outcome == nil {
            left = max(l - dt, 0)
            if left == 0, flying == 0 { outcome = .finished }
        }
        for c in coming where c.at <= time {
            var x = random() * 4 - 2; let y = 1.9 + random() * 0.8
            if mode == .practice { x = (x < 0 ? -1 : 1) * (1.4 + abs(x) * 0.4) }     // Beside the target, not in front of it.
            marks.append(balloon(at: V3(x, y, -8), tint: c.tint + 1))
        }
        coming.removeAll { $0.at <= time }
    }

    mutating func shoot() { started = true; flying += 1; arrows = arrows.map { $0 - 1 } }
    /// The arrow has stopped, in a target or elsewhere.
    mutating func land(score points: Int) {
        flying = max(flying - 1, 0); add(points)
        if left == 0, flying == 0, outcome == nil { outcome = .finished }
        if mode == .levels, outcome == nil, flying == 0, arrows == 0 || marks.isEmpty { outcome = .lost }
    }
    mutating func pop(_ id: Int) {
        guard let i = marks.firstIndex(where: { $0.id == id && $0.kind == .balloon }) else { return }
        let gone = marks.remove(at: i); add(Self.balloonPoints)
        if mode != .levels { coming.append((time + 0.8, gone.tint)) }
    }
    private mutating func add(_ points: Int) {
        guard outcome == nil else { return }
        score += points
        if mode == .levels, score >= Level.all[level].goal { outcome = .won }
    }

    private mutating func balloon(at p: V3, tint: Int) -> Mark {
        nextID += 1
        let wide: Float = mode == .sixty ? 0.5 : 0.12
        return Mark(id: nextID, kind: .balloon, home: p, radius: 0.24, swing: V3(wide, 0.12, 0), pace: 0.9, phase: random() * 6, tint: tint)
    }
    private mutating func random() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / Float(1 << 24) }
}

/// Saved between games.
struct Records: Codable, Equatable {
    var sixty: [Int] = [], reached = 0
    /// Returns true for a new best.
    mutating func add(sixty score: Int) -> Bool {
        let best = score > (sixty.first ?? 0)
        sixty = Array((sixty + [score]).sorted(by: >).prefix(5)); return best
    }
    mutating func won(level: Int) { reached = max(reached, min(level + 1, Level.all.count - 1)) }
}
