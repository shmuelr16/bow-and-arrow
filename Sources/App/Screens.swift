import SwiftUI

@main struct BowAndArrowApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    @State private var model = AppModel()
    final class Delegate: NSObject, NSApplicationDelegate {
        #if DEBUG
        private var studio: Studio?
        /// Development only: BOW_SNAPSHOT=/path.png saves a picture of the window. Never runs with the real camera.
        func applicationDidFinishLaunching(_ note: Notification) {
            let env = ProcessInfo.processInfo.environment
            if let folder = env["BOW_STUDIO"] { let s = Studio(); studio = s; Task { if env["BOW_RANGE"] != nil { await s.range(folder: folder) } else { await s.run(folder: folder) } }; return }
            guard let path = env["BOW_SNAPSHOT"], env["BOW_TEST_IMAGE"] != nil || env["BOW_SCREEN"] != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + (Double(env["BOW_DELAY"] ?? "") ?? 5)) {
                if let view = NSApp.windows.first(where: { $0.isVisible })?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
                NSApp.terminate(nil)
            }
        }
        #endif
        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    }
    var body: some Scene {
        Window("Bow and Arrow", id: "main") {
            RootView().environment(model).frame(minWidth: 960, minHeight: 600).preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar).defaultSize(width: 1200, height: 750)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    private var showsCamera: Bool { model.phase == .range && !model.usesPointer }

    var body: some View {
        ZStack {
            // Built while the player is still on the first screen.
            DuskBackground().task { await model.world?.load() }
            switch model.phase {
            case .welcome: WelcomeView()
            case .denied: MessageView(icon: "video.slash", title: "The camera is turned off",
                text: "Bow and Arrow needs the camera to follow your hands. Turn it on in System Settings, under Privacy & Security, Camera. Then open the game again.",
                button: "Open System Settings", action: model.openCameraSettings)
            case .noCamera: MessageView(icon: "web.camera", title: "No camera found",
                text: "Connect a camera, or close any other app that is using it, and try again.", button: "Try again", action: model.requestCamera)
            case .range: RangeView()
            }
            if showsCamera {
                if model.cameraHidden {
                    Button { model.cameraHidden = false } label: { Label("Show camera", systemImage: "eye").padding(.horizontal, 12).padding(.vertical, 7).background(.black.opacity(0.5), in: .capsule) }
                        .buttonStyle(.plain).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                } else if model.cameraExpanded {
                    ZStack { Color.black; CameraWindow() }.ignoresSafeArea()
                } else {
                    CameraWindow().frame(width: 360).padding(20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
        }
    }
}

/// A quiet sunset with pine silhouettes. The real 3D forest replaces it in stage 3.
struct DuskBackground: View {
    var body: some View {
        Canvas { g, s in
            g.fill(Path(CGRect(origin: .zero, size: s)), with: .linearGradient(Gradient(colors: [Color(red: 0.13, green: 0.12, blue: 0.27), Color(red: 0.5, green: 0.24, blue: 0.33), Color(red: 0.95, green: 0.55, blue: 0.3)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: s.height * 0.8)))
            for layer in 0..<3 {
                let depth = Double(layer), base = s.height * (0.74 + depth * 0.1), n = 16 - layer * 3
                let shade = GraphicsContext.Shading.color(Color(red: 0.24 - depth * 0.085, green: 0.15 - depth * 0.045, blue: 0.23 - depth * 0.07))
                g.fill(Path(CGRect(x: 0, y: base - 1, width: s.width, height: s.height)), with: shade)
                for i in 0...n {
                    let wobble = sin(Double(i * 37 + layer * 91)), x = s.width * (Double(i) + wobble * 0.3) / Double(n)
                    let h = s.height * (0.16 + depth * 0.05) * (1 + 0.35 * sin(Double(i * 53 + layer * 17))), w = h * 0.32
                    for t in 0..<4 {
                        let top = base - h + h * 0.2 * Double(t), half = w * (0.4 + 0.2 * Double(t))
                        var path = Path(); path.move(to: CGPoint(x: x, y: top)); path.addLine(to: CGPoint(x: x - half, y: top + h * 0.42)); path.addLine(to: CGPoint(x: x + half, y: top + h * 0.42)); path.closeSubpath()
                        g.fill(path, with: shade)
                    }
                }
            }
        }.ignoresSafeArea()
    }
}

struct Panel<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { VStack(spacing: 18) { content }.multilineTextAlignment(.center).padding(36).frame(maxWidth: 560).background(.black.opacity(0.55), in: .rect(cornerRadius: 22)) }
}
struct BigButton: View {
    let title: String; let action: () -> Void
    var body: some View {
        Button(action: action) { Text(title).font(.headline).foregroundStyle(.black).padding(.horizontal, 26).padding(.vertical, 11).background(Color.ember, in: .capsule) }.buttonStyle(.plain)
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Panel {
            Text("Bow and Arrow").font(.system(size: 44, weight: .bold, design: .serif))
            Text("Hold up two hands: one aims the bow, the other pulls the string. Stay in your chair and move as you like.").font(.title3)
            VStack(alignment: .leading, spacing: 10) {
                Label("Everything runs on this Mac", systemImage: "laptopcomputer")
                Label("The camera image is never saved", systemImage: "internaldrive")
                Label("Nothing is ever sent anywhere", systemImage: "wifi.slash")
            }.foregroundStyle(.white.opacity(0.85))
            Label("Left hand aims. Right hand: fist to draw, open to shoot", systemImage: "hand.raised").font(.headline)
            HStack(spacing: 14) {
                BigButton(title: "Play with the camera", action: model.requestCamera)
                Button("Play with the trackpad") { model.usePointer() }.buttonStyle(.link)
            }
            Text("macOS will ask for your permission next.").font(.caption).foregroundStyle(.white.opacity(0.7))
        }
    }
}
struct MessageView: View {
    let icon: String, title: String, text: String, button: String, action: () -> Void
    var body: some View {
        Panel { Image(systemName: icon).font(.system(size: 44)); Text(title).font(.title.bold()); Text(text); BigButton(title: button, action: action) }
    }
}
/// The range, with the sight and the readings on top.
struct RangeView: View {
    @Environment(AppModel.self) private var model
    private func point(_ p: CGPoint, _ s: CGSize) {
        model.pointer = Sight.aim(at: p, s)
    }
    private var pulling: String { model.swapped ? "left" : "right" }
    private func hint(_ a: ArcheryOutput) -> String {
        if a.state != .drawing, CACurrentMediaTime() - model.landedAt < 1.6, let s = model.popped ? 0 : model.lastScore { if model.popped { return "Pop! 5 points" }; return s == 10 ? "Bullseye! 10 points" : s > 0 ? "\(s) points" : "Missed" }
        if model.usesPointer { return a.state == .drawing ? "Let go to shoot" : "Point at the target and hold to draw" }
        switch a.state {
        case .searching, .paused: return "Raise your hands"
        case .aiming: return !a.ready ? "Open your \(pulling) hand" : !a.locked && model.aimHelp ? "Point roughly at the target" : a.oneHanded ? "On target. Make a fist to draw" : "On target. Make a \(pulling) fist to draw"
        case .drawing: return "Open your hand to shoot"
        case .released: return "Shot!"
        }
    }
    var body: some View {
        let a = model.snapshot.archery
        if let world = model.world { WorldView(world: world).ignoresSafeArea() }
        GeometryReader { geo in
            let c = Sight.screen(a.aim, geo.size)
            ZStack {
                Circle().trim(from: 0, to: a.draw).stroke(Color.ember, style: .init(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90)).frame(width: 78, height: 78)
                Circle().stroke(a.locked ? Color.green : .white.opacity(0.85), lineWidth: a.locked ? 4 : 2).frame(width: 60 - 34 * a.draw, height: 60 - 34 * a.draw)
                Circle().fill(a.state.color).frame(width: 7, height: 7)
            }
            .position(c).opacity(a.state == .paused || a.state == .searching ? 0.25 : 1)
            Color.clear.contentShape(Rectangle())
                .onContinuousHover { if case .active(let p) = $0 { point(p, geo.size) } }
                .gesture(DragGesture(minimumDistance: 0).onChanged { point($0.location, geo.size); model.pointerPressed = true }.onEnded { _ in model.pointerPressed = false })
                .allowsHitTesting(model.usesPointer)
        }.ignoresSafeArea()     // The same area as the 3D picture, so the ring sits exactly on the aim.
        Text(hint(a)).font(.title2.bold()).padding(.horizontal, 22).padding(.vertical, 12).background(.black.opacity(0.5), in: .capsule)
            .padding(.top, 34).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).allowsHitTesting(false)
        VStack(alignment: .leading, spacing: 6) {
            Text(a.state.label).font(.system(size: 30, weight: .heavy, design: .monospaced)).foregroundStyle(a.state.color)
            Text("Power \(Int(a.draw * 100))%").font(.title3.monospacedDigit())
            if model.snapshot.tooDark { Label("It's dark. More light helps the camera a lot.", systemImage: "lightbulb").foregroundStyle(Color.ember) }
            HStack {
                if model.usesPointer { Button("Use the camera") { model.requestCamera() } } else {
                    Button("Recenter aim") { model.recenter() }; Button("Swap hands") { model.swapped.toggle() }; Button("Use the trackpad") { model.usePointer() }
                }
            }.padding(.top, 6)
            HStack {
                if !model.usesPointer { Button(model.aimHelp ? "Aim help: on" : "Aim help: off") { model.aimHelp.toggle() } }
                Button(model.soundOn ? "Sound: on" : "Sound: off") { model.soundOn.toggle() }
            }
            Text("Space bar: hold to draw, let go to shoot").font(.callout).foregroundStyle(.white.opacity(0.75))
        }
        .padding(18).background(.black.opacity(0.45), in: .rect(cornerRadius: 16)).padding(28).padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        ScoreBoard()
        if model.board.outcome != nil { ResultView() } else if a.state == .paused || a.state == .searching {
            Panel {
                Text(!model.snapshot.visionReady ? "Preparing detection" : a.state == .paused ? "Paused" : "Looking for your hands").font(.title.bold())
                Text(!model.snapshot.visionReady ? "On Intel Macs this takes about 15 seconds each time the game opens." : "Raise your hands so the camera can see them. You can stay seated.")
            }
        }
    }
}
