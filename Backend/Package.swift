// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "CoachServer",
    platforms: [.macOS(.v13)],
    dependencies: [.package(url: "https://github.com/vapor/vapor.git", from: "4.110.0")],
    targets: [
        .executableTarget(name: "CoachServer", dependencies: [.product(name: "Vapor", package: "vapor")]),
        .testTarget(name: "CoachServerTests", dependencies: ["CoachServer", .product(name: "XCTVapor", package: "vapor")])
    ]
)
