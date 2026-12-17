// swift-tools-version: 5.9
import PackageDescription

// Pure-logic SwiftPM package for the shared rule engine and persistence helpers.
// This lets you run `swift test` on a Mac without building/signing the app or system
// extension. The Xcode project (generated from project.yml) compiles Shared/ into the
// app, extension and Xcode test targets directly.

let package = Package(
    name: "RouteBarCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "RouteBarCore", targets: ["RouteBarCore"])
    ],
    targets: [
        .target(
            name: "RouteBarCore",
            path: "Shared"
        ),
        .testTarget(
            name: "RouteBarCoreTests",
            dependencies: ["RouteBarCore"],
            path: "Tests"
        )
    ]
)
