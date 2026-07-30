# Contributing to MDLatex

Thanks for your interest in improving MDLatex. This guide covers how to get set
up, what we look for in a change, and how to get it merged.

## Getting started

```bash
git clone https://github.com/Allen-Digital-OSS/iOSMDLatex-oss.git
cd iOSMDLatex-oss
```

Open `Package.swift` in Xcode and build against an iOS simulator destination.

The package declares `.iOS(.v14)` only and the sources import `UIKit` and
`WebKit`, so a bare `swift build` / `swift test` on macOS will not compile. Use
an iOS destination:

```bash
xcodebuild test \
  -scheme MDLatex \
  -destination 'platform=iOS Simulator,name=iPhone 15'
```

## Repository layout

```
Sources/MDLatex/
  MDLatex.swift                    Public entry point
  MarkdownLatexView.swift          Core view + view model
  MarkdownLatexViewModelStore.swift  LRU renderer cache
  Config/                          Theme and animation configuration
  Helpers/                         LaTeX extraction and restoration
  WebView.swift, WebViewPool.swift WKWebView wrapper and pooling
  WithAnimation/                   .chunk, .token, .words paths
  WithoutAnimation/                One-shot rendering
  Resources/katex_template.html    HTML/CSS/JS template
  KatexAssets/                     Bundled KaTeX (do not hand-edit)
Tests/MDLatexTests/
```

## Making a change

1. **Open an issue first** for anything non-trivial. It saves you from building
   something we'd have to reshape in review.
2. **Branch from `main`** using a descriptive name: `fix/table-cell-escaping`,
   `feat/macos-support`.
3. **Keep the change focused.** One concern per pull request. Unrelated
   reformatting makes review much harder.
4. **Add a test** for behavior changes. Parser and configuration logic is
   testable without a WebView; please cover those paths.
5. **Update the README** if you change or add public API.

## What we look for

- **Public API is a contract.** Adding a parameter to `MDLatex.render` requires
  a default value. Removing or renaming anything public needs a deprecation
  cycle. Say so explicitly in the PR description if a change is breaking.
- **No host-app assumptions.** This is a general-purpose library. Keep
  product-specific naming, business rules, and app-specific behavior out of it.
  If a behavior only makes sense for one kind of app, expose it as
  configuration rather than hard-coding it.
- **No new runtime dependencies** without discussion. KaTeX is bundled
  deliberately so the package works offline; please don't reintroduce CDN
  fetches.
- **Performance matters.** `WKWebView` allocation and KaTeX initialization
  dominate first paint. Changes to the pooling or caching paths should say what
  they were measured against, ideally including a low-end device.
- **Comments explain why.** The codebase leans on comments that record the
  reasoning behind a non-obvious choice. Please match that.

## Editing the KaTeX assets

`Sources/MDLatex/KatexAssets/` is a verbatim copy of a published KaTeX
distribution and should not be edited by hand. To upgrade KaTeX:

1. Replace the files from the official release archive.
2. Recompute the SHA-384 hashes and update them, along with the version, in the
   header comment of `Resources/katex_template.html`:

   ```bash
   cd Sources/MDLatex/KatexAssets
   for f in katex.min.js katex.min.css contrib/*.min.js; do
     printf '%s sha384-%s\n' "$f" \
       "$(openssl dgst -sha384 -binary "$f" | openssl base64 -A)"
   done
   ```

   Confirm they match the hashes published for that KaTeX release. Note that
   `integrity=` is not set on the tags themselves — SRI does not apply to
   `file:` URLs — so this check is a bundling-time control.
3. Update the version noted in the README and `NOTICE`.
4. Verify math, chemistry (`\ce{…}`), and font rendering on device.

## Commit messages

Short imperative subject line, body explaining why if it isn't obvious:

```
Fix LaTeX restoration inside HTML-escaped table cells

Placeholders were being escaped by the Markdown parser before restoration
ran, so math in cells rendered as literal placeholder text.
```

## Pull requests

Fill in the PR template: what changed, why, and how you verified it. Attach a
screenshot or screen recording for anything visual. Note the device and iOS
version you tested on.

Maintainers review on a best-effort basis. A nudge after a week is welcome.

## Reporting bugs

Please include:

- The **minimal markdown source** that reproduces the problem
- Expected vs. actual rendering (a screenshot helps a lot)
- MDLatex version, iOS version, device or simulator
- The `AnimationConfiguration` and `ThemeConfiguration` in use

Rendering bugs are usually reproducible from the markdown alone, so a good
sample is the single most useful thing you can provide.

## Security

Please do not open a public issue for a security vulnerability. Use GitHub's
private security advisory reporting on this repository instead.

## License

By contributing, you agree that your contributions are licensed under the MIT
License, the same terms that cover the project.
