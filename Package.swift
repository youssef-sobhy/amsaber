// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AmSaber",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.0"),
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.2.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .executableTarget(
            name: "AmSaber",
            dependencies: ["Yams", "SwiftTerm", "Sparkle"],
            path: "Sources/AmSaber",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "AmSaberTests", dependencies: ["AmSaber"], path: "Tests/AmSaberTests"),
    ]
)
