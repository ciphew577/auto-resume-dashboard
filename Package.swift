// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AutoResumeDashboard",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "AutoResumeDashboard", targets: ["AutoResumeDashboard"])
    ],
    targets: [
        .executableTarget(
            name: "AutoResumeDashboard",
            path: "Sources/AutoResumeDashboard"
        )
    ]
)
