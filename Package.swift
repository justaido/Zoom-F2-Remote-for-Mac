// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "F2Remote",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "F2Remote", targets: ["F2Remote"]),
        .library(name: "F2Kit", targets: ["F2Kit"]),
    ],
    targets: [
        // Protocol, timecode, REC log, BWF restamp and card import. No UI.
        .target(name: "F2Kit", swiftSettings: [.swiftLanguageMode(.v5)]),
        // The macOS app (SwiftUI window + menu bar).
        .executableTarget(name: "F2Remote", dependencies: ["F2Kit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "F2KitTests", dependencies: ["F2Kit"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
