import AppKit
import AVFoundation
import Observation

@Observable final class AppModel {
    enum Phase: String { case welcome, denied, noCamera, handedness, range }
    var phase = Phase.welcome
    var snapshot = TrackingSnapshot()
    var cameraRunning = false
    var cameraExpanded = false
    var cameraHidden = false
    var isRightHanded = true
    var shots = 0
    var lastPower: Double?
    var lastScore: Int?

    @ObservationIgnored let engine = TrackingEngine()
    @ObservationIgnored private(set) var camera: CameraSource!
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var enteredFullScreen = false
    @ObservationIgnored private static let key = "rightHanded"
    #if DEBUG
    @ObservationIgnored private(set) var still: StillImageSource?
    #endif

    init() {
        camera = CameraSource(queue: engine.queue) { [engine] in engine.process($0, time: $1) }
        engine.warmUp()
        // Without this, macOS slows the game to one frame a second when its window is covered.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Following the player")
        engine.onSnapshot = { [weak self] in self?.receive($0) }
        isRightHanded = UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if let path = env["BOW_TEST_IMAGE"] {
            still = StillImageSource(path: path, queue: engine.queue) { [engine] in engine.process($0, time: $1) }
            cameraRunning = still != nil
            phase = Phase(rawValue: env["BOW_SCREEN"] ?? "") ?? .range
            cameraExpanded = env["BOW_EXPANDED"] != nil
            return
        }
        if let screen = env["BOW_SCREEN"].flatMap(Phase.init) { phase = screen; return }
        #endif
        if AVCaptureDevice.authorizationStatus(for: .video) == .authorized { startCamera() }
    }

    func requestCamera() {
        AVCaptureDevice.requestAccess(for: .video) { ok in
            DispatchQueue.main.async { if ok { self.startCamera() } else { self.phase = .denied } }
        }
    }
    private func startCamera() {
        camera.start { [self] error in
            guard error == nil else { phase = .noCamera; return }
            cameraRunning = true
            if UserDefaults.standard.object(forKey: Self.key) != nil { play(rightHanded: isRightHanded) } else { phase = .handedness }
        }
    }
    func openCameraSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
    }
    func play(rightHanded: Bool) {
        isRightHanded = rightHanded; UserDefaults.standard.set(rightHanded, forKey: Self.key)
        engine.start(isRightHanded: rightHanded)
        shots = 0; lastPower = nil; lastScore = nil; phase = .range
    }
    /// Makes the place where the bow hand is now the middle of the aim.
    func recenter() { engine.start(isRightHanded: isRightHanded) }
    func changeHand() { setExpanded(false); phase = .handedness }

    /// A stand-in target in the middle of the screen, until the 3D one exists.
    static func assisted(_ aim: CGPoint) -> CGPoint { AimAssist.apply(aim, target: .zero, radius: 0.35) }

    private func receive(_ s: TrackingSnapshot) {
        snapshot = s
        if phase == .range, let p = s.archery.shotPower {
            shots += 1; lastPower = p
            let aim = Self.assisted(s.archery.aim), miss = hypot(aim.x * 1.6, aim.y) / 0.3
            lastScore = miss < 1 ? 10 - Int(miss * 10) : 0
        }
    }

    /// Expanding fills the whole screen; shrinking puts the window back as it was.
    func setExpanded(_ on: Bool) {
        guard on != cameraExpanded else { return }
        cameraExpanded = on
        guard let window = NSApp.mainWindow ?? NSApp.windows.first else { return }
        let isFull = window.styleMask.contains(.fullScreen)
        if on, !isFull { enteredFullScreen = true; window.toggleFullScreen(nil) }
        if !on { if enteredFullScreen, isFull { window.toggleFullScreen(nil) }; enteredFullScreen = false }
    }
}
