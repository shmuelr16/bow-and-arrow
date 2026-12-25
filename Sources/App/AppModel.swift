import AppKit
import AVFoundation
import QuartzCore
import Observation

/// What the player controls the bow with. Exactly one at a time.
enum InputMode: String, CaseIterable, Identifiable {
    case camera, phone, trackpad
    var id: String { rawValue }
    var name: String { rawValue.capitalized }
}

@Observable final class AppModel {
    enum Phase: String { case welcome, denied, noCamera, phone, range }
    var phase = Phase.welcome
    var snapshot = TrackingSnapshot()
    var cameraRunning = false
    /// The 3D range has been built and can be shown.
    var rangeReady = false
    var cameraExpanded = false
    var cameraHidden = false
    /// Remembered for next time. On the start screen it is only a choice; nothing runs yet.
    private(set) var input = InputMode.camera { didSet { UserDefaults.standard.set(input.rawValue, forKey: "input"); tellWorld() } }
    /// The phone's connection, as the screens show it.
    private(set) var phone = PhoneStatus()
    struct PhoneStatus: Equatable { var address: String?, link: String?, code = "", connected = false, delay: Int?, problem: String? }
    private(set) var phoneReading = PhoneReading()
    /// Two thumbs on a plain page, for a phone without motion sensors. Remembered.
    var phoneThumbs = false { didSet { save(phoneThumbs, "phoneThumbs"); if !loading, phoneThumbs != oldValue, server != nil { start(.phone) } } }
    var pointer = CGPoint.zero
    var pointerPressed = false
    /// The numbers under the camera image. Refreshed twice a second so they can be read.
    var status = (hand: Float?.none, fps: 0.0, vision: 0.0, ready: false)
    var counter = ShotCounter()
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
    @ObservationIgnored private var wantsCamera = false
    @ObservationIgnored private var enteredFullScreen = false
    @ObservationIgnored private var statusTime = 0.0
    @ObservationIgnored private var pointerArchery = PointerArchery()
    /// Reads the trackpad or the phone 60 times a second.
    @ObservationIgnored private var controlTimer: Timer?
    @ObservationIgnored private var phoneArchery = PhoneArchery()
    @ObservationIgnored private var server: PhoneServer?
    @ObservationIgnored private var serverStatus = PhoneServer.Status()
    @ObservationIgnored private var phoneShownAt = 0.0
    @ObservationIgnored private var hits = (count: 0, bullseye: false)
    @ObservationIgnored private var awake: NSObjectProtocol?
    @ObservationIgnored private var targets: [AimTarget] = []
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
            input = .camera
            still = StillImageSource(path: path, queue: engine.queue) { [engine] in engine.process($0, time: $1) }
            cameraRunning = still != nil
            phase = Phase(rawValue: env["BOW_SCREEN"] ?? "") ?? .range
            cameraExpanded = env["BOW_EXPANDED"] != nil
            showsSettings = env["BOW_SETTINGS"] != nil
            return
        }
        if env["BOW_POINTER"] != nil {
            posing = true; start(.trackpad); showsSettings = env["BOW_SETTINGS"] != nil; pointerPressed = env["BOW_DRAWN"] != nil
            // The game is chosen once the range has been built.
            if let m = env["BOW_MODE"] { DispatchQueue.main.asyncAfter(deadline: .now() + 16) { [self] in play(m == "levels" ? .levels : .sixty, level: Int(env["BOW_LEVEL"] ?? "") ?? 0) } }
            return
        }
        if env["BOW_PHONE"] != nil { start(.phone); return }
        if let screen = env["BOW_SCREEN"].flatMap(Phase.init) { phase = screen; return }
        #endif
    }

    // MARK: Choosing the control

    /// Marks a choice on the start screen.
    func pick(_ mode: InputMode) { if phase == .welcome { input = mode } }
    /// Ends whatever controls the bow now and starts `mode`.
    func start(_ mode: InputMode) {
        leave(); input = mode
        switch mode {
        case .camera: wantsCamera = true; requestCamera()
        case .phone: connectPhone()
        case .trackpad: pointerArchery = PointerArchery(); phase = .range; watchControls()
        }
    }
    func backToStart() { leave(); phase = .welcome }
    /// Stops the camera, the phone's server and the timer, and forgets what they said last.
    private func leave() {
        setExpanded(false)
        controlTimer?.invalidate(); controlTimer = nil; pointerPressed = false
        wantsCamera = false; camera?.stop(); cameraRunning = false; engine.clear()
        stopPhone()
        snapshot = TrackingSnapshot(); status = (nil, 0, 0, false)
    }
    private func tellWorld() { MainActor.assumeIsolated { if let world { tell(world) } } }
    @MainActor private func tell(_ w: World) { w.view.fullSpeed = input != .camera; w.quickness = input == .phone ? 25 : 9 }

    private func watchControls() {
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.readControls() }
        RunLoop.main.add(t, forMode: .common); controlTimer = t
    }
    private func readControls() {
        let now = CACurrentMediaTime()
        switch input {
        case .camera: return
        case .trackpad: snapshot.archery = pointerArchery.update(time: now, aim: pointer, pressed: pointerPressed)
        case .phone:
            guard let server else { return }
            let r = server.read()
            snapshot.archery = phoneArchery.update(time: now, phone: r, targets: aimHelp ? targets : [])
            server.rest(!phoneArchery.drawing, offset: phoneArchery.offset)
            phoneReading = r
            let a = snapshot.archery
            server.show(.init(aim: a.aim, arrows: board.arrows ?? counter.shots, score: board.score, state: a.state.rawValue, hits: hits.count, bullseye: hits.bullseye))
            if now - phoneShownAt > 0.25 { phoneShownAt = now; showPhone() }
        }
        count(snapshot.archery)
    }

    // MARK: Phone

    /// Starts the page for the phone. The game begins when the player taps Start there.
    private func connectPhone() {
        phase = .phone
        guard let url = Bundle.main.url(forResource: "phone", withExtension: "html"), let page = try? Data(contentsOf: url) else { phone.problem = "The page for the phone is missing. Install Bow and Arrow again."; return }
        // Browsers give motion only to encrypted pages. Two thumbs need none, so that page comes without a certificate.
        let thumbs = phoneThumbs, port: UInt16 = thumbs ? 48454 : 48453
        #if DEBUG
        let s = PhoneServer(page: page, port: port, loopbackOnly: ProcessInfo.processInfo.environment["BOW_PHONE"] == "local")
        #else
        let s = PhoneServer(page: page, port: port)
        #endif
        server = s; phoneArchery = PhoneArchery()
        s.onChange = { [weak self] in self?.phoneChanged($0) }
        s.start { thumbs ? nil : try Certificate.identity() }
        watchControls()
        // Nobody touches the Mac while playing with the phone, so its screen would go dark.
        awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Playing with the phone")
    }
    private func stopPhone() {
        server?.stop(); server = nil; serverStatus = .init(); phone = PhoneStatus(); phoneReading = PhoneReading()
        if let awake { ProcessInfo.processInfo.endActivity(awake) }; awake = nil
    }
    private func phoneChanged(_ s: PhoneServer.Status) {
        guard server != nil else { return }
        #if DEBUG
        if ProcessInfo.processInfo.environment["BOW_PHONE"] == "local", let port = s.port { NSLog("PHONE %d %@", Int(port), s.code) }
        #endif
        serverStatus = s; showPhone()
        if s.connected, phase == .phone { phase = .range }
    }
    /// The Mac may join another network while the code is on the screen, so this is asked again and again.
    private func showPhone() {
        var next = PhoneStatus(code: serverStatus.code, connected: serverStatus.connected, problem: serverStatus.problem)
        if next.connected { next.delay = phoneReading.delay.map { Int(($0 * 1000).rounded()) } }
        if let port = serverStatus.port {
            if let network = LocalNetwork.all().first { next.address = "\(phoneThumbs ? "http" : "https")://\(network.text):\(port)"; next.link = next.address! + "/#" + next.code }
            else { next.problem = "This Mac is not on a network. Turn on Wi-Fi." }
        }
        #if DEBUG
        // Pictures for the README show an example, never a real address or code.
        if ProcessInfo.processInfo.environment["BOW_PHONE"] == "local" { next.address = phoneThumbs ? "http://192.0.2.10:48454" : "https://192.0.2.10:48453"; next.code = "1234"; next.link = next.address! + "/#1234" }
        #endif
        if next != phone { phone = next }
    }

    // MARK: Camera

    private func requestCamera() {
        #if DEBUG
        // Pictures for the README are taken in this mode. The camera must never appear in them.
        if ProcessInfo.processInfo.environment["BOW_POINTER"] != nil { return }
        #endif
        guard camera != nil else { return }     // The hand studio runs without a camera.
        AVCaptureDevice.requestAccess(for: .video) { ok in
            DispatchQueue.main.async {
                // Another control may have been chosen while macOS was asking.
                guard self.wantsCamera else { return }
                if ok { self.startCamera() } else { self.phase = .denied }
            }
        }
    }
    private func startCamera() {
        camera.start { [self] error in
            guard error == nil else { phase = .noCamera; return }
            cameraRunning = true
            recenter(); phase = .range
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
        input = d.string(forKey: "input").flatMap(InputMode.init) ?? .camera
        soundOn = d.bool(forKey: "sound"); aimHelp = d.bool(forKey: "aimHelp"); swapped = d.bool(forKey: "swapped"); phoneThumbs = d.bool(forKey: "phoneThumbs")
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

    /// The space bar draws while held and shoots when let go, next to the hands or the trackpad. The phone has its own string.
    private func watchSpaceBar() {
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] e in
            guard let self, e.keyCode == 49, phase == .range, input != .phone else { return e }
            if !e.isARepeat { if input == .camera { engine.set(key: e.type == .keyDown) } else { pointerPressed = e.type == .keyDown } }
            return nil
        }
        // The key can't be seen while another app is in front. Start over instead of shooting.
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if input == .camera { recenter(); engine.set(key: false) }
        }
    }
    /// Makes the place where the hand or the phone is now the middle of the aim.
    func recenter() { if input == .phone { server?.recenter() } else { engine.restart(swapped: swapped) } }
    /// For left-handed players: the right hand holds the bow.
    var swapped = false { didSet { save(swapped, "swapped"); recenter() } }

    @ObservationIgnored @MainActor private(set) lazy var world: World? = {
        guard let w = try? World() else { return nil }
        tell(w); w.soundOn = soundOn
        w.input = { [weak self] in guard let self else { return (ArcheryOutput(state: .paused), .zero) }; return (snapshot.archery, snapshot.archery.aim) }
        w.hands = { [weak self] in 
            switch self?.input {
            case .camera?: return (self!.snapshot.bowMotion, self!.snapshot.stringMotion)
            case .phone?: return (self!.phoneReading.bowMotion, nil)
            default: return (nil, nil)
            }
        }
        w.onLand = { [weak self] in if $0 > 0 { self?.hit(bullseye: $0 == 10) }; self?.lastScore = $0; self?.popped = false; self?.landedAt = CACurrentMediaTime() }
        w.onPop = { [weak self] in self?.hit(bullseye: false); self?.popped = true; self?.landedAt = CACurrentMediaTime() }
        w.onTargets = { [weak self] in self?.targets = $0; self?.engine.set(targets: $0) }
        w.onBoard = { [weak self] in self?.show($0) }
        return w
    }()

    /// The phone shakes for it.
    private func hit(bullseye: Bool) { hits = (hits.count + 1, bullseye) }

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
        // The last pictures may still be on their way after the camera was stopped.
        guard input == .camera, cameraRunning else { return }
        snapshot = s
        if s.time - statusTime > 0.5 { statusTime = s.time; status = (s.handConfidence, s.cameraFPS, s.visionFPS, s.visionReady) }
        count(s.archery)
    }
    private func count(_ a: ArcheryOutput) {
        guard phase == .range else { return }
        var a = a
        let aim = a.aim, target = input == .trackpad ? nil : a.target
        counter.count(&a) { p in MainActor.assumeIsolated { world?.shoot(power: p, aim: aim, target: target) ?? false } }
        follow(a)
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
