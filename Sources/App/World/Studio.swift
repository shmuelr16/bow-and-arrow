#if DEBUG
import AppKit
import RealityKit

/// Development only: BOW_STUDIO=/folder photographs the hands from several angles and quits.
@MainActor final class Studio {
    private var window: NSWindow!, view: ARView!, camera = PerspectiveCamera(), root = AnchorEntity(world: .zero)

    func run(folder: String) async {
        NSApp.windows.forEach { $0.orderOut(nil) }
        view = ARView(frame: NSRect(x: 0, y: 0, width: 1400, height: 1050))
        window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view; window.orderFrontRegardless()
        view.environment.background = .color(NSColor(red: 0.16, green: 0.14, blue: 0.17, alpha: 1))
        let start = Date(), assets = await Task.detached { HandEntity.prepare() }.value
        NSLog("STUDIO hand built in %.1f s, %d vertices, %d triangles", -start.timeIntervalSinceNow, assets.mesh.positions.count, assets.mesh.indices.count / 3)
        do {
            view.environment.lighting.resource = try await EnvironmentResource(equirectangular: Sky.image(width: 512)); view.environment.lighting.intensityExponent = 1.1
            view.scene.addAnchor(root); root.addChild(camera); camera.camera.fieldOfViewInDegrees = 30
            let sun = DirectionalLight(); sun.light.color = NSColor(red: 1, green: 0.86, blue: 0.70, alpha: 1); sun.light.intensity = 3200
            sun.look(at: .zero, from: [-0.6, 1.1, 0.5], relativeTo: nil); let rim = DirectionalLight(); rim.light.color = NSColor(red: 1, green: 0.62, blue: 0.40, alpha: 1); rim.light.intensity = 1800
            rim.look(at: .zero, from: [0.8, 0.1, -0.9], relativeTo: nil); root.addChild(rim)
            let fill = DirectionalLight(); fill.light.color = NSColor(red: 1, green: 0.80, blue: 0.68, alpha: 1); fill.light.intensity = 1300
            fill.look(at: .zero, from: [-0.3, -1, 0.4], relativeTo: nil); root.addChild(fill)
            sun.shadow = .init(maximumDistance: 2, depthBias: 1); root.addChild(sun)
            let material = try HandEntity.material(assets.textures)
            let hand = try HandEntity(mesh: assets.mesh, material: material, mirrored: false), left = try HandEntity(mesh: assets.mesh, material: material, mirrored: true)
            root.addChild(hand.entity); root.addChild(left.entity); left.entity.position = [-0.22, 0, 0]
            var relaxed = HandShape(); relaxed.flex = [V3(0.1, 0.2, 0.15), V3(0.25, 0.35, 0.2), V3(0.3, 0.4, 0.22), V3(0.35, 0.45, 0.25), V3(0.4, 0.45, 0.25)]
            var fist = HandShape(); fist.flex = [V3(0.5, 0.6, 0.6), V3(1.35, 1.6, 1.0), V3(1.4, 1.65, 1.0), V3(1.4, 1.65, 1.0), V3(1.4, 1.6, 1.0)]; fist.thumbRoll = 0.4
            let c = V3(-0.012, 0, -0.085)
            let shots: [(String, HandShape, V3, V3)] = [
                ("back", relaxed, c, V3(0.02, 0.42, 0.10)), ("palm", relaxed, c, V3(0.0, -0.42, 0.06)),
                ("thumb", relaxed, c, V3(-0.36, 0.14, 0.02)), ("fingers", relaxed, V3(-0.01, 0, -0.15), V3(-0.08, 0.14, -0.19)),
                ("fist", fist, V3(-0.01, -0.01, -0.07), V3(-0.18, 0.20, -0.22)), ("knuckles", fist, V3(0, 0, -0.08), V3(0.02, 0.24, -0.10)),
                ("fingertips", relaxed, V3(-0.018, -0.03, -0.165), V3(-0.02, 0.12, -0.10)), ("both", relaxed, V3(-0.11, 0, -0.06), V3(0, 0.52, 0.32)), ("left", relaxed, V3(-0.21, 0, -0.09), V3(0.20, 0.24, -0.18))]
            for (name, shape, target, offset) in shots {
                hand.apply(shape); left.apply(shape); left.entity.isEnabled = ["both", "left"].contains(name); hand.entity.isEnabled = name != "left"; camera.look(at: target, from: target + offset, upVector: abs(offset.y) > 0.3 ? [0, 0, -1] : [0, 1, 0], relativeTo: nil)
                try await Task.sleep(for: .seconds(0.6)); await save("\(folder)/\(name).png")
            }
        } catch { NSLog("STUDIO failed: %@", "\(error)") }
        NSApp.terminate(nil)
    }
    /// Plays one shot on the real range and photographs it. With BOW_RANGE=1.
    func range(folder: String) async {
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Measuring"); defer { ProcessInfo.processInfo.endActivity(activity) }
        NSApp.windows.forEach { $0.orderOut(nil) }
        guard let world = try? World() else { return }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 750), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = world.view; window.orderFrontRegardless()
        world.view.adapts = false
        let start = Date(); await world.load(); NSLog("STUDIO range ready in %.1f s", -start.timeIntervalSinceNow)
        var state = ArcheryOutput(state: .aiming), aim = CGPoint(x: -0.25, y: 0.1); world.input = { (state, aim) }; world.onLand = { NSLog("STUDIO landed, score %d", $0) }
        func shot(_ path: String) async { if let i = await world.view.picture() { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) } }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        if ProcessInfo.processInfo.environment["BOW_BENCH"] != nil {
            func measure(_ n: String) async { await wait(1.2); let a = world.frames; await wait(2.5); NSLog("STUDIO %@: %.0f fps", n, Double(world.frames - a) / 2.5); NSLog("STUDIO    game code %.1f ms a frame", world.tickCost * 1000) }
            await measure("all")
            let r = world.testRoot, kids = Array(r.children)
            world.view.sharpness = 0.8; await measure("fewer pixels"); world.view.sharpness = 2; await measure("full Retina"); world.view.sharpness = 1.25
            for l in kids.compactMap({ $0 as? DirectionalLight }) { l.shadow = nil }; await measure("no shadow")
            let models = kids.filter { $0 is ModelEntity }
            models.dropFirst(2).prefix(120).forEach { $0.isEnabled = false }; await measure("and no trees")
            models[1].isEnabled = false; await measure("and no grass")
            models[0].isEnabled = false; await measure("and no ground")
            world.testRig.isEnabled = false; await measure("and no hands or bow")
            NSApp.terminate(nil); return
        }
        if ProcessInfo.processInfo.environment["BOW_HANDS"] != nil {
            aim = .zero; var bow = HandMotion(curl: Array(repeating: 1, count: 5)), string = HandMotion(); world.hands = { (bow, string) }
            let up = V3(0, 0.95, -0.3), toMe = V3(0, 0.3, 0.95)
            let looks: [(String, HandMotion)] = [("open", HandMotion(forward: up, back: toMe, curl: [0, 0, 0, 0, 0])), ("fist", HandMotion(forward: up, back: toMe, curl: [1, 1, 1, 1, 1])),
                ("point", HandMotion(forward: up, back: toMe, curl: [1, 0, 1, 1, 1])), ("peace", HandMotion(forward: up, back: toMe, curl: [1, 0, 0, 1, 1])), ("tilted", HandMotion(forward: V3(-0.6, 0.75, -0.25), back: V3(0, 0.3, 0.95), curl: [0.2, 0.2, 0.2, 0.2, 0.2])),
                ("ahead", HandMotion(forward: V3(0, 0.15, -0.98), back: V3(0, 1, 0.1), curl: [0.2, 0.3, 0.3, 0.3, 0.3])), ("palm", HandMotion(forward: V3(0, 0.95, -0.2), back: V3(0, -0.2, -0.97), curl: [0, 0, 0, 0, 0])),
                ("high", HandMotion(place: V3(0.12, 0.15, 0), forward: up, back: toMe, curl: [0, 0, 0, 0, 0])), ("low", HandMotion(place: V3(-0.12, -0.08, 0), forward: up, back: toMe, curl: [0, 0, 0, 0, 0]))]
            if let file = ProcessInfo.processInfo.environment["BOW_MOTIONS"], let text = try? String(contentsOfFile: file, encoding: .utf8) {
                for line in text.split(separator: "\n") {
                    let p = line.split(separator: "|"); func motion(_ s: Substring) -> HandMotion? { let v = s.split(separator: " ").compactMap { Float($0) }; return v.count == 14 ? HandMotion(place: V3(v[0], v[1], 0), forward: V3(v[2], v[3], v[4]), back: V3(v[5], v[6], v[7]), lean: v[8], curl: Array(v[9...])) : nil }
                    let b = motion(p[1]), s = motion(p[2]); world.hands = { (b, s) }; await wait(1); await shot("\(folder)/m\(p[0]).png")
                }
                NSApp.terminate(nil); return
            }
            for (n, m) in looks { string = m; await wait(0.7); await shot("\(folder)/h_\(n).png") }
            string = looks[0].1; bow = HandMotion(place: V3(0.12, 0.1, 0), lean: -0.35, curl: Array(repeating: 1, count: 5)); await wait(0.7); await shot("\(folder)/h_bowright.png")
            bow = HandMotion(place: V3(-0.15, -0.05, 0), lean: 0.3, curl: Array(repeating: 0, count: 5)); await wait(0.7); await shot("\(folder)/h_bowleft.png")
            string.curl = Array(repeating: 1, count: 5); state.state = .drawing; state.draw = 1; await wait(0.8); await shot("\(folder)/h_drawn.png")
            NSApp.terminate(nil); return
        }
        if ProcessInfo.processInfo.environment["BOW_GAMES"] != nil {
            world.onPop = { NSLog("STUDIO popped") }; aim = .zero
            for (n, g) in [("practice", Game(.practice)), ("sixty", Game(.sixty))] + Level.all.indices.map({ ("level\($0 + 1)", Game(.levels, level: $0)) }) {
                world.play(g); await wait(0.8); await shot("\(folder)/g_\(n).png")
                NSLog("STUDIO %@ %.0f fps", n, world.framesPerSecond)
            }
            world.play(Game(.practice)); await wait(0.3)
            let b = world.game.marks[1]; aim = Sight.aim(toward: b.place(at: world.game.time), eye: World.eye)
            world.shoot(power: 1, aim: aim, target: b.id); await wait(0.24); await shot("\(folder)/g_pop.png"); await wait(1.5)
            aim = .zero; world.shoot(power: 1, aim: aim, target: 0); await wait(0.5); await shot("\(folder)/g_follow1.png"); await wait(1.2); await shot("\(folder)/g_follow2.png"); await wait(2.5); await shot("\(folder)/g_back.png")
            world.play(Game(.levels, level: 5)); await wait(1)
            for _ in 0..<5 { aim = Sight.aim(toward: world.game.marks[0].place(at: world.game.time), eye: World.eye); world.shoot(power: 1, aim: aim, target: 0); await wait(2.6) }
            NSLog("STUDIO moving target in wind: %d points of 50", world.game.score); await shot("\(folder)/g_moving.png")
            NSApp.terminate(nil); return
        }
        await wait(2.5); await shot("\(folder)/1rest.png")
        state.state = .drawing; state.draw = 0.45; await wait(0.7); await shot("\(folder)/2half.png")
        state.draw = 1; aim = CGPoint(x: 0.02, y: 0.03); await wait(1.2); await shot("\(folder)/3full.png")
        world.shoot(power: 1, aim: aim); state = ArcheryOutput(state: .released); await wait(0.06); await shot("\(folder)/4loose.png")
        await wait(1.6); state.state = .aiming; await shot("\(folder)/5after.png")
        await wait(3); NSLog("STUDIO %.0f frames per second", world.framesPerSecond)
        let around: [(String, V3, V3)] = [("6bowhand", V3(-0.42, 0.20, -0.45), V3(0.06, -0.14, -0.68)), ("7front", V3(-0.10, 0.02, -1.15), V3(0.07, -0.14, -0.65)), ("8string", V3(-0.28, 0.06, -0.22), V3(0.08, -0.11, -0.42)), ("9right", V3(0.46, 0.05, -0.50), V3(0.08, -0.13, -0.58))]
        aim = .zero; state.state = .drawing; state.draw = 0.5; await wait(1)
        for (n, from, to) in around { world.lookForTesting(from: World.eye + from, at: World.eye + to); await wait(0.4); await shot("\(folder)/\(n).png") }
        NSApp.terminate(nil)
    }
    private func save(_ path: String) async {
        let image = await withCheckedContinuation { c in view.snapshot(saveToHDR: false) { c.resume(returning: $0) } }
        guard let tiff = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { NSLog("STUDIO no image"); return }
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
