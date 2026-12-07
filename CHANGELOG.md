# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Note on versions in this repository

This repository published 1.0.0–1.0.3 and then 3.2.0. The 1.0.5–3.1.0 entries are
releases of the upstream package between those two, kept for the record; they were
not tagged here. The `v2.2.0` tag in this repository points at 1.0.x code. Pin 3.2.0
or later.

## [Unreleased]

## [3.2.0] - 2026-12-07

Source compatible with 3.1.0. Rendered content is treated as untrusted
throughout; see SECURITY.md.

### Added
- `ThemeConfiguration(allowsRemoteImages:)`, default `true`. `false` drops
  `https:` from the page's `img-src`, so a reply can't load remote images or
  CSS `url()`s (no read receipts, no data in image URLs).
- `ThemeConfiguration` and `AnimationConfiguration` are `Sendable` (a
  `static let` theme compiles under Swift 6); `AnimationConfiguration` and
  `AnimationMode` are `Hashable`.
- `PrivacyInfo.xcprivacy`: no tracking, no data collected, no
  required-reason APIs.

### Changed
- `MDLatex.render(width:)` is `CGFloat?`, default `nil` (the screen width,
  as before). A non-finite or non-positive width falls back to it. Passing a
  `CGFloat` still compiles.
- `onImageTapped` only receives `https:` and `data:image/` URLs.
- The sanitizer also removes `id`, `name` and `form` attributes, form
  controls (`input`, `button`, `textarea`, `select`, `option`, `dialog`),
  SVG animation elements and `foreignObject`, and `style` attributes with
  `position: fixed`/`sticky`.
- KaTeX runs with `maxSize: 100` (em) and `maxExpand: 1000`; reported
  heights are capped at 100,000 pt.
- WebViews have `allowsLinkPreview = false`.

### Fixed
- `\(0<x<1\)` lost the formula and the rest of its paragraph: restored
  LaTeX is now HTML-escaped. Math inside a code span stays text.
- Text could forge a LaTeX placeholder (`<<<LATEX_0>>>`); placeholders now
  carry a random per-render token.
- An unclosed `\[` followed by a long run of whitespace hung the main
  thread (the pattern backtracked cubically). The match is now linear.
- The navigation policy allowed every `.other` load, so a `<meta refresh>`
  or a script-set `location` (with the sanitizer bypassed) could move the
  page. Only the skeleton's own URL and the pool's `about:blank` load.
- `<img name="getElementById">` replaced `document.getElementById`, and an
  `id="stream-tail"` in a reply shadowed the page's own element: renders
  then threw or the reply came out empty.
