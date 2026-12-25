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
    private var showsCamera: Bool { model.phase == .range && model.input == .camera }

    var body: some View {
        ZStack {
            // One range behind every screen. Until it has been built, an out of focus picture of it stands in.
            Backdrop().task { await model.world?.load(); withAnimation(.easeInOut(duration: 1)) { model.rangeReady = true } }
            if model.rangeReady, let world = model.world { WorldView(world: world).ignoresSafeArea().transition(.opacity) }
            switch model.phase {
            case .welcome: WelcomeView()
            case .denied: MessageView(icon: "video.slash", title: "The camera is turned off",
                text: "Bow and Arrow needs the camera to follow your hands. Turn it on in System Settings, under Privacy & Security, Camera. Then open the game again.",
                button: "Open System Settings", action: model.openCameraSettings, other: model.backToStart)
            case .noCamera: MessageView(icon: "web.camera", title: "No camera found",
                text: "Connect a camera, or close any other app that is using it, and try again.", button: "Try again", action: { model.start(.camera) }, other: model.backToStart)
            case .phone: ConnectPhone()
            case .range: RangeView()
            }
            if model.phase == .range, model.input == .phone {
                PhoneWindow().padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            if showsCamera {
                if model.cameraHidden {
                    Button { model.cameraHidden = false } label: { Label("Show camera", systemImage: "eye").padding(.horizontal, 12).padding(.vertical, 7).background(.black.opacity(0.5), in: .capsule) }
                        .buttonStyle(.plain).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                } else if model.cameraExpanded {
                    ZStack { Color.black; CameraWindow() }.ignoresSafeArea()
                } else {
                    // On the left, where it covers neither hand.
                    CameraWindow().frame(width: 300).padding(20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
            }
        }
    }
}

/// The range out of focus, shown while the real one is being built.
struct Backdrop: View {
    var body: some View { Color.black.overlay { Image("Backdrop").resizable().scaledToFill() }.clipped().ignoresSafeArea() }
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
        VStack(alignment: .leading, spacing: 20) {
            Text("Bow and Arrow").font(.system(size: 46, weight: .bold, design: .serif)).lineLimit(1).minimumScaleFactor(0.7)
            VStack(spacing: 8) {
                row(.camera, "hand.raised.fill", "Your two hands, in front of the camera")
                row(.phone, "iphone", "Your phone is the bow. Point it at the screen")
                row(.trackpad, "cursorarrow", "Point, hold to draw, let go to shoot")
            }
            Button { model.start(model.input) } label: {
                Text("Play").font(.title3.bold()).foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 14).background(Color.ember, in: .capsule)
            }.buttonStyle(.plain).keyboardShortcut(.defaultAction)
            Text(note).font(.callout).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true).frame(height: 54, alignment: .top)
        }
        .padding(32).frame(width: 400, alignment: .leading).background(.black.opacity(0.6), in: .rect(cornerRadius: 22))
        // To the side, so the bow and the target stay in view.
        .padding(.leading, 44).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
    private var note: String {
        switch model.input {
        case .camera: "macOS may ask to use the camera. The image stays on this Mac and is never saved or sent."
        case .phone: "For an Android phone with Chrome, on the same Wi-Fi. Nothing is installed on it."
        case .trackpad: "A mouse works too. The camera stays off."
        }
    }
    private func row(_ mode: InputMode, _ icon: String, _ text: String) -> some View {
        let on = model.input == mode
        return Button { model.pick(mode) } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 20)).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) { Text(mode.name).font(.headline); Text(text).font(.callout).foregroundStyle(.white.opacity(0.85)) }
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Color.ember : .white.opacity(0.5))
            }
            .padding(.horizontal, 14).padding(.vertical, 10).background(.white.opacity(on ? 0.16 : 0.05), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(on ? Color.ember : .clear, lineWidth: 2) }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}
