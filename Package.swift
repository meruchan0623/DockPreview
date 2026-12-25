// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DockPreview",
    platforms: [.macOS(.v14)],
    targets: [
        .systemLibrary(name: "SingleWindowActivation"),
        .executableTarget(name: "DockPreview", dependencies: ["SingleWindowActivation"]),
        .testTarget(name: "DockPreviewTests", dependencies: ["DockPreview"])
    ],
    swiftLanguageModes: [.v5]
)
