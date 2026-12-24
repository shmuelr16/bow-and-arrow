/// The first shot, one step at a time. Each step is ticked when the player really does it.
struct Guide: Equatable {
    enum Step: Int, CaseIterable { case raise, draw, shoot, done }
    private(set) var step = Step.raise
    private var since: Double?

    mutating func update(_ a: ArcheryOutput, time: Double) {
        if a.shotPower != nil, step == .shoot || step == .draw { step = .done; return }
        switch step {
        case .raise:
            // Seen for a moment, so a hand that only passes by doesn't count.
            guard a.state == .aiming, a.ready else { since = nil; return }
            if since == nil { since = time }
            if time - since! >= 0.8 { step = .draw }
        case .draw: if a.state == .drawing { step = .shoot }
        // The bow was let down without a shot, so drawing comes first again.
        case .shoot: if a.state == .aiming || a.state == .searching { step = .draw }
        case .done: break
        }
    }
}
