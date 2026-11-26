// swift-tools-version:5.9
import PackageDescription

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
        .target(name: "DailyCore"),
        // Agent session tracking shared by `agentctl` (the only writer) and the app (read-only):
        // schema, log parsers, Claude registry, process identity, store, prices and merge.
        // System SQLite3/notify only; no package dependencies.
        .target(name: "AgentSessionsCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "AgentControl", dependencies: ["AgentSessionsCore"]),
        // SwiftUI + AppKit app. Info.plist is embedded so EventKit's usage strings
        // are present even when launched with `swift run`; scripts/bundle.sh builds a real .app.
        .executableTarget(
            name: "DailyWorkspace",
            dependencies: ["DailyCore", "AgentSessionsCore"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                ])
            ]
        ),
        .executableTarget(name: "DailyControl"),
        .testTarget(name: "DailyCoreTests", dependencies: ["DailyCore"]),
        .testTarget(name: "AgentSessionsCoreTests", dependencies: ["AgentSessionsCore"]),
        .testTarget(name: "AgentControlTests", dependencies: ["AgentSessionsCore"]),
        // Store-level tests against fakes (`@testable import` of the executable target).
        .testTarget(name: "DailyWorkspaceTests", dependencies: ["DailyWorkspace"]),
    ]
)
