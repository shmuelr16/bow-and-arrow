import SwiftUI

@main struct BowAndArrowApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    @State private var model = AppModel()
    final class Delegate: NSObject, NSApplicationDelegate {
        #if DEBUG
        /// Development only: BOW_SNAPSHOT=/path.png saves a picture of the window. Never runs with the real camera.
        func applicationDidFinishLaunching(_ note: Notification) {
            let env = ProcessInfo.processInfo.environment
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
    private var showsCamera: Bool { model.phase == .range || model.phase == .calibrating }

    var body: some View {
        ZStack {
            DuskBackground()
            switch model.phase {
            case .welcome: WelcomeView()
            case .denied: MessageView(icon: "video.slash", title: "The camera is turned off",
                text: "Bow and Arrow needs the camera to follow your hands. Turn it on in System Settings, under Privacy & Security, Camera. Then open the game again.",
                button: "Open System Settings", action: model.openCameraSettings)
            case .noCamera: MessageView(icon: "web.camera", title: "No camera found",
                text: "Connect a camera, or close any other app that is using it, and try again.", button: "Try again", action: model.requestCamera)
            case .handedness: HandednessView()
            case .calibrating: CalibrationView()
            case .range: RangeView()
            }
            if showsCamera {
                if model.cameraHidden {
                    Button { model.cameraHidden = false } label: { Label("Show camera", systemImage: "eye").padding(.horizontal, 12).padding(.vertical, 7).background(.black.opacity(0.5), in: .capsule) }
                        .buttonStyle(.plain).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                } else if model.cameraExpanded {
                    ZStack { Color.black; CameraWindow() }.ignoresSafeArea()
                } else {
                    CameraWindow().frame(width: model.phase == .calibrating ? 460 : 360).padding(20)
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
            Text("Your body is the controller. The camera follows your hands, so you can aim, draw and release for real.").font(.title3)
            VStack(alignment: .leading, spacing: 10) {
                Label("Everything runs on this Mac", systemImage: "laptopcomputer")
                Label("The camera image is never saved", systemImage: "internaldrive")
                Label("Nothing is ever sent anywhere", systemImage: "wifi.slash")
            }.foregroundStyle(.white.opacity(0.85))
            BigButton(title: "Turn on the camera", action: model.requestCamera)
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
struct HandednessView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Panel {
            Text("Which hand pulls the string?").font(.title.bold())
            Text("Your other hand holds the bow.").foregroundStyle(.white.opacity(0.8))
            HStack(spacing: 16) {
                BigButton(title: "Left hand") { model.beginCalibration(rightHanded: false) }
                BigButton(title: "Right hand") { model.beginCalibration(rightHanded: true) }
            }
        }
    }
}

struct CalibrationView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let step = model.snapshot.calibrationStep ?? .showHands
        let bow = model.isRightHanded ? "left" : "right", string = model.isRightHanded ? "right" : "left"
        let text: (String, String) = switch step {
        case .showHands: ("Show both hands", "Stay in your chair and lean back a little. Raise both hands to chest height, apart, so the camera sees them. Hold still.")
        case .handsClose: ("Bring your hands close", "Reach your \(bow) hand forward, off to the side of the camera. Bring your \(string) hand near it, leaving a small gap so both can be seen. Hold still.")
        case .fullDraw, .done: ("Pull the string", "Keep your \(bow) hand there. Close your \(string) hand and pull it back toward your cheek. Hold still.")
        }
        VStack(alignment: .leading, spacing: 16) {
            Text("STEP \(min(step.rawValue + 1, 3)) OF 3").font(.caption.bold()).foregroundStyle(Color.ember)
            Text(text.0).font(.system(size: 34, weight: .bold, design: .serif))
            Text(text.1).font(.title3)
            ProgressView(value: model.snapshot.calibrationProgress).tint(.detect)
            Text(!model.snapshot.visionReady ? "Preparing detection. On Intel Macs this takes about 30 seconds…" : model.snapshot.hands.count < 2 ? "I see \(model.snapshot.hands.count) of 2 hands." : model.snapshot.calibrationProgress > 0 ? "Hold still…" : "I see both hands. Move into the pose.").foregroundStyle(.white.opacity(0.75))
            Button("Back") { model.phase = .handedness }.buttonStyle(.link)
        }
        .padding(30).frame(width: 440).background(.black.opacity(0.55), in: .rect(cornerRadius: 22))
        .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Stage 1 test screen: shows what the controls read, before there is a bow to look at.
struct RangeView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let a = model.snapshot.archery
        GeometryReader { geo in
            let c = CGPoint(x: geo.size.width * (0.5 + a.aim.x * 0.42), y: geo.size.height * (0.45 + a.aim.y * 0.38))
            ZStack {
                Circle().trim(from: 0, to: a.draw).stroke(Color.ember, style: .init(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90)).frame(width: 78, height: 78)
                Circle().stroke(.white.opacity(0.85), lineWidth: 2).frame(width: 60 - 34 * a.draw, height: 60 - 34 * a.draw)
                Circle().fill(a.state.color).frame(width: 7, height: 7)
            }
            .position(c).opacity(a.state == .paused || a.state == .searching ? 0.25 : 1)
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(a.state.label).font(.system(size: 30, weight: .heavy, design: .monospaced)).foregroundStyle(a.state.color)
            Text("Power \(Int(a.draw * 100))%").font(.title3.monospacedDigit())
            Text(model.lastPower.map { "Shots \(model.shots), last at \(Int($0 * 100))%" } ?? "No shots yet").foregroundStyle(.white.opacity(0.75))
            Button("Calibrate again") { model.recalibrate() }.padding(.top, 6)
        }
        .padding(18).background(.black.opacity(0.45), in: .rect(cornerRadius: 16)).padding(28).padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        if a.state == .paused || a.state == .searching {
            Panel {
                Text(!model.snapshot.visionReady ? "Preparing detection" : a.state == .paused ? "Paused" : "Looking for your hands").font(.title.bold())
                Text(!model.snapshot.visionReady ? "On Intel Macs this takes about 30 seconds each time the game opens." : "Raise both hands so the camera can see them. You can stay seated.")
            }
        }
    }
}
