// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Arachnid",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Arachnid", targets: ["Arachnid"])
    ],
    targets: [
        .executableTarget(
            name: "Arachnid",
            path: "Sources/Arachnid"
        )
    ]
)
