// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "Wokintosh", platforms: [.macOS(.v14),.iOS(.v17)],
    products: [.executable(name: "Wokintosh", targets: ["Wokintosh"])],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
        .package(url: "https://github.com/anandman/fleetbridge.git", revision: "d9fc33d2af5e7e501274c09a8c8cf1f9aa85aa6a")
    ],
    targets: [
        .executableTarget(name: "Wokintosh", dependencies: [
            .product(name:"FleetBridgeMacTransport",package:"fleetbridge"),
            .product(name:"FleetBridgeHosting",package:"fleetbridge"),
            .product(name:"FleetBridgeCore",package:"fleetbridge"),
            .product(name:"CollectorResources",package:"fleetbridge"),
            .product(name: "Sparkle", package: "Sparkle")], resources: [.process("Resources")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(name: "WokintoshTests", dependencies: ["Wokintosh", .product(name:"FleetBridgeRuntime",package:"fleetbridge"), .product(name:"FleetBridgeCore",package:"fleetbridge")])
    ], swiftLanguageModes: [.v5]
)
