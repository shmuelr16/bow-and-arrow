import AppKit
import RealityKit
import SwiftUI
import simd

/// The 3D archery range as seen through the player's eyes.
@MainActor final class World {
    let view: StageView
    init() throws { view = try StageView(size: NSSize(width: 1200, height: 750)) }
    /// What the controls say now, with the aim already helped toward the target.
    var input: () -> (state: ArcheryOutput, aim: CGPoint) = { (ArcheryOutput(state: .aiming), .zero) }
    var onLand: (Int) -> Void = { _ in }, onPop: () -> Void = {}
    var soundOn = true { didSet { sounds?.on = soundOn } }
    /// Where the targets are now, for the aim to settle on.
    var onTargets: ([AimTarget]) -> Void = { _ in }, onBoard: (Game.Board) -> Void = { _ in }
    private(set) var game = Game(.practice)
    private let forest = Forest()
    private var board: Game.Board?, props: [Int: Entity] = [:], supports: [Entity] = [], scraps: [(entity: Entity, velocity: V3, age: Float)] = []
    /// The arrow the camera flies along with, and how fast time runs.
    private var followed: Entity?, watchUntil: Float = 0, pace: Float = 1, lastFollow: Float = -100
    private(set) var ready = false, framesPerSecond = 0.0

    static let eye = V3(0, 1.55, 0), target = eye + V3(0, 0, -Flight.targetDistance)
    /// The bow's grip, seen from the eye with the aim straight ahead.
    private static let bowPlace = V3(0.088, -0.165, -0.70), arrowX: Float = -0.0185
    private let root = Entity(), head = Entity(), camera = PerspectiveCamera(), rig = Entity()
    private var bow: BowEntity!, nocked: Entity!, bowHand: HandEntity!, stringHand: HandEntity!, sounds: Sounds?
    private var handleGrip: Grip!, stringGrip: Grip!
    private var flying: [(entity: Entity, flight: Flight)] = [], stuck: [Entity] = []
    private var aim = CGPoint.zero, draw: Float = 0, wasDrawing = false
    private var sinceShot: Float = 9, shotDraw: Float = 0, time: Float = 0, loading = false

    func load() async {
        guard !loading else { return }
        loading = true
        do {
            let prepared = Task.detached(priority: .userInitiated) { (HandEntity.prepare(), Grip.handle(radius: 0.0155), Grip.string(radius: BowEntity.stringRadius), Sky.image(width: 2048), Sky.image(width: 512)) }
            let (hands, handle, string, sky, glow) = await prepared.value
            view.renderer.lighting.resource = try await EnvironmentResource(equirectangular: glow); view.renderer.lighting.intensityExponent = 0.9
            handleGrip = handle; stringGrip = string
            view.renderer.entities.append(root); view.renderer.activeCamera = camera; root.addChild(head); head.position = Self.eye; head.addChild(camera); root.addChild(rig); rig.position = Self.eye
            camera.camera.fieldOfViewInDegrees = Sight.fov * 180 / .pi; camera.camera.near = 0.02; camera.camera.far = 300
            func light(_ c: NSColor, _ i: Float, _ from: V3) -> DirectionalLight { let l = DirectionalLight(); l.light.color = c; l.light.intensity = i; l.look(at: .zero, from: from, relativeTo: nil); root.addChild(l); return l }
            let sun = light(NSColor(red: 1, green: 0.76, blue: 0.52, alpha: 1), 3800, V3(-0.75, 0.75, -0.35)); sun.shadow = .init(maximumDistance: 5, depthBias: 1.5)
            _ = light(NSColor(red: 1, green: 0.84, blue: 0.70, alpha: 1), 900, V3(-0.25, 0.7, 1))
            try await Props.load(); try Scenery.build(into: root); try forest.plant(into: root); Props.surroundings(into: root); try Scenery.sky(sky, around: head)
            bow = try BowEntity(); bow.entity.position = Self.bowPlace; rig.addChild(bow.entity)
            nocked = try ArrowModel.make(); rig.addChild(nocked)
            let skin = try HandEntity.material(hands.textures)
            bowHand = try HandEntity(mesh: hands.mesh, material: skin, mirrored: true); stringHand = try HandEntity(mesh: hands.mesh, material: skin, mirrored: false)
            rig.addChild(bowHand.entity); rig.addChild(stringHand.entity)
            placeBowHand(); sounds = Sounds(); sounds?.on = soundOn; ready = true; play(game)
            view.onFrame = { [weak self] in self?.tick($0) }
        } catch { NSLog("The 3D range could not be built: %@", "\(error)") }
    }

