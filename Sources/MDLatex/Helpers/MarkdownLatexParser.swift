//
//  MarkdownLatexParser.swift
//  MDLatex
//
//  Created by Kumar Shubham on 23/12/24.
//

import Foundation
import Down

/// A utility for extracting LaTeX expressions from Markdown,
/// temporarily replacing them with placeholders,
/// and then restoring them back into HTML content.
struct MarkdownLatexParser {

    /// Options for every Markdown → HTML conversion (cmark via Down).
    ///
    /// `.hardBreaks`: a single newline inside a paragraph becomes `<br />`.
    /// CommonMark would join it with a space, so replies that put one item
    /// per line without blank lines between them (e.g. MCQ options
    /// `> A. …\n> B. …`) ran together on one line. Web renderers commonly do
    /// the same (`markdown.replace(/\n/g, "  \n")`).
    /// `.unsafe` keeps the raw HTML the table preprocessor emits.
    static let downOptions: DownOptions = [.validateUTF8, .smart, .unsafe, .hardBreaks]
    
    /// Inline math `\( … \)` or display math `\[ … \]`, shortest match.
    ///
    /// Each alternative is a single lazy `[\s\S]*?` between fixed
    /// delimiters, so an unclosed `\(` / `\[` costs one linear scan. (An
    /// earlier `\\\[\s*[\s\S]*?\s*\\\]` backtracked cubically on runs of
    /// whitespace after `\[`: 4,000 spaces took minutes.)
    private static let latexRegex: NSRegularExpression = {
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(
            pattern: #"\\\([\s\S]*?\\\)|\\\[[\s\S]*?\\\]"#,
            options: []
        )
    }()

    /// The placeholder for segment `index` under `token`.
    ///
    /// Letters and digits only, so neither cmark nor the table
    /// preprocessor rewrites it, and terminated (`Q…Z`) so segment 1's
    /// placeholder is not a prefix of segment 10's.
    static func placeholder(_ index: Int, token: String) -> String {
        "\(token)Q\(index)Z"
    }

    /// A fresh token per extraction. Content can't forge a placeholder it
    /// can't predict, and a token that already occurs in the text is
    /// replaced by another.
    private static func makeToken(avoiding text: String) -> String {
        while true {
            let token = "MDLATEX" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
            if !text.contains(token) { return token }
        }
    }

    // MARK: - Extracting LaTeX
    /// Extracts LaTeX segments from the input Markdown and replaces them with placeholders.
    /// - Parameter text: The raw Markdown string containing possible LaTeX expressions.
    /// - Returns:
    ///   1. `strippedMarkdown`: the text with each LaTeX segment replaced by
    ///      `placeholder(index, token:)`.
    ///   2. `latexSegments`: the extracted expressions, in order.
    ///   3. `token`: pass it to `restoreLatexSegments`.
    static func extractLatexSegments(from text: String) -> (strippedMarkdown: String, latexSegments: [String], token: String) {
        let token = makeToken(avoiding: text)
        let nsString = text as NSString
        let matches = latexRegex.matches(in: text, range: NSRange(location: 0, length: nsString.length))
        guard !matches.isEmpty else { return (text, [], token) }

        var latexSegments: [String] = []
        latexSegments.reserveCapacity(matches.count)
        let stripped = NSMutableString(capacity: nsString.length)
        var cursor = 0
        for (index, match) in matches.enumerated() {
            stripped.append(nsString.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            stripped.append(placeholder(index, token: token))
            latexSegments.append(nsString.substring(with: match.range))
            cursor = match.range.location + match.range.length
        }
        stripped.append(nsString.substring(from: cursor))
        return (stripped as String, latexSegments, token)
    }

    // MARK: - Restoring LaTeX
    /// Puts the extracted LaTeX back into the HTML Down produced.
    ///
    /// Each segment is HTML-escaped (`&`, `<`, `>`): it lands in the DOM as
    /// text, which is what KaTeX's auto-render reads, so `\(0<x<1\)` stays
    /// one formula instead of `<x<1\)` being parsed as a tag, and math
    /// inside a code span stays text.
    /// - Parameters:
    ///   - html: Down's output, still containing the placeholders.
    ///   - latexSegments: The segments `extractLatexSegments` returned.
    ///   - token: The token `extractLatexSegments` returned.
    static func restoreLatexSegments(into html: String, latexSegments: [String], token: String) -> String {
        var result = html

        for (index, segment) in latexSegments.enumerated() {
            let placeholder = placeholder(index, token: token)

            // Display math renders as a block, so a hard break right next to it
            // only adds an empty line below (or above) the equation.
            if segment.hasPrefix("\\[") {
                result = result.replacingOccurrences(of: placeholder + "<br />", with: placeholder)
                result = result.replacingOccurrences(of: "<br />\n" + placeholder, with: "\n" + placeholder)
            }

            result = result.replacingOccurrences(of: placeholder, with: escapeHTML(segment))
        }

        return result
    }

    /// Escapes text for an HTML text node.
    static func escapeHTML(_ text: String) -> String {
        guard text.contains(where: { $0 == "&" || $0 == "<" || $0 == ">" }) else { return text }
        return text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
