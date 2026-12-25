import CoreGraphics
import Foundation
import Network

/// A tiny web server for one phone: one page, and a WebSocket for the live data. It lives only while the phone aims.
final class PhoneServer {
    struct Status: Equatable { var port: UInt16?, code = "", connected = false, problem: String? }
    /// What the phone shows.
    struct News {
        var aim = CGPoint.zero, arrows = 0, score = 0, state = "aiming"
        /// Counts what was hit, so the phone can shake once for each.
        var hits = 0, bullseye = false
    }

    /// Called on the main thread.
    var onChange: ((Status) -> Void)?

    private let queue = DispatchQueue(label: "phone.server", qos: .userInteractive), lock = NSLock()
    private let page: Data, wanted: UInt16, loopbackOnly: Bool
    private var listener: NWListener?, guests: [Int: Guest] = [:], nextID = 0, timer: DispatchSourceTimer?, stopped = false
    private var gate = PhoneGate(), status = Status(), triedAnyPort = false
    /// Known only to the phone that was let in last. It shows that the same phone is back.
    private var session = ""
    // Shared with the game's thread, behind the lock.
    private var aim = PhoneAim(), news = News()

    private final class Guest {
        let link: NWConnection, since: Double
        var inbox = Data(), reader: WebSocketReader?, heard: Double, told = 0.0, leaving = false
        init(_ link: NWConnection, _ now: Double) { self.link = link; since = now; heard = now }
    }
    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    init(page: Data, port: UInt16 = 48453, loopbackOnly: Bool = false) { self.page = page; wanted = port; self.loopbackOnly = loopbackOnly }

