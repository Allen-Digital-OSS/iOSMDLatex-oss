//
//  StreamingBoundaryTests.swift
//  MDLatexTests
//
//  Unit tests for the pure `detectBoundary(buffer:pending:)` free function in
//  `Sources/MDLatex/WithAnimation/MarkdownLatex+Streaming.swift`. No WebView is
//  involved — the detector is deliberately a free function so the three-zone
//  streaming state machine can be exercised in isolation.
//

import XCTest
@testable import MDLatex

final class StreamingBoundaryTests: XCTestCase {

    // MARK: - Rule 4: nothing relevant yet

    func testPartialTextWithNoBoundaryReturnsNil() {
        XCTAssertNil(detectBoundary(buffer: "Hello wor", pending: nil))
    }

    func testSingleNewlineIsNotABoundary() {
        XCTAssertNil(detectBoundary(buffer: "Line one\n", pending: nil))
    }

    func testEmptyBufferReturnsNil() {
        XCTAssertNil(detectBoundary(buffer: "", pending: nil))
    }

    // MARK: - Rule 3: paragraph close

    func testTrailingBlankLineIsBlockClose() {
        XCTAssertEqual(detectBoundary(buffer: "A finished paragraph.\n\n", pending: nil),
                       .blockClose)
    }

    /// The suffix check is anchored at the tail: a `\n\n` in the middle of the
    /// buffer does not commit until the buffer itself *ends* with it.
    func testBlankLineInTheMiddleIsNotABoundary() {
        XCTAssertNil(detectBoundary(buffer: "Para one.\n\nPara two still typing",
                                    pending: nil))
    }

    // MARK: - Rule 2: fence open

    func testOddNumberOfCodeTicksOpensCodeFence() {
        XCTAssertEqual(detectBoundary(buffer: "```swift\nlet x = 1", pending: nil),
                       .fenceOpen(.code))
    }

    func testEvenNumberOfCodeTicksDoesNotOpenAFence() {
        XCTAssertNil(detectBoundary(buffer: "```swift\nlet x = 1\n```", pending: nil))
    }