    /// Clears the range and starts a game.
    func play(_ new: Game) {
        game = new; guard ready else { return }
        (Array(props.values) + supports + stuck + flying.map(\.entity) + scraps.map(\.entity)).forEach { $0.removeFromParent() }
        props = [:]; stuck = []; flying = []; scraps = []; endFollowing()
        supports = game.marks.compactMap(Props.support); supports.forEach { root.addChild($0) }
        showMarks()
    }
    private func showMarks() {
        for m in game.marks {
            if props[m.id] == nil, let e = try? Props.make(m) { props[m.id] = e; root.addChild(e) }
            props[m.id]?.position = m.place(at: game.time)
        }
        for id in props.keys where !game.marks.contains(where: { $0.id == id }) { props.removeValue(forKey: id)?.removeFromParent() }
        onTargets(game.outcome == nil ? game.marks.map { AimTarget(id: $0.id, aim: Sight.aim(toward: $0.place(at: game.time), eye: Self.eye)) } : [])
        if board != game.board {
            if let o = game.outcome, board?.outcome == nil { sounds?.finish(good: o != .lost) }
            board = game.board; onBoard(game.board)
        }
    }

    /// The mark that is meant: the one the aim settled on, or the one under the pointer.
    private func meant(_ aim: CGPoint, _ id: Int?) -> Mark? {
        if let m = game.marks.first(where: { $0.id == id }) { return m }
        let d = Sight.turn(aim).act(V3(0, 0, -1))
        return game.marks.filter { let c = $0.place(at: game.time) - Self.eye; return length(cross(d, c)) < $0.radius * 1.3 }.min { $0.home.z > $1.home.z }
    }

    func shoot(power: Double, aim: CGPoint, target: Int? = nil) {
        guard ready, game.canShoot, followed == nil, let arrow = try? ArrowModel.make() else { return }
        self.aim = aim; turn(); shotDraw = max(draw, Float(power)); sinceShot = 0
        let from = nocked.transformMatrix(relativeTo: nil).columns.3, look = Sight.turn(aim).act(V3(0, 0, -1)), mark = meant(aim, target)
        var point = Self.eye + look * ((mark?.home.z ?? -Flight.targetDistance) / look.z)
        // The flight follows the arrow's tip, so it stops where the point goes in.
        let start = V3(from.x, from.y, from.z) + normalize(point - V3(from.x, from.y, from.z)) * ArrowModel.length
        if let mark {
            // The arrow needs a moment to get there, so it's sent to where the target will be.
            let t = Flight.duration(start, point); point += mark.place(at: game.time + t) - mark.place(at: game.time)
            if target != nil { point.x -= 0.5 * game.wind * t * t }     // Aim help allows for the wind too.
        }
        let flight = Flight(from: start, toward: point, power: Float(power), wind: game.wind)
        root.addChild(arrow); flying.append((arrow, flight)); game.shoot(); sounds?.release(Float(power))
        // Now and then the camera flies along to a bullseye.
        if game.mode != .sixty, time - lastFollow > 20, case .target(_, 10)? = flight.foretold(marks: game.marks, time: game.time) { followed = arrow; lastFollow = time; watchUntil = .infinity }
    }

    #if DEBUG
    private(set) var frames = 0, tickCost = 0.0
    var testRoot: Entity { root }
    var testRig: Entity { rig }
    func lookForTesting(from: V3, at: V3) { camera.look(at: at, from: from, relativeTo: nil) }
    #endif

    private func turn() { head.orientation = Sight.turn(aim, Sight.follow); rig.orientation = Sight.turn(aim) }

