//
//  ThemeConfiguration.swift
//  MDLatex
//
//  Created by Kumar Shubham on 23/12/24.
//

import SwiftUI

/// How a reply looks (colours, font, skin) and what its page may load.
///
/// A value type: keep one per screen (`static let` is fine) and derive
/// per-message variants with `with(style:)`.
public struct ThemeConfiguration: Equatable, Hashable, Sendable {
    /// The background color of the theme.
    public let backgroundColor: Color

    /// The font color of the theme.
    public let fontColor: Color

    /// The size of the font.
    /// Always greater than zero — the initializer clamps to `max(1, fontSize)`.
    public let fontSize: CGFloat

    /// The custom font family name used in the theme.
    /// Defaults to "PlusJakartaSans-Medium", which ships with the library.
    public let fontFamily: String

    /// Indicates whether user interaction is enabled.
    public let userInteractionEnabled: Bool

    /// How the reply is drawn: `.standard`, or a skin the host supplies.
    /// Defaults to `.standard`. See `RenderStyle`.
    public let style: RenderStyle

    /// Whether reply images may load from `https:` URLs. Defaults to `true`.
    ///
    /// Rendered content is often untrusted (chat or model output), and a
    /// remote image is a request to a server the content chose: it reveals
    /// that the reply was shown, and a URL can carry text out of it
    /// (`![](https://example.com/?q=…)`). Set `false` to allow only
    /// `data:` images and your skin's own files; the page's CSP then
    /// refuses every remote image and CSS `url()`.
    public let allowsRemoteImages: Bool

    /// A SwiftUI `Font` for `fontFamily` at `fontSize`, for native text
    /// next to a reply. MDLatex serves `fontFamily` to its WebView itself;
    /// for this `Font` to match, the family must also be registered with
    /// the app (`UIAppFonts` or `CTFontManagerRegisterFontsForURL`).
    public var font: Font {
        Font.custom(fontFamily, size: fontSize)
    }

    /// Creates a new `ThemeConfiguration`.
    /// - Parameters:
    ///   - backgroundColor: The background color of the theme. Defaults to `.black`.
    ///   - fontColor: The font color of the theme. Defaults to `.white`.
    ///   - fontSize: The size of the font. Defaults to `16`. Clamped to `max(1, fontSize)`.
    ///   - fontFamily: The custom font family name. Defaults to "PlusJakartaSans-Medium" (bundled).
    ///   - userInteractionEnabled: A Boolean indicating whether user interaction is enabled. Defaults to `true`.
    ///   - style: How the reply is drawn. Defaults to `.standard`.
    ///   - allowsRemoteImages: Whether reply images may load over `https:`. Defaults to `true`.
    public init(
        backgroundColor: Color = .black,
        fontColor: Color = .white,
        fontSize: CGFloat = 16,
        fontFamily: String = "PlusJakartaSans-Medium",
        userInteractionEnabled: Bool = true,
        style: RenderStyle = .standard,
        allowsRemoteImages: Bool = true
    ) {
        self.backgroundColor = backgroundColor
        self.fontColor = fontColor
        self.fontSize = max(1, fontSize)
        self.fontFamily = fontFamily
        self.userInteractionEnabled = userInteractionEnabled
        self.style = style
        self.allowsRemoteImages = allowsRemoteImages
    }

    /// Returns a copy with a different `style`, keeping every other field.
    /// Convenience for hosts that keep one chat theme and flip the style
    /// per message (e.g. from the reply's actor type).
    public func with(style: RenderStyle) -> ThemeConfiguration {
        ThemeConfiguration(
            backgroundColor: backgroundColor,
            fontColor: fontColor,
            fontSize: fontSize,
            fontFamily: fontFamily,
            userInteractionEnabled: userInteractionEnabled,
            style: style,
            allowsRemoteImages: allowsRemoteImages
        )
    }

    /// Identity of every input that goes into the assembled KaTeX skeleton
    /// (`loadKatexTemplateIfNeeded`). The per-cell `ViewModel` caches the
    /// assembled template; when this changes the template is re-assembled
    /// instead of serving the first theme the cell was ever rendered with.
    var templateSignature: String {
        "\(style.signature)|\(fontFamily)|\(fontSize)|\(fontColor.toHexString())|\(backgroundColor.toHexString())|\(allowsRemoteImages)"
    }
}
