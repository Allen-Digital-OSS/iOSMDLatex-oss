# MDLatex

MDLatex renders Markdown with embedded LaTeX inside a SwiftUI view, using a bundled
copy of KaTeX in an offline `WKWebView`. It is built for chat-style surfaces: content
can be painted in one shot, streamed token-by-token, or revealed word-by-word; WebViews
and view models are pooled and LRU-cached so a long conversation does not spawn one
WebContent process per message. Skins let the host app restyle the same markdown, for
example as a ruled notebook page, with its own CSS and script.

[![CI](https://github.com/Allen-Digital-OSS/iOSMDLatex-oss/actions/workflows/ci.yml/badge.svg)](https://github.com/Allen-Digital-OSS/iOSMDLatex-oss/actions/workflows/ci.yml)
![SwiftPM](https://img.shields.io/badge/SwiftPM-compatible-brightgreen.svg)
![Swift 5.7](https://img.shields.io/badge/Swift-5.7-orange.svg)
![iOS 14+](https://img.shields.io/badge/iOS-14%2B-blue.svg)
![License: MIT](https://img.shields.io/badge/License-MIT-lightgrey.svg)

## Features

- Markdown plus LaTeX in a single pass — math is lifted out before parsing and restored
  afterwards, so it is never mangled by the Markdown engine.
- Three animation modes: `.chunk` (block-level), `.token` (true streaming), `.words`
  (typewriter reveal).
- Offline KaTeX 0.16.22 with `mhchem`; no CDN, no network fetch for math assets.
- Skins: the host app passes its own CSS (plus an optional script, fonts and images) to
  restyle replies, with no fork and no extra repository.
- Theming: background, ink colour, font size, and a font family: the bundled default
  (Plus Jakarta Sans Medium) or any TTF in the host app bundle.
- Markdown pipe tables via a built-in preprocessor, including LaTeX and inline Markdown
  inside cells.
- Image tap callbacks for wiring up a full-screen viewer.
- WebView pool, prewarming, LRU view-model cache, and automatic drain on memory warnings.
- Stable row heights: one settled height report per render, a measured-height cache, and
  `estimatedHeight` / `onHeightChange` so your app can persist heights.
- Defense in depth for untrusted replies: a CSP nonce, a DOM sanitizer on every `innerHTML`
  sink, a navigation lock and KaTeX size limits.

## Requirements

- iOS 14.0+ (UIKit/WebKit — this package is **iOS-only**; it does not build for macOS)
- Swift 5.7+ (swift-tools 5.7); tested with Xcode 16 and later
- One dependency: [Down](https://github.com/johnxnguyen/Down) 0.11+ (cmark)

## Installation

Swift Package Manager — add to `Package.swift`:

```swift
.package(url: "https://github.com/Allen-Digital-OSS/iOSMDLatex-oss", from: "3.2.0")
```

and to your target:

```swift
.target(name: "YourTarget", dependencies: [.product(name: "MDLatex", package: "iOSMDLatex-oss")]),
```

The package identity comes from the repository URL, so the `package:` label is
`iOSMDLatex-oss`; the module you `import` is `MDLatex`.

Or in Xcode: **File > Add Package Dependencies**, enter
`https://github.com/Allen-Digital-OSS/iOSMDLatex-oss`, pick 3.2.0 or later and add the
`MDLatex` library to your app target.

> **Pin 3.2.0 or later.** The `v2.2.0` tag in this repository points at 1.0.x code, not at
> 2.2.0. Versions 2.x and 3.1.0 were never published here; 3.2.0 is the first release after
> 1.0.x.

## Quick start

```swift
import SwiftUI
import MDLatex

struct AnswerView: View {
    let markdown: String

    var body: some View {
        MDLatex.render(
            markdown: markdown,
            theme: ThemeConfiguration(
                backgroundColor: .clear,
                fontColor: .black,
                fontSize: 16,
                fontFamily: "PlusJakartaSans-Medium"
            ),
            width: UIScreen.main.bounds.width - 32,
            onComplete: { html in
                print("rendered \(html.count) chars of HTML")
            },
            onImageTapped: { url in
                print("tapped image: \(url)")
            }
        )
    }
}
```

With the default `AnimationConfiguration()` (animations off) the content is converted to
HTML once, cached per view model, and injected in a single call.

## Streaming and animation

`AnimationConfiguration(isEnabled:chunkRenderingDuration:mode:msPerWord:)` selects the
strategy. `.token` is always active even when `isEnabled` is `false` — passing the mode
is an explicit opt-in; `.chunk` and `.words` honour `isEnabled`.

| Mode | Use it when | Cadence knob |
| --- | --- | --- |
| `.chunk` (default) | You have the full text and want cheap block-by-block reveal. Splits on `\n\n` and injects one block per tick. | `chunkRenderingDuration` (seconds per block) |
| `.token` | You are appending model output as it arrives. Each new prefix delivers a delta into a plaintext tail, promoted into parsed Markdown at paragraph / fence / math boundaries. | — |
| `.words` | The reply is already complete and you want a typewriter reveal. The whole text is parsed and KaTeX-rendered once, then words fade in on a CSS delay ladder — math, code, and tables are never fragmented. | `msPerWord` (default 40) |

```swift
MDLatex.render(
    markdown: message.text,                       // grows as tokens arrive
    theme: theme,
    animation: AnimationConfiguration(mode: .token),
    width: maxWidth,
    cellKey: "\(message.id)",
    isStreamComplete: message.isFinished,
    onComplete: { _ in viewModel.markRendered(message.id) }
)
```

### cellKey

`cellKey` is the identity of the logical cell. The same key returns the same view model,
which means the same `WKWebView` with its KaTeX skeleton already loaded and its HTML
cache intact — so a chat row that scrolls off and back does not reload the template.
Pass a stable message id.

**A `cellKey` must be unique per visible instance.** Two views on screen with the same key
share one view model and one `WKWebView`, and UIKit can show a view in only one place.
When `cellKey` is `nil` or empty, each view instance gets its own key (kept for the
lifetime of that view), so two identical replies never share a WebView — but a view
SwiftUI recreates starts over. In `.token` and `.words` mode a missing `cellKey` logs a
warning in DEBUG builds.

### isStreamComplete

`.token` only. Set it to `true` on the final render so the residual tail is force-committed
even without a syntactic boundary, and `onComplete` fires. It is a no-op in the other
modes.

### onComplete payload

The completion string is not the same in every mode. Treat it as a signal, and read the
markdown you already own rather than the payload, unless you specifically need the HTML:

| Mode | `onComplete` receives |
| --- | --- |
| Animations disabled | The rendered HTML, **before sanitizing** (or the cached HTML on a repeat render). Don't put it into another web view as is. |
| `.chunk` | An empty string, after the last chunk is injected |
| `.token` | The complete markdown source, once on `isStreamComplete` |
| `.words` | An empty string, after the last word's fade ends |

`onChunkRendered(chunk, index)` fires **only** in animated `.chunk` mode. `onImageTapped`
works in every mode and only receives `https:` and `data:image/` URLs, so it is safe to
open what it gives you.

These are parameters of `MDLatex.render(...)`, not view modifiers — there is no public
`.onComplete { }` / `.onChunkRendered { }` chained onto the returned view.

### Heights

The view sizes itself to its content. The page reports its height once per render, after
fonts have loaded and layout has settled; later real changes (an image arriving, streamed
text) are coalesced to at most one report per frame. Reports from the empty skeleton or a
superseded render are ignored.

MDLatex remembers the last measured height per `cellKey`, width (rounded to a point) and
theme, for up to 500 cells, so a row scrolling back in mounts at its size. To keep heights
across launches, persist them yourself:

```swift
MDLatex.render(
    markdown: message.text,
    theme: theme,
    width: maxWidth,
    cellKey: "\(message.id)",
    estimatedHeight: message.cachedHeight,           // used when MDLatex has no measurement
    onHeightChange: { height in store.saveHeight(height, for: message.id) }
)
```

The view does not shrink below its initial height (the cached measurement, else
`estimatedHeight`) until the page has confirmed its content height; growth — streaming,
the `.words` reveal — is applied as it happens.

## Theming

```swift
ThemeConfiguration(
    backgroundColor: .clear,      // .clear maps to CSS `transparent`
    fontColor: .black,
    fontSize: 16,                 // px in the WebView
    fontFamily: "PlusJakartaSans-Medium", // default; ships with the library
    userInteractionEnabled: true,
    style: .standard,
    allowsRemoteImages: true      // false: only data: images and your skin's files
)
```

`width` defaults to the screen width. Pass your container's width when the content doesn't
span the screen (iPad split view, Stage Manager, padded rows).

Rendered content is often untrusted, and a remote image is a request to a server the
content chose: it tells that server the reply was shown, and its URL can carry text out of
the reply. Set `allowsRemoteImages: false` to refuse every remote image and CSS `url()`.

`fontFamily` resolves to a real `@font-face`: MDLatex looks for `<fontFamily>.ttf` in its
own bundle first (`Sources/MDLatex/Fonts/`, which holds the default theme's
`PlusJakartaSans-Medium`), then in your app's main bundle. The file is served to the page
by MDLatex's `mdl-resource:` URL scheme handler, not inlined, so a page doesn't carry the
font's bytes. If no file matches, it falls back to a `local(...)` system stack and logs an
error — so ship `MyFont.ttf` as a bundle resource and pass `fontFamily: "MyFont"`.

`fontFamily` may name a single weight (e.g. `"MyFont-Medium"`). If a heavier face of the same
family sits in the same folder (e.g. `MyFont-Bold.ttf`; files named like the family are tried
first), the one closest to bold is served too, so headings and `**bold**` use it instead of
WebKit's synthetic bold.

Use `theme.with(style:)` to keep one chat theme and flip only the skin per message.

## Skins

`.standard` is the plain template. Any other look is a **skin** your app supplies: a
stylesheet, and optionally a script, that MDLatex inlines into the page. Put the files in
your app bundle and load them by name:

```swift
// App bundle: paper.css, plus optional paper.js and any fonts/images paper.css references.
enum ReplySkins {
    static let paper: RenderStyle = {
        do {
            return try RenderStyle.skin(named: "paper")
        } catch {
            assertionFailure("paper skin: \(error)")   // RenderStyleError
            return .standard
        }
    }()
}

MDLatex.render(
    markdown: message.text,
    theme: chatTheme.with(style: message.isPaper ? ReplySkins.paper : .standard),
    width: maxWidth,
    cellKey: "\(message.id)"
)
```

`try RenderStyle.skin(named:in:subdirectory:)` reads `<name>.css` and `<name>.js` from any
bundle (pass `subdirectory:` for a folder reference) and caches the result — a failure too.
To build a skin in code, use `try RenderStyle(name:css:script:resourceBundle:)`. Both throw
`RenderStyleError`:

| Error | When |
| --- | --- |
| `.invalidName(name)` | the name isn't `[a-z][a-z0-9-]*` |
| `.stylesheetNotFound("<name>.css")` | `skin(named:)` found no stylesheet |
| `.resourceNotFound(url)` | a relative `url(...)` names no file inside the bundle's resource directory, or no `resourceBundle` was given |

### Writing a skin

- **Name.** Lowercase, `[a-z][a-z0-9-]*`. It is stamped on `<body>` as a class; an
  invalid name throws `RenderStyleError.invalidName`.
- **Scope every rule** to `body.<name>` or `.<name>`, so nothing leaks into other replies.
- **Page structure.** These are stable across releases:

  | Element | What it holds |
  | --- | --- |
  | `body.<name>` | the page; the theme's font, colour and size are set here |
  | `#page.mdl-page` | the card around the reply; paint backgrounds and borders here |
  | `#content.mdl-content` | the parsed Markdown blocks |
  | `#stream-tail.mdl-stream-tail` | the plain-text tail while `.token` streams |

  The template's own rules on these have zero specificity (`:where(#content)`), so any
  `.mdl-*` rule in a skin wins.
- **Fonts and images.** Reference them relative to the stylesheet, as you normally would:
  `@font-face { font-family: 'Hand'; src: url('Hand.ttf'); }`. MDLatex resolves each one
  next to the stylesheet, then from the bundle's resource directory, and rewrites it to an
  `mdl-resource://…` URL that its scheme handler serves (only files a skin or theme
  registered are served). A `?query` or `#fragment` is ignored. A reference must stay
  inside the resource directory: `../` that leaves it, a protocol-relative `//host/…`, or a
  missing file throws `RenderStyleError.resourceNotFound`. `data:` URLs are kept as
  written; `https:` works for images but not fonts (the page's CSP refuses remote fonts).
- **Script (optional).** It runs once in `<head>` under the page's CSP nonce. To react to
  rendering, set hooks:

  ```js
  window.MDLatexSkin = {
      apply(body) { /* once, after the page loads: measure, set CSS variables */ },
      afterRender(container) { /* after each render pass and late font loads */ }
  };
  ```

  The page re-measures its height after the hooks run, so layout changes are picked up.
- **Trust.** A skin is the host app's own code. Reply HTML can't reuse a skin's classes:
  the sanitizer strips every class except `language-*`.
- **Updates.** A skin's identity includes its content, so a changed CSS or script reloads
  the replies that show it. Create skins once (a `static let`); `skin(named:)` caches
  anyway.

## Math

- Delimiters: `\(inline\)` and `\[display\]`. **`$` and `$$` are not delimiters** — `$` is
  escaped on the way into the WebView so prices and shell snippets render as text.
- KaTeX 0.16.22 is vendored in `Sources/MDLatex/KatexAssets` together with `auto-render`,
  `mhchem` (so `\ce{...}` works), and the woff2 font files. Nothing is fetched from a CDN.
- Math is extracted to placeholders before Markdown parsing and reinserted into the HTML
  afterwards, including inside table cells, so the Markdown engine never sees LaTeX.

## Tables

The bundled cmark build has no GFM table extension, so MDLatex preprocesses pipe tables
into HTML itself before handing the text to Down. What the preprocessor handles:

- A header row containing `|` followed by a separator row containing `|` and `-`.
- Each cell is parsed as Markdown (bold, italic, links, inline code, images) with the
  wrapping `<p>` stripped.
- LaTeX inside cells, because extraction happens before table processing.

Known limits: column alignment in the separator row is ignored, and a row is only
consumed while it keeps containing `|`. Empty cells in the middle of a row (`| a || c |`)
are kept so columns stay aligned.

Because cmark runs without GFM extensions, **strikethrough (`~~text~~`), task lists
(`- [x]`), and GFM autolinks are not supported**. Headings, lists, emphasis, blockquotes,
fenced code, images, links, and horizontal rules all work.

## Security

Chat and model output is untrusted, so the render path is hardened twice:

- **CSP.** The skeleton ships a `Content-Security-Policy` meta with `default-src 'none'`,
  `connect-src 'none'`, `base-uri 'none'`, `object-src 'none'`, and `script-src` limited
  to a CSPRNG-generated nonce, fresh for each assembled skeleton. Only the template's own script tags (and a
  skin's script) carry the nonce, so injected inline handlers and `javascript:` URLs cannot
  execute. Images are allowed over `https:`, `data:`, `blob:` and `mdl-resource:`; fonts
  from the bundle (`file:`), `mdl-resource:` and `data:`; everything else is denied.
- **Sanitizer.** Every string that reaches an `innerHTML` sink is first parsed in an inert
  `DOMParser` document, stripped of dangerous elements (`script`, `iframe`, `style`,
  `object`, `meta`, `base`, form controls, SVG animation, …), of all `on*`, `id` and
  `name` attributes (no DOM clobbering), of `position: fixed` styles, and of
  `javascript:` / `vbscript:` / `data:text/html` URLs. Only `language-*` classes survive (the fenced-code language), so
  reply HTML can't borrow a skin's look. LaTeX is plain text at that point and
  round-trips untouched.
- **No navigation.** Only the skeleton's own load (and the pool's `about:blank`) may
  navigate the page: links, `<meta refresh>` and script-set locations are cancelled, and
  link previews are off.
- **Limits.** KaTeX runs with `trust: false`, `maxSize: 100` (em) and `maxExpand: 1000`,
  and reported heights are capped at 100,000 pt, so one reply can't produce a page
  millions of pixels tall.
- **Remote images** load over `https:` unless `allowsRemoteImages` is `false`.
- **No CDN.** KaTeX and its fonts are loaded from the package bundle over the
  `loadHTMLString` base URL; a skin's CSS and script are inlined and its fonts and images
  come from your bundle over `mdl-resource:`.

## Performance and memory

- **WebView pool.** `WebViewPool.shared` keeps at most 3 idle `WKWebView`s (2 on devices
  with ≤4 GiB RAM), clearing delegates and script handlers before a WebView re-enters the
  pool. A WebView goes back to the pool only once no row shows it.
- **Prewarming.** Call `WebViewPool.shared.prewarm(count: 3)` from the screen that leads
  into the chat so the cold `WKWebView` allocations are paid before the first cell renders.
  Allocation is staggered one WebView per main-runloop hop, so it never freezes a
  transition; the call is idempotent per process and capped to the pool size.
- **View-model store.** `MarkdownLatexViewModelStore` is a process-wide LRU of view models
  keyed by `cellKey`, capacity 12 (4 on ≤4 GiB devices). Each entry pins one live
  WebContent process, so the capacity is deliberately near the visible-window size. A view
  model whose row is on screen is never evicted or dropped, so the store exceeds its
  capacity only by the visible rows beyond it.
- **Process budget.** Live `WKWebView`s ≤ pool size + store capacity + visible rows beyond
  the capacity: 3 + 12 normally, 2 + 4 on a ≤4 GiB device.
- **Draining.** `MDLatex.releaseCachedRenderers()` empties the store and returns every
  WebView no row shows to the pool; rows still on screen release theirs when they go —
  call it on chat dismiss. On `UIApplication.didReceiveMemoryWarningNotification` the store
  drains the same way and the pool drops its idle WebViews.

```swift
WebViewPool.shared.prewarm(count: 3)   // before pushing the chat screen
MDLatex.releaseCachedRenderers()       // on dismiss
```

## Architecture

- `MDLatex` — public entry point: `render(...)` and `releaseCachedRenderers()`.
- `MarkdownLatexView` — the SwiftUI view; owns state, dispatches on `AnimationMode`.
- `MarkdownLatexViewModelStore` — process-wide LRU of view models (and heights) by cell key.
- `WebViewPool` — reusable `WKWebView`s with optional prewarming, and which rows own each.
- `WebView` — `UIViewRepresentable` bridge: a container that hosts the view model's
  WebView (swapped if the view model changes); handles `contentHeight`, `imageTapped`, and
  `animationComplete` script messages plus WebContent-process termination.
- `ResourceSchemeHandler` — serves registered skin and theme fonts and images over
  `mdl-resource:`.
- `ThemeConfiguration` — colours, font and skin; `RenderStyle` — a skin and how it is
  loaded and inlined.
- `AnimationConfiguration` / `AnimationMode` — strategy and cadence.
- `MarkdownLatexParser` — LaTeX extraction to placeholders and restoration into HTML.
- `Resources/katex_template.html` — skin-agnostic skeleton: CSP, sanitizer, KaTeX
  bootstrap, and the `apply` / `afterRender` skin hooks.
- `KatexAssets/` — vendored KaTeX, auto-render, mhchem, fonts.

## Contributing and testing

Fork, branch, and open a pull request; bugs and feature requests go to the
[issue tracker](https://github.com/Allen-Digital-OSS/iOSMDLatex-oss/issues). See
[CONTRIBUTING.md](CONTRIBUTING.md) for the details and [SECURITY.md](SECURITY.md) for
reporting a vulnerability.

This is an iOS-only package, so `swift build` / `swift test` fail on macOS (no UIKit).
Use xcodebuild against a simulator:

```sh
xcodebuild build -scheme MDLatex -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' -skipPackagePluginValidation

xcrun simctl list devices available | grep iPhone   # pick a UDID
xcodebuild test -scheme MDLatex \
  -destination 'platform=iOS Simulator,id=<SIM_UDID>' -skipPackagePluginValidation
```

Lint with SwiftLint against the repository's `.swiftlint.yml`:

```sh
swiftlint --strict
```

## What's new in 3.2.0

- **Hardened for untrusted content.** Stricter sanitizer (no DOM clobbering, no form
  controls or SVG animation), a navigation policy that only allows the renderer's own
  loads, KaTeX size limits, a height cap, and `allowsRemoteImages` to turn off remote
  images. `onImageTapped` only delivers `https:` and `data:image/` URLs.
- **Correctness.** `\(0<x<1\)` renders; edited messages re-render in every mode; `.chunk`
  and `.words` replies don't replay when scrolled back; streaming copes with tokens that
  split a character and no longer breaks the paragraph after each formula.
- **Swift 6.** `ThemeConfiguration` and `AnimationConfiguration` are `Sendable`.
- **Source compatible** with 3.1.0. `width` is now optional (still defaults to the screen
  width).

## What's new in 3.1.0

- **Inline math sits on the line.** Inline formulas no longer float above the surrounding
  text; fractions and subscripts hang below the baseline as in print.
- **A single newline is a line break.** Lines such as multiple-choice options sent one per
  line, without blank lines between them, now render on separate lines. A blank line still
  starts a new paragraph. If you relied on single newlines joining into one line, join
  them before rendering.

## What's new in 3.0.0

- **Skins from the host app.** `RenderStyle` is now a value any app can create, from files
  (`try RenderStyle.skin(named:)`) or from code. Fonts and images a skin references are
  served from your bundle automatically.
- **Height API.** `estimatedHeight` and `onHeightChange` on `MDLatex.render(...)`; one
  settled height report per render instead of several.
- **No skin ships in the package.** The notebook skin and its Kalam font moved out; the
  package is smaller and apps ship the looks they want as their own skins.
- **Includes 2.5.0–2.5.3.** The inline-image border, hover-only image zoom, real bold
  face, the blank-reply fixes for recycled and drained renderers, and heights measured
  with the theme's fonts in every animation mode.

### Upgrading from 2.x

- `RenderStyle.notebook` is gone. Ship the look as your own skin and pass it with
  `theme.with(style:)`.
- `RenderStyle` is a struct: `init?(rawValue:)`, `rawValue`, `CaseIterable` and `switch`
  over it are gone. Compare with `==` or read `name`. Creating one throws
  `RenderStyleError`.
- A `cellKey` must be unique per visible row; without one each view gets its own key
  (identical replies no longer share a content-hash key).
- Page classes are renamed `nb-page` / `nb-content` / `nb-stream-tail` →
  `mdl-page` / `mdl-content` / `mdl-stream-tail`.
- A skin script sets `window.MDLatexSkin = { apply, afterRender }` instead of
  `MDLatexStyles[<name>] = …`.

### Upgrading from 1.0.x

1.0.x was the last release published in this repository before 3.2.0. Most call sites keep
compiling: `MDLatex.render(markdown:theme:animation:width:onComplete:onChunkRendered:onImageTapped:)`
still exists, and the new parameters (`cellKey`, `isStreamComplete`, `estimatedHeight`,
`onHeightChange`) all have defaults. What changes:

- **No network.** KaTeX, `auto-render`, `mhchem` and their fonts are bundled; 1.0.x loaded
  them from a CDN. Nothing to configure, and the page's CSP now blocks every fetch.
- **Default font.** `ThemeConfiguration.fontFamily` defaults to `PlusJakartaSans-Medium`
  (shipped in the package) instead of `Arial`. Pass `fontFamily: "Arial"` to keep the old
  look, or name any `.ttf` in your app bundle.
- **Single newlines are line breaks** (see 3.1.0 above).
- **Markdown is CommonMark plus pipe tables.** Strikethrough, task lists and GFM autolinks
  were never supported, despite what the 1.0.x README said.
- **`cellKey`.** In a list or chat, pass a stable, unique id per row (see [cellKey](#cellkey))
  so a row that scrolls back keeps its WebView and height.
- **New in 2.x/3.x, opt in when you need them:** `.token` streaming and `.words` reveal,
  skins, `WebViewPool.shared.prewarm(count:)`, `MDLatex.releaseCachedRenderers()`, and the
  height API.

Full history: [CHANGELOG.md](CHANGELOG.md).

## License

MDLatex is released under the MIT license — see [LICENSE](LICENSE).

The bundled Plus Jakarta Sans font is licensed under the SIL Open Font License 1.1,
© 2020 The Plus Jakarta Sans Project Authors — see
[`Sources/MDLatex/Fonts/OFL.txt`](Sources/MDLatex/Fonts/OFL.txt).

## Acknowledgments

- [Down](https://github.com/johnxnguyen/Down) for Markdown (cmark) parsing.
- [KaTeX](https://katex.org) for fast, offline LaTeX rendering.
