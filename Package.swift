// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TermiteMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "TermiteMacCore", targets: ["TermiteMacCore"]),
        .executable(name: "TermiteMac", targets: ["TermiteMac"])
    ],
    targets: [
        .target(
            name: "TermiteMacCore",
            path: "Sources/TermiteMacCore",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "TermiteMac",
            dependencies: ["TermiteMacCore"],
            path: "Sources/TermiteMac",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("IOKit")
            ]
        ),
        .testTarget(
            name: "TermiteMacTests",
            dependencies: ["TermiteMacCore"],
            path: "Tests/TermiteMacTests"
        )
    ]
)
