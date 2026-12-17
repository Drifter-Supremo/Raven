// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SmartClipboard",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "SmartClipboard", targets: ["SmartClipboard"])],
    dependencies: [
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", exact: "3.1.0"),
        .package(url: "https://github.com/groue/GRDB.swift", exact: "7.11.1")
    ],
    targets: [
        .target(name: "ClipboardCore", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        .executableTarget(
            name: "SmartClipboard",
            dependencies: ["KeyboardShortcuts", "ClipboardCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "ClipboardCoreTests", dependencies: ["ClipboardCore"])
    ]
)