- The sanitizer could be disabled by the markup it was cleaning:
  `<img name="createTreeWalker">` (or a form's named controls) shadowed the
  methods it called on its own parsed document, so it threw. It now calls
  the DOM prototypes' methods directly, and fails closed (renders nothing)
  if it throws.
- The link-blocking navigation delegate matches the SDK's `@MainActor
  @Sendable` handler, so the package builds under strict concurrency, and is
  pinned to its selector, so a future signature drift fails the build rather
  than silently allowing every navigation.
- `width: .infinity` (or NaN) crashed (`Int(_:)` on a non-finite value).
- A WebView the full pool refused could be deallocated on a background
  queue; it is now released on the main thread.
- Display P3 colours produced invalid CSS hex (`#12C…`); channels are
  clamped.
- The one-pass and `.chunk` modes ignored a new `markdown` for the same row
  (an edited or regenerated message). Both now re-render and complete again.
- `.token`: when the last token and `isStreamComplete` arrived in one
  update, the stream was finalised with the previous text (SwiftUI runs an
  `onChange` action from the previous body), so the last token was lost and
  `onComplete` got the shorter text.
- Scrolling a `.chunk` reply back in appended every block again, and a
  `.words` reply replayed its reveal and completed again.
- Streaming: a token that ended inside a grapheme (a combining mark, a
  Devanagari vowel sign, half a flag or ZWJ emoji) forced a full reset and
  re-render; a delta that closed one fence and opened another committed the
  second one unclosed; and every closed inline formula ended its paragraph.
- A fontFamily containing `\` or a newline could break out of its CSS
  string.
- The `.chunk` path no longer injects unsanitized HTML when the template's
  sanitizer is missing.

## [3.1.0] - 2026-12-05

### Fixed
- Inline math sat above the surrounding text in the standard template. Inline
  `.katex` was an `inline-block` with `overflow-x: auto`, and such a box takes
  its bottom edge as its baseline, so every formula was lifted by its own depth
  (fractions and subscripts the most). Inline math is now plain inline content.
  Display math keeps its horizontal scroller on the inner `.katex`, and math in
  a table cell stays on one line.
- A single newline inside a paragraph rendered as a space, so lines sent one
  per line without blank lines between them (multiple-choice options
  `> A. …` / `> B. …`) ran together. Every Markdown conversion now uses
  `MarkdownLatexParser.downOptions`, which adds Down's `.hardBreaks`, as most web
  Markdown renderers do. A break right next to display math is dropped: the equation is
  a block, so the break only added an empty line.

## [3.0.0] - 2026-10-28

### Changed (breaking)
- Skins come from the host app. `RenderStyle` is now a struct any app can
  create: `try RenderStyle.skin(named:in:subdirectory:)` loads `<name>.css` and
  an optional `<name>.js` from a bundle; `try RenderStyle(name:css:script:resourceBundle:)`
  builds one in code. `init?(rawValue:)`, `rawValue`, `CaseIterable` and the
  enum cases are gone.
- Both skin constructors throw `RenderStyleError` (`invalidName`,
  `stylesheetNotFound`, `resourceNotFound`) instead of returning `nil` /
  falling back to `.standard` / leaving an unresolvable `url(...)` as written.
  `skin(named:)` caches failures as well as successes.
- `RenderStyle.notebook`, the vendored `NotebookSkin/` folder and the bundled
  Kalam font are removed, together with the dependency on the
  separate skin repository. Apps that want the notebook look ship it as their
  own skin.
- Page classes renamed `nb-page` / `nb-content` / `nb-stream-tail` →
  `mdl-page` / `mdl-content` / `mdl-stream-tail`.
- One skin hook object, `window.MDLatexSkin = { apply, afterRender }`, replaces
  the `MDLatexStyles[<name>]` registry; a skin no longer needs to know its own
  name.
- The default `fontFamily` is `PlusJakartaSans-Medium`, which now ships in
  `Sources/MDLatex/Fonts/` (OFL 1.1), instead of `Arial`. Fonts are looked up in
  the library bundle first, then the app bundle.
- Without a `cellKey` (or with an empty one) every `MDLatex.render` view gets
  its own key, in every animation mode. `.chunk` used to fall back to a
  content hash, so identical replies shared one view model and WebView. A
  `cellKey` must be unique per visible instance.
- `WebViewPool` keeps at most 3 idle WebViews (2 on ≤4 GiB devices), down
  from 10 (5); `prewarm(count:)` defaults to 3 and is capped to the pool size.
- Height posts from the page are `{ height, generation, settled }` objects.

### Added
- `estimatedHeight: CGFloat?` and `onHeightChange: ((CGFloat) -> Void)?` on
  `MDLatex.render(...)` so the host can persist heights and seed a row with one.
- Skin fonts and images, and the theme's font face, are served to the page by
  an `mdl-resource:` `WKURLSchemeHandler` registered on every pooled WebView,
  instead of being base64-inlined into every page. Only files a skin or theme
  registered are served. The CSP allows `mdl-resource:` in `font-src` and
  `img-src`.
- A skin's identity includes its content, so an edited skin reloads the
  replies that show it.

### Fixed
- A reply scrolled away mid-reveal came back clipped at its partly revealed
  height, or blank if the reveal hadn't started showing words. The static
  render that replaced the reveal started a new generation, so the reveal's
  settle pass gave up, but it left height reporting suppressed and the
  content hidden. A render that replaces or extends the content now ends any
  unfinished reveal.
- Tapping a link in a rendered reply loaded the remote page inside the reply,
  where it could post to the reply's message handlers. Navigation is limited
  to the renderer's own loads.
- `onComplete` is delivered once per content on a renderer: a scroll-back
  remount or a skeleton reload no longer repeats it, while a new word reveal
  still completes. It now also fires for an empty reply, when the HTML
  injection fails, and when the word reveal throws (the page then shows the
  content and reports its height).
- Bot replies in long chats could render as an empty row (only the host's
  chrome visible). A view model released its WebView to the pool while a
  row still showed it — SwiftUI can briefly take a scrolling row out of the
  view tree without dismantling it — so the pool wiped it to `about:blank`
  or lent it to another row. The pool now tracks which rows own a WebView
  and recycles it only after the last one lets go.
- A skin and the theme style were injected twice: the template's
  placeholders also appeared inside HTML comments, and assembly replaced
  every occurrence; a `-->` in a skin then spilled the rest of the skin onto
  the page as text. Skin and theme now go in once each at dedicated markers,
  after every other substitution.
- The view-model store could evict (or `reset()` could drop) the view model
  of a row on screen, after which the row showed one WebView while rendering
  went to another. Mounted view models are never evicted or dropped
  (`reset()` drops them when their row goes), a view model evicted before its
  row mounted is adopted back, and the representable hosts the WebView in a
  container that swaps to a new view model's WebView.
- When two rows held the same WebView, the first to be dismantled stripped
  the other's script handlers, stopped its load and cleared the pool's
  "mounted" mark. Ownership is now tracked per row; only the current owner
  strips handlers, and the next owner takes the WebView back.
- Height was posted from `DOMContentLoaded`, `didFinish`, after render, a
  100 ms timer and font loads — two or three relayouts per row. Each render
  now posts one settled height after fonts and layout settle, later changes
  are coalesced, and Swift ignores posts from the empty skeleton and stale
  renders and does not shrink a row below its seeded height until the
  content is measured. `.words` and `.token` still grow progressively.
- The height cache was keyed by `cellKey` only and unbounded; it is keyed by
  cell, width and theme and holds the 500 most recent.
- A memory warning drained the view-model store into the pool but never the
  pool itself; the pool now drops its idle WebViews too.
- Skin `url(...)` references are resolved inside the bundle's resource
  directory only: `../` escapes and protocol-relative `//host` URLs are
  rejected, and `?query` / `#fragment` are ignored when resolving.
- `RenderStyle` documentation no longer claims `https:` fonts work (the CSP
  refuses them).

### Carried over from 2.5.0–2.5.3
- 2.5.0's image border and hover-only zoom are unchanged. The theme font's
  bold face is served over `mdl-resource:` like the regular one, not inlined.
  A face from the library's `Fonts/` looks for its bold in the app bundle,
  where the host keeps the rest of the family.
- 2.5.2: only the coordinator's own skeleton load (first load, theme
  reload, reload after a WebContent crash) marks the page ready, so a pooled
  WebView's cleanup load can't. When a row lets go while its skeleton is
  still loading, the row that adopts the WebView takes over that load.
