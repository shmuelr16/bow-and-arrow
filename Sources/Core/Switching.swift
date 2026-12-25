import Foundation

/// Turns something slow on and off, such as a camera. When the wish changes quickly, only the newest one counts:
/// outdated ones are skipped, and nobody hears about them.
final class LatestSwitch {
    private let queue: DispatchQueue, turn: (Bool) throws -> Void, lock = NSLock()
    private var newest = 0

    /// `turn` runs on `queue`, which must do one thing at a time.
    init(queue: DispatchQueue, turn: @escaping (Bool) throws -> Void) { self.queue = queue; self.turn = turn }

    /// `done` runs on the main thread, and only if nothing else has been wished for since.
    func set(_ on: Bool, done: @escaping (Error?) -> Void = { _ in }) {
        let mine = lock.withLock { newest += 1; return newest }
        queue.async { [self] in
            guard current(mine) else { return }
            var problem: Error?
            do { try turn(on) } catch { problem = error }
            DispatchQueue.main.async { if self.current(mine) { done(problem) } }
        }
    }
    private func current(_ n: Int) -> Bool { lock.withLock { n == newest } }
}

/// Counts arrows. One counts only when it really leaves the bow.
struct ShotCounter: Equatable {
    private(set) var shots = 0, lastPower: Double?

    /// `shoot` says whether the arrow left. If it didn't, the shot is taken out of `a`, so nothing else counts it.
    mutating func count(_ a: inout ArcheryOutput, shoot: (Double) -> Bool) {
        guard let p = a.shotPower else { return }
        if shoot(p) { shots += 1; lastPower = p } else { a.shotPower = nil }
    }
}
