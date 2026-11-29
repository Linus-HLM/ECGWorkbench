// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ECGWorkbench",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ECGWorkbench", targets: ["ECGWorkbench"]),
        .executable(name: "ecg-verify", targets: ["ECGVerify"])
    ],
    targets: [
        .target(name: "ECGCore"),
        .executableTarget(name: "ECGWorkbench", dependencies: ["ECGCore"]),
        .executableTarget(name: "ECGVerify", dependencies: ["ECGCore"])
    ],
    swiftLanguageModes: [.v5]
)
