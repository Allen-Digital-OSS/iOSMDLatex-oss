# MDLatex

[![Swift](https://img.shields.io/badge/Swift-5.7%2B-orange.svg)](https://swift.org)
[![Platform](https://img.shields.io/badge/platform-iOS%2014%2B-lightgrey.svg)](https://developer.apple.com/ios/)
[![SPM](https://img.shields.io/badge/SPM-compatible-brightgreen.svg)](https://swift.org/package-manager/)
[![License](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A SwiftUI package for rendering Markdown with embedded LaTeX. Built for chat and
feed UIs where content arrives incrementally: it ships three animation modes
(including token-by-token streaming), pools and reuses `WKWebView` instances, and
bundles KaTeX locally so rendering works offline.

```swift
import MDLatex

MDLatex.render(markdown: "The mass–energy equivalence is \\( E = mc^2 \\).")
```

---

## Contents

- [Features](#features)
- [Requirements](#requirements)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Animation modes](#animation-modes)
  - [`.chunk` — block-by-block](#chunk--block-by-block)
  - [`.token` — streaming](#token--streaming)
  - [`.words` — typewriter reveal](#words--typewriter-reveal)
- [Theming](#theming)
- [Reusing renderers in lists (`cellKey`)](#reusing-renderers-in-lists-cellkey)
- [Performance](#performance)
- [Image taps](#image-taps)
- [Markdown and LaTeX support](#markdown-and-latex-support)
- [API reference](#api-reference)
- [How it works](#how-it-works)
- [Security](#security)
- [Contributing](#contributing)
- [License](#license)

---

## Features

- **Markdown + LaTeX in one pass** — CommonMark with inline `\( … \)` and
  display `\[ … \]` math, rendered by KaTeX.
- **Bundled KaTeX, no network** — KaTeX 0.16.22 (JS, CSS, and all WOFF2 fonts)
  ships inside the package. No CDN request at runtime, so math renders offline
  and on first launch with no flash of unstyled equations.
- **Three animation modes** — block-by-block (`.chunk`), token-by-token
  streaming (`.token`), or word-by-word typewriter reveal (`.words`).
- **LaTeX and Markdown inside table cells** — math, bold, italics, links,
  inline code, and images all work inside cells.
- **Chemistry notation** — `mhchem` is bundled, so `\( \ce{2H2 + O2 -> 2H2O} \)`
  and reaction arrows render.
- **WebView pooling** — `WKWebView` instances are recycled through a shared
  pool with an LRU renderer cache, sized down automatically on
  constrained-memory devices.
- **Scroll-stable** — renderers keyed by `cellKey` survive cell recycling, so
  scrolling away from a half-streamed message and back does not restart it.
- **Hardened template** — strict Content Security Policy with a per-load script
  nonce, so markdown-borne inline handlers and `javascript:` URLs cannot execute.

---

## Requirements

| | |
|---|---|
| Platforms | iOS 14.0+ |
| Swift | 5.7+ |
| Xcode | 14.0+ |

The only external dependency is [Down](https://github.com/johnxnguyen/Down)
(`0.11.0 ..< 1.0.0`), which wraps libcmark for CommonMark parsing.

---

## Installation

### Swift Package Manager

In `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Allen-Digital-OSS/iOSMDLatex-oss", from: "2.2.0")
]
```

Then add it to your target:

```swift
.target(name: "YourTarget", dependencies: ["MDLatex"])
```

### Xcode

1. **File → Add Package Dependencies…**
2. Enter `https://github.com/Allen-Digital-OSS/iOSMDLatex-oss`
3. Choose **Up to Next Major Version** from `2.2.0`.

---

## Quick start

```swift
import SwiftUI
import MDLatex

struct ArticleView: View {
    var body: some View {
        ScrollView {
            MDLatex.render(
                markdown: """
                # Photosynthesis

                Plants convert light energy into chemical energy:

                \\[ 6CO_2 + 6H_2O + \\text{light} \\rightarrow C_6H_{12}O_6 + 6O_2 \\]

                | Component | Role | Location |
                |---|---|---|
                | Chlorophyll | Absorbs light energy | Chloroplast |
                | Water | Source of electrons | Stroma |

                > Efficiency is \\( E = \\frac{glucose}{energy_{in}} \\times 100\\% \\).
                """,
                theme: ThemeConfiguration(
                    backgroundColor: .clear,
                    fontColor: .black,
                    fontSize: 16
                ),
                width: UIScreen.main.bounds.width - 32
            )
        }
    }
}
```

`render` returns a `some View` that sizes its own height to the rendered
content, so put it inside a `ScrollView` or a list cell and give it a `width`.

> **Note on escaping:** in a Swift string literal, a LaTeX backslash must be
> written as `\\`. So `\frac` in LaTeX is `\\frac` in Swift source. Loading the
> same markdown from a network response or a file needs no extra escaping.

---

## Animation modes

`AnimationConfiguration.mode` selects the strategy. Pick based on where your
content comes from.

| Mode | Use when | Content arrives |
|---|---|---|
| `.chunk` | Static content you want to reveal block by block | All at once |
| `.token` | Streaming from an LLM or socket | Incrementally, as deltas |
| `.words` | Complete text you want typed out | All at once |

### `.chunk` — block-by-block

The default, and backward-compatible with 1.x. Markdown is split on blank lines
and each block is appended after `chunkRenderingDuration` seconds.

```swift
MDLatex.render(
    markdown: article,
    animation: AnimationConfiguration(
        isEnabled: true,
        chunkRenderingDuration: 0.3
    ),
    onChunkRendered: { markdownChunk, index in
        print("rendered block \(index)")
    },
    onComplete: { _ in
        print("done")   // .chunk passes an empty string
    }
)
```

Pass `AnimationConfiguration(isEnabled: false)` — or omit `animation` entirely —
for a single immediate render with no animation.

### `.token` — streaming

For content that arrives as deltas. Hand `render` the **full accumulated
markdown** on every update; MDLatex diffs it internally and appends only the new
text. The delta lands in a plaintext tail element immediately (so typing feels
instant), then gets promoted to fully parsed markdown once a syntactic boundary
is reached — a closed paragraph, a closed fenced code block, or a closed LaTeX
delimiter. Unclosed fences and half-written equations render as monospace until
they close, so you never see a broken half-parsed equation.

Set `isStreamComplete: true` on the final render to flush the residual tail and
fire `onComplete`.

```swift
struct StreamingMessageView: View {
    let messageID: String
    @State private var text = ""
    @State private var finished = false

    var body: some View {
        MDLatex.render(
            markdown: text,                 // full accumulated text, not the delta
            animation: AnimationConfiguration(mode: .token),
            cellKey: messageID,             // keep the same renderer across updates
            isStreamComplete: finished,
            onComplete: { _ in }
        )
        .task {
            for try await delta in stream {
                text += delta
            }
            finished = true
        }
    }
}
```

`.token` ignores `isEnabled` — selecting it is itself the opt-in, so
`AnimationConfiguration(mode: .token)` is enough.

### `.words` — typewriter reveal

For content you already have in full but want to reveal progressively. The
complete markdown is parsed once and KaTeX runs once over the whole thing — so
equations, code blocks, and tables are never fragmented — then each non-math
word fades in on a CSS delay ladder. Math and code appear as complete units.

```swift
MDLatex.render(
    markdown: answer,
    animation: AnimationConfiguration(
        isEnabled: true,
        mode: .words,
        msPerWord: 40      // ≈ 25 words/sec
    )
)
```

---

## Theming

```swift
MDLatex.render(
    markdown: content,
    theme: ThemeConfiguration(
        backgroundColor: .clear,
        fontColor: .primary,
        fontSize: 17,
        fontFamily: "Georgia",
        userInteractionEnabled: true
    )
)
```

| Parameter | Type | Default | Notes |
|---|---|---|---|
| `backgroundColor` | `Color` | `.black` | Use `.clear` to inherit your view's background |
| `fontColor` | `Color` | `.white` | Applies to body text and math |
| `fontSize` | `CGFloat` | `16` | Points; KaTeX scales relative to this |
| `fontFamily` | `String` | `"Arial"` | See [Custom fonts](#custom-fonts) |
| `userInteractionEnabled` | `Bool` | `true` | `false` disables text selection, link taps, and image taps |

The defaults are dark-mode oriented (white on black). For a light or
system-adaptive look, set `backgroundColor: .clear` and `fontColor: .primary`
and let the host view supply the background.

The rendered WebView never scrolls internally — it always sizes itself to its
full content height, so you scroll the SwiftUI container instead. Note that
`userInteractionEnabled: false` also suppresses `onImageTapped`.

### Custom fonts

`fontFamily` is resolved by looking for a **`.ttf` file of the same name in your
app's main bundle**. To use `fontFamily: "Georgia"`, ship `Georgia.ttf` in the
app target. The font is then inlined into the template as an `@font-face`.

Only `.ttf` is supported — `.otf` files are not found. Names that don't resolve
fall back to the WebView's default font rather than failing.

---

## Reusing renderers in lists (`cellKey`)

`cellKey` is an opaque, stable identifier for a logical piece of content. Views
sharing a `cellKey` share one renderer — meaning one pooled `WKWebView` with its
KaTeX skeleton already loaded and its HTML cached.

This matters in any recycling container. Without a `cellKey`, scrolling a
message off screen and back re-creates the renderer: the WebView reloads, KaTeX
re-initializes, and a half-streamed message restarts from the beginning.

```swift
List(messages) { message in
    MDLatex.render(
        markdown: message.text,
        animation: AnimationConfiguration(mode: .token),
        cellKey: "\(message.id)",     // ← stable across cell mounts
        isStreamComplete: message.isComplete
    )
}
```

Use anything stable and unique per logical item — a message ID, a row ID, a
paragraph UUID. When `cellKey` is `nil`, streaming modes synthesize a stable
per-view identity and static modes fall back to a content hash, so identical
re-renders still hit the cache.

---

## Performance

### Pre-warm the pool

Cold `WKWebView` initialization costs hundreds of milliseconds on low-end
hardware, and it's the dominant cost of first paint. Warm the pool before the
content is on screen — from a navigation transition, a list tap handler, or
`onAppear` of the preceding screen:

```swift
WebViewPool.shared.prewarm(count: 5)
```

Allocation is staggered one WebView per main-runloop hop rather than batched, so
touch handling and navigation animations keep running in between. The call is
idempotent — repeat calls within a process are no-ops.

`count` is capped internally: at most 2 WebViews are pre-warmed on
constrained-memory devices, and at most 5 elsewhere.

### Release renderers

Drain the renderer cache and return every retained `WKWebView` to the pool when
you leave the screen:

```swift
.onDisappear {
    MDLatex.releaseCachedRenderers()
}
```

Renderers rebuild lazily on the next `render(…)`. The cache also drains itself
on a system memory warning, so this is an optimization rather than a
requirement.

### Automatic sizing

On devices with ≤ 4 GiB of physical memory the pool cap is halved, since idle
pooled WebViews are pure memory pressure on hardware that can least afford it.
No configuration needed.

---

## Image taps

Tapping any rendered image — including images inside table cells — invokes
`onImageTapped` with the image's URL:

```swift
struct GalleryView: View {
    @State private var selectedURL: String?
    @State private var isPresented = false

    var body: some View {
        MDLatex.render(
            markdown: """
            ![Diagram](https://example.com/diagram.png)

            | Figure | Image |
            |---|---|
            | **Fig 1** | ![Fig 1](https://example.com/fig1.png) |
            """,
            onImageTapped: { url in
                selectedURL = url
                isPresented = true
            }
        )
        .sheet(isPresented: $isPresented) {
            if let selectedURL {
                FullScreenImageViewer(url: selectedURL)
            }
        }
    }
}
```

---

## Markdown and LaTeX support

### Markdown

Parsing is **CommonMark** (libcmark 0.29 via Down), plus a table extension
implemented in this package. Tables are converted to HTML before the CommonMark
pass; everything else is standard CommonMark.

| Supported | Not supported |
|---|---|
| Headings, bold, italics | Strikethrough (`~~text~~`) |
| Inline code, fenced code blocks with language hints | Task lists (`- [x]`) |
| Blockquotes, horizontal rules | Autolinked bare URLs |
| Ordered and unordered lists | Footnotes |
| Links and images | |
| Pipe tables, including math and formatting in cells | |
| Raw HTML passthrough | |

Down 0.11.0 vendors plain libcmark, not `cmark-gfm`, so the GFM-only inline
extensions above are not available — `~~text~~` and `- [ ]` render literally.
If you need them, they'd have to be handled the same way tables are, as a
pre-pass; contributions welcome.

### LaTeX

| Syntax | Renders as |
|---|---|
| `\( … \)` | Inline math |
| `\[ … \]` | Display math |
| `\( \ce{ … } \)` | Chemical equations (via `mhchem`) |

`$ … $` and `$$ … $$` are **not** recognized — the delimiters are `\( \)` and
`\[ \]` only. This is deliberate: currency amounts in prose would otherwise be
parsed as math. Display math wider than the viewport scrolls horizontally rather
than clipping, and malformed expressions render as-is instead of throwing.

`\ce` is an `mhchem` macro, not a delimiter — it must sit inside math
delimiters, e.g. `\( \ce{2H2 + O2 -> 2H2O} \)`.

Anything KaTeX supports works — fractions, integrals, sums, matrices, aligned
environments, Greek, operators, accents. See the
[KaTeX function reference](https://katex.org/docs/supported.html) for the full
list.

### Math inside tables

Table cells go through the same Markdown and LaTeX pipeline as body text, so
mixed content works:

```swift
MDLatex.render(markdown: """
| **Formula** | **Description** | **Field** |
|---|---|---|
| \\( E = mc^2 \\) | *Mass–energy equivalence* | `Nuclear physics` |
| \\( F = ma \\) | **Newton's second law** | [Mechanics](https://example.com) |
| \\( \\sum_{i=1}^n F_i = 0 \\) | *Equilibrium condition* | Statics |
""")
```

Cells may also contain images. Two limitations worth knowing:

- **One line per row.** A cell's content cannot span source lines, so block
  constructs (bullet lists, multiple paragraphs) don't form inside a cell.
- **Empty cells are dropped.** The converter filters empty cells, so a row with
  a blank cell shifts its remaining columns left. Put a placeholder such as `—`
  in cells you want to keep empty.

Table detection is a line-and-pipe pre-pass, not a full grammar. Well-formed
pipe tables work reliably; irregular ones may be mis-parsed rather than passed
through untouched.

---

## API reference

### `MDLatex.render(…)`

```swift
public static func render(
    markdown: String,
    theme: ThemeConfiguration = ThemeConfiguration(),
    animation: AnimationConfiguration = AnimationConfiguration(),
    width: CGFloat = UIScreen.main.bounds.width,
    cellKey: String? = nil,
    isStreamComplete: Bool = false,
    onComplete: ((String) -> Void)? = nil,
    onChunkRendered: ((String, Int) -> Void)? = nil,
    onImageTapped: ((String) -> Void)? = nil
) -> some View
```

| Parameter | Description |
|---|---|
| `markdown` | Markdown source, optionally containing LaTeX. In `.token` mode, the full accumulated text. |
| `theme` | Colors, font, and interaction. See [Theming](#theming). |
| `animation` | Animation strategy and timing. See [Animation modes](#animation-modes). |
| `width` | Layout width in points. Height is derived from content. |
| `cellKey` | Stable per-item identity for renderer reuse. See [`cellKey`](#reusing-renderers-in-lists-cellkey). |
| `isStreamComplete` | `.token` only. `true` on the final render flushes the tail and fires `onComplete`. |
| `onComplete` | Called when rendering finishes. See the payload table below. |
| `onChunkRendered` | `.chunk` only. Called after each block with `(markdownChunk, index)`. |
| `onImageTapped` | Called with the image URL when a rendered image is tapped. Requires `userInteractionEnabled: true`. |

The `String` passed to `onComplete` depends on the mode — treat the callback as
a completion signal rather than a source of content:

| Mode | `onComplete` receives |
|---|---|
| No animation (`isEnabled: false`) | The rendered HTML |
| `.chunk` | Empty string |
| `.words` | Empty string |
| `.token` | The final accumulated markdown |

Likewise `onChunkRendered` receives the raw **markdown** for that chunk, not
HTML.

### `MDLatex.releaseCachedRenderers()`

```swift
public static func releaseCachedRenderers()
```

Drains the process-wide renderer cache, returning every retained `WKWebView` to
the pool. Thread-safe. Renderers rebuild lazily on the next `render(…)`.

### `ThemeConfiguration`

```swift
public init(
    backgroundColor: Color = .black,
    fontColor: Color = .white,
    fontSize: CGFloat = 16,
    fontFamily: String = "Arial",
    userInteractionEnabled: Bool = true
)
```

Exposes a computed `font: Font` built from `fontFamily` and `fontSize`.

### `AnimationConfiguration`

```swift
public init(
    isEnabled: Bool = false,
    chunkRenderingDuration: TimeInterval = 0,
    mode: AnimationMode = .chunk,
    msPerWord: Int = 40
)
```

| Property | Applies to | Description |
|---|---|---|
| `isEnabled` | `.chunk`, `.words` | Master toggle. `.token` is always active. |
| `chunkRenderingDuration` | `.chunk` | Seconds between blocks. |
| `mode` | — | `.chunk`, `.token`, or `.words`. |
| `msPerWord` | `.words` | Milliseconds per word. Default `40`. |

Negative timings are clamped to `0` with a debug warning rather than trapping,
so a misconfiguration can't crash the host app.

### `AnimationMode`

```swift
public enum AnimationMode: Sendable {
    case chunk
    case token
    case words
}
```

### `WebViewPool`

```swift
public static let shared: WebViewPool
public func prewarm(count: Int = 5)
```

See [Performance](#performance).

---

## How it works

1. **Markdown → HTML.** [Down](https://github.com/johnxnguyen/Down) (libcmark
   0.29) parses the Markdown as CommonMark. Tables are not part of CommonMark,
   so they are converted to HTML by this package before the CommonMark pass.
2. **LaTeX extraction.** Before parsing, LaTeX spans are lifted out and replaced
   with placeholders so the Markdown parser can't mangle them, then restored
   afterward — including inside HTML-escaped contexts such as table cells.
3. **Table cell processing.** Each cell's contents are run through the Markdown
   and LaTeX pipeline individually, so inline formatting and math work inside
   cells.
4. **Rendering.** The HTML is injected into a `WKWebView` running a bundled
   KaTeX template. `auto-render` typesets the math; `mhchem` handles chemistry.
5. **Height reporting.** The template measures its own content and reports the
   height back over the JS bridge, which SwiftUI uses to size the view.
6. **Pooling.** WebViews come from `WebViewPool` and renderers are cached in an
   LRU store keyed by `cellKey`, so scroll recycling doesn't pay reload costs.

### Architecture

| File | Responsibility |
|---|---|
| `MDLatex.swift` | Public entry point |
| `Config/ThemeConfiguration.swift` | Colors, font, interaction |
| `Config/AnimationConfiguration.swift` | Animation strategy and timing |
| `MarkdownLatexView.swift` | Core SwiftUI view and view model |
| `MarkdownLatexViewModelStore.swift` | LRU renderer cache keyed by `cellKey` |
| `Helpers/MarkdownLatexParser.swift` | LaTeX extraction and restoration |
| `WebView.swift` | `WKWebView` wrapper, JS bridge, teardown |
| `WebViewPool.swift` | WebView recycling and pre-warming |
| `WithAnimation/MarkdownLatex+Streaming.swift` | `.token` delta streaming |
| `WithAnimation/MarkdownLatex+WordReveal.swift` | `.words` reveal |
| `WithAnimation/MarkdownLatexView+WithAnimation.swift` | `.chunk` rendering |
| `WithoutAnimation/MarkdownLatex+WithoutAnimation.swift` | One-shot rendering |
| `Resources/katex_template.html` | HTML/CSS/JS template |
| `KatexAssets/` | Bundled KaTeX JS, CSS, and fonts |

---

## Security

Markdown is parsed with raw-HTML passthrough and injected via `innerHTML`, so
the rendering template runs under a strict Content Security Policy as a
defense-in-depth measure. `script-src` carries a per-load nonce and no
`'unsafe-inline'`, so inline `on*` handlers and `javascript:` URLs in the
rendered content are refused by the engine — they cannot carry the nonce.
`connect-src`, `object-src`, `frame-src`, `base-uri`, and `form-action` are all
`'none'`. The vendored KaTeX files were verified against the published KaTeX
SHA-384 Subresource Integrity hashes when they were bundled.

Markdown is still untrusted input. If you render content authored by other
users, note that images and links resolve to their remote origins as normal
web requests.

Found a security issue? Please open a GitHub security advisory rather than a
public issue.

---

## Contributing

Contributions are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for setup,
conventions, and the pull request process.

For bugs and feature requests, please open an issue with a minimal markdown
sample that reproduces the problem.

---

## License

MDLatex is available under the MIT License. See [LICENSE](LICENSE).

### Third-party licenses

| Component | License |
|---|---|
| [KaTeX](https://katex.org) 0.16.22 (bundled) | MIT — see [NOTICE](NOTICE) |
| [Down](https://github.com/johnxnguyen/Down) | MIT |

---

## Acknowledgments

Built on [Down](https://github.com/johnxnguyen/Down) for CommonMark parsing and
[KaTeX](https://katex.org) for fast, high-quality LaTeX typesetting.
