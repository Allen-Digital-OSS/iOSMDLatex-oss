//
//  MarkdownLatexView+Font+CSS.swift
//  MDLatex
//
//  Created by Kumar shubham on 24/12/24.
//

import SwiftUI
import CoreText

// MARK: - Font & CSS Helpers
extension MarkdownLatexView {
    /// One `@font-face` rule for the TTF the page loads from `src`: an
    /// `mdl-resource:` URL from `ResourceRegistry`, or a `data:` URL
    /// (`inlineFontSource`) when the file can't be served. `family` must
    /// already be escaped for a single-quoted CSS string.
    static func fontFaceRule(family: String, src: String, weight: String) -> String {
        """
        @font-face {
            font-family: '\(family)';
            src: url("\(src)") format('truetype');
            font-weight: \(weight);
            font-style: normal;
        }
        """
    }

    /// Where the page loads the TTF at `file` from: an `mdl-resource:` URL
    /// when it lies inside `root` (so the skeleton carries a short URL, not
    /// the font's bytes), else the file base64-inlined. Nil when the file
    /// can't be read.
    static func fontSource(for file: URL, root: URL?) -> String? {
        if let root, let src = ResourceRegistry.shared.register(file, root: root) {
            return src
        }
        return inlineFontSource(for: file)
    }

    /// The TTF at `file` as a base64 `data:` URL, or nil when it can't be read.
    static func inlineFontSource(for file: URL) -> String? {
        guard let fontData = try? Data(contentsOf: file) else { return nil }
        return "data:font/truetype;charset=utf-8;base64,\(fontData.base64EncodedString())"
    }

    // MARK: Bold counterpart
    //
    // A theme font is one TTF, often a single weight picked by PostScript
    // name (e.g. "MyFont-Medium"). With only that face declared,
    // every `font-weight: bold` (headings, <strong>, table headers) is left
    // to WebKit's synthetic bold, which is not drawn reliably on screen —
    // headings came out at body weight. When the font's family ships its
    // bold face next to it, that face is declared too, under the same CSS
    // family, so bold text uses the real bold cut.

    /// What CoreText reports about one TTF; enough to pick a bold counterpart.
    struct FontFaceInfo: Equatable {
        let url: URL
        let family: String
        /// `kCTFontWeightTrait`: 0 for regular, 0.4 for bold, -1...1.
        let weight: CGFloat
        let isItalic: Bool
    }

    /// `kCTFontWeightTrait` of a CSS 700 face (`UIFont.Weight.bold`).
    static let boldWeightTrait: CGFloat = 0.4

    /// The face of `base`'s family a `font-weight: bold` request should get:
    /// heavier than `base`, same slant, closest to bold. Nil when the family
    /// has no heavier face.
    static func boldCounterpart(of base: FontFaceInfo, among candidates: [FontFaceInfo]) -> FontFaceInfo? {
        candidates
            .filter { $0.family == base.family && $0.isItalic == base.isItalic && $0.weight > base.weight }
            .min { abs($0.weight - boldWeightTrait) < abs($1.weight - boldWeightTrait) }
    }

    /// Style names a family's heavier faces usually carry in their file
    /// names (`MyFont-Bold.ttf`), most common first.
    static let boldStyleNames = ["Bold", "SemiBold", "DemiBold", "ExtraBold", "UltraBold", "Heavy", "Black"]

    /// The bold counterpart of the TTF at `fontURL` among the TTFs in
    /// `folders`, searched in order, or nil. By default only the font's own
    /// folder (where an app's `UIAppFonts` usually sit); a face shipped in
    /// the library's `Fonts/` also looks in the app bundle, where the host
    /// keeps the rest of the family.
    ///
    /// A folder is often the app bundle's root, with every font the app
    /// ships. So in each folder the files named like the base's family
    /// (`MyFont-Medium.ttf` → `MyFont-Bold.ttf`, `MyFont-SemiBold.ttf`, …)
    /// are read first, and only when none of them qualifies is every TTF
    /// there read.
    static func boldCounterpartURL(for fontURL: URL, in folders: [URL]? = nil) -> URL? {
        guard let base = fontFaceInfo(at: fontURL) else { return nil }
        for folder in folders ?? [fontURL.deletingLastPathComponent()] {
            let named = namedBoldCandidates(for: fontURL, in: folder, italic: base.isItalic)
                .filter { FileManager.default.fileExists(atPath: $0.path) }
                .compactMap(fontFaceInfo(at:))
            if let match = boldCounterpart(of: base, among: named) {
                return match.url
            }
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            let tried = Set(named.map(\.url.lastPathComponent) + [fontURL.lastPathComponent])
            let candidates = files
                .filter { $0.pathExtension.lowercased() == "ttf" && !tried.contains($0.lastPathComponent) }
                .compactMap(fontFaceInfo(at:))
            if let match = boldCounterpart(of: base, among: candidates) {
                return match.url
            }
        }
        return nil
    }

    /// `<prefix><style>[Italic].ttf` in `folder` (default: next to
    /// `fontURL`) for each of `boldStyleNames`, where the prefix is the file
    /// name up to its last `-` (`MyFont-Medium` → `MyFont-`), or the whole
    /// name plus `-`.
    static func namedBoldCandidates(for fontURL: URL, in folder: URL? = nil, italic: Bool) -> [URL] {
        let stem = fontURL.deletingPathExtension().lastPathComponent
        let prefix = stem.range(of: "-", options: .backwards).map { String(stem[..<$0.upperBound]) } ?? stem + "-"
        let folder = folder ?? fontURL.deletingLastPathComponent()
        return boldStyleNames.map {
            folder.appendingPathComponent(prefix + $0 + (italic ? "Italic" : "")).appendingPathExtension("ttf")
        }
    }

    /// Reads family, weight and slant from a single-face font file without
    /// registering it.
    static func fontFaceInfo(at url: URL) -> FontFaceInfo? {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              descriptors.count == 1, let descriptor = descriptors.first else { return nil }
        let font = CTFontCreateWithFontDescriptor(descriptor, 0, nil)
        let traits = CTFontCopyTraits(font) as? [CFString: Any] ?? [:]
        let weight = (traits[kCTFontWeightTrait] as? NSNumber)?.doubleValue ?? 0
        return FontFaceInfo(
            url: url,
            family: CTFontCopyFamilyName(font) as String,
            weight: CGFloat(weight),
            isItalic: CTFontGetSymbolicTraits(font).contains(.traitItalic)
        )
    }

    /// `text` made safe inside a single-quoted CSS string: backslash first,
    /// then the quote, and control characters (which would end the string
    /// or the declaration) dropped. `fontFamily` is developer-supplied, but
    /// a stray `\` or newline must not break out of `font-family: '…'`.
    static func cssStringContent(_ text: String) -> String {
        let scalars = text.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F }
        return String(String.UnicodeScalarView(scalars))
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "<", with: "\\3C ")
    }

    /// Generates CSS <style> for body color, background, font-size, etc.
    static func generateStyles(theme: ThemeConfiguration, fontFace: String) -> String {
        let fontColor = theme.fontColor.toHexString()
        let backgroundColor = theme.backgroundColor == .clear
            ? "transparent"
            : theme.backgroundColor.toHexString()
        let fontSize = theme.fontSize
        let fontFamily = cssStringContent(theme.fontFamily)

        // Style-agnostic on purpose: a skin derives everything it needs
        // (grid metrics etc.) from these body values in its own script.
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
