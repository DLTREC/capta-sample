// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Capta",
    platforms: [.macOS("14.2")],
    targets: [
        .executableTarget(
            name: "Capta",
            path: "Sources/Capta"
        )
    ]
)
