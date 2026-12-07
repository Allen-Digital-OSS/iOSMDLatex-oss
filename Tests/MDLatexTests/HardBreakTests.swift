//
//  HardBreakTests.swift
//  MDLatexTests
//
//  MCQ options sent one per line (`> A. …\n> B. …`, no blank lines) ran
//  together, because CommonMark turns a single newline into a space.
//  `MarkdownLatexParser.downOptions` now includes `.hardBreaks`
//  and drops the break beside display math (a block).
//

import XCTest
@testable import MDLatex

final class HardBreakTests: XCTestCase {

    /// Markdown → HTML through the renderer's own pipeline (LaTeX extracted,
    /// tables preprocessed, Down with `downOptions`, LaTeX restored).
    @MainActor
    private func html(for markdown: String) -> String {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = MarkdownLatexView(markdownContent: "x", cellKey: "hard-break-test")
        return view.convertMarkdownChunkToHTML(markdown)
    }

    @MainActor
    func testOptionsOnConsecutiveQuoteLinesStayOnSeparateLines() {
        // Shape of a typical multiple-choice reply.
        let markdown = """
        > Which of the following correctly represents the Arrhenius equation?
        >
        > A. \\( k = A e^{\\frac{E_a}{RT}} \\)
        > B. \\( k = A e^{-\\frac{E_a}{RT}} \\)
        > C. \\( k = A \\ln\\left(\\frac{E_a}{RT}\\right) \\)
        > D. \\( k = A \\frac{E_a}{RT} \\)
        >
        > Reply with A, B, C, or D.
        """
        let out = html(for: markdown)

        XCTAssertTrue(out.contains("\\)<br />\nB. \\("), "A and B must be split by a line break: \(out)")
        XCTAssertTrue(out.contains("\\)<br />\nC. \\("), "B and C must be split by a line break: \(out)")
        XCTAssertTrue(out.contains("\\)<br />\nD. \\("), "C and D must be split by a line break: \(out)")
        XCTAssertTrue(out.contains("k = A \\frac{E_a}{RT} \\)"), "LaTeX must be restored intact: \(out)")
    }

    @MainActor
    func testPlainOptionsWithoutLatexStayOnSeparateLines() {
        let out = html(for: "A. 2\nB. -2\nC. 2x")
        XCTAssertTrue(out.contains("A. 2<br />\nB. -2<br />\nC. 2x"), "\(out)")
    }

    @MainActor
    func testBlankLineStillStartsANewParagraph() {
        let out = html(for: "First line\nsecond line\n\nNew paragraph")
        XCTAssertEqual(out.components(separatedBy: "<p>").count - 1, 2, "\(out)")
        XCTAssertTrue(out.contains("First line<br />\nsecond line"), "\(out)")
    }

    @MainActor
    func testDisplayMathOnItsOwnLineGetsNoExtraBreaks() {
        // A <br /> beside a block equation only adds an empty line.
        let out = html(for: "Before\n\\[ x^2 \\]\nAfter")
        XCTAssertFalse(out.contains("\\]<br />"), "no break after display math: \(out)")
        XCTAssertFalse(out.contains("<br />\n\\["), "no break before display math: \(out)")
        XCTAssertTrue(out.contains("Before\n\\[ x^2 \\]\nAfter"), "\(out)")
    }

    @MainActor
    func testInlineMathOnItsOwnLineKeepsItsBreaks() {
        let out = html(for: "Before\n\\( x^2 \\)\nAfter")
        XCTAssertTrue(out.contains("Before<br />\n\\( x^2 \\)<br />\nAfter"), "\(out)")
    }

    @MainActor
    func testTrailingNewlineAddsNoBreak() {
        // A streamed paragraph often ends with a newline before the next one arrives.
        let out = html(for: "Partial line\n")
        XCTAssertFalse(out.contains("<br />"), "\(out)")
    }

    @MainActor
    func testTableIsUnaffected() {
        let out = html(for: "| a | b |\n| --- | --- |\n| 1 | 2 |")
        XCTAssertTrue(out.contains("<tr><td>1</td><td>2</td></tr>"), "\(out)")
        XCTAssertFalse(out.contains("<br />"), "\(out)")
    }
}
