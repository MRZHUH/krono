// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Krono",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "KronoCore", targets: ["KronoCore"]),
        .executable(name: "Krono", targets: ["Krono"])
    ],
    targets: [
        .target(
            name: "KronoCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("IOKit")
            ]
        ),
        .executableTarget(
            name: "Krono",
            dependencies: ["KronoCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Charts"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "KronoCoreTests",
            dependencies: ["KronoCore"]
        )
    ]
)
