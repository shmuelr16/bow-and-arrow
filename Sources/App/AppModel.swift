import AppKit
import AVFoundation
import Observation

@Observable final class AppModel {
    enum Phase: String { case welcome, denied, noCamera, handedness, calibrating, range }
    var phase = Phase.welcome
    var snapshot = TrackingSnapshot()
    var cameraRunning = false
    var cameraExpanded = false
    var cameraHidden = false
    var isRightHanded = true
    var shots = 0
    var lastPower: Double?
    private(set) var savedCalibration: Calibration?

    @ObservationIgnored let engine = TrackingEngine()
    @ObservationIgnored private(set) var camera: CameraSource!
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var enteredFullScreen = false
    @ObservationIgnored private static let key = "calibration.hands"
    #if DEBUG
    @ObservationIgnored private(set) var still: StillImageSource?
    #endif

    init() {
        camera = CameraSource(queue: engine.queue) { [engine] in engine.process($0, time: $1) }
        engine.warmUp()
        // Without this, macOS slows the game to one frame a second when its window is covered.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Following the player")
        engine.onSnapshot = { [weak self] in self?.receive($0) }
        if let data = UserDefaults.standard.data(forKey: Self.key) { savedCalibration = try? JSONDecoder().decode(Calibration.self, from: data) }
        isRightHanded = savedCalibration?.isRightHanded ?? true
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if let path = env["BOW_TEST_IMAGE"] {
            still = StillImageSource(path: path, queue: engine.queue) { [engine] in engine.process($0, time: $1) }
            cameraRunning = still != nil
            phase = Phase(rawValue: env["BOW_SCREEN"] ?? "") ?? .range
            cameraExpanded = env["BOW_EXPANDED"] != nil
            if phase == .calibrating { engine.startCalibration(isRightHanded: true) }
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
            if let saved = savedCalibration { engine.use(saved); phase = .range } else { phase = .handedness }
        }
    }
    func openCameraSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
    }
    func beginCalibration(rightHanded: Bool) {
        isRightHanded = rightHanded; cameraHidden = false; phase = .calibrating
        engine.startCalibration(isRightHanded: rightHanded)
    }
    func recalibrate() { setExpanded(false); phase = .handedness }

    private func receive(_ s: TrackingSnapshot) {
        snapshot = s
        if let done = s.finishedCalibration {
            savedCalibration = done
            UserDefaults.standard.set(try? JSONEncoder().encode(done), forKey: Self.key)
            shots = 0; lastPower = nil; phase = .range
        }
        if phase == .range, let p = s.archery.shotPower { shots += 1; lastPower = p }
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