    private func endFollowing() { followed = nil; camera.transform = .identity }
    private func follow(_ dt: Float) {
        pace += ((followed != nil && watchUntil == .infinity ? 0.16 : 1) - pace) * (1 - exp(-dt * 12))
        guard let arrow = followed else { return }
        if time > watchUntil || arrow.parent == nil { endFollowing(); return }
        let p = arrow.position(relativeTo: nil), tip = V3(p.x, p.y, p.z - ArrowModel.length)
        let from = p + (watchUntil == .infinity ? V3(0.20, 0.16, 0.55) : V3(0.75, 0.30, 0.75)), old = camera.position(relativeTo: nil)
        camera.look(at: tip, from: simd_mix(old, from, V3(repeating: 1 - exp(-dt * 9))), relativeTo: nil)
    }

    func tick(_ real: Float) {
        follow(real)
        let dt = real * pace; time += dt; sinceShot += dt
        #if DEBUG
        if Int(time / 5) != Int((time - dt) / 5) { NSLog("RANGE %.0f fps, sharpness %.2f", framesPerSecond, view.sharpness) }
        frames += 1; let began = CACurrentMediaTime(); defer { tickCost += 0.05 * (CACurrentMediaTime() - began - tickCost) }
        #endif
        if real > 0 { framesPerSecond += 0.05 * (1 / Double(real) - framesPerSecond) }
        let (state, goal) = input()
        let k = CGFloat(1 - exp(-dt * 14)); aim.x += (goal.x - aim.x) * k; aim.y += (goal.y - aim.y) * k; turn()
        let drawing = state.state == .drawing, clock = game.time
        if drawing { game.begin() }
        forest.update(dt)
        game.tick(dt, paused: state.state == .paused || state.state == .searching)
        if drawing != wasDrawing { wasDrawing = drawing; if drawing { sounds?.draw() } else if sinceShot > 0.3 { sounds?.stopDraw() } }

        // The string: follows the hand while drawing, swings after a shot.
        let loaded = sinceShot > 0.75
        let eased = Float(state.draw) * (2 - Float(state.draw))      // quick at first, slower as it gets heavy
        draw += ((drawing ? eased : 0) - draw) * (1 - exp(-dt * 16))
        let swing = loaded ? draw + (drawing ? 0.004 * sin(time * 21) * draw : 0) : 0.10 * shotDraw * exp(-sinceShot * 9) * cos(sinceShot * 95)
        bow.set(draw: swing, held: loaded)
        // A small kick of the bow after the shot.
        let kick = shotDraw * exp(-sinceShot * 7) * sin(min(sinceShot * 16, .pi))
        rig.position = Self.eye + rig.orientation.act(V3(0, sin(time * 1.1) * 0.0012, -0.018 * kick))
        placeStringHand(loaded: loaded, swing: swing)

        for i in flying.indices {
            let before = flying[i].flight.popped.count
            flying[i].flight.step(dt, marks: game.marks, time: clock)
            for id in flying[i].flight.popped.dropFirst(before) { burst(id) }
            let f = flying[i].flight, e = flying[i].entity, d = normalize(f.velocity)
            e.look(at: f.position, from: f.position - d * (ArrowModel.length - (f.end == nil ? 0 : 0.09)), relativeTo: nil)
            // At its true size an arrow in the target would be one dot wide, so it gets thicker as it flies away.
            let thick = 1 + 5.5 * min(max(-f.position.z - 1, 0) / Flight.targetDistance, 1); e.scale = V3(thick, thick, 1)
            if let end = f.end {
                if case .target(let id, let score) = end {
                    game.land(score: score); onLand(score); sounds?.land(onTarget: true)
                    if let holder = props[id] { holder.position = game.marks.first { $0.id == id }!.place(at: clock + dt); e.setParent(holder, preservingWorldTransform: true) }
                } else { game.land(score: 0); if f.popped.isEmpty { onLand(0) }; sounds?.land(onTarget: false) }
                if e === followed { watchUntil = time + 1.1 }
                stuck.append(e); if stuck.count > 14 { stuck.removeFirst().removeFromParent() }
            }
        }
        flying.removeAll { $0.flight.end != nil }
        for i in scraps.indices { scraps[i].age += dt; scraps[i].velocity.y -= 5 * dt; scraps[i].velocity *= 1 - 2 * dt; scraps[i].entity.position += scraps[i].velocity * dt; scraps[i].entity.orientation *= simd_quatf(angle: dt * 9, axis: normalize(V3(1, Float(i % 3), 0.5))) }
        scraps.removeAll { if $0.age > 0.9 { $0.entity.removeFromParent(); return true }; return false }
        showMarks()
    }

