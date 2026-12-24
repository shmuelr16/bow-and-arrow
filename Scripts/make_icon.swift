// Draws the app icon and writes every size: swift Scripts/make_icon.swift Resources/Assets.xcassets/AppIcon.appiconset
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }

func draw(_ px: Int) -> CGImage {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)); c.clip()
    let sky = CGGradient(colorsSpace: space, colors: [color(1, 0.72, 0.36), color(0.86, 0.36, 0.33), color(0.2, 0.14, 0.34)] as CFArray, locations: [0.1, 0.5, 1])!
    c.drawLinearGradient(sky, start: CGPoint(x: 0, y: 200), end: CGPoint(x: 0, y: 924), options: [.drawsBeforeStartLocation])
    c.setFillColor(color(1, 0.88, 0.6)); c.fillEllipse(in: CGRect(x: 372, y: 322, width: 280, height: 280))
    for (x, h, shade) in [(170.0, 330.0, 0.6), (300, 250, 0.6), (740, 270, 0.6), (860, 350, 0.6), (230, 210, 0.3), (400, 150, 0.3), (640, 160, 0.3), (800, 220, 0.3)] {
        c.setFillColor(color(0.2 * shade, 0.16 * shade + 0.03, 0.22 * shade))
        for t in 0..<3 {
            let top = 170 + h - h * 0.24 * Double(t), half = h * (0.16 + 0.07 * Double(t))
            c.move(to: CGPoint(x: x, y: top)); c.addLine(to: CGPoint(x: x - half, y: top - h * 0.5)); c.addLine(to: CGPoint(x: x + half, y: top - h * 0.5)); c.fillPath()
        }
    }
    c.setFillColor(color(0.05, 0.07, 0.07)); c.fill(CGRect(x: 0, y: 0, width: 1024, height: 200))
    // Bow and arrow, tilted up to the right.
    c.translateBy(x: 500, y: 520); c.rotate(by: .pi / 5)
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0, 0, 0, 0.5)); c.setLineCap(.round)
    c.setStrokeColor(color(0.98, 0.94, 0.86)); c.setLineWidth(9)
    c.move(to: CGPoint(x: -20, y: 300)); c.addLine(to: CGPoint(x: -190, y: 0)); c.addLine(to: CGPoint(x: -20, y: -300)); c.strokePath()
    c.setStrokeColor(color(0.36, 0.17, 0.09)); c.setLineWidth(40)
    c.move(to: CGPoint(x: -20, y: 300)); c.addCurve(to: CGPoint(x: -20, y: -300), control1: CGPoint(x: 210, y: 190), control2: CGPoint(x: 210, y: -190)); c.strokePath()
    c.setShadow(offset: .zero, blur: 0)
    c.setStrokeColor(color(0.78, 0.45, 0.2)); c.setLineWidth(16)
    c.move(to: CGPoint(x: -14, y: 296)); c.addCurve(to: CGPoint(x: -14, y: -296), control1: CGPoint(x: 212, y: 188), control2: CGPoint(x: 212, y: -188)); c.strokePath()
    c.setStrokeColor(color(0.98, 0.94, 0.86)); c.setLineWidth(18)
    c.move(to: CGPoint(x: -190, y: 0)); c.addLine(to: CGPoint(x: 320, y: 0)); c.strokePath()
    c.setFillColor(color(0.98, 0.94, 0.86)); c.move(to: CGPoint(x: 400, y: 0)); c.addLine(to: CGPoint(x: 306, y: 44)); c.addLine(to: CGPoint(x: 306, y: -44)); c.fillPath()
    c.setFillColor(color(0.9, 0.25, 0.2))
    for s in [1.0, -1.0] { c.move(to: CGPoint(x: -170, y: 9 * s)); c.addLine(to: CGPoint(x: -212, y: 50 * s)); c.addLine(to: CGPoint(x: -112, y: 50 * s)); c.addLine(to: CGPoint(x: -72, y: 9 * s)); c.fillPath() }
    return c.makeImage()!
}
var entries: [String] = []
for size in [16, 32, 128, 256, 512] { for scale in [1, 2] {
    let name = "icon_\(size)x\(size)@\(scale)x.png"
    try! NSBitmapImageRep(cgImage: draw(size * scale)).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    entries.append("{\"idiom\":\"mac\",\"size\":\"\(size)x\(size)\",\"scale\":\"\(scale)x\",\"filename\":\"\(name)\"}")
} }
try! "{\"images\":[\(entries.joined(separator: ","))],\"info\":{\"author\":\"xcode\",\"version\":1}}".write(to: out.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
