//
//  ThemeConfigurationTests.swift
//  MDLatexTests
//
//  Unit tests for the pure configuration layer:
//  `ThemeConfiguration.templateSignature` and `with(style:)`
//  (Sources/MDLatex/Config/ThemeConfiguration.swift),
//  `AnimationConfiguration` (Sources/MDLatex/Config/AnimationConfiguration.swift)
//  and `Color.toHexString` (Sources/MDLatex/Extensions/Color+Extension.swift).
//  No WebView, no template assembly.
//

import XCTest
import SwiftUI
@testable import MDLatex

final class ThemeConfigurationTests: XCTestCase {

    /// A minimal host-supplied skin.
    private let paper = RenderStyle.make("paper", css: "body.paper { color: red; }")

    // MARK: - templateSignature

    func testEqualThemesProduceTheSameSignature() {
        let a = ThemeConfiguration(backgroundColor: .black, fontColor: .white,
                                   fontSize: 16, fontFamily: "Arial")
        let b = ThemeConfiguration(backgroundColor: .black, fontColor: .white,
                                   fontSize: 16, fontFamily: "Arial")
        XCTAssertEqual(a.templateSignature, b.templateSignature)
    }

    func testSignatureChangesWithFontFamily() {
        let base = ThemeConfiguration()
        let other = ThemeConfiguration(fontFamily: "Helvetica")
        XCTAssertNotEqual(base.templateSignature, other.templateSignature)
    }

    func testSignatureChangesWithFontSize() {
        let base = ThemeConfiguration(fontSize: 16)
        let other = ThemeConfiguration(fontSize: 18)
        XCTAssertNotEqual(base.templateSignature, other.templateSignature)
    }

    func testSignatureChangesWithFontColor() {
        let base = ThemeConfiguration(fontColor: .white)
        let other = ThemeConfiguration(fontColor: Color(.sRGB, red: 1, green: 0, blue: 0, opacity: 1))
        XCTAssertNotEqual(base.templateSignature, other.templateSignature)
    }

    func testSignatureChangesWithBackgroundColor() {
        let base = ThemeConfiguration(backgroundColor: .black)
        let other = ThemeConfiguration(backgroundColor: Color(.sRGB, red: 0, green: 0, blue: 1, opacity: 1))
        XCTAssertNotEqual(base.templateSignature, other.templateSignature)
    }

    func testSignatureChangesWithStyle() {
        let base = ThemeConfiguration(style: .standard)
        XCTAssertNotEqual(base.templateSignature, base.with(style: paper).templateSignature)
    }

    /// `userInteractionEnabled` is a WebView property, not a template input —
    /// flipping it must not force a costly skeleton re-assembly.
    func testSignatureIgnoresUserInteractionEnabled() {
        let on = ThemeConfiguration(userInteractionEnabled: true)
        let off = ThemeConfiguration(userInteractionEnabled: false)
        XCTAssertEqual(on.templateSignature, off.templateSignature)
    }

    // MARK: - with(style:)

    func testWithStyleReplacesOnlyTheStyle() {
        let base = ThemeConfiguration(
            backgroundColor: Color(.sRGB, red: 0.1, green: 0.2, blue: 0.3, opacity: 1),
            fontColor: Color(.sRGB, red: 0.9, green: 0.8, blue: 0.7, opacity: 1),
            fontSize: 21,
            fontFamily: "Georgia",
            userInteractionEnabled: false,
            style: .standard
        )
        let flipped = base.with(style: paper)

        XCTAssertEqual(flipped.style, paper)
        XCTAssertEqual(flipped.fontSize, base.fontSize)
        XCTAssertEqual(flipped.fontFamily, base.fontFamily)
        XCTAssertEqual(flipped.userInteractionEnabled, base.userInteractionEnabled)
        XCTAssertEqual(flipped.fontColor.toHexString(), base.fontColor.toHexString())
        XCTAssertEqual(flipped.backgroundColor.toHexString(), base.backgroundColor.toHexString())
        XCTAssertEqual(flipped.with(style: .standard).templateSignature, base.templateSignature,
                       "round-tripping the style must return the original signature")
    }

    func testDefaultsAreStandardStyleBundledFontSixteen() {
        let theme = ThemeConfiguration()
        XCTAssertEqual(theme.style, .standard)
        XCTAssertEqual(theme.fontFamily, "PlusJakartaSans-Medium")
        XCTAssertEqual(theme.fontSize, 16)
        XCTAssertTrue(theme.userInteractionEnabled)
    }

    /// The default theme's face ships with the library, so it is served
    /// even when the host app bundles no font at all.
    func testDefaultFontIsBundledWithTheLibrary() {
        let face = MarkdownLatexView.cachedFontFace(forFamily: ThemeConfiguration().fontFamily)
        XCTAssertTrue(face.contains("url(\"mdl-resource://"), "default font must be served from the library bundle")
        XCTAssertFalse(face.contains("base64,"), "fonts are no longer inlined into every page")
        XCTAssertFalse(face.contains("local("), "default font must not fall back to system fonts")
    }

    // MARK: - Color.toHexString

