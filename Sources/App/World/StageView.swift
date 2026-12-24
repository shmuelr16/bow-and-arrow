import AppKit
import Metal
import QuartzCore
import RealityKit

/// Draws a RealityKit scene at a resolution of our choosing. ARView always adds costly screen effects,
/// which left an Intel Mac at 14 frames a second; this doesn't.
@MainActor final class StageView: NSView {
    let renderer: RealityRenderer
    var onFrame: (Float) -> Void = { _ in }
    /// Picture dots per screen point.
    var sharpness: CGFloat = 1.25 { didSet { resize() } }
    /// Gives up sharpness to stay smooth, and tries for more again after a while.
    var adapts = true
    /// Hand detection runs on the same graphics chip. In camera mode the picture leaves room for it.
    var fullSpeed = true { didSet { if fullSpeed != oldValue { calm = 0; if !fullSpeed { sharpness = min(sharpness, StageView.shared) } } } }
    private static let shared: CGFloat = 0.7
    private var counted = 0, countStart = 0.0, calm = 0
    private let metal = CAMetalLayer(), device = MTLCreateSystemDefaultDevice()!, slots = DispatchSemaphore(value: 2)
    private lazy var queue = device.makeCommandQueue()!
    private var link: CADisplayLink?, last = 0.0
    #if DEBUG
    private var wanted: ((CGImage?) -> Void)?
    #endif

    init(size: NSSize) throws {
        renderer = try RealityRenderer()
        super.init(frame: NSRect(origin: .zero, size: size))
        renderer.cameraSettings.antialiasing = .multisample4X
        metal.device = device; metal.pixelFormat = .bgra8Unorm_srgb; metal.framebufferOnly = false; metal.isOpaque = true; metal.maximumDrawableCount = 3
        metal.contentsGravity = .resize; metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        wantsLayer = true; layer = metal
    }
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); resize() }
    private func resize() { metal.drawableSize = CGSize(width: max(bounds.width * sharpness, 16).rounded(), height: max(bounds.height * sharpness, 16).rounded()) }
    override func viewDidMoveToWindow() {
        link?.invalidate(); link = nil; last = 0
        guard window != nil else { return }
        resize(); link = displayLink(target: self, selector: #selector(frameDue)); link?.add(to: .main, forMode: .common)
    }

    private func adapt(_ now: Double) {
        counted += 1
        guard now - countStart > 1.5 else { return }
        let rate = Double(counted) / (now - countStart), first = countStart == 0; counted = 0; countStart = now
        guard adapts, fullSpeed, !first else { return }
        if rate < 45, sharpness > 0.7 { sharpness = max(sharpness - 0.15, 0.7); calm = 0 }
        else if rate > 56, sharpness < 1.25 { calm += 1; if calm > 8 { sharpness = min(sharpness + 0.15, 1.25); calm = 0 } }
        else { calm = 0 }
    }

    @objc private func frameDue(_ l: CADisplayLink) {
        let now = l.timestamp, dt = last == 0 ? 1.0 / 60 : min(now - last, 0.1)
        if !fullSpeed, now - last < 0.029 { return }     // 30 pictures a second, evenly spaced
        // When the graphics chip is behind, skip a frame instead of blocking the whole app.
        // With nothing to draw the renderer never reports completion, so wait for the scene.
        guard renderer.activeCamera != nil, bounds.width > 1, slots.wait(timeout: .now()) == .success else { return }
        guard let drawable = metal.nextDrawable() else { slots.signal(); return }
        last = now; onFrame(Float(dt)); adapt(now)
        let slots = slots
        do {
            #if DEBUG
            let want = wanted; wanted = nil
            #endif
            let queue = queue
            try renderer.updateAndRender(deltaTime: dt, cameraOutput: .init(.singleProjection(colorTexture: drawable.texture)), onComplete: { _ in
                #if DEBUG
                if let want { let i = Self.image(drawable.texture, queue); DispatchQueue.main.async { want(i) } }
                #endif
                drawable.present(); slots.signal()
            })
        } catch { slots.signal() }
    }

    #if DEBUG
    func picture() async -> CGImage? { await withCheckedContinuation { c in wanted = { c.resume(returning: $0) } } }
    nonisolated private static func image(_ t: any MTLTexture, _ queue: any MTLCommandQueue) -> CGImage? {
        let row = t.width * 4
        guard let b = t.device.makeBuffer(length: row * t.height, options: .storageModeShared), let c = queue.makeCommandBuffer(), let e = c.makeBlitCommandEncoder() else { return nil }
        e.copy(from: t, sourceSlice: 0, sourceLevel: 0, sourceOrigin: .init(), sourceSize: .init(width: t.width, height: t.height, depth: 1), to: b, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * t.height)
        e.endEncoding(); c.commit(); c.waitUntilCompleted()
        return CGImage(width: t.width, height: t.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)],
                       provider: CGDataProvider(data: Data(bytes: b.contents(), count: row * t.height) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    #endif
}