    private func burst(_ id: Int) {
        guard let m = game.marks.first(where: { $0.id == id }) else { return }
        let c = m.place(at: game.time)
        for (i, e) in Props.scraps(m).enumerated() {
            let a = Float(i) * 2.4, v = V3(cos(a), sin(a * 1.7), sin(a)); e.position = c + v * m.radius * 0.7; root.addChild(e); scraps.append((e, v * 2.2, 0))
        }
        game.pop(id); sounds?.pop(); onPop()
    }

    // MARK: Hands on the bow

    /// A hand standing on its side, thumb up. Works in right-hand space; the left hand is mirrored afterwards.
    private static let upright = simd_quatf(angle: -.pi / 2, axis: V3(0, 0, 1))

    private func placeBowHand() {
        var s = handleGrip.shape; s.wrist = SIMD2(-0.80, 0.34); bowHand.apply(s, forearm: 2.6)
        let r = simd_quatf(angle: -0.42, axis: V3(0, 1, 0)) * Self.upright, at = Self.bowPlace * V3(-1, 1, 1) - r.act(handleGrip.center), q = r.vector
        bowHand.entity.position = at * V3(-1, 1, 1); bowHand.entity.orientation = simd_quatf(ix: q.x, iy: -q.y, iz: -q.z, r: q.w)
    }

    private func placeStringHand(loaded: Bool, swing: Float) {
        let nockZ = BowShape.braceZ + swing * BowShape.travel, nock = Self.bowPlace + V3(0, BowShape.nockY, nockZ)
        var hold = stringGrip.shape; hold.wrist = SIMD2(-0.24, 0.30)
        var open = HandShape(); open.flex = [V3(0.15, 0.2, 0.1), V3(0.22, 0.42, 0.22), V3(0.26, 0.46, 0.24), V3(0.32, 0.50, 0.26), V3(0.42, 0.55, 0.28)]; open.wrist = SIMD2(-0.1, 0.30)
        let onString = nock - Self.upright.act(stringGrip.center)
        nocked.isEnabled = loaded; nocked.position = nock
        // The arrow lies against the side of the bow, resting just above the hand.
        nocked.orientation = simd_quatf(from: V3(0, 0, -1), to: normalize(V3(Self.arrowX, 0, -nockZ)))
        guard !loaded else { stringHand.apply(hold); stringHand.entity.position = onString; stringHand.entity.orientation = Self.upright; return }
        // After the shot the fingers spring open, the hand goes back for an arrow and returns with it.
        let release = HandSurface.ramp(0, 0.07, sinceShot), close = HandSurface.ramp(0.52, 0.74, sinceShot)
        stringHand.apply(HandShape.mix(hold, open, release * (1 - close)))
        let left = Self.bowPlace + V3(0, BowShape.nockY, BowShape.braceZ + shotDraw * BowShape.travel) - Self.upright.act(stringGrip.center)
        let away = V3(0.24, -0.30, 0.10), back = left + V3(0.012, -0.004, 0.045) * HandSurface.ramp(0, 0.16, sinceShot)
        let p = simd_mix(back, away, V3(repeating: HandSurface.ramp(0.16, 0.42, sinceShot)))
        let restDraw = Self.bowPlace + V3(0, BowShape.nockY, BowShape.braceZ) - Self.upright.act(stringGrip.center)
        stringHand.entity.position = simd_mix(p, restDraw, V3(repeating: HandSurface.ramp(0.44, 0.74, sinceShot))); stringHand.entity.orientation = Self.upright
    }
}

struct WorldView: NSViewRepresentable {
    let world: World
    func makeNSView(context: Context) -> StageView { world.view }
    func updateNSView(_ view: StageView, context: Context) {}
}