    func testFullyTransparentColorIsTransparentKeyword() {
        XCTAssertEqual(Color.clear.toHexString(), "transparent")
        XCTAssertEqual(Color.clear.toHexString(includeAlpha: true), "transparent",
                       "the alpha==0 short-circuit runs before the includeAlpha branch")
        XCTAssertEqual(Color(.sRGB, red: 1, green: 0, blue: 0, opacity: 0).toHexString(),
                       "transparent")
    }

    func testOpaqueSRGBComponentsBecomeSixDigitHex() {
        XCTAssertEqual(Color(.sRGB, red: 1, green: 0, blue: 0, opacity: 1).toHexString(), "#FF0000")
        XCTAssertEqual(Color(.sRGB, red: 0, green: 1, blue: 0, opacity: 1).toHexString(), "#00FF00")
        XCTAssertEqual(Color(.sRGB, red: 0, green: 0, blue: 1, opacity: 1).toHexString(), "#0000FF")
        XCTAssertEqual(Color(.sRGB, red: 0, green: 0, blue: 0, opacity: 1).toHexString(), "#000000")
        XCTAssertEqual(Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 1).toHexString(), "#FFFFFF")
    }

    /// Channels are rounded rather than truncated, so a mid-grey does not skew
    /// one step dark (`Int(0.5 * 255)` would be 0x7F).
    func testChannelsAreRoundedNotTruncated() {
        XCTAssertEqual(Color(.sRGB, red: 0.5, green: 0.5, blue: 0.5, opacity: 1).toHexString(),
                       "#808080")
    }

    func testIncludeAlphaAppendsTheAlphaByte() {
        let opaqueRed = Color(.sRGB, red: 1, green: 0, blue: 0, opacity: 1)
        XCTAssertEqual(opaqueRed.toHexString(includeAlpha: true), "#FF0000FF")

        let halfRed = Color(.sRGB, red: 1, green: 0, blue: 0, opacity: 0.5)
        // Channels are rounded, not truncated: 0.5 * 255 = 127.5 -> 128 = 0x80.
        XCTAssertEqual(halfRed.toHexString(includeAlpha: true), "#FF000080")
        XCTAssertEqual(halfRed.toHexString(), "#FF0000",
                       "without includeAlpha the alpha channel is dropped, not the colour")
    }

    /// SwiftUI's semantic `.red` is the adaptive system red, not pure #FF0000 —
    /// asserted so a theme built from semantic colours has a documented hex.
    func testSemanticRedResolvesToTheSystemRedHex() {
        let hex = Color.red.toHexString()
        XCTAssertEqual(hex.count, 7, "expected #RRGGBB, got \(hex)")
        XCTAssertTrue(hex.hasPrefix("#FF"), "system red saturates the red channel, got \(hex)")
    }

    // MARK: - AnimationConfiguration

    func testAnimationDefaults() {
        let config = AnimationConfiguration()
        XCTAssertFalse(config.isEnabled)
        XCTAssertEqual(config.chunkRenderingDuration, 0)
        XCTAssertEqual(config.msPerWord, 40)
        if case .chunk = config.mode {} else { XCTFail("default mode must be .chunk") }
    }

    func testNegativeChunkDurationIsClampedToZero() {
        XCTAssertEqual(AnimationConfiguration(chunkRenderingDuration: -5).chunkRenderingDuration, 0)
        XCTAssertEqual(AnimationConfiguration(chunkRenderingDuration: -0.001).chunkRenderingDuration, 0)
    }

    func testNegativeMsPerWordIsClampedToZero() {
        XCTAssertEqual(AnimationConfiguration(msPerWord: -1).msPerWord, 0)
        XCTAssertEqual(AnimationConfiguration(msPerWord: Int.min).msPerWord, 0)
    }

    func testNonNegativeTimingsArePreserved() {
        let config = AnimationConfiguration(isEnabled: true,
                                            chunkRenderingDuration: 1.5,
                                            mode: .words,
                                            msPerWord: 12)
        XCTAssertTrue(config.isEnabled)
        XCTAssertEqual(config.chunkRenderingDuration, 1.5)
        XCTAssertEqual(config.msPerWord, 12)
        if case .words = config.mode {} else { XCTFail("mode must round-trip") }
    }

    /// `.token` is an explicit opt-in, so it ignores the (default-false)
    /// `isEnabled` flag; `.chunk` / `.words` still honour it.
    func testEffectiveIsEnabledIsAlwaysTrueForTokenMode() {
        XCTAssertTrue(AnimationConfiguration(isEnabled: false, mode: .token).effectiveIsEnabled)
        XCTAssertTrue(AnimationConfiguration(isEnabled: true, mode: .token).effectiveIsEnabled)
    }

    func testEffectiveIsEnabledHonoursTheFlagForChunkAndWords() {
        XCTAssertFalse(AnimationConfiguration(isEnabled: false, mode: .chunk).effectiveIsEnabled)
        XCTAssertTrue(AnimationConfiguration(isEnabled: true, mode: .chunk).effectiveIsEnabled)
        XCTAssertFalse(AnimationConfiguration(isEnabled: false, mode: .words).effectiveIsEnabled)
        XCTAssertTrue(AnimationConfiguration(isEnabled: true, mode: .words).effectiveIsEnabled)
    }
}
