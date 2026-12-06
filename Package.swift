// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Kosha",
    platforms: [.macOS(.v15)],
    targets: [
        // The backup engine: scanning, OneDrive name rules, copying, schedule,
        // history. Foundation only, so the tests run without the app.
        .target(name: "KoshaKit"),
        .executableTarget(
            name: "Kosha",
            dependencies: ["KoshaKit"],
            // App code runs on the main thread unless it says otherwise.
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        // The engine's checks as a plain program: the Command Line Tools on
        // some Macs ship without Swift Testing or XCTest. tools/check.sh runs it.
        .executableTarget(name: "KoshaChecks", dependencies: ["KoshaKit"], path: "Tests/KoshaChecks"),
    ]
)
