// swift-tools-version:5.9
import PackageDescription

/// Every target compiles with complete Sendable and actor-isolation checking, so data races are diagnosed at
/// build time in the Swift 5 language mode and the code base stays ready for the Swift 6 language mode.
let strictConcurrency: [SwiftSetting] = [.enableUpcomingFeature("StrictConcurrency")]

let package = Package(
    name: "DailyWorkspace",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "DailyWorkspace", targets: ["DailyWorkspace"]),
        .executable(name: "daily", targets: ["DailyControl"]),
        .executable(name: "agentctl", targets: ["AgentControl"]),
    ],
    targets: [
        // Pure Foundation logic: caret physics, vault file layer, tasks, date templates.
        .target(name: "DailyCore", swiftSettings: strictConcurrency),
        // Agent session tracking shared by `agentctl` (the only writer) and the app (read-only):
        // schema, log parsers, Claude registry, process identity, store, prices and merge.
        // System SQLite3/notify only; no package dependencies.
        .target(
            name: "AgentSessionsCore", swiftSettings: strictConcurrency, linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "AgentControl", dependencies: ["AgentSessionsCore"], swiftSettings: strictConcurrency),
        // SwiftUI + AppKit app. Info.plist is embedded so EventKit's usage strings
        // are present even when launched with `swift run`; scripts/bundle.sh builds a real .app.
        .executableTarget(
            name: "DailyWorkspace",
            dependencies: ["DailyCore", "AgentSessionsCore"],
            swiftSettings: strictConcurrency,
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                ])
            ]
        ),
        .executableTarget(name: "DailyControl", swiftSettings: strictConcurrency),
        .testTarget(name: "DailyCoreTests", dependencies: ["DailyCore"], swiftSettings: strictConcurrency),
        .testTarget(
            name: "AgentSessionsCoreTests", dependencies: ["AgentSessionsCore"], swiftSettings: strictConcurrency),
        .testTarget(name: "AgentControlTests", dependencies: ["AgentSessionsCore"], swiftSettings: strictConcurrency),
        // Store-level tests against fakes (`@testable import` of the executable target).
        .testTarget(
            name: "DailyWorkspaceTests", dependencies: ["DailyWorkspace"], swiftSettings: strictConcurrency),
    ]
)