- 2.5.1's `@StateObject` row and post-font measurement are superseded by the
  mounted-view-model tracking and the settled height report above.
- 2.5.3: the word reveal and later height changes (streamed tokens, late
  images) wait for the theme's faces, which start loading when the skeleton
  is parsed; the settled report already waited for `document.fonts.ready`.
  A row whose `cellKey` changes is rebuilt, so its height and chunk progress
  start fresh with the new key's view model. Bold faces are looked up by file
  name first in each folder searched, then by reading every TTF there; a
  theme face that can't be served over `mdl-resource:` is inlined.

## [2.5.3] - 2026-10-22

### Fixed
- Every height report now waits for the theme's faces, not just the static
  render. 2.5.1 waited only in `renderAllContent`; the `.words` reveal
  (measured line by line as it plays) and `.token` streaming still measured
  with the fallback face when they ran before the faces had loaded. The
  faces start loading as soon as the skeleton is parsed, before any content
  arrives, and a stuck load holds a measurement for at most 1s.
- A reply whose `cellKey` changes while on screen now mounts that key's
  renderer. Since 2.5.1 a row kept the first key's renderer: a static
  reply without a `cellKey` (keyed by a hash of its content) kept showing
  its old text after the text changed.

### Changed
- The theme face and its bold face are served to the page over a private
  `mdl-resource:` scheme instead of base64-inlined, so a skeleton is about
  40 KB rather than about 300 KB with a two-face family, on every load. A
  face outside its bundle's resource directory is still inlined.