    func testUnclosedInlineLatexOpensLatexInlineFence() {
        XCTAssertEqual(detectBoundary(buffer: #"The value of \(x^2"#, pending: nil),
                       .fenceOpen(.latexInline))
    }

    func testUnclosedBlockLatexOpensLatexBlockFence() {
        XCTAssertEqual(detectBoundary(buffer: #"Consider \[ x = 1"#, pending: nil),
                       .fenceOpen(.latexBlock))
    }

    /// `hasUnclosedLatex` compares the *last* opener against the *last* closer,
    /// so a re-opened delimiter after a balanced pair is still detected.
    func testReopenedBlockLatexAfterABalancedPairOpensAgain() {
        XCTAssertEqual(detectBoundary(buffer: #"\[a\] then \[b"#, pending: nil),
                       .fenceOpen(.latexBlock))
    }

    func testBalancedLatexPairIsNotAnOpenFence() {
        XCTAssertNil(detectBoundary(buffer: #"Inline \(x^2\) done"#, pending: nil))
    }

    /// Rule 2 is checked before rule 3, and code is checked before LaTeX.
    func testCodeFenceWinsOverLatexWhenBothAreOpen() {
        XCTAssertEqual(detectBoundary(buffer: #"```\[unclosed"#, pending: nil),
                       .fenceOpen(.code))
    }

    // MARK: - Rule 1: pending fence looks only for its closer

    func testPendingCodeFenceClosesOnMatchingTicks() {
        XCTAssertEqual(detectBoundary(buffer: "```swift\nlet x = 1\n```", pending: .code),
                       .fenceClose)
    }

    func testPendingCodeFenceStaysOpenWithoutACloser() {
        XCTAssertNil(detectBoundary(buffer: "```swift\nlet x = 1", pending: .code))
    }

    func testPendingInlineLatexClosesOnMatchingDelimiter() {
        XCTAssertEqual(detectBoundary(buffer: #"\(x^2\)"#, pending: .latexInline),
                       .fenceClose)
    }

    func testPendingBlockLatexClosesOnMatchingDelimiter() {
        XCTAssertEqual(detectBoundary(buffer: #"\[x = 1\]"#, pending: .latexBlock),
                       .fenceClose)
    }

    func testPendingBlockLatexStaysOpenWithoutACloser() {
        XCTAssertNil(detectBoundary(buffer: #"\[x = 1"#, pending: .latexBlock))
    }

    /// While a fence is pending the detector must NOT commit on `\n\n` — a
    /// blank line inside a fenced code block is ordinary content.
    func testPendingFenceSuppressesTheParagraphClose() {
        XCTAssertNil(detectBoundary(buffer: "```swift\nlet x = 1\n\nlet y = 2\n\n",
                                    pending: .code))
    }

    /// A pending fence only ever answers about *its own* closer: an inline
    /// LaTeX closer does not close a pending code fence.
    func testPendingCodeFenceIgnoresLatexClosers() {
        XCTAssertNil(detectBoundary(buffer: #"```swift \(x\)"#, pending: .code))
    }

    // MARK: - Text after a closed fence

    func testTextAfterAClosedCodeFenceIsNotABoundary() {
        XCTAssertNil(detectBoundary(buffer: "```\ncode\n```\nnow some prose",
                                    pending: nil))
    }

    func testTextAfterAClosedCodeFenceCommitsOnTheBlankLine() {
        XCTAssertEqual(detectBoundary(buffer: "```\ncode\n```\n\n", pending: nil),
                       .blockClose)
    }

    // MARK: - Edge cases / known bugs

    /// The code-fence detector counts every ``` occurrence in the buffer, with
    /// no awareness of inline-code spans. A paragraph that *mentions* a fence
    /// inside a `` `` `` span therefore reads as an unclosed fence and the
    /// paragraph never commits.
    ///
    /// The buffer ends with `\n\n` and contains no real fence (a fence must
    /// start a line), so it is a `.blockClose`.
    func testCodeTicksInsideInlineCodeSpanShouldNotOpenAFence() {
        XCTAssertEqual(
            detectBoundary(buffer: "Type `` ``` `` to start a block.\n\n", pending: nil),
            .blockClose
        )
    }

    /// Code regions are masked before scanning for LaTeX openers, so a `\[`
    /// that appears as literal text in a code sample does not suppress the
    /// paragraph commit.
    ///
    /// Correct behaviour: the code fence is closed and the trailing `\n\n`
    /// should commit the block.
    func testBlockLatexOpenerInsideAClosedCodeFenceShouldNotSuppressBlockClose() {
        let buffer = "```\nprint(\"\\[ literal\")\n```\n\nAll done.\n\n"
        XCTAssertEqual(detectBoundary(buffer: buffer, pending: nil), .blockClose)
    }

    /// Documented (intentional) rule ordering: rule 2 runs before rule 3, so a
    /// genuinely unclosed `\[` beats a trailing `\n\n`. This is by design —
    /// display math legitimately spans blank lines — and is asserted here so a
    /// reordering of the rules is caught.
    func testUnclosedBlockLatexTakesPrecedenceOverTheTrailingBlankLine() {
        XCTAssertEqual(detectBoundary(buffer: "Consider \\[\nx = 1\n\n", pending: nil),
                       .fenceOpen(.latexBlock))
    }

    // MARK: - Closing a pending fence uses the opening rule

    func testInlineMathClosedAndReopenedInOneDeltaStaysPending() {
        XCTAssertNil(detectBoundary(buffer: #"Let \(a\) and \(b+c"#, pending: .latexInline),
                     "the second \\( is still open")
        XCTAssertEqual(detectBoundary(buffer: #"Let \(a\) and \(b+c\)"#, pending: .latexInline), .fenceClose)
    }

    func testCodeFenceClosedAndReopenedInOneDeltaStaysPending() {
        XCTAssertNil(detectBoundary(buffer: "```\nx\n```\n\n```\ny", pending: .code))
        XCTAssertEqual(detectBoundary(buffer: "```\nx\n```\n\n```\ny\n```", pending: .code), .fenceClose)
    }

    func testClosedInlineMathAloneIsNotABoundary() {
        // After a pending `\(` closes, the engine re-runs detection with no
        // pending fence; mid-paragraph that must not commit the block.
        XCTAssertNil(detectBoundary(buffer: #"We have \(a\) and more"#, pending: nil))
    }

    // MARK: - Deltas

    func testDeltaIsComputedOnUTF8SoSplitGraphemesStillAppend() {
        XCTAssertEqual(streamingDelta(from: "cafe", to: "cafe\u{301}!"), "\u{301}!")
        XCTAssertEqual(streamingDelta(from: "क", to: "कि"), "\u{093F}")           // Devanagari vowel sign
        XCTAssertEqual(streamingDelta(from: "🇮", to: "🇮🇳"), "🇳")                 // half a flag
        XCTAssertEqual(streamingDelta(from: "👩", to: "👩\u{200D}💻"), "\u{200D}💻") // ZWJ sequence
    }

    func testDeltaIsNilForAnEditAndEmptyForNoChange() {
        XCTAssertNil(streamingDelta(from: "abc", to: "abd"))
        XCTAssertNil(streamingDelta(from: "abc", to: "ab"))
        XCTAssertEqual(streamingDelta(from: "abc", to: "abc"), "")
        XCTAssertEqual(streamingDelta(from: "", to: "abc"), "abc")
    }
}
