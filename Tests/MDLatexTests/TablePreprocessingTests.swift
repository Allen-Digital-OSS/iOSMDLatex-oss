//
//  TablePreprocessingTests.swift
//  MDLatexTests
//
//  Unit tests for the GFM-table preprocessor in
//  `Sources/MDLatex/WithoutAnimation/MarkdownLatex+WithoutAnimation.swift`.
//  Bundled cmark has no table extension, so `preprocessTablesInMarkdown`
//  rewrites pipe tables into raw HTML *before* Down runs. Pure string work —
//  no WebView involved.
//

import XCTest
@testable import MDLatex

/// Reference box so the hang-guard test below can hand a value back from a
/// background queue without capturing a mutable local.
private final class OutputBox: @unchecked Sendable {
    var value = ""
}

final class TablePreprocessingTests: XCTestCase {

    @MainActor
    private func makeView() -> MarkdownLatexView {
        MarkdownLatexView(markdownContent: "x", cellKey: "table-test")
    }

    // MARK: - preprocessTablesInMarkdown

    @MainActor
    func testSimpleTableBecomesAnHTMLTable() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let markdown = """
        | Name | Age |
        | --- | --- |
        | Ada | 36 |
        """
        let html = view.preprocessTablesInMarkdown(markdown)

        XCTAssertTrue(html.hasPrefix("<table>\n<thead>"), "got: \(html)")
        XCTAssertTrue(html.contains("<tr><th>Name</th><th>Age</th></tr>"), "got: \(html)")
        XCTAssertTrue(html.contains("<tbody>"))
        XCTAssertTrue(html.contains("<tr><td>Ada</td><td>36</td></tr>"), "got: \(html)")
        XCTAssertTrue(html.hasSuffix("</table>"), "got: \(html)")
        XCTAssertFalse(html.contains("| Name |"), "the pipe source must be consumed")
    }

    @MainActor
    func testMultipleDataRowsAreAllEmitted() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let markdown = """
        | a | b |
        | --- | --- |
        | 1 | 2 |
        | 3 | 4 |
        """
        let html = view.preprocessTablesInMarkdown(markdown)
        XCTAssertTrue(html.contains("<tr><td>1</td><td>2</td></tr>"), "got: \(html)")
        XCTAssertTrue(html.contains("<tr><td>3</td><td>4</td></tr>"), "got: \(html)")
    }

    /// The alignment row is consumed, never rendered — and alignment itself is
    /// dropped (the preprocessor emits plain `<th>` / `<td>`).
    @MainActor
    func testAlignmentSeparatorRowIsConsumedAndAlignmentIsDropped() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let markdown = """
        | left | centre | right |
        | :--- | :---: | ---: |
        | 1 | 2 | 3 |
        """
        let html = view.preprocessTablesInMarkdown(markdown)
        XCTAssertFalse(html.contains(":---"), "the separator row must not survive: \(html)")
        XCTAssertFalse(html.contains("align"), "alignment is not carried into the HTML: \(html)")
        XCTAssertTrue(html.contains("<tr><th>left</th><th>centre</th><th>right</th></tr>"),
                      "got: \(html)")
        XCTAssertTrue(html.contains("<tr><td>1</td><td>2</td><td>3</td></tr>"), "got: \(html)")
    }

    @MainActor
    func testMarkdownInsideCellsIsRendered() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let markdown = """
        | **bold** | `code` |
        | --- | --- |
        | *em* | [link](https://example.com) |
        """
        let html = view.preprocessTablesInMarkdown(markdown)
        XCTAssertTrue(html.contains("<th><strong>bold</strong></th>"), "got: \(html)")
        XCTAssertTrue(html.contains("<th><code>code</code></th>"), "got: \(html)")
        XCTAssertTrue(html.contains("<td><em>em</em></td>"), "got: \(html)")
        XCTAssertTrue(html.contains("<a href=\"https://example.com\">link</a>"), "got: \(html)")
        XCTAssertFalse(html.contains("<th><p>"), "the wrapping <p> Down adds must be stripped: \(html)")
    }

    @MainActor
    func testNonTableTextIsReturnedUnchanged() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let markdown = "# Heading\n\nA paragraph with no pipes.\n\n- item"
        XCTAssertEqual(view.preprocessTablesInMarkdown(markdown), markdown)
    }

    /// A pipe with no separator row underneath is prose, not a table.
    @MainActor
    func testPipeWithoutASeparatorRowIsNotTreatedAsATable() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let markdown = "Use a | b to mean \"or\".\nStill prose."
        XCTAssertEqual(view.preprocessTablesInMarkdown(markdown), markdown)
    }

    @MainActor
    func testTableFollowedByAParagraphKeepsTheParagraph() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let markdown = """
        | a | b |
        | --- | --- |
        | 1 | 2 |

        After the table.
        """
        let html = view.preprocessTablesInMarkdown(markdown)
        XCTAssertTrue(html.contains("</table>"), "got: \(html)")
        XCTAssertTrue(html.hasSuffix("\n\nAfter the table."),
                      "the trailing paragraph must survive verbatim: \(html)")
    }

    @MainActor
    func testParagraphBeforeATableIsPreserved() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let markdown = """
        Intro line.

        | a | b |
        | --- | --- |
        | 1 | 2 |
        """
        let html = view.preprocessTablesInMarkdown(markdown)
        XCTAssertTrue(html.hasPrefix("Intro line.\n\n<table>"), "got: \(html)")
    }

    // MARK: - convertMarkdownTableToHTML

    @MainActor
    func testConvertReportsTheNumberOfConsumedLines() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let lines = ["| a | b |", "| --- | --- |", "| 1 | 2 |", "", "After."]
        let (html, consumed) = view.convertMarkdownTableToHTML(startingAt: 0, in: lines)
        XCTAssertEqual(consumed, 3, "header + separator + one data row")
        XCTAssertTrue(html.contains("<tr><th>a</th><th>b</th></tr>"), "got: \(html)")
        XCTAssertFalse(html.contains("After."))
    }

    /// The header always lands in `<thead>` and everything after it in
    /// `<tbody>`; a header-only table produces an empty `<tbody>`.
    @MainActor
    func testHeaderOnlyTableProducesAnEmptyBody() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let lines = ["| a | b |", "| --- | --- |"]
        let (html, consumed) = view.convertMarkdownTableToHTML(startingAt: 0, in: lines)
        XCTAssertEqual(consumed, 2)
        XCTAssertTrue(html.contains("<tbody>\n\n</tbody>"), "got: \(html)")
    }

    /// A header-only table must terminate. `preprocessTablesInMarkdown` advances
    /// its cursor by whatever `convertMarkdownTableToHTML` reports as consumed,
    /// so a table shape that consumes zero lines would spin forever. This runs
    /// the preprocessor off the main thread behind a timeout so a regression
    /// surfaces as a failed expectation rather than a wedged test run.
    ///
    /// NOTE: a related shape *is* known to consume zero lines — a pipe row whose
    /// cells are all empty (e.g. `"|  |  |"` followed by `"| - | - |"`): the
    /// header-cell list is emptied by the `filter { !$0.isEmpty }`, `i` is never
    /// advanced, the data-row loop breaks immediately, and `consumedLines == 0`
    /// makes `preprocessTablesInMarkdown` loop forever. That case is documented
    /// here rather than tested, because an actual hang would never let the test
    /// process exit.
    @MainActor
    func testHeaderOnlyTableDoesNotHangThePreprocessor() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let markdown = "| a | b |\n| --- | --- |"

        let finished = expectation(description: "preprocessTablesInMarkdown returned")
        let box = OutputBox()
        DispatchQueue.global().async {
            box.value = view.preprocessTablesInMarkdown(markdown)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)
        XCTAssertTrue(box.value.contains("<tr><th>a</th><th>b</th></tr>"), "got: \(box.value)")
    }

    // MARK: - processTableCellMarkdown

    @MainActor
    func testEmptyCellContentIsReturnedVerbatim() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        XCTAssertEqual(view.processTableCellMarkdown(""), "")
        XCTAssertEqual(view.processTableCellMarkdown("   "), "   ",
                       "whitespace-only cells short-circuit and keep their original spacing")
    }

    @MainActor
    func testCellMarkdownLosesTheWrappingParagraphTags() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        XCTAssertEqual(view.processTableCellMarkdown("plain"), "plain")
        XCTAssertEqual(view.processTableCellMarkdown("  **bold**  "), "<strong>bold</strong>",
                       "content is trimmed before rendering")
    }

    // MARK: - Known bug

    /// `components(separatedBy: "|")` is filtered with `filter { !$0.isEmpty }`,
    /// which removes the leading/trailing empties produced by the outer pipes —
    /// but also removes every genuinely empty cell. A three-column row with a
    /// blank middle cell silently becomes a two-column row, shifting every value
    /// left and desynchronising it from the header.
    @MainActor
    func testEmptyCellsMustNotBeDroppedFromARow() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let markdown = """
        | a | b | c |
        | --- | --- | --- |
        | 1 || 3 |
        """
        let html = view.preprocessTablesInMarkdown(markdown)
        XCTAssertTrue(html.contains("<tr><td>1</td><td></td><td>3</td></tr>"),
                      "an empty middle cell must be preserved so columns stay aligned, got: \(html)")
    }

    /// A pipe row with no cell content used to make the converter consume
    /// zero lines, which stalled the preprocessor's cursor forever.
    @MainActor
    func testAllEmptyPipeRowDoesNotStallThePreprocessor() {
        let view = MarkdownLatexView(markdownContent: "x", cellKey: "tbl-empty-row")
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let done = expectation(description: "preprocess returns")
        var result = ""
        let markdown = "|  |  |\n| - | - |\nafter"
        DispatchQueue.global().async {
            result = view.preprocessTablesInMarkdown(markdown)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertTrue(result.contains("after"), "the line after the degenerate table must survive: \(result)")
    }
}
