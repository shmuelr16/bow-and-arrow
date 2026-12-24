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
    private func save(_ path: String) async {
        let image = await withCheckedContinuation { c in view.snapshot(saveToHDR: false) { c.resume(returning: $0) } }
        guard let tiff = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { NSLog("STUDIO no image"); return }
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
