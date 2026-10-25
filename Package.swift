// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DiverPush",
    // async/await URLSession and the notification APIs this pairs with.
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "DiverPush", targets: ["DiverPush"]),
    ],
    targets: [
        .target(name: "DiverPush"),
        .testTarget(name: "DiverPushTests", dependencies: ["DiverPush"]),
    ]
)
