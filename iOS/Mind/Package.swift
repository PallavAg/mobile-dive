// swift-tools-version: 6.2
import PackageDescription

// The model that runs on the phone itself, kept apart so the app builds and
// tests without it. Tools/prepare.sh puts Apple's package, with our patch, next to it.
let package = Package(
    name: "DiveMind",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [.library(name: "DiveMind", targets: ["DiveMind"])],
    dependencies: [
        .package(name: "CoreAIModels", path: "../CoreAIModels"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.4.0"),
    ],
    targets: [
        .target(name: "DiveMind", dependencies: [
            .product(name: "CoreAILM", package: "CoreAIModels"),
            .product(name: "Transformers", package: "swift-transformers"),
        ], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
