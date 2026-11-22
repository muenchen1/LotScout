// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Auktionsarchiv",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Auktionsarchiv",
            path: "Sources/Auktionsarchiv",
            linkerSettings: [.linkedLibrary("sqlite3")]
        )
    ]
)