    /// `identity` runs away from the main thread. Nil means plain HTTP; an error is shown to the player.
    func start(identity: @escaping () throws -> SecIdentity?) {
        queue.async { [self] in
            guard !stopped else { return }
            status.code = gate.code
            do { try listen(identity(), port: wanted) } catch { status.problem = "The phone connection could not start (\(error.localizedDescription))." }
            tell()
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 0.25, repeating: 0.25)
            t.setEventHandler { [weak self] in self?.clean() }
            t.resume(); timer = t
        }
    }
    func stop() {
        onChange = nil
        queue.async { [self] in
            stopped = true; timer?.cancel(); timer = nil
            listener?.cancel(); listener = nil
            for g in guests.values { g.link.cancel() }
            guests = [:]
        }
    }

    // MARK: For the game, from any thread

    func read() -> PhoneReading { lock.withLock { aim.reading(at: Self.now) } }
    func recenter() { lock.withLock { aim.recenter() } }
    func rest(_ on: Bool, offset: Double) { lock.withLock { aim.rest(on, offset: offset) } }
    func show(_ n: News) { lock.withLock { news = n } }

    // MARK: On the queue

    private func listen(_ identity: SecIdentity?, port: UInt16) throws {
        let tcp = NWProtocolTCP.Options(); tcp.noDelay = true
        var tls: NWProtocolTLS.Options?
        if let identity, let id = sec_identity_create(identity) {
            let o = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(o.securityProtocolOptions, id)
            sec_protocol_options_set_min_tls_protocol_version(o.securityProtocolOptions, .TLSv12)
            sec_protocol_options_add_tls_application_protocol(o.securityProtocolOptions, "http/1.1")
            tls = o
        }
        let p = NWParameters(tls: tls, tcp: tcp)
        p.allowLocalEndpointReuse = true
        (p.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let endpoint = port == 0 ? NWEndpoint.Port.any : NWEndpoint.Port(rawValue: port)!
        let l: NWListener
        if loopbackOnly { p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: endpoint); l = try NWListener(using: p) } else { l = try NWListener(using: p, on: endpoint) }
        l.stateUpdateHandler = { [weak self, weak l] state in
            guard let self, let l, l === self.listener else { return }
            switch state {
            case .ready: self.status.port = l.port?.rawValue; self.status.problem = nil; self.tell()
            case .failed(let error):
                l.cancel(); self.listener = nil; self.status.port = nil
                // Another program may use the usual port. Any other one does as well.
                if !self.triedAnyPort { self.triedAnyPort = true; do { try self.listen(identity, port: 0); return } catch {} }
                self.status.problem = "The phone connection stopped (\(error.localizedDescription))."; self.tell()
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] in self?.arrive($0) }
        listener = l
        l.start(queue: queue)
    }

    private func arrive(_ link: NWConnection) {
        guard !stopped, guests.count < 16, case .hostPort(let host, _) = link.endpoint, case .ipv4(let ip) = host,
              let from = LocalNetwork.number("\(ip)".split(separator: "%").first.map(String.init) ?? ""), LocalNetwork.isLocal(from, networks: LocalNetwork.all()) else { link.cancel(); return }
        nextID += 1
        let id = nextID, guest = Guest(link, Self.now)
        guests[id] = guest
        link.stateUpdateHandler = { [weak self] state in
            switch state { case .failed, .cancelled: self?.gone(id); default: break }
        }
        link.start(queue: queue)
        receive(id, guest)
    }

    private func receive(_ id: Int, _ g: Guest) {
        g.link.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, ended, error in
            guard let self, self.guests[id] === g, !g.leaving else { return }
            if let data, !data.isEmpty { self.handle(data, id, g) }
            if ended || error != nil { self.gone(id) } else if self.guests[id] === g, !g.leaving { self.receive(id, g) }
        }
    }

    private func handle(_ data: Data, _ id: Int, _ g: Guest) {
        if g.reader != nil { messages(data, id, g); return }
        g.inbox += data
        switch WebRequest.read(g.inbox) {
        case .incomplete: return
        case .bad: finish(g, WebRequest.answer("400 Bad Request", body: Data()))
        case .request(let r, let rest):
            if r.path == "/ws" {
                guard let answer = r.webSocketAnswer else { finish(g, WebRequest.answer("400 Bad Request", body: Data())); return }
                g.reader = WebSocketReader(); g.inbox = Data()
                send(g, answer)
                if !rest.isEmpty { messages(rest, id, g) }
            } else if r.path == "/", r.method == "GET" {
                finish(g, WebRequest.answer("200 OK", type: "text/html; charset=utf-8", body: page))
            } else { finish(g, WebRequest.answer("404 Not Found", body: Data("Not found".utf8))) }
        }
    }

    private func messages(_ data: Data, _ id: Int, _ g: Guest) {
        guard let found = try? g.reader!.add(data) else { gone(id); return }
        var reply: Any?
        for m in found {
            switch m {
            case .close: finish(g, WebSocketReader.frame(Data([0x03, 0xE8]), kind: 8)); gone(id, cancel: false); return
            case .ping(let d): send(g, WebSocketReader.frame(d, kind: 10))
            case .text(let d):
                guard let json = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { continue }
                if gate.archer == id { if let t = follow(json, g) { reply = t } } else if let code = json["code"] as? String { knock(id, g, code, json); if g.leaving { return } }
            }
        }
        // One answer for everything that came together. The phone measures the round trip with it.
        guard let reply, Self.now - g.told > 0.045 else { return }
        g.told = Self.now
        let n = lock.withLock { news }
        say(g, ["t": reply, "x": (n.aim.x * 1000).rounded() / 1000, "y": (n.aim.y * 1000).rounded() / 1000, "n": n.arrows, "c": n.score, "s": n.state, "h": n.hits, "e": n.bullseye ? 1 : 0])
    }

    private func knock(_ id: Int, _ g: Guest, _ code: String, _ json: [String: Any]) {
        // The phone may be back before its broken connection was noticed here.
        let back = code == gate.code && !session.isEmpty && json["id"] as? String == session
        if back, let old = gate.archer, old != id { gone(old) }
        switch gate.knock(id, code: code) {
        case .welcome:
            // The position when Start was tapped is the middle. After a gap in the network the old middle stays.
            lock.withLock { if back, json["keep"] != nil { aim.resume() } else { aim = PhoneAim(start: PhoneAngles(json: json)) } }
            session = UUID().uuidString
            g.heard = Self.now
            say(g, ["ok": 1, "id": session]); status.connected = true
        case .wrongCode: say(g, ["no": "code"]); leave(g)
        case .busy: say(g, ["no": "busy"]); leave(g)
        }
        status.code = gate.code; tell()
    }

    /// Returns the phone's time stamp, to be sent back.
    private func follow(_ json: [String: Any], _ g: Guest) -> Any? {
        if json["center"] != nil { recenter(); return nil }
        if let lifted = PhonePull(json: json, key: "up"), let t = (json["t"] as? NSNumber)?.doubleValue, t.isFinite {
            lock.withLock { _ = aim.lift(lifted, time: t / 1000, arrived: Self.now) }; return nil
        }
        guard let s = PhoneSample(json: json) else { return nil }
        g.heard = Self.now
        lock.withLock { _ = aim.update(s, arrived: Self.now) }
        return json["t"]
    }

    private func say(_ g: Guest, _ json: [String: Any]) { if let d = try? JSONSerialization.data(withJSONObject: json) { send(g, WebSocketReader.frame(d)) } }
    private func send(_ g: Guest, _ data: Data) { g.link.send(content: data, completion: .contentProcessed { _ in }) }
    private func leave(_ g: Guest) { finish(g, WebSocketReader.frame(Data([0x03, 0xF0]), kind: 8)) }
    private func finish(_ g: Guest, _ data: Data) {
        g.leaving = true
        g.link.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak g] _ in
            // A moment for the last words to arrive.
            self.queue.asyncAfter(deadline: .now() + 1) { g?.link.cancel() }
        })
    }
    private func gone(_ id: Int, cancel: Bool = true) {
        guard let g = guests.removeValue(forKey: id) else { return }
        if cancel { g.link.cancel() }
        guard gate.archer == id else { return }
        lock.withLock { aim.lose() }; gate.left(id); status.connected = false; tell()
    }
    /// A phone that went silent makes room, so it can come back. Visitors who say nothing are sent away.
    private func clean() {
        let now = Self.now
        for (id, g) in guests { if gate.archer == id ? now - g.heard > 2 : now - g.since > 15 { gone(id) } }
    }
    private func tell() { let s = status; DispatchQueue.main.async { [weak self] in self?.onChange?(s) } }
}
