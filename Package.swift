// swift-tools-version: 5.7
// MDLatex v3.1.0 - Inline math on the text baseline, single newlines as line breaks
import PackageDescription

let package = Package(
    name: "MDLatex",
    platforms: [
        .iOS(.v14)
    ],
    products: [
        .library(
            name: "MDLatex",
            targets: ["MDLatex"]
        ),
    ],
    dependencies: [
        // Add any dependencies your package requires
        .package(url: "https://github.com/johnxnguyen/Down.git", .upToNextMajor(from: "0.11.0")) // Markdown parsing
    ],
    targets: [
        .target(
            name: "MDLatex",
            dependencies: ["Down"],
            resources: [
                .process("Resources"), // Include HTML templates or other assets
                .copy("KatexAssets"),
                .copy("Fonts")  // Default-theme face: Plus Jakarta Sans Medium (OFL)
            ]
        ),
        .testTarget(
            name: "MDLatexTests",
            dependencies: ["MDLatex"],
            resources: [.process("Fixtures")] // a sample skin, and Plus Jakarta Sans faces (OFL) for the font tests
        ),
    ]
)
