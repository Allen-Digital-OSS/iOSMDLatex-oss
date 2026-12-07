//
//  ParserHardeningTests.swift
//  MDLatexTests
//
//  The Markdown + LaTeX → HTML pipeline on hostile or awkward input:
//  `<` / `&` inside math, forged placeholders, math inside code, runaway
//  whitespace after `\[`, and colours and widths outside their usual range.
//

import SwiftUI
import XCTest
@testable import MDLatex

final class ParserHardeningTests: XCTestCase {

    @MainActor
    private func html(for markdown: String) -> String {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = MarkdownLatexView(markdownContent: "x", cellKey: "parser-hardening-test")
        return view.convertMarkdownToHTML(markdown)
    }

    // MARK: - LaTeX restoration

    @MainActor
    func testLessThanInsideInlineMathStaysText() {
        let out = html(for: "Solve \\(0<x<1\\) and then continue.")
        XCTAssertTrue(out.contains("\\(0&lt;x&lt;1\\) and then continue."), out)
        XCTAssertFalse(out.contains("<x"), "`<x` must not reach the DOM as a tag: \(out)")
    }

    @MainActor
    func testAmpersandAndGreaterThanInsideDisplayMathAreEscaped() {
        let out = html(for: "\\[\\begin{aligned} a &> b \\end{aligned}\\]")
        XCTAssertTrue(out.contains("a &amp;&gt; b"), out)
    }

    @MainActor
    func testMarkupInsideMathInACodeSpanStaysText() {
        let out = html(for: "`code \\(<i>x</i>\\)`")
        XCTAssertFalse(out.contains("<i>"), "math inside code must not become live markup: \(out)")
        XCTAssertTrue(out.contains("&lt;i&gt;x&lt;/i&gt;"), out)
    }

    @MainActor
    func testTypedPlaceholderIsNotReplacedWithMath() {
        let out = html(for: "\\(secret\\) and <<<LATEX_0>>> and LATEX_0")
        XCTAssertEqual(out.components(separatedBy: "secret").count - 1, 1,
                       "only the real segment may be restored: \(out)")
    }

    func testEachExtractionUsesAFreshToken() {
        let first = MarkdownLatexParser.extractLatexSegments(from: "\\(a\\)")
        let second = MarkdownLatexParser.extractLatexSegments(from: "\\(a\\)")
        XCTAssertNotEqual(first.token, second.token)
    }

    func testTokenAvoidsTextThatAlreadyContainsIt() {
        let first = MarkdownLatexParser.extractLatexSegments(from: "\\(a\\)")
        let text = "\(MarkdownLatexParser.placeholder(0, token: first.token)) \\(b\\)"
        let second = MarkdownLatexParser.extractLatexSegments(from: text)
        let restored = MarkdownLatexParser.restoreLatexSegments(
            into: second.strippedMarkdown, latexSegments: second.latexSegments, token: second.token)
        XCTAssertEqual(restored, text)
    }

    func testPlaceholderForSegmentOneIsNotAPrefixOfSegmentTen() {
        let markdown = (0...10).map { "\\(x_{\($0)}\\)" }.joined(separator: " ")
        let (stripped, segments, token) = MarkdownLatexParser.extractLatexSegments(from: markdown)
        XCTAssertEqual(segments.count, 11)
        let restored = MarkdownLatexParser.restoreLatexSegments(into: stripped, latexSegments: segments, token: token)
        XCTAssertEqual(restored, markdown)
    }

    // MARK: - Regex performance

    func testUnclosedDisplayMathWithLongWhitespaceIsLinear() {
        let markdown = "\\[" + String(repeating: " ", count: 20_000) + "x" + String(repeating: "\n", count: 5_000)
        let start = Date()
        let (_, segments, _) = MarkdownLatexParser.extractLatexSegments(from: markdown)
        XCTAssertTrue(segments.isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0,
                          "an unclosed \\[ must not backtrack super-linearly")
    }

    func testDisplayMathWithSurroundingWhitespaceIsStillOneSegment() {
        let (_, segments, _) = MarkdownLatexParser.extractLatexSegments(from: "\\[ \n  x^2 \n \\] and \\(y\\)")
        XCTAssertEqual(segments, ["\\[ \n  x^2 \n \\]", "\\(y\\)"])
    }

    // MARK: - Values outside their usual range

    func testHeightKeyAcceptsNonFiniteWidths() {
        XCTAssertEqual(HeightKey("k", .infinity, "sig").width, -1)
        XCTAssertEqual(HeightKey("k", -.infinity, "sig").width, -1)
        XCTAssertEqual(HeightKey("k", .nan, "sig").width, -1)
        XCTAssertEqual(HeightKey("k", 320.4, "sig").width, 320)
    }

    func testExtendedRangeColoursClampToValidCSS() {
        let bright = Color(.displayP3, red: 1.2, green: -0.1, blue: 0.5, opacity: 1)
        let hex = bright.toHexString()
        XCTAssertNotNil(hex.range(of: "^#[0-9A-F]{6}$", options: .regularExpression), hex)
    }
}
