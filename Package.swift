// swift-tools-version:5.7
import PackageDescription

let package = Package(
    name: "usbguard",
    platforms: [.macOS(.v12)],
    targets: [
        .executableTarget(
            name: "usbguard",
            path: "Sources/usbguard",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("DiskArbitration"),
            ]
        )
    ]
)