- Finding the bold face reads the files named like the theme face first
  (`MyFont-Medium.ttf` → `MyFont-Bold.ttf`, `MyFont-SemiBold.ttf`, …) and
  only reads every TTF in the folder when none of them qualifies. The app
  bundle's root is often that folder, with every font the app ships.
- `releaseCachedRenderers()` documents that a reply on screen keeps its
  renderer until its row goes away.

## [2.5.2] - 2026-10-22

### Fixed
- Replies no longer go blank when their renderer reuses a pooled WebView.
  `WebViewPool.returnWebView` clears a WebView with an `about:blank` load
  and the pool hands WebViews out last-in-first-out, so the next reply
  could adopt one while that load was still finishing. Its delegate took
  the cleanup's `didFinish` for the skeleton, injected the reply into the
  blank page (`ReferenceError: Can't find variable: renderAllContent` on
  `about:blank`), and then ignored the real skeleton's `didFinish`. Only
  the navigation of the renderer's own skeleton load (first load, theme
  reload, or reload after a WebContent crash) now marks the page ready.
  Seen when the renderer cache evicts a reply while new replies are being
  built. Present since 2.2.0, when rows started reusing pooled WebViews.

## [2.5.1] - 2026-10-22

### Fixed
- Replies no longer go blank (height 0) when the renderer cache is drained
  while they are on screen, e.g. a closing chat calling
  `releaseCachedRenderers()` just after the next chat appeared. A row now
  keeps the view model it was built with for its whole lifetime
  (`@StateObject`) instead of looking it up on every re-init. The lookup
  could return a fresh view model, which reloaded the skeleton into the
  row's on-screen WebView and injected the content into its own unmounted
  one (`ReferenceError: renderAllContent` on `about:blank`). Present since
  2.4.0; 2.3.0 ignored the swap. The same applied to LRU evictions on
  4 GB devices, whose cache holds only 4 renderers.
- A reply's height no longer changes after it first appears. Since 2.4.0
  the theme font applies, and it is a base64 `@font-face` (plus its bold
  face since 2.5.0) that decodes asynchronously, so the first measurement
  used the fallback face and the swap moved the height a moment later.
  The static render now measures once its fonts have loaded (at most 1s).

## [2.5.0] - 2026-10-16

### Changed
- Inline images in `.standard` get a 1px grey border
  (`rgba(128, 128, 128, 0.3)`, the table-border tone) and
  `box-sizing: border-box`, so a full-width image keeps its right edge inside
  the clipped body. The notebook skin keeps its own 3px white frame.

### Fixed
- Headings and `**bold**` render bold again when `fontFamily` names a single
  weight (a PostScript name such as `"MyFont-Medium"`). Since 2.4.0
  that face applies, but it was the only face declared, so bold text relied
  on WebKit's synthetic bold, which is not drawn reliably on screen (headings
  stayed at body weight). The family's bold face, when its TTF sits next to
  the theme font, is now embedded too as the family's `font-weight: bold`.
- The image hover effect (1.02 scale, deeper shadow) only applies on devices
  that can hover. On iOS, `:hover` stayed on a tapped image after the
  fullscreen preview closed, leaving it enlarged with its sides clipped.

## [2.4.0] - 2026-10-07

