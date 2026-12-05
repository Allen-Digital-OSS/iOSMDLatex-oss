//
//  ChunkSplittingTests.swift
//  MDLatexTests
//
//  Unit tests for `splitMarkdownIntoChunks` in
//  `Sources/MDLatex/WithAnimation/MarkdownLatexView+WithAnimation.swift` — the
//  legacy `.chunk` animation mode's block splitter. Pure string work; the
//  chunks it returns are what `startChunkRendering` walks one delay at a time.
//

import XCTest
@testable import MDLatex

final class ChunkSplittingTests: XCTestCase {

    @MainActor
    private func makeView() -> MarkdownLatexView {
        MarkdownLatexView(markdownContent: "x", cellKey: "chunk-test")
    }

    /// Documents the actual behaviour: `components(separatedBy:)` never returns
    /// an empty array, so empty input yields one empty chunk (which
    /// `startChunkRendering` then renders as a no-op block) rather than `[]`.
    @MainActor
    func testEmptyMarkdownYieldsOneEmptyChunk() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        XCTAssertEqual(view.splitMarkdownIntoChunks(""), [""])
    }

    @MainActor
    func testSingleParagraphIsOneChunk() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        XCTAssertEqual(view.splitMarkdownIntoChunks("Just one paragraph."),
                       ["Just one paragraph."])
    }

    @MainActor
    func testParagraphsSplitOnTheBlankLine() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        XCTAssertEqual(view.splitMarkdownIntoChunks("First.\n\nSecond.\n\nThird."),
                       ["First.", "Second.", "Third."])
    }

    /// A single newline is a soft break inside one block, not a chunk boundary.
    @MainActor
    func testSingleNewlinesStayInsideOneChunk() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        XCTAssertEqual(view.splitMarkdownIntoChunks("- one\n- two\n- three"),
                       ["- one\n- two\n- three"])
    }

    /// Three newlines split once and leave the extra newline on the next chunk;
    /// a trailing blank line produces a trailing empty chunk.
    @MainActor
    func testExtraBlankLinesProduceEmptyAndPaddedChunks() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        XCTAssertEqual(view.splitMarkdownIntoChunks("A\n\n\nB"), ["A", "\nB"])
        XCTAssertEqual(view.splitMarkdownIntoChunks("A\n\n\n\nB"), ["A", "", "B"])
        XCTAssertEqual(view.splitMarkdownIntoChunks("A\n\n"), ["A", ""])
    }

    @MainActor
    func testFencedCodeBlockWithoutBlankLinesIsKeptWhole() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let markdown = """
        Intro.

        ```swift
        let x = 1
        let y = 2
        ```

        Outro.
        """
        XCTAssertEqual(view.splitMarkdownIntoChunks(markdown),
                       ["Intro.", "```swift\nlet x = 1\nlet y = 2\n```", "Outro."])
    }

    @MainActor
    func testDisplayLatexBlockWithoutBlankLinesIsKeptWhole() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let markdown = "Given:\n\n\\[\nE = mc^2\n\\]\n\nDone."
        XCTAssertEqual(view.splitMarkdownIntoChunks(markdown),
                       ["Given:", "\\[\nE = mc^2\n\\]", "Done."])
    }

    @MainActor
    func testInlineLatexNeverSplitsAParagraph() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let markdown = "The area is \\( \\pi r^2 \\) for a circle."
        XCTAssertEqual(view.splitMarkdownIntoChunks(markdown), [markdown])
    }

    /// Known limitation of the `.chunk` splitter, asserted so it stays visible:
    /// the split is purely textual, so a blank line *inside* a fenced block
    /// tears the fence across two chunks. `.token` mode's `detectBoundary`
    /// exists precisely because of this — see `StreamingBoundaryTests`.
    @MainActor
    func testBlankLineInsideAFenceSplitsIt() {
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let view = makeView()
        let chunks = view.splitMarkdownIntoChunks("```\nlet x = 1\n\nlet y = 2\n```")
        XCTAssertEqual(chunks, ["```\nlet x = 1", "let y = 2\n```"],
                       "documented limitation: chunk mode cannot see fences")
    }
}
