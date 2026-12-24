import AVFoundation
import SwiftUI

extension Color {
    static let detect = Color(red: 0.25, green: 1, blue: 0.45)
    static let ember = Color(red: 1, green: 0.62, blue: 0.3)
}
extension ShotState {
    var label: String { rawValue.uppercased() }
    var color: Color {
        switch self { case .searching, .paused: .gray; case .aiming: .detect; case .drawing: .ember; case .released: .red }
    }
}

/// The live, mirrored camera image.
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    final class PreviewView: NSView {
        let preview: AVCaptureVideoPreviewLayer
        init(session: AVCaptureSession) {
            preview = AVCaptureVideoPreviewLayer(session: session)
            preview.videoGravity = .resizeAspect
            super.init(frame: .zero)
            wantsLayer = true; layer = preview
            if let c = preview.connection, c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = true }
        }
        required init?(coder: NSCoder) { fatalError() }
    }
    func makeNSView(context: Context) -> PreviewView { PreviewView(session: session) }
    func updateNSView(_ view: PreviewView, context: Context) {}
}

struct DetectionOverlay: View {
    let snapshot: TrackingSnapshot
    let bowSide: Side

    var body: some View {
        Canvas { g, size in
            func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: p.y * size.height) }
            let unit = max(size.height / 200, 1)
            func skeleton<J: Hashable>(_ pose: Pose<J>, _ bones: [(J, J)], line: CGFloat, dot: CGFloat, color: Color) {
                var path = Path()
                for (a, b) in bones { if let p = pose.point(a), let q = pose.point(b) { path.move(to: at(p)); path.addLine(to: at(q)) } }
                g.stroke(path, with: .color(color.opacity(0.85)), style: .init(lineWidth: line, lineCap: .round))
                for p in pose.visible {
                    let c = at(p.position), r = CGRect(x: c.x - dot, y: c.y - dot, width: dot * 2, height: dot * 2)
                    g.fill(Path(ellipseIn: r), with: .color(.white)); g.stroke(Path(ellipseIn: r), with: .color(color), lineWidth: line * 0.6)
                }
            }
            if let body = snapshot.body {
                skeleton(body, BodyJoint.bones, line: 1.5 * unit, dot: 2.2 * unit, color: .detect)
                if let b = body.bounds(padding: 0.04) {
                    let r = CGRect(x: b.minX * size.width, y: b.minY * size.height, width: b.width * size.width, height: b.height * size.height).insetBy(dx: unit * 2, dy: unit * 2)
                    g.stroke(Path(r), with: .color(.detect.opacity(0.55)), lineWidth: unit)
                    let k = min(r.width, r.height) * 0.16
                    var corners = Path()
                    for (x, y, sx, sy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1, 1), (r.minX, r.maxY, 1, -1), (r.maxX, r.maxY, -1, -1)] {
                        corners.move(to: CGPoint(x: x + k * sx, y: y)); corners.addLine(to: CGPoint(x: x, y: y)); corners.addLine(to: CGPoint(x: x, y: y + k * sy))
                    }
                    g.stroke(corners, with: .color(.detect), style: .init(lineWidth: 3 * unit, lineCap: .square))
                }
            }
            for (side, hand) in snapshot.hands {
                let color: Color = side == bowSide ? .cyan : .ember
                skeleton(hand, HandJoint.bones, line: 0.8 * unit, dot: 1.1 * unit, color: color)
                guard let b = hand.bounds(padding: 0.02) else { continue }
                let r = CGRect(x: b.minX * size.width, y: b.minY * size.height, width: b.width * size.width, height: b.height * size.height)
                g.stroke(Path(roundedRect: r, cornerRadius: 2 * unit), with: .color(color), lineWidth: 1.2 * unit)
                let text = Text("\(side == bowSide ? "BOW" : "STRING") \(Int(hand.confidence * 100))%").font(.system(size: 7 * unit, weight: .bold, design: .monospaced)).foregroundStyle(color)
                g.draw(text, at: CGPoint(x: r.midX, y: r.minY - 5 * unit))
            }
        }
        .overlay { ScanLine() }
        .allowsHitTesting(false)
    }
}

struct ScanLine: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { time in
            GeometryReader { geo in
                let t = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.5) / 3.5
                LinearGradient(colors: [.clear, .detect.opacity(0.07), .detect.opacity(0.22)], startPoint: .top, endPoint: .bottom)
                    .frame(height: geo.size.height * 0.14)
                    .offset(y: geo.size.height * (t * 1.14 - 0.14))
            }
        }.clipped()
    }
}

struct CameraWindow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let s = model.snapshot
        VStack(spacing: 0) {
            ZStack {
                Color.black
                #if DEBUG
                if let image = model.still?.current { Image(decorative: image, scale: 1).resizable().scaleEffect(x: -1) }
                else if model.cameraRunning { CameraPreview(session: model.camera.session) }
                #else
                if model.cameraRunning { CameraPreview(session: model.camera.session) }
                #endif
                DetectionOverlay(snapshot: s, bowSide: model.isRightHanded ? .left : .right)
            }
            .aspectRatio(s.aspect, contentMode: .fit)
            .overlay(alignment: .topTrailing) { buttons.padding(6) }
            status(s)
        }
        .background(.black)
        .clipShape(RoundedRectangle(cornerRadius: model.cameraExpanded ? 0 : 12))
        .overlay { if !model.cameraExpanded { RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.2)) } }
        .shadow(radius: 12)
    }

    private var buttons: some View {
        HStack(spacing: 6) {
            button(model.cameraExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                   model.cameraExpanded ? "Shrink camera" : "Expand camera to full screen") { model.setExpanded(!model.cameraExpanded) }
            button("eye.slash", "Hide camera") { model.setExpanded(false); model.cameraHidden = true }
        }
    }
    private func button(_ icon: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 11, weight: .bold)).frame(width: 26, height: 22).background(.black.opacity(0.55), in: .rect(cornerRadius: 6)) }
            .buttonStyle(.plain).foregroundStyle(.white).help(help).accessibilityLabel(help)
    }
    private func status(_ s: TrackingSnapshot) -> some View {
        let calibrating = model.phase == .calibrating
        return HStack(spacing: 8) {
            Text(!s.visionReady ? "PREPARING" : calibrating ? "CALIBRATING" : s.archery.state.label).foregroundStyle(.black).padding(.horizontal, 6).padding(.vertical, 2)
                .background(calibrating ? .cyan : s.archery.state.color, in: .rect(cornerRadius: 4))
            Text(s.body.map { "BODY \(Int($0.confidence * 100))%" } ?? "HANDS \(s.hands.count)/2").foregroundStyle(s.body == nil && s.hands.isEmpty ? .gray : .detect)
            Spacer(minLength: 0)
            Text("\(Int(s.cameraFPS.rounded())) FPS").foregroundStyle(.white)
            Text("VISION \(Int(s.visionFPS.rounded()))/s").foregroundStyle(.white.opacity(0.6))
                .help("How many times a second Vision finds your joints. Optical flow follows them on the frames in between.")
        }
        .font(.system(size: model.cameraExpanded ? 15 : 10, weight: .bold, design: .monospaced)).lineLimit(1)
        .padding(8)
    }
}