### Added
- `RenderStyle` with a new `.notebook` case on `ThemeConfiguration`: the reply
  renders as a ruled, handwritten notebook page (cream paper, blue-grey rules,
  double pink margin line, rounded card with shadow). Pure CSS/JS — no extra
  model call, works in every animation mode and streams like `.standard`.
- `NotebookSkin/`: a vendored copy of a shared notebook skin (v1.0.1):
  `notebook.css`, `notebook-grid.js`, bundled `Kalam-Regular.ttf` (Latin +
  Devanagari), its `OFL.txt` licence and a `VERSION` file naming the tag.
- `RenderStyleSpec` — the per-style description (body class, stylesheets,
  scripts) the view, template and assembly code read instead of branching on a
  specific case. Adding a style is one enum case plus one spec entry.

### Changed
- The KaTeX template is now style-agnostic. A skeleton links only its own
  style's assets; skins register themselves as `MDLatexStyles[<bodyClass>]`
  and the template calls the generic `apply` (on load) and `afterRender`
  (after each render) hooks; it never names a specific style.
- A theme change on a mounted cell (for example the host switching a reply to
  a different style after first paint, or a font-size/colour flip) is now applied:
  the skeleton is re-assembled and `WebView` reconciles the loaded template
  signature against the desired one, reloads, and re-injects the content.
  Previously the new skeleton only lived in a Swift string until the
  WebContent process happened to be terminated.
- The fallback (no `cellKey`) cache key now includes the whole theme signature,
  not just the style, so identical markdown rendered with different fonts or
  colours never shares a WebView.
- Recovery from a WebContent-process termination now reloads the *current*
  skeleton rather than a stale one.
