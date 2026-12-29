// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AliSpi",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "AliSpi", targets: ["AliSpi"])
    ],
    targets: [
        .executableTarget(
            name: "AliSpi",
            path: "Sources/AliSpi"
        )
    ]
)
