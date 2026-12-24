import SwiftUI

/// The mode, the score and what is left, in the top right corner.
struct ScoreBoard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let b = model.board
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Mode.allCases, id: \.self) { m in
                    Button { model.play(m, level: m == .levels ? model.records.reached : 0) } label: {
                        Text(m.title).font(.callout.bold()).foregroundStyle(m == b.mode ? .black : .white).padding(.horizontal, 12).padding(.vertical, 6).background(m == b.mode ? Color.ember : .white.opacity(0.12), in: .capsule)
                    }.buttonStyle(.plain)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(b.score)").font(.system(size: 44, weight: .heavy, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                Text(b.goal.map { "of \($0) points" } ?? "points").foregroundStyle(.white.opacity(0.75))
            }
            if let s = b.seconds { Label(s == 60 ? "Draw to start the clock" : "\(s) seconds", systemImage: "timer").font(.title3.bold()).monospacedDigit().foregroundStyle(s <= 10 ? Color.ember : .white) }
            if let n = b.arrows { Text("Level \(b.level + 1)  ·  \(n) \(n == 1 ? "arrow" : "arrows") left").font(.title3.bold()) }
            if b.wind != 0 { Label("Wind", systemImage: b.wind > 0 ? "arrow.right" : "arrow.left").foregroundStyle(.white.opacity(0.85)) }
            if b.mode == .sixty, let best = model.records.sixty.first { Text("Best \(best)").foregroundStyle(.white.opacity(0.75)) }
        }
        .padding(16).background(.black.opacity(0.45), in: .rect(cornerRadius: 16)).padding(28).padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

struct ResultView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let b = model.board, last = b.level == Level.all.count - 1
        Panel {
            switch b.outcome {
            case .won:
                Text(last ? "You finished every level!" : "Level \(b.level + 1) complete").font(.largeTitle.bold())
                Text("\(b.score) points with \(b.arrows ?? 0) arrows left").font(.title3)
                BigButton(title: last ? "Play from level 1" : "Next level") { model.play(.levels, level: last ? 0 : b.level + 1) }.keyboardShortcut(.defaultAction)
            case .lost:
                Text("Out of arrows").font(.largeTitle.bold())
                Text("\(b.score) of \(b.goal ?? 0) points").font(.title3)
                BigButton(title: "Try again") { model.play(.levels, level: b.level) }.keyboardShortcut(.defaultAction)
            default:
                Text(model.newBest ? "New best!" : "Time!").font(.largeTitle.bold())
                Text("\(b.score) points").font(.title)
                if !model.records.sixty.isEmpty { Text("Best games: " + model.records.sixty.map(String.init).joined(separator: ", ")).foregroundStyle(.white.opacity(0.75)) }
                BigButton(title: "Play again") { model.play(.sixty) }.keyboardShortcut(.defaultAction)
            }
            Button("Practice") { model.play(.practice) }.buttonStyle(.link)
        }
    }
}
