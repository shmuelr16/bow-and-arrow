import CoreGraphics
import Foundation
import simd

/// The sunset sky, used both as the backdrop and as the light on everything.
enum Sky {
    static let sunDirection = normalize(V3(-0.45, 0.22, -0.85))

    static func color(_ d: V3) -> V3 {
        let up = d.y
        var c = up > 0 ? simd_mix(V3(1.0, 0.60, 0.34), V3(0.55, 0.33, 0.42), V3(repeating: HandSurface.ramp(0, 0.28, up))) : simd_mix(V3(0.62, 0.38, 0.26), V3(0.26, 0.19, 0.13), V3(repeating: HandSurface.ramp(0, 0.18, -up)))
        c = simd_mix(c, V3(0.16, 0.17, 0.36), V3(repeating: HandSurface.ramp(0.2, 0.95, up)))
        let s = max(dot(d, sunDirection), 0)
        c += V3(1.0, 0.62, 0.30) * (0.55 * pow(s, 10) + 0.6 * pow(s, 90)); if s > 0.9992 { c = V3(1, 0.96, 0.85) }
        if up > 0.02 {     // thin bands of cloud
            let q = V3(d.x / (up + 0.12) * 1.1, 3, d.z / (up + 0.12) * 3.4), n = HandSkin.noise(q) * 0.55 + HandSkin.noise(q * 2.3) * 0.3 + HandSkin.noise(q * 5.1) * 0.15
            c = simd_mix(c, V3(1.0, 0.66, 0.50), V3(repeating: 0.45 * HandSurface.ramp(0.08, 0.55, n) * (1 - HandSurface.ramp(0.4, 0.9, up))))
        }
        return c
    }
    static func image(width: Int) -> CGImage {
        let h = width / 2; var b = [UInt8](repeating: 255, count: width * h * 4)
        b.withUnsafeMutableBufferPointer { p in
            let out = SendableBox(p)
            DispatchQueue.concurrentPerform(iterations: h) { y in for x in 0..<width {
                let lat = (0.5 - (Float(y) + 0.5) / Float(h)) * .pi, lon = ((Float(x) + 0.5) / Float(width) - 0.5) * 2 * .pi
                let c = simd_clamp(color(V3(sin(lon) * cos(lat), sin(lat), -cos(lon) * cos(lat))), .zero, V3(repeating: 1)) * 255, k = (y * width + x) * 4
                out.value[k] = UInt8(c.x); out.value[k + 1] = UInt8(c.y); out.value[k + 2] = UInt8(c.z)
            } }
        }
        return CGImage(width: width, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data(b) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
}
