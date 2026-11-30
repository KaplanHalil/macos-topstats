// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "TopStats",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "TopStats",
            path: "Sources/TopStats",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
    ]
)
