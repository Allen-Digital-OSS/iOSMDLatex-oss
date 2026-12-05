//
//  ThemeConfiguration.swift
//  MDLatex
//
//  Created by Kumar Shubham on 23/12/24.
//

import SwiftUI

/// A configuration structure for defining theme properties.
public struct ThemeConfiguration: Equatable, Hashable {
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

    /// The `Font` generated from `fontFamily` and `fontSize`.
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
    public init(
        backgroundColor: Color = .black,
        fontColor: Color = .white,
        fontSize: CGFloat = 16,
        fontFamily: String = "PlusJakartaSans-Medium",
        userInteractionEnabled: Bool = true,
        style: RenderStyle = .standard
    ) {
        self.backgroundColor = backgroundColor
        self.fontColor = fontColor
        self.fontSize = max(1, fontSize)
        self.fontFamily = fontFamily
        self.userInteractionEnabled = userInteractionEnabled
        self.style = style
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
            style: style
        )
    }

    /// Identity of every input that goes into the assembled KaTeX skeleton
    /// (`loadKatexTemplateIfNeeded`). The per-cell `ViewModel` caches the
    /// assembled template; when this changes the template is re-assembled
    /// instead of serving the first theme the cell was ever rendered with.
    var templateSignature: String {
        "\(style.signature)|\(fontFamily)|\(fontSize)|\(fontColor.toHexString())|\(backgroundColor.toHexString())"
    }
}
