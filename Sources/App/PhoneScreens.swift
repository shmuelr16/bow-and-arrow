import CoreImage.CIFilterBuiltins
import SwiftUI

/// The page to scan, the code, and what to press when the phone or the Mac asks something.
struct ConnectPhone: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let p = model.phone
        HStack(alignment: .top, spacing: 46) {
            VStack(spacing: 14) {
                Group {
                    if let link = p.link, let picture = Self.qr(link) { Image(nsImage: picture).interpolation(.none).resizable().accessibilityLabel("QR code for the phone") }
                    else if p.problem == nil { ProgressView().tint(.black) } else { Image(systemName: "wifi.exclamationmark").font(.system(size: 60)).foregroundStyle(.black) }
                }
                .frame(width: 290, height: 290).padding(18).background(.white, in: .rect(cornerRadius: 20))
                Text(p.address ?? " ").font(.system(size: 17, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                HStack(spacing: 12) {
                    Text("Code").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                    Text(p.code).font(.system(size: 44, weight: .black, design: .monospaced)).foregroundStyle(Color.ember)
                }
            }
            VStack(alignment: .leading, spacing: 18) {
                Text("Your phone is the bow").font(.system(size: 34, weight: .black, design: .rounded))
                if let problem = p.problem { Text(problem).font(.system(size: 17, weight: .bold)).foregroundStyle(Color.ember) }
                step(1, "Scan the code with your phone", "The phone and this Mac must be on the same Wi-Fi.")
                if model.phoneThumbs {
                    step(2, "Tap Start", "One thumb drags the aim. The other slides down the string and lifts to shoot.")
                    Text("This page needs no certificate, so it isn't encrypted. Use it only on your own Wi-Fi.").font(.system(size: 14)).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
                } else {
                    step(2, "Chrome says “Your connection is not private”", "Tap Advanced, then Proceed. This is expected: the page comes from this Mac and not from the internet.")
                    step(3, "Hold the phone upright, point it here and tap Start", "Where it points at that moment is the middle.")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Label("If the Mac asks about incoming connections, click Allow", systemImage: "hand.raised.fill").font(.system(size: 15, weight: .bold))
                    Text("Clicked Deny? Open System Settings, Network, Firewall, Options, and allow Bow and Arrow.").font(.system(size: 14)).foregroundStyle(.white.opacity(0.75))
                }
                .padding(14).background(.black.opacity(0.28), in: .rect(cornerRadius: 12))
                HStack(spacing: 20) {
                    BigButton(title: "Back") { model.backToStart() }
                    Button(model.phoneThumbs ? "Aim by pointing the phone" : "No motion sensors? Use two thumbs") { model.phoneThumbs.toggle() }.buttonStyle(.link).font(.system(size: 15, weight: .semibold))
                }
            }
            .frame(width: 440, alignment: .leading)
        }
        .foregroundStyle(.white).padding(34).background(.black.opacity(0.68), in: .rect(cornerRadius: 24))
    }
    private func step(_ n: Int, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(n)").font(.system(size: 17, weight: .black, design: .rounded)).foregroundStyle(.black).frame(width: 30, height: 30).background(Color.ember, in: .circle)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 18, weight: .bold, design: .rounded))
                Text(text).font(.system(size: 14)).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private static func qr(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator(); f.message = Data(text.utf8); f.correctionLevel = "M"
        guard let out = f.outputImage, let picture = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return NSImage(cgImage: picture, size: out.extent.size)
    }
}

/// Shown over the range while the phone is away.
struct PhoneLost: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Panel {
            Text("Paused").font(.title.bold())
            Text("The phone is not connected. It comes back by itself. If it doesn't, tap Start on it. The code is \(model.phone.code).")
            BigButton(title: "Show the QR code") { model.start(.phone) }
        }
    }
}

/// A small phone that moves with the real one, in the place of the camera picture.
struct PhoneWindow: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let r = model.phoneReading, a = model.snapshot.archery
        VStack(spacing: 0) {
            phone(a.draw)
                .rotationEffect(.degrees(-r.roll))
                .rotation3DEffect(.degrees(-r.pitch * 1.6), axis: (1, 0, 0), perspective: 0.6)
                .rotation3DEffect(.degrees(-r.yaw * 1.6), axis: (0, 1, 0), perspective: 0.6)
                .opacity(r.here ? 1 : 0.4).frame(width: 210, height: 176)
            HStack {
                Text(r.here ? "CONNECTED" : "NO PHONE").foregroundStyle(.black).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(r.here ? Color.detect : .gray, in: .rect(cornerRadius: 4))
                Spacer()
                Text(model.phone.delay.map { "\($0) ms" } ?? "– ms").foregroundStyle(.white)
                    .help("The measured time from the phone to this Mac: half of a round trip.")
            }
            .font(.system(size: 12, weight: .bold, design: .monospaced)).padding(8).frame(width: 210)
        }
        .background(.black.opacity(0.72), in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.2)) }
    }
    private func phone(_ power: Double) -> some View {
        RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.2)).frame(width: 70, height: 140)
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(Color(white: 0.62), lineWidth: 2) }
            .overlay { RoundedRectangle(cornerRadius: 7).fill(Color(red: 0.05, green: 0.08, blue: 0.09)).padding(6) }
            .overlay(alignment: .bottom) { Rectangle().fill(Color.ember.opacity(0.85)).frame(width: 58, height: 128 * power).clipShape(.rect(cornerRadius: 7)).padding(.bottom, 6) }
            .overlay { Text("\(Int(power * 100))%").font(.system(size: 17, weight: .heavy)).monospacedDigit().foregroundStyle(.white) }
            .overlay(alignment: .top) { Circle().fill(Color(white: 0.5)).frame(width: 5, height: 5).padding(.top, 10) }
    }
}

extension PhoneReading {
    /// The bow in the game leans and shifts with the phone. The hand around it stays closed.
    var bowMotion: HandMotion? {
        guard here else { return nil }
        return HandMotion(place: V3(Float(yaw) * 0.004, Float(pitch) * 0.004, 0), lean: Float(roll * .pi / 180), curl: Array(repeating: 1, count: 5))
    }
}
