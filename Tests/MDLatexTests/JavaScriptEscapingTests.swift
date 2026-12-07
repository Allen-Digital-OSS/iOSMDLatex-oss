//
//  JavaScriptEscapingTests.swift
//  MDLatexTests
//
//  Unit tests for `escapeForJavaScript` in
//  `Sources/MDLatex/MarkdownLatexView+Font+CSS.swift`. Every JS bridge in the
//  package interpolates the escaped result into a backtick template literal
//  (`appendStreamToken(`…`)`, `promoteStreamTail(`…`)`, `renderAllContent(`…`)`),
//  so the contract under test is: escaping then evaluating as a template
//  literal must round-trip back to the original string.
//

import XCTest
import JavaScriptCore
@testable import MDLatex

final class JavaScriptEscapingTests: XCTestCase {

    /// Fresh view per test; the shared VM store is drained so no cached
    /// ViewModel/WKWebView leaks between tests.
    @MainActor
    private func makeView() -> MarkdownLatexView {
        MarkdownLatexView(markdownContent: "x", cellKey: "esc-test")
    }

    // MARK: - Individual escapes

    @MainActor
    func testBackslashIsEscapedFirstSoLaterEscapesAreNotDoubled() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        // A single backslash becomes two.
        XCTAssertEqual(view.escapeForJavaScript(#"\"#), #"\\"#)
        // Backslash-first ordering: `\n` typed as two literal characters must
        // survive as `\\n` (escaped backslash + n), NOT as an escaped newline.
        XCTAssertEqual(view.escapeForJavaScript(#"\n"#), #"\\n"#)
        // A real backslash followed by a real newline: `\\` + `\n`.
        XCTAssertEqual(view.escapeForJavaScript("\\\n"), #"\\\n"#)
    }

    @MainActor
    func testBacktickIsEscaped() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        XCTAssertEqual(view.escapeForJavaScript("`code`"), #"\`code\`"#)
    }

    @MainActor
    func testDollarInterpolationIsNeutralised() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        // `${x}` inside a template literal would otherwise be evaluated.
        XCTAssertEqual(view.escapeForJavaScript("${x}"), #"\${x}"#)
        // A plain currency amount is escaped too (harmless, but asserted so a
        // "only escape ${" optimisation shows up as a behaviour change).
        XCTAssertEqual(view.escapeForJavaScript("$5"), #"\$5"#)
    }

    @MainActor
    func testQuotesAreEscaped() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        XCTAssertEqual(view.escapeForJavaScript("it's"), #"it\'s"#)
        XCTAssertEqual(view.escapeForJavaScript("say \"hi\""), #"say \"hi\""#)
    }

    @MainActor
    func testCarriageReturnsCollapseToEscapedNewlines() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        XCTAssertEqual(view.escapeForJavaScript("a\r\nb"), #"a\nb"#)
        XCTAssertEqual(view.escapeForJavaScript("a\rb"), #"a\nb"#)
        XCTAssertEqual(view.escapeForJavaScript("a\nb"), #"a\nb"#)
    }

    /// U+2028 / U+2029 are valid inside a template literal but are line
    /// terminators for the JS parser in other contexts; both are normalised.
    @MainActor
    func testUnicodeLineAndParagraphSeparatorsBecomeNewlines() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        XCTAssertEqual(view.escapeForJavaScript("a\u{2028}b"), #"a\nb"#)
        XCTAssertEqual(view.escapeForJavaScript("a\u{2029}b"), #"a\nb"#)
    }

    @MainActor
    func testPlainTextIsUnchanged() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        XCTAssertEqual(view.escapeForJavaScript(""), "")
        XCTAssertEqual(view.escapeForJavaScript("<p>Hello, world</p>"),
                       "<p>Hello, world</p>")
    }

    @MainActor
    func testTypicalLatexPayloadIsEscapedForATemplateLiteral() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        XCTAssertEqual(view.escapeForJavaScript(#"\(x^2\)"#), #"\\(x^2\\)"#)
        XCTAssertEqual(view.escapeForJavaScript(#"\ce{H2O}"#), #"\\ce{H2O}"#)
    }

    // MARK: - Round-trip through a real JS engine

    /// The real contract: `` `<escaped>` `` evaluated as a template literal
    /// must equal the original string, with every flavour of line separator
    /// normalised to `\n`.
    @MainActor
    func testEscapedStringRoundTripsThroughATemplateLiteral() throws {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let context = try XCTUnwrap(JSContext(), "JavaScriptCore unavailable on this runtime")

        let samples = [
            "",
            "plain text",
            #"a backslash \ here"#,
            "`backticks` and ``double``",
            "${injection} and $5 and $",
            "it's a \"quoted\" thing",
            "line1\nline2",
            "line1\r\nline2",
            "line1\rline2",
            "sep\u{2028}here\u{2029}there",
            #"\(x^2\) and \[ \frac{a}{b} \]"#,
            "<div class=\"md\">emoji \u{1F600} & entities &amp;</div>",
            "```swift\nlet x = `y`\n```",
        ]

        for sample in samples {
            let escaped = view.escapeForJavaScript(sample)
            let script = "`" + escaped + "`"
            let value = context.evaluateScript(script)
            XCTAssertNil(context.exception,
                         "template literal threw for \(sample.debugDescription): \(String(describing: context.exception))")
            let expected = sample
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .replacingOccurrences(of: "\u{2028}", with: "\n")
                .replacingOccurrences(of: "\u{2029}", with: "\n")
            XCTAssertEqual(value?.toString(), expected,
                           "round-trip failed for \(sample.debugDescription)")
        }
    }

    /// `${…}` must not be evaluated after escaping — the canonical injection
    /// case for a template-literal bridge.
    @MainActor
    func testTemplateInterpolationIsNotEvaluatedAfterEscaping() throws {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let context = try XCTUnwrap(JSContext(), "JavaScriptCore unavailable on this runtime")
        context.evaluateScript("var pwned = 'no';")

        let payload = "${pwned = 'yes'}"
        let value = context.evaluateScript("`" + view.escapeForJavaScript(payload) + "`")
        XCTAssertEqual(value?.toString(), payload, "the interpolation must survive as literal text")
        XCTAssertEqual(context.evaluateScript("pwned")?.toString(), "no",
                       "the interpolation must not have executed")
    }
}
