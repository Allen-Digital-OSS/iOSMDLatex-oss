// swift-tools-version: 5.7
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
        // Markdown parsing (cmark).
        .package(url: "https://github.com/johnxnguyen/Down.git", .upToNextMajor(from: "0.11.0")),
    ],
    targets: [
        .target(
            name: "MDLatex",
            dependencies: ["Down"],
            resources: [
                .process("Resources"),                // katex_template.html
                .copy("KatexAssets"),                 // KaTeX 0.16.22, auto-render, mhchem, woff2 fonts
                .copy("Fonts"),                       // default theme face: Plus Jakarta Sans Medium (OFL 1.1)
                .copy("PrivacyInfo.xcprivacy"),       // no tracking, no data collected, no required-reason APIs
            ]
        ),
        .testTarget(
            name: "MDLatexTests",
            dependencies: ["MDLatex"],
            resources: [.process("Fixtures")] // a sample skin, and Plus Jakarta Sans faces (OFL) for the font tests
        ),
    ]
)
