// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "intentful",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "IntentfulCore", targets: ["IntentfulCore"]),
        // The full SwiftUI app surface — linked by the Xcode app target (Intentful.xcodeproj),
        // whose @main (Sources/IntentfulApp/IntentfulApp.swift) renders it. Keeps all real UI
        // code in SwiftPM so `swift test`/snapshots stay the source of truth (Phase E1-Safari).
        .library(name: "IntentfulUI", targets: ["IntentfulUI"]),
        .executable(name: "intentful", targets: ["intentful-cli"]),
        .executable(name: "intentful-mcp", targets: ["intentful-mcp"]),
    ],
    targets: [
        .target(name: "IntentfulCore"),
        .target(name: "IntentfulIntelligence", dependencies: ["IntentfulCore"]),
        .target(name: "IntentfulUI", dependencies: ["IntentfulCore", "IntentfulIntelligence"]),
        .executableTarget(name: "intentful-cli", dependencies: ["IntentfulCore"]),
        .executableTarget(name: "intentful-bridge"),  // Native Messaging host (web-ext ↔ engine)
        .executableTarget(name: "intentful-mcp", dependencies: ["IntentfulCore"]),  // MCP relay (Claude ↔ app); Core-only by design (MCP-GATE)
        .executableTarget(name: "intentful-llm", dependencies: ["IntentfulCore", "IntentfulIntelligence"]),
        .executableTarget(name: "intentful-eval"),  // spike bench for the on-device model (eval/)
        .executableTarget(name: "IntentfulApp", dependencies: ["IntentfulUI"]),
        .executableTarget(name: "intentful-snapshot", dependencies: ["IntentfulUI"]),
        .testTarget(name: "IntentfulCoreTests", dependencies: ["IntentfulCore"]),
    ],
    swiftLanguageModes: [.v5]
)
