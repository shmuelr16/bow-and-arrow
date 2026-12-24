import AppKit
import AVFoundation
import QuartzCore
import Observation

@Observable final class AppModel {
    enum Phase: String { case welcome, denied, noCamera, range }
    var phase = Phase.welcome
    var snapshot = TrackingSnapshot()
    var cameraRunning = false
    /// The 3D range has been built and can be shown.
    var rangeReady = false
    var cameraExpanded = false
    var cameraHidden = false
    /// Trackpad or mouse instead of the camera.
    var usesPointer = false { didSet { MainActor.assumeIsolated { world?.view.fullSpeed = usesPointer } } }
    var pointer = CGPoint.zero
    var pointerPressed = false
    /// The numbers under the camera image. Refreshed twice a second so they can be read.
    var status = (hand: Float?.none, fps: 0.0, vision: 0.0, ready: false)
    var shots = 0
    var lastPower: Double?
    var lastScore: Int?
    var popped = false
    var board = Game.Board()
    /// The last 60 second game was the best one so far.
    var newBest = false
    var records = Records()
    var landedAt = 0.0
    /// The steps of the first shot. Nil once the player knows them.
    var guide: Guide?
    var showsSettings = false
    /// Development only: the real pointer is ignored while pictures are taken.
    var posing = false

