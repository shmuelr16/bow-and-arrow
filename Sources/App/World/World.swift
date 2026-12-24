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
    var onLand: (Int) -> Void = { _ in }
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
            try Scenery.build(into: root); try Scenery.sky(sky, around: head)
            bow = try BowEntity(); bow.entity.position = Self.bowPlace; rig.addChild(bow.entity)
            nocked = try ArrowModel.make(); rig.addChild(nocked)
            let skin = try HandEntity.material(hands.textures)
            bowHand = try HandEntity(mesh: hands.mesh, material: skin, mirrored: true); stringHand = try HandEntity(mesh: hands.mesh, material: skin, mirrored: false)
            rig.addChild(bowHand.entity); rig.addChild(stringHand.entity)
            placeBowHand(); sounds = Sounds(); ready = true
            view.onFrame = { [weak self] in self?.tick($0) }
        } catch { NSLog("The 3D range could not be built: %@", "\(error)") }
    }

    func shoot(power: Double, aim: CGPoint) {
        guard ready, let arrow = try? ArrowModel.make() else { return }
        self.aim = aim; turn(); shotDraw = max(draw, Float(power)); sinceShot = 0
        let from = nocked.transformMatrix(relativeTo: nil).columns.3, point = Self.eye + Sight.turn(aim).act(V3(0, 0, -Flight.targetDistance))
        // The flight follows the arrow's tip, so it stops where the point goes in.
        let start = V3(from.x, from.y, from.z) + normalize(point - V3(from.x, from.y, from.z)) * ArrowModel.length
        root.addChild(arrow); flying.append((arrow, Flight(from: start, toward: point, power: Float(power)))); sounds?.release(Float(power))
    }

    #if DEBUG
    private(set) var frames = 0, tickCost = 0.0
    var testRoot: Entity { root }
    var testRig: Entity { rig }
    func lookForTesting(from: V3, at: V3) { camera.look(at: at, from: from, relativeTo: nil) }
    #endif

    private func turn() { head.orientation = Sight.turn(aim, Sight.follow); rig.orientation = Sight.turn(aim) }

    func tick(_ dt: Float) {
        time += dt; sinceShot += dt
        #if DEBUG
        if Int(time / 5) != Int((time - dt) / 5) { NSLog("RANGE %.0f fps, sharpness %.2f", framesPerSecond, view.sharpness) }
        frames += 1; let began = CACurrentMediaTime(); defer { tickCost += 0.05 * (CACurrentMediaTime() - began - tickCost) }
        #endif
        if dt > 0 { framesPerSecond += 0.05 * (1 / Double(dt) - framesPerSecond) }
        let (state, goal) = input()
        let k = CGFloat(1 - exp(-dt * 14)); aim.x += (goal.x - aim.x) * k; aim.y += (goal.y - aim.y) * k; turn()
        let drawing = state.state == .drawing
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
            flying[i].flight.step(dt, target: Self.target)
            let f = flying[i].flight, e = flying[i].entity, d = normalize(f.velocity)
            e.look(at: f.position, from: f.position - d * (ArrowModel.length - (f.end == nil ? 0 : 0.09)), relativeTo: nil)
            // At its true size an arrow in the target would be one dot wide, so it gets thicker as it flies away.
            let thick = 1 + 5.5 * min(max(-f.position.z - 1, 0) / Flight.targetDistance, 1); e.scale = V3(thick, thick, 1)
            if let end = f.end {
                if case .target(let score) = end { onLand(score); sounds?.land(onTarget: true) } else { onLand(0); sounds?.land(onTarget: false) }
                stuck.append(e); if stuck.count > 14 { stuck.removeFirst().removeFromParent() }
            }
        }
        flying.removeAll { $0.flight.end != nil }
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
