//
//  MarkdownLatexView+Font+CSS.swift
//  MDLatex
//
//  Created by Kumar shubham on 24/12/24.
//

import SwiftUI

// MARK: - Font & CSS Helpers
extension MarkdownLatexView {
    /// Tries to embed a custom TTF font in the KaTeX template
    func loadCustomFont() -> String {
        if let fontURL = Bundle.main.url(forResource: themeConfig.fontFamily, withExtension: "ttf"),
           let fontData = try? Data(contentsOf: fontURL) {
            let base64Font = fontData.base64EncodedString()
            return """
            @font-face {
                font-family: '\(themeConfig.fontFamily)';
                src: url(data:font/truetype;charset=utf-8;base64,\(base64Font)) format('truetype');
                font-weight: normal;
                font-style: normal;
            }
            """
        } else {
            debugPrint("Warning: Unable to load font \(themeConfig.fontFamily). Using system fonts.")
            return """
            @font-face {
                font-family: '\(themeConfig.fontFamily)';
                src: local('-apple-system'), local('BlinkMacSystemFont'), local('Arial');
            }
            """
        }
    }
    
    /// Generates CSS <style> for body color, background, font-size, etc.
    func generateStyles(fontFace: String) -> String {
        let fontColor = themeConfig.fontColor.toHexString()
        let backgroundColor = themeConfig.backgroundColor == .clear
            ? "transparent"
            : themeConfig.backgroundColor.toHexString()
        let fontSize = themeConfig.fontSize
        let fontFamily = themeConfig.fontFamily
        
        return """
        \(fontFace)
        body {
            color: \(fontColor);
            background-color: \(backgroundColor);
            font-size: \(fontSize)px;
            font-family: '\(fontFamily)';
            margin: 0;
            box-sizing: border-box;
            word-wrap: break-word;
            overflow-wrap: break-word;
        }
        """
    }
    
    /// Escapes special characters before the content is interpolated into a
    /// JavaScript **template literal** (`` `...${escaped}...` ``).
    ///
    /// Backslash MUST be escaped first. Critically we also escape `$`: inside a
    /// template literal `${...}` is interpolation, so unescaped math/text like
    /// `$x$` or "cost ${5}" was being evaluated as JS (→ ReferenceError, caught
    /// and swallowed → silently blank bubble). Escaping `$`→`\$` is transparent
    /// to the final string value but neutralises interpolation. `\r` and the
    /// Unicode line separators U+2028/U+2029 are literal line terminators in JS
    /// source and would throw SyntaxError, so normalise them to `\n` too.
    func escapeForJavaScript(_ string: String) -> String {
        string
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "$", with: "\\$")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\u{2028}", with: "\\n")
            .replacingOccurrences(of: "\u{2029}", with: "\\n")
    }
}
