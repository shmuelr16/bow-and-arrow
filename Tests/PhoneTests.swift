import XCTest
import simd

final class PhoneTests: XCTestCase {
    /// What the browser reports for an upright phone whose back points `yaw` degrees right and `pitch` degrees up,
    /// rolled counter-clockwise by `roll`. Rounded to a tenth of a degree, as Chrome does.
    static func held(yaw: Double = 0, pitch: Double = 0, roll: Double = 0) -> PhoneAngles {
        typealias V = SIMD3<Double>
        func turn(_ degrees: Double, _ axis: V) -> simd_double3x3 { simd_double3x3(simd_quatd(angle: degrees * .pi / 180, axis: axis)) }
        // East, north and up. Straight ahead is north.
        let m = turn(-yaw, V(0, 0, 1)) * turn(pitch, V(1, 0, 0)) * turn(-roll, V(0, 1, 0)) * simd_double3x3(V(1, 0, 0), V(0, 0, 1), V(0, -1, 0))
        func at(_ row: Int, _ column: Int) -> Double { min(max(m[column - 1][row - 1], -1), 1) }
        var a, b, g: Double
        // Exactly upright, the first and the last angle turn around the same line. Browsers then report the last as 0.
        if hypot(at(1, 2), at(2, 2)) < 1e-6 { a = atan2(at(2, 1), at(1, 1)); b = at(3, 2) > 0 ? .pi / 2 : -.pi / 2; g = 0 }
        else if at(3, 3) > 0 { a = atan2(-at(1, 2), at(2, 2)); b = asin(at(3, 2)); g = atan2(-at(3, 1), at(3, 3)) }
        else { a = atan2(at(1, 2), -at(2, 2)); b = (at(3, 2) >= 0 ? .pi : -.pi) - asin(at(3, 2)); g = atan2(at(3, 1), -at(3, 3)) }
        func round(_ v: Double) -> Double { (v * 1800 / .pi).rounded() / 10 }
        if a < 0 { a += 2 * .pi }
        return PhoneAngles(alpha: round(a), beta: round(b), gamma: round(g))
    }
    /// A phone that sends 60 times a second.
    struct Rig {
        var aim: PhoneAim, n = 0, seed: UInt64 = 5
        init(start: PhoneAngles? = nil) { aim = PhoneAim(start: start) }
        var time: Double { 100 + Double(n) / 60 }
        var now: PhoneReading { aim.reading(at: time) }
        mutating func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) * 2 - 1 }
        mutating func hold(_ a: PhoneAngles) { aim.update(PhoneSample(number: n, time: Double(n) / 60, angles: a), arrived: time); n += 1 }
        mutating func hold(_ a: PhoneAngles, seconds: Double) { for _ in 0..<Int(seconds * 60) { hold(a) } }
    }

    func testMovingThePhoneMovesTheAim() {
        // Also with a start far from north, where the angles jump from 360 to 0, and with a phone that leans back.
        for (north, lean) in [(0.0, 0.0), (180, 0), (-173, -25), (91, -45)] {
            var r = Rig(start: Self.held(yaw: north, pitch: lean)); r.hold(Self.held(yaw: north, pitch: lean), seconds: 1)
            XCTAssertEqual(r.now.aim.x, 0, accuracy: 0.02); XCTAssertEqual(r.now.aim.y, 0, accuracy: 0.03)
            r.hold(Self.held(yaw: north + 8, pitch: lean), seconds: 1); XCTAssertEqual(r.now.aim.x, 8 / PhoneAim.fullYaw, accuracy: 0.03, "right"); XCTAssertEqual(r.now.aim.y, 0, accuracy: 0.03)
            r.hold(Self.held(yaw: north - 8, pitch: lean), seconds: 1); XCTAssertEqual(r.now.aim.x, -8 / PhoneAim.fullYaw, accuracy: 0.03, "left")
            r.hold(Self.held(yaw: north, pitch: lean + 5), seconds: 1); XCTAssertEqual(r.now.aim.y, -5 / PhoneAim.fullPitch, accuracy: 0.03, "up")
            r.hold(Self.held(yaw: north, pitch: lean - 5), seconds: 1); XCTAssertEqual(r.now.aim.y, 5 / PhoneAim.fullPitch, accuracy: 0.03, "down")
        }
    }
    func testRollingDoesNotMoveTheAimButLeansTheBow() {
        for (yaw, pitch) in [(0.0, 0.0), (6, 4), (-6, -30)] {
            var r = Rig(start: Self.held(yaw: yaw, pitch: pitch))
            for roll in stride(from: 0.0, through: 70, by: 0.5) { r.hold(Self.held(yaw: yaw, pitch: pitch, roll: roll)); XCTAssertEqual(r.now.aim.x, 0, accuracy: 0.03); XCTAssertEqual(r.now.aim.y, 0, accuracy: 0.03) }
            r.hold(Self.held(yaw: yaw, pitch: pitch, roll: 70), seconds: 1); XCTAssertEqual(r.now.roll, 70, accuracy: 1)
            r.hold(Self.held(yaw: yaw, pitch: pitch, roll: -40), seconds: 1); XCTAssertEqual(r.now.roll, -40, accuracy: 1); XCTAssertEqual(r.now.aim.x, 0, accuracy: 0.03)
        }
    }
    func testSteadyWhenHeldAndQuickWhenMoved() {
        var r = Rig(start: Self.held()); var most = 0.0
        for i in 0..<600 { r.hold(Self.held(yaw: r.random() * 0.35, pitch: r.random() * 0.35)); if i > 60 { most = max(most, abs(r.now.aim.x), abs(r.now.aim.y)) } }
        XCTAssertLessThan(most, 0.025, "a trembling hand")
        // A quick turn of 12 degrees in a fifth of a second.
        for i in 1...12 { r.hold(Self.held(yaw: Double(i))) }
        XCTAssertGreaterThan(r.now.yaw, 9.5, "lags behind"); r.hold(Self.held(yaw: 12), seconds: 0.15); XCTAssertEqual(r.now.yaw, 12, accuracy: 0.6)
    }
    func testTheTapOnStartIsTheMiddleAndCenterResetsIt() {
        var r = Rig(start: Self.held(yaw: 40)); r.hold(Self.held(yaw: 45), seconds: 1); XCTAssertEqual(r.now.yaw, 5, accuracy: 0.2)
        r.aim.recenter(); XCTAssertEqual(r.now.aim, .zero); r.hold(Self.held(yaw: 45), seconds: 0.5); XCTAssertEqual(r.now.yaw, 0, accuracy: 0.2)
    }
    func testPastTheEdgeTheWayBackWorksAtOnce() {
        var r = Rig(start: Self.held()); r.hold(Self.held(yaw: 60), seconds: 1); XCTAssertEqual(r.now.aim.x, 1, accuracy: 0.001)
        r.hold(Self.held(yaw: 55), seconds: 1); XCTAssertEqual(r.now.yaw, PhoneAim.fullYaw - 5, accuracy: 0.3)
    }
    func testAFlatPhoneKeepsTheAim() {
        var r = Rig(start: Self.held()); r.hold(Self.held(yaw: 5), seconds: 1); let before = r.now.aim
        r.hold(PhoneAngles(alpha: 200, beta: 2, gamma: 1), seconds: 1); XCTAssertTrue(r.now.flat); XCTAssertEqual(r.now.aim, before)
    }
    func testSlowSensorDriftIsTakenOutWithoutAJump() {
        // Two minutes with sensors that creep 0.05 degrees a second: six degrees in all.
        var r = Rig(start: Self.held()), last = 0.0
        for i in 0..<7200 { r.hold(Self.held(yaw: Double(i) / 60 * 0.05 + r.random() * 0.2)); XCTAssertLessThan(abs(r.now.aim.x - last), 0.02, "a jump"); last = r.now.aim.x }
        XCTAssertLessThan(abs(r.now.yaw), 2.5)
    }
    func testTheMiddleMovesGentlyBetweenShotsAndNeverWhileDrawing() {
        var r = Rig(start: Self.held()); r.hold(Self.held(yaw: 1.5), seconds: 1)
        r.aim.rest(false, offset: 0.08); let held = r.now.yaw; r.hold(Self.held(yaw: 1.5), seconds: 3); XCTAssertEqual(r.now.yaw, held, accuracy: 0.35)
        var last = r.now.yaw
        for _ in 0..<300 { r.aim.rest(true, offset: r.now.aim.x); r.hold(Self.held(yaw: 1.5)); XCTAssertLessThan(abs(r.now.yaw - last), 0.03, "a jump"); last = r.now.yaw }
        XCTAssertEqual(r.now.yaw, 0, accuracy: 0.2)
    }
    func testOldDataIsThrownAway() {
        var r = Rig(start: Self.held()); r.hold(Self.held(), seconds: 1)
        XCTAssertFalse(r.aim.update(PhoneSample(number: 30, time: 0.5, angles: Self.held(yaw: 9)), arrived: 101.1), "out of order")
        // The network stops for a second, then everything arrives at once.
        var used = 0
        for i in 60..<120 { if r.aim.update(PhoneSample(number: i, time: Double(i) / 60, angles: Self.held(yaw: i < 100 ? -9 : 3)), arrived: 102) { used += 1 }; XCTAssertGreaterThan(r.aim.reading(at: 102).yaw, -0.5, "an old position came through") }
        XCTAssertGreaterThan(used, 5); XCTAssertLessThan(used, 18)
    }

    // MARK: The aim on the targets, and shooting

    func testTheMagnetIsContinuousAndLeavesTheRestFree() {
        let t = [AimTarget(id: 1, aim: .zero), AimTarget(id: 2, aim: CGPoint(x: 0.3, y: 0))]
        var m = AimMagnet(), last: Double?
        for i in -1000...1000 { let x = Double(i) / 1000, p = m.pull(CGPoint(x: x, y: 0), targets: t); if let l = last { XCTAssertGreaterThanOrEqual(p.x, l - 1e-9); XCTAssertLessThan(p.x - l, 0.0025) }; last = p.x }
        XCTAssertEqual(m.pull(CGPoint(x: -0.7, y: 0.4), targets: t), CGPoint(x: -0.7, y: 0.4)); XCTAssertNil(m.target)
        let near = m.pull(CGPoint(x: 0.03, y: 0), targets: t); XCTAssertEqual(m.target, 1); XCTAssertLessThan(near.x, 0.01)
        XCTAssertEqual(m.pull(CGPoint(x: 0.03, y: 0), targets: []).x, 0.03, "help off"); XCTAssertNil(m.target)
    }
    func testOnTargetMeansTheBalloonIsHit() {
        // A balloon of 0.24 m, 8 m away.
        let radius = Double(atan(Float(0.24 / 8)) / Sight.yaw)
        for start in [0.0, 1.0] { var m = AimMagnet(); for i in 0...1000 { let x = start == 0 ? Double(i) / 1000 : 1 - Double(i) / 1000, p = m.pull(CGPoint(x: x, y: 0), targets: target); if m.target != nil { XCTAssertLessThan(p.x, radius) } } }
    }
    private func reading(_ here: Bool = true) -> PhoneReading { PhoneReading(here: here, aim: CGPoint(x: 0.02, y: 0)) }
    private let target = [AimTarget(id: 3, aim: .zero)]

    func testTheSpaceBarShootsWhileThePhoneAims() {
        var a = PhoneArchery(), shots: [Double] = []
        for i in 0..<180 { let o = a.update(time: Double(i) / 60, phone: reading(), targets: target, key: (30..<100).contains(i)); if let p = o.shotPower { shots.append(p); XCTAssertEqual(o.target, 3) }; if i == 90 { XCTAssertEqual(o.state, .drawing); XCTAssertEqual(o.draw, 1) } }
        XCTAssertEqual(shots, [1])
    }
    func testALostPhoneWhileDrawingNeverShoots() {
        var a = PhoneArchery()
        for i in 0..<400 {
            // Gone for a while in the middle of a draw. The key is let go only after the phone is back.
            let o = a.update(time: Double(i) / 60, phone: reading(!(60..<200).contains(i)), targets: target, key: (20..<260).contains(i))
            XCTAssertNil(o.shotPower); if (60..<200).contains(i) { XCTAssertEqual(o.state, .paused); XCTAssertEqual(o.draw, 0) }; if i > 200 { XCTAssertEqual(o.state, .aiming) }
        }
    }

    func testStrangeMessagesAreIgnored() {
        for bad in ["{}", "{\"n\":1}", "{\"n\":\"x\",\"t\":1,\"a\":1,\"b\":1,\"g\":1}", "{\"n\":1,\"t\":1,\"a\":1,\"b\":null,\"g\":1}", "{\"n\":1e300,\"t\":1,\"a\":1,\"b\":1,\"g\":1}", "{\"n\":1,\"t\":1,\"a\":1,\"b\":9999,\"g\":1}"] {
            XCTAssertNil(PhoneSample(json: try! JSONSerialization.jsonObject(with: Data(bad.utf8)) as! [String: Any]), bad)
        }
        var r = WebSocketReader()
        XCTAssertThrowsError(try r.add(Data([0x81, 0x02, 0x41, 0x42])), "a browser always masks")
        for _ in 0..<2000 { var r = WebSocketReader(); _ = try? r.add(Data((0..<Int.random(in: 1...40)).map { _ in UInt8.random(in: 0...255) })) }
        for _ in 0..<2000 { _ = WebRequest.read(Data((0..<60).map { _ in UInt8.random(in: 0...255) } + Array("\r\n\r\n".utf8))) }
    }

    func testGate() {
        var g = PhoneGate(); let code = g.code, wrong = code == "1111" ? "2222" : "1111"
        XCTAssertEqual(g.knock(1, code: wrong), .wrongCode); XCTAssertNil(g.archer)
        XCTAssertEqual(g.knock(1, code: code), .welcome)
        XCTAssertEqual(g.knock(2, code: code), .busy, "a second phone")
        g.left(2); XCTAssertEqual(g.archer, 1); g.left(1)
        XCTAssertEqual(g.knock(2, code: code), .welcome); g.left(2)
        for _ in 0..<PhoneGate.tries { _ = g.knock(3, code: wrong) }
        XCTAssertNotEqual(g.code, code, "guessing changes the code"); XCTAssertEqual(g.code.count, 4)
    }

    func testOnlyTheLocalNetwork() {
        let home = [LocalNetwork(name: "en0", address: LocalNetwork.number("192.168.1.20")!, mask: LocalNetwork.number("255.255.255.0")!)]
        for (a, ok) in [("192.168.1.77", true), ("127.0.0.1", true), ("192.168.2.77", false), ("8.8.8.8", false), ("10.0.0.4", false)] { XCTAssertEqual(LocalNetwork.isLocal(LocalNetwork.number(a)!, networks: home), ok, a) }
        XCTAssertNil(LocalNetwork.number("1.2.3")); XCTAssertNil(LocalNetwork.number("1.2.3.400"))
    }

    func testCertificateIsValid() throws {
        let key = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256] as CFDictionary, nil)!
        let c = try XCTUnwrap(SecCertificateCreateWithData(nil, Certificate.make(key: key, now: Date()) as CFData))
        XCTAssertEqual(SecCertificateCopySubjectSummary(c) as String?, Certificate.name)
        var trust: SecTrust?; SecTrustCreateWithCertificates(c, SecPolicyCreateSSL(true, "bowandarrow.local" as CFString), &trust)
        SecTrustSetAnchorCertificates(trust!, [c] as CFArray); SecTrustSetNetworkFetchAllowed(trust!, false)
        var error: CFError?; XCTAssertTrue(SecTrustEvaluateWithError(trust!, &error), "\(String(describing: error))")
    }

    // MARK: The real server, on this Mac only

    private func server() -> (PhoneServer, () -> PhoneServer.Status) {
        let s = PhoneServer(page: Data("<html>hello</html>".utf8), port: 0, loopbackOnly: true); var now = PhoneServer.Status()
        s.onChange = { now = $0 }; s.start { nil }
        until("server ready") { now.port != nil }
        return (s, { now })
    }
    private func until(_ what: String, _ seconds: Double = 5, _ test: () -> Bool) {
        let end = Date() + seconds; while !test(), Date() < end { RunLoop.main.run(until: Date() + 0.01) }
        XCTAssertTrue(test(), what)
    }
    private final class Phone {
        let socket: URLSessionWebSocketTask; var heard: [[String: Any]] = [], closed = false
        init(_ port: UInt16, origin: String? = nil) {
            var r = URLRequest(url: URL(string: "ws://127.0.0.1:\(port)/ws")!); r.setValue(origin ?? "http://127.0.0.1:\(port)", forHTTPHeaderField: "Origin")
            socket = URLSession.shared.webSocketTask(with: r); socket.resume(); listen()
        }
        private func listen() { socket.receive { result in DispatchQueue.main.async { [self] in
            if case .success(.string(let s)) = result { heard.append(try! JSONSerialization.jsonObject(with: Data(s.utf8)) as! [String: Any]); listen() } else { closed = true }
        } } }
        func say(_ s: String) { socket.send(.string(s)) { _ in } }
    }

    func testServerWrongCodeSecondPhoneAndLostConnection() {
        let (s, now) = server(); defer { s.stop() }
        let port = now().port!, code = now().code, wrong = code == "1111" ? "2222" : "1111"
        let bad = Phone(port); bad.say("{\"code\":\"\(wrong)\"}")
        until("wrong code refused") { bad.heard.last?["no"] as? String == "code" && bad.closed }; XCTAssertFalse(now().connected)
        let one = Phone(port); one.say("{\"code\":\"\(code)\"}")
        until("first phone") { one.heard.first?["ok"] != nil && now().connected }
        let two = Phone(port); two.say("{\"code\":\"\(code)\"}")
        until("second phone refused") { two.heard.last?["no"] as? String == "busy" && two.closed }; XCTAssertTrue(now().connected)
        // Aiming without the code does nothing.
        let sly = Phone(port); sly.say("{\"n\":999999,\"t\":1,\"a\":80,\"b\":90,\"g\":0}")
        s.show(.init(score: 27, state: "aiming"))
        // Real time stamps, like a phone. Made-up ones fall behind on a slow machine, and old readings are thrown away.
        let began = Date()
        for i in 0..<60 { one.say("{\"n\":\(i),\"t\":\(Int(Date().timeIntervalSince(began) * 1000)),\"a\":\(i < 5 ? 0 : 352),\"b\":90,\"g\":0,\"r\":8}"); RunLoop.main.run(until: Date() + 0.016) }
        until("aim arrives") { abs(s.read().yaw - 8) < 1 && s.read().here }
        XCTAssertEqual(s.read().delay ?? 0, 0.004, accuracy: 0.001)
        XCTAssertEqual(one.heard.last?["c"] as? Int, 27); XCTAssertNotNil(one.heard.last?["t"])
        // The phone falls silent without a goodbye, as in a call.
        until("counts as lost", 1.5) { !s.read().here }
        until("makes room", 4) { !now().connected && one.closed }
        let again = Phone(port); again.say("{\"code\":\"\(code)\"}"); until("comes back") { now().connected }
        again.socket.cancel(with: .goingAway, reason: nil); until("goodbye") { !now().connected }; XCTAssertFalse(s.read().here)
    }

    func testServerServesOnlyItsPage() {
        let (s, now) = server(); defer { s.stop() }
        func get(_ path: String) -> (Int, String) {
            var out: (Int, String)?
            URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:\(now().port!)\(path)")!) { d, r, _ in let v = ((r as? HTTPURLResponse)?.statusCode ?? 0, String(data: d ?? Data(), encoding: .utf8)!); DispatchQueue.main.async { out = v } }.resume()
            until("answer") { out != nil }; return out ?? (0, "")
        }
        XCTAssertEqual(get("/").0, 200); XCTAssertEqual(get("/").1, "<html>hello</html>"); XCTAssertEqual(get("/../etc/passwd").0, 404); XCTAssertEqual(get("/ws").0, 400)
        let stranger = Phone(now().port!, origin: "https://example.com"); until("another site's page is refused") { stranger.closed }
    }
}