struct MessageView: View {
    let icon: String, title: String, text: String, button: String, action: () -> Void, other: () -> Void
    var body: some View {
        Panel { Image(systemName: icon).font(.system(size: 44)); Text(title).font(.title.bold()); Text(text); BigButton(title: button, action: action); Button("Choose another control", action: other).buttonStyle(.link) }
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
        if model.input == .phone {
            if model.phoneReading.flat { return "Hold the phone upright" }
            switch a.state { case .searching, .paused: return "Waiting for the phone"; case .aiming: return a.locked ? "On target. Slide your thumb down to draw" : model.phoneThumbs ? "Drag your thumb to a target" : "Point the phone at a target"; case .drawing: return a.draw < PhoneArchery.shortest ? "Slide farther down" : "Lift your thumb to shoot"; case .released: return "Shot!" }
        }
        if model.input == .trackpad { return a.state == .drawing ? "Let go to shoot" : "Point at the target and hold to draw" }
        switch a.state {
        case .searching, .paused: return "Raise your hands"
        case .aiming: return !a.ready ? "Open your \(pulling) hand" : !a.locked && model.aimHelp ? "Hold up your hand to aim" : a.oneHanded ? "On target. Make a fist to draw" : "On target. Make a \(pulling) fist to draw"
        case .drawing: return "Open your hand to shoot"
        case .released: return "Shot!"
        }
    }
    var body: some View {
        let a = model.snapshot.archery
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
                .allowsHitTesting(model.input == .trackpad && !model.posing)
        }.ignoresSafeArea()     // The same area as the 3D picture, so the ring sits exactly on the aim.
        Group {
            if let guide = model.guide { GuideView(step: guide.step) } else {
                Text(hint(a)).font(.title2.bold()).padding(.horizontal, 22).padding(.vertical, 12).background(.black.opacity(0.5), in: .capsule).allowsHitTesting(false)
            }
        }.padding(.top, 34).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        VStack(alignment: .leading, spacing: 6) {
            Text(a.state.label).font(.system(size: 30, weight: .heavy, design: .monospaced)).foregroundStyle(a.state.color)
            Text("Power \(Int(a.draw * 100))%").font(.title3.monospacedDigit())
            if model.snapshot.tooDark { Label("It's dark. More light helps the camera a lot.", systemImage: "lightbulb").foregroundStyle(Color.ember) }
            HStack {
                if model.input != .trackpad { Button("Recenter aim") { model.recenter() } }
                Button { model.showsSettings.toggle() } label: { Label("Settings", systemImage: model.showsSettings ? "chevron.up" : "gearshape") }
            }.padding(.top, 6)
            if model.showsSettings { SettingsView() }
        }
        .padding(18).background(.black.opacity(0.45), in: .rect(cornerRadius: 16)).padding(28).padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        ScoreBoard()
        if model.board.outcome != nil { ResultView() } else if model.input == .phone { if a.state == .paused || a.state == .searching { PhoneLost() } } else if a.state == .paused || a.state == .searching {
            Panel {
                Text(!model.snapshot.visionReady ? "Preparing detection" : a.state == .paused ? "Paused" : "Looking for your hands").font(.title.bold())
                Text(!model.snapshot.visionReady ? "On Intel Macs this takes about 15 seconds each time the game opens." : "Raise your hands so the camera can see them. You can stay seated.")
            }
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    private func name(_ s: String) -> some View { Text(s).frame(maxWidth: .infinity, alignment: .leading) }
    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 9) {
            Toggle(isOn: $model.soundOn) { name("Sound") }
            if model.input != .trackpad { Toggle(isOn: $model.aimHelp) { name("Aim help") } }
            if model.input == .camera { Toggle(isOn: $model.swapped) { name("Swap hands") } }
            Picker("Control", selection: Binding(get: { model.input }, set: { if $0 != model.input { model.start($0) } })) { ForEach(InputMode.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented).labelsHidden()
            Button("Show me how to play") { model.startGuide() }
        }.toggleStyle(.switch).frame(width: 230, alignment: .leading).padding(.top, 8)
    }
}

/// Teaches the first shot while the player makes it.
struct GuideView: View {
    @Environment(AppModel.self) private var model
    let step: Guide.Step
    private var steps: [(icon: String, text: String)] {
        if model.input == .phone { return [("iphone", model.phoneThumbs ? "Drag one thumb to a target" : "Point the phone at a target"), ("hand.point.down", "Slide your thumb down the string"), ("arrow.up.right", "Lift your thumb to shoot")] }
        if model.input == .trackpad { return [("cursorarrow", "Point at a target"), ("hand.point.down", "Press and hold"), ("arrow.up.right", "Let go")] }
        return [("hand.raised", "Raise two open hands"), ("arrow.down.right.and.arrow.up.left", "Close your \(model.swapped ? "left" : "right") hand to a fist"), ("hand.raised.fingers.spread", "Open it to shoot")]
    }
    var body: some View {
        VStack(spacing: 12) {
            if step == .done { Label("Great shot!", systemImage: "checkmark.circle.fill").font(.title2.bold()).foregroundStyle(.green) } else {
                let now = steps[step.rawValue]
                Image(systemName: now.icon).font(.system(size: 34)).frame(height: 40).foregroundStyle(Color.ember)
                Text(now.text).font(.title2.bold()).multilineTextAlignment(.center).frame(width: 250)
                if step == .draw, model.input != .phone { Text("Or hold the space bar").foregroundStyle(.white.opacity(0.75)) }
                HStack(spacing: 8) { ForEach(0..<3, id: \.self) { i in Capsule().fill(i < step.rawValue ? Color.green : i == step.rawValue ? Color.ember : .white.opacity(0.3)).frame(width: 34, height: 5) } }
                    .accessibilityElement().accessibilityLabel("Step \(step.rawValue + 1) of 3")
                Button("Skip") { model.endGuide() }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 14).background(.black.opacity(0.6), in: .rect(cornerRadius: 18))
        .animation(.easeOut(duration: 0.25), value: step)
    }
}
