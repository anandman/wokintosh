// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "Wokintosh", platforms: [.macOS(.v14),.iOS(.v17)],
    products: [.executable(name: "Wokintosh", targets: ["Wokintosh"])],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
        .package(url: "https://github.com/anandman/commandore-core.git", exact: "0.1.0")
    ],
    targets: [
        .target(name:"WokintoshMacTransport",dependencies:[.product(name:"CommandoreCore",package:"commandore-core")]),
        .executableTarget(name: "Wokintosh", dependencies: ["WokintoshMacTransport",
            .product(name:"CommandoreCore",package:"commandore-core"),
            .product(name:"CollectorResources",package:"commandore-core"),
            .product(name: "Sparkle", package: "Sparkle")], resources: [.process("Resources")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(name: "WokintoshMacTransportTests", dependencies: ["WokintoshMacTransport", .product(name:"CommandoreCore",package:"commandore-core")]),
        .testTarget(name: "WokintoshTests", dependencies: ["Wokintosh", .product(name:"CommandoreCore",package:"commandore-core")])
    ], swiftLanguageModes: [.v5]
)