- The sanitizer keeps only `language-*` classes (Down's code-block language)
  on reply HTML and drops every other `class`, so a reply can't borrow a
  skin's look (for example draw a second paper card). KaTeX adds its classes
  after sanitizing and is unaffected.
- `.words` animation ticker measures the chrome below the content, so the
  reveal timing no longer assumes content height equals page height.
- Grid snapping pads the paragraph that holds an image rather than the image
  itself, skips blockquotes, and runs as reset/read/write passes (one layout
  per call). A late font load (KaTeX faces, the skin face) re-runs the snap.
- `ThemeConfiguration` is `Equatable` and `Hashable`; `fontSize` is clamped to
  at least 1 instead of being documented as "must be greater than zero".
- `MDLatex` is an `enum` namespace (source-compatible; it was never instantiated).
- Logging goes through an internal `os.Logger` shim; debug output is compiled
  out of release builds and chat content is never logged.
- `WebViewPool.getWebView` / `returnWebView` are main-thread-only (asserted in
  DEBUG); the `DispatchQueue.main.sync` path that could deadlock a background
  caller is gone. The class is `final`.
- Source files that extend `MarkdownLatexView` are named `MarkdownLatexView+…`.

### Fixed
- A reply that scrolled off-screen while iOS killed its WebContent process
  (memory pressure, chat backgrounded) came back blank: the dismantled view
  had no navigation delegate to hear the termination. A retained WebView now
  checks its skeleton is alive when it is mounted again and reloads it if not.
- Notebook: display equations wider than the card scroll sideways by touch.
  The inner `.katex` is the scroller again (as in `.standard`), padded so
  fraction bars and radicals aren't clipped; simple equations still fit
  one band.
- Notebook: tables no longer split words mid-way (`Discriminan|t`).
  Columns size to their content as one auto-layout table, math in a cell
  stays on one line, and a table wider than the card scrolls in its block.
- The 2.3.0 blockquote / code / pre defaults moved into the `<head>` base
  stylesheet; the notebook skin resets blockquote padding and background so
  quotes stay on the ruled grid. The template itself stays style-agnostic.
- `ThemeConfiguration.fontFamily` now actually applies in the `.standard`
  style. It was previously overridden by the template's trailing stylesheet
  (the base stylesheet now sits in `<head>` above skins and the theme rule).
- The `.chunk` animation path now runs the same post-render hooks as every
  other content sink, so skins and image handlers work in `.chunk` mode.
- Image load/error/tap listeners are bound once per image; streaming re-scans
  no longer stack them.
- A missing bundled template logs an error instead of crashing the host app.
- A chunk whose JavaScript injection keeps failing is skipped after three
  attempts instead of retrying forever.
- Token streaming: a ``` inside an inline code span no longer counts as a code
  fence (fences must start a line), and a `\[` / `\(` inside a closed code
  block or inline code no longer suppresses paragraph commits for the rest of
  the stream.
- Tables: empty cells in the middle of a row (`| a || c |`) are preserved so
  columns stay aligned; a row with no cell content can no longer stall the
  preprocessor.

## [2.3.0] - 2026-09-30

### Fixed
- Blockquotes, inline code and code blocks get a tinted box instead of
  WebKit's bare 40px indent, so quoted cards such as a multiple-choice prompt
  keep their styling.

## [2.2.1] - 2026-08-13

### Fixed
- Cache/WebView reuse fixes for revisited cells.
- Race condition on the completion callback.

## [2.2.0] - 2026-07-08

### Fixed
- Crashes on low-end iPads.

## [2.1.0] - 2026-06-19

### Added
- Token-mode streaming for chat, with a WebView pool and a per-cell
  view-model store.

### Changed
- Word-reveal animates KaTeX in sequence instead of all at once.
- Duplicate `contentHeight` posts are deduplicated to stop redundant cell
  relayouts.

### Fixed
- Production hardening: WebView teardown leak, JS string escaping, and
  invalid font CSS.

## [2.0.3] - 2026-01-20

### Changed
- Removed the bottom padding from the WebView.

## [2.0.2] - 2025-12-01

### Added
- Chemical formula support in LaTeX (mhchem).

## [2.0.1] - 2025-08-07

### Added
- Interactable images in rendered Markdown + LaTeX.

### Changed
- Markdown parsing moved back from Ink to Down.

### Fixed
- A batch of renderer fixes across Markdown and LaTeX rendering.

## [2.0.0] - 2025-07-31

### Added
- Table rendering support.
- Horizontally scrollable large equations.
- WebView pool to bound memory when many renderers are alive.

### Changed
- Switched the Markdown parser to Ink.

## [1.0.5] - 2025-07-31 (upstream only)

- Initial line of the renderer: Markdown + LaTeX in a `WKWebView`, with KaTeX
  loaded from the jsDelivr CDN, theming, and cursor support.

## [1.0.3] - 2026-02-17

### Removed
- Pre-commit and secret-scanning hook configuration that consumers do not need.
  No library change.

## [1.0.2] - 2026-02-17

### Changed
- README: installation version. No library change.

## [1.0.1] - 2026-02-12

### Changed
- README: feature list and usage examples. No library change.

## [1.0.0] - 2026-02-12

### Added
- First public release: `MDLatex.render(markdown:theme:animation:width:onComplete:onChunkRendered:onImageTapped:)`,
  Markdown (Down / cmark) with `\(…\)` / `\[…\]` LaTeX rendered by KaTeX in a
  `WKWebView` (KaTeX loaded from the jsDelivr CDN), `ThemeConfiguration`,
  chunk animation, pipe tables and image tap callbacks.

[Unreleased]: https://github.com/Allen-Digital-OSS/iOSMDLatex-oss/compare/v3.2.0...HEAD
[3.2.0]: https://github.com/Allen-Digital-OSS/iOSMDLatex-oss/compare/v1.0.3...v3.2.0
[1.0.3]: https://github.com/Allen-Digital-OSS/iOSMDLatex-oss/compare/v1.0.2...v1.0.3
[1.0.2]: https://github.com/Allen-Digital-OSS/iOSMDLatex-oss/compare/v1.0.1...v1.0.2
[1.0.1]: https://github.com/Allen-Digital-OSS/iOSMDLatex-oss/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/Allen-Digital-OSS/iOSMDLatex-oss/releases/tag/v1.0.0
