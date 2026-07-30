# Changelog

All notable changes to MDLatex are documented here. This project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [2.2.0] — 2026-07-30

This release brings the public package up to parity with the internal
development line. It is a large jump from `1.0.3`; the highlights below are
grouped by theme rather than by intermediate release.

### Added

- **`.token` streaming mode.** `AnimationConfiguration(mode: .token)` renders
  content that arrives incrementally. Deltas are appended to a plaintext tail
  for instant visual feedback, then promoted to fully parsed markdown at
  syntactic boundaries (paragraph close, fenced-code close, LaTeX closure).
  Unclosed fences and half-written equations render as monospace until they
  close, so partial math is never shown broken.
- **`.words` typewriter mode.** `AnimationConfiguration(mode: .words, msPerWord:)`
  reveals complete content word by word. Markdown is parsed and KaTeX typeset
  once over the full text, so equations, code blocks, and tables are never
  fragmented; only non-math words animate.
- **`isStreamComplete` parameter** on `MDLatex.render` — flushes the residual
  streaming tail and fires `onComplete`.
- **`cellKey` parameter** on `MDLatex.render` — stable per-item identity so a
  renderer, its pooled `WKWebView`, and its loaded KaTeX skeleton survive cell
  recycling in lists. Half-streamed content no longer restarts on scroll.
- **`MDLatex.releaseCachedRenderers()`** — drains the process-wide renderer
  cache and returns retained WebViews to the pool.
- **`WebViewPool.shared.prewarm(count:)`** — pre-allocates WebViews so the pool
  is warm before first paint. Allocation is staggered one per main-runloop hop
  rather than batched, so navigation animations and touch handling keep running.
  Idempotent within a process.
- **LRU renderer cache** (`MarkdownLatexViewModelStore`) keyed by `cellKey`,
  with automatic eviction and drain on system memory warnings.
- **Bundled KaTeX 0.16.22.** JS, CSS, `auto-render`, `mhchem`, and all WOFF2
  fonts now ship inside the package.
- **Chemistry notation** via bundled `mhchem` — e.g. `\( \ce{2H2 + O2 -> 2H2O} \)`.
- **LaTeX inside table cells**, alongside the existing Markdown-in-cells
  support: bold, italics, links, inline code, and images.
- **`onImageTapped` callback** — reports the URL of any tapped image, including
  images inside table cells, with hover/pointer visual feedback.
- **Scrollable overflow for wide equations** — display math wider than the
  viewport scrolls horizontally instead of clipping.
- **Recorded SHA-384 hashes** for the bundled KaTeX assets in the template
  header, plus a documented procedure for upgrading them.
- **`NOTICE`** recording bundled third-party licenses, and `CONTRIBUTING.md`.

### Changed

- **KaTeX is loaded from the app bundle rather than a CDN.** Math now renders
  offline, with no third-party network request at runtime and no flash of
  unstyled equations on first launch. This removes a hard dependency on CDN
  availability.
- **Content Security Policy with a per-load script nonce** in the rendering
  template, with `connect-src`, `object-src`, `frame-src`, `base-uri`, and
  `form-action` all set to `'none'`. The published KaTeX SHA-384 hashes are now
  recorded in the template header so the vendored bytes can be re-verified on
  upgrade.
- **Pool sizing adapts to the device.** On hardware with ≤ 4 GiB of physical
  memory the pool cap is halved, since idle pooled WebViews are pure memory
  pressure there.
- **Negative animation timings are clamped to `0`** with a debug warning instead
  of trapping, so a misconfiguration cannot crash the host app.
- **Height reporting is de-duplicated** — repeated identical `contentHeight`
  posts no longer trigger redundant cell relayouts.
- `print` replaced with `debugPrint` throughout; debug tooling removed from
  release paths.
- README rewritten for external consumers, with a full API reference, per-mode
  streaming guidance, and accurate platform requirements. Corrected several
  long-standing inaccuracies in the previous README: the package parses
  CommonMark (libcmark 0.29 via Down 0.11.0), not GitHub Flavored Markdown, so
  strikethrough (`~~text~~`) and task lists (`- [x]`) are **not** supported
  despite having been documented as such. Table support comes from a
  pre-processing pass in this package, not from cmark-gfm. The `onComplete` and
  `onChunkRendered` payloads are now documented accurately per mode.

### Fixed

- **Race condition in `onComplete`** — completion could fire more than once, or
  before the final content had been flushed.
- **Crashes on low-end iPads** caused by unbounded WebView allocation and
  batched cold initialization.
- **`WKWebView` leak on teardown** — content processes accumulated over a long
  session because the view's message handlers retained it past deallocation.
- **JavaScript string escaping** — markdown containing backticks, backslashes,
  or newlines could break the injected JS expression.
- **Invalid font CSS** from unavailable font families now falls back cleanly
  instead of emitting a malformed rule.
- **LaTeX restoration inside HTML-escaped contexts** such as table cells, where
  placeholders were escaped by the Markdown parser before restoration ran.
- **Spurious bottom padding** below the rendered WebView content.
- Removed a stray, unreferenced duplicate source file (`Sources/MDLatex/.swift`)
  and committed `.DS_Store` files; added a `.gitignore`.

### Notes

- `.chunk` remains the default animation mode and is behavior-compatible with
  `1.x`. Existing call sites need no changes.
- Repository size grows by roughly 583 KiB (597,024 bytes) from the bundled
  KaTeX assets.

## [1.0.3] — 2025-01-28

Previous public release: Markdown and LaTeX rendering, pipe-table support,
chunk-based animation, theme configuration, and content caching for
non-animated rendering. KaTeX was loaded from a CDN at runtime.