    @ObservationIgnored let engine = TrackingEngine()
    @ObservationIgnored private(set) var camera: CameraSource!
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var enteredFullScreen = false
    @ObservationIgnored private var statusTime = 0.0
    @ObservationIgnored private var pointerArchery = PointerArchery()
    @ObservationIgnored private var pointerTimer: Timer?
    #if DEBUG
    @ObservationIgnored private(set) var still: StillImageSource?
    #endif

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["BOW_STUDIO"] != nil { return }
        #endif
        if let d = UserDefaults.standard.data(forKey: "records"), let r = try? JSONDecoder().decode(Records.self, from: d) { records = r }
        loadSettings()
        camera = CameraSource(queue: engine.queue) { [engine] in engine.process($0, time: $1) }
        engine.warmUp()
        watchSpaceBar()
        // Without this, macOS slows the game to one frame a second when its window is covered.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Following the player")
        engine.onSnapshot = { [weak self] in self?.receive($0) }
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if let path = env["BOW_TEST_IMAGE"] {
            still = StillImageSource(path: path, queue: engine.queue) { [engine] in engine.process($0, time: $1) }
            cameraRunning = still != nil
            phase = Phase(rawValue: env["BOW_SCREEN"] ?? "") ?? .range
            cameraExpanded = env["BOW_EXPANDED"] != nil
            showsSettings = env["BOW_SETTINGS"] != nil
            return
        }
        if env["BOW_POINTER"] != nil {
            posing = true; usePointer(); showsSettings = env["BOW_SETTINGS"] != nil; pointerPressed = env["BOW_DRAWN"] != nil
            // The game is chosen once the range has been built.
            if let m = env["BOW_MODE"] { DispatchQueue.main.asyncAfter(deadline: .now() + 16) { [self] in play(m == "levels" ? .levels : .sixty, level: Int(env["BOW_LEVEL"] ?? "") ?? 0) } }
            return
        }
        if let screen = env["BOW_SCREEN"].flatMap(Phase.init) { phase = screen; return }
        #endif
        if AVCaptureDevice.authorizationStatus(for: .video) == .authorized { startCamera() }
    }

    func requestCamera() {
        #if DEBUG
        // Pictures for the README are taken in this mode. The camera must never appear in them.
        if ProcessInfo.processInfo.environment["BOW_POINTER"] != nil { return }
        #endif
        guard camera != nil else { return }     // The hand studio runs without a camera.
        AVCaptureDevice.requestAccess(for: .video) { ok in
            DispatchQueue.main.async { if ok { self.startCamera() } else { self.phase = .denied } }
        }
    }
    private func startCamera() {
        camera.start { [self] error in
            guard error == nil else { phase = .noCamera; return }
            cameraRunning = true
            usesPointer = false; pointerTimer?.invalidate(); recenter(); phase = .range
        }
    }
    func openCameraSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
    }
    var soundOn = true { didSet { save(soundOn, "sound"); if !loading { MainActor.assumeIsolated { world?.soundOn = soundOn } } } }
    var aimHelp = true { didSet { save(aimHelp, "aimHelp"); engine.set(aimHelp: aimHelp) } }

    // MARK: Settings

    @ObservationIgnored private var loading = false
    private func save(_ on: Bool, _ key: String) { if !loading { UserDefaults.standard.set(on, forKey: key) } }
    /// Brings back the choices from last time.
    private func loadSettings() {
        loading = true; defer { loading = false }
        let d = UserDefaults.standard; d.register(defaults: ["sound": true, "aimHelp": true])
        soundOn = d.bool(forKey: "sound"); aimHelp = d.bool(forKey: "aimHelp"); swapped = d.bool(forKey: "swapped")
        if !d.bool(forKey: "knowsHow") { guide = Guide() }
    }
    func startGuide() { showsSettings = false; guide = Guide(); play(.practice) }
    func endGuide() { guide = nil; UserDefaults.standard.set(true, forKey: "knowsHow") }
    private func follow(_ a: ArcheryOutput) {
        guard var g = guide, g.step != .done else { return }
        g.update(a, time: CACurrentMediaTime())
        guard g != guide else { return }
        guide = g
        if g.step == .done { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in if self?.guide?.step == .done { self?.endGuide() } } }
    }

    /// The space bar draws while held and shoots when let go, next to the hands or the trackpad.
    private func watchSpaceBar() {
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] e in
            guard let self, e.keyCode == 49, phase == .range else { return e }
            if !e.isARepeat { if usesPointer { pointerPressed = e.type == .keyDown } else { engine.set(key: e.type == .keyDown) } }
            return nil
        }
        // The key can't be seen while another app is in front. Start over instead of shooting.
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.recenter(); self?.engine.set(key: false) }
    }
    func usePointer() {
        setExpanded(false); usesPointer = true; phase = .range
        pointerTimer?.invalidate()
        pointerTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            snapshot.archery = pointerArchery.update(time: CACurrentMediaTime(), aim: pointer, pressed: pointerPressed)
            count(snapshot.archery)
        }
    }
    /// Makes the place where the hand is now the middle of the aim.
    func recenter() { engine.restart(swapped: swapped) }
    /// For left-handed players: the right hand holds the bow.
    var swapped = false { didSet { save(swapped, "swapped"); recenter() } }

    @ObservationIgnored @MainActor private(set) lazy var world: World? = {
        guard let w = try? World() else { return nil }
        w.view.fullSpeed = usesPointer; w.soundOn = soundOn
        w.input = { [weak self] in guard let self else { return (ArcheryOutput(state: .paused), .zero) }; return (snapshot.archery, snapshot.archery.aim) }
        w.hands = { [weak self] in guard let self, !usesPointer else { return (nil, nil) }; return (snapshot.bowMotion, snapshot.stringMotion) }
        w.onLand = { [weak self] in self?.lastScore = $0; self?.popped = false; self?.landedAt = CACurrentMediaTime() }
        w.onPop = { [weak self] in self?.popped = true; self?.landedAt = CACurrentMediaTime() }
        w.onTargets = { [engine] in engine.set(targets: $0) }
        w.onBoard = { [weak self] in self?.show($0) }
        return w
    }()

    // MARK: Games

    func play(_ mode: Mode, level: Int = 0) {
        lastScore = nil; popped = false; landedAt = 0; newBest = false
        MainActor.assumeIsolated { world?.play(Game(mode, level: level, seed: UInt64.random(in: 1...(.max)))) }
    }
    private func show(_ b: Game.Board) {
        let ended = b.outcome != nil && board.outcome == nil
        board = b
        guard ended else { return }
        if b.mode == .sixty { newBest = b.score > 0 && records.add(sixty: b.score) } else if b.outcome == .won { records.won(level: b.level) }
        UserDefaults.standard.set(try? JSONEncoder().encode(records), forKey: "records")
    }

    private func receive(_ s: TrackingSnapshot) {
        guard !usesPointer else { return }
        snapshot = s
        if s.time - statusTime > 0.5 { statusTime = s.time; status = (s.handConfidence, s.cameraFPS, s.visionFPS, s.visionReady) }
        count(s.archery)
    }
    private func count(_ a: ArcheryOutput) {
        guard phase == .range else { return }
        follow(a)
        guard let p = a.shotPower else { return }
        shots += 1; lastPower = p
        MainActor.assumeIsolated { world?.shoot(power: p, aim: a.aim, target: usesPointer ? nil : a.target) }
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
