// swift-tools-version: 6.4
import Foundation
import PackageDescription

// Upcoming Swift features every target turns on: `any` spelled out for existentials, and
// imports that must name each module whose members a file uses.
//
// NonisolatedNonsendingByDefault stays off. With it, every public `async` method of `Core`
// would run on its caller's actor, so the app's main-actor calls would read and write the
// game's files on the main thread unless each of them were marked `@concurrent`, and the
// write gate's `SerialWrites.run` body would run on that actor instead of the global executor.
let upcomingFeatures: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
    name: "SkyveCore",
    platforms: [.macOS(.v27)],
    products: [
        .library(name: "SkyveCore", targets: ["SkyveCore"]),
    ],
    targets: [
        .target(name: "SkyveCore", swiftSettings: upcomingFeatures),
        .testTarget(name: "SkyveCoreTests", dependencies: ["SkyveCore", "FixtureSupport"], swiftSettings: upcomingFeatures),

        .target(name: "FixtureSupport", dependencies: ["SkyveCore"], swiftSettings: upcomingFeatures),
        .executableTarget(name: "capture-fixtures", dependencies: ["FixtureSupport"], swiftSettings: upcomingFeatures),
        // The live apply test's one command, for Debug builds only; see its main.swift.
        .executableTarget(name: "live-apply", dependencies: ["SkyveCore", "FixtureSupport"], swiftSettings: upcomingFeatures),
        .testTarget(name: "FixtureSupportTests", dependencies: ["FixtureSupport"], swiftSettings: upcomingFeatures),
    ]
)

// The live suite in Tests/LiveFixtures/ is git-ignored and never committed. It is a target
// only when SKYVE_LIVE=1, so `tools/check.sh` and other Macs never build it. Run it with
// `SKYVE_LIVE=1 swift test --package-path SkyveCore --filter LiveFixtures`.
if ProcessInfo.processInfo.environment["SKYVE_LIVE"] == "1" {
    package.targets.append(.testTarget(name: "LiveFixtures", dependencies: ["SkyveCore", "FixtureSupport"], path: "Tests/LiveFixtures", swiftSettings: upcomingFeatures))
}
