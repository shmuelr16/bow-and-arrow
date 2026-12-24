// swift-tools-version:5.9
import PackageDescription

// The game rules, hand skeleton and tests, for computers without Xcode. The Mac app is built from project.yml.
#if os(Windows)
let stand: [Target] = [.target(name: "simd", path: "Windows/Sources/simd"), .target(name: "CoreGraphics", path: "Windows/Sources/CoreGraphics")]
#else
let stand: [Target] = []
#endif
let needs = stand.map { Target.Dependency.target(name: $0.name) }

let package = Package(
    name: "BowAndArrow", platforms: [.macOS("15.0")],
    targets: stand + [
        .target(name: "Core", dependencies: needs, path: "Sources/Core", swiftSettings: [.unsafeFlags(["-O"])]),
        .testTarget(name: "CoreTests", dependencies: ["Core"] + needs, path: "Tests"),
    ]
)
