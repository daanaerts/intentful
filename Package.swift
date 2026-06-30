// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "intentful",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "IntentfulCore", targets: ["IntentfulCore"]),
        .executable(name: "intentful", targets: ["intentful-cli"]),
    ],
    targets: [
        .target(name: "IntentfulCore"),
        .target(name: "IntentfulIntelligence", dependencies: ["IntentfulCore"]),
        .target(name: "IntentfulUI", dependencies: ["IntentfulCore", "IntentfulIntelligence"]),
        .executableTarget(name: "intentful-cli", dependencies: ["IntentfulCore"]),
        .executableTarget(name: "intentful-bridge"),  // Native Messaging host (web-ext ↔ engine)
        .executableTarget(name: "intentful-llm", dependencies: ["IntentfulCore", "IntentfulIntelligence"]),
        .executableTarget(name: "intentful-eval"),  // spike bench for the on-device model (eval/)
        .executableTarget(name: "IntentfulApp", dependencies: ["IntentfulUI"]),
        .executableTarget(name: "intentful-snapshot", dependencies: ["IntentfulUI"]),
        .testTarget(name: "IntentfulCoreTests", dependencies: ["IntentfulCore"]),
    ],
    swiftLanguageModes: [.v5]
)
