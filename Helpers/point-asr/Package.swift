// swift-tools-version: 6.0
// point-asr: Point's Parakeet helper. One long-lived process keeps the model warm; Point sends it
// a recording and gets back the words, boosted toward your vocabulary. Built by ../../build.sh.
import PackageDescription

let package = Package(
    name: "point-asr",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio", revision: "7c22cc6131a618302283e6c13f92e7d66e432ddc"),
    ],
    targets: [
        .executableTarget(
            name: "point-asr",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            path: "Sources/point-asr",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
