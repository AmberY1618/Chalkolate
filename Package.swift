// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Chalkolate",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "PDFInkCore"),
        .executableTarget(name: "Chalkolate", dependencies: ["PDFInkCore"], path: "Sources/PDFInk"),
        .testTarget(name: "PDFInkCoreTests", dependencies: ["PDFInkCore"]),
    ],
    swiftLanguageVersions: [.v5]
)
