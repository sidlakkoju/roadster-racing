// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LinkCore",
    platforms: [.macOS(.v13), .iOS(.v17)],
    targets: [
        .target(name: "LinkCore", path: "PhoneRacer/Links/Core"),
        .testTarget(name: "LinkCoreTests", dependencies: ["LinkCore"], path: "Tests/LinkCoreTests"),
        .target(name: "Screens", path: "PhoneRacer/Screens"),
        .testTarget(name: "ScreensTests", dependencies: ["Screens"], path: "Tests/ScreensTests"),
    ]
)
