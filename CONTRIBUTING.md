# Contributing to MDLatex

MDLatex is an **iOS-only** SwiftPM library (`.iOS(.v14)`, swift-tools 5.7) that
renders Markdown + LaTeX in a `WKWebView` with KaTeX bundled locally.

## Building and testing

`swift build` and `swift test` **do not work** here. They build for the host
(macOS), and the package imports UIKit/WebKit for iOS, so they fail before they
run anything. Always go through `xcodebuild` against an iOS simulator.

Pick a simulator and grab its UDID:

```sh
xcrun simctl list devices available
```

Then build and test against it (substitute your own UDID):

```sh
xcodebuild \
  -scheme MDLatex \
  -destination 'platform=iOS Simulator,id=<SIM_UDID>' \
  -skipPackagePluginValidation \
  test
```

A destination by name works too and is what CI uses, but a UDID is exact and
does not break when the runner's device list changes:

```sh
-destination 'platform=iOS Simulator,name=iPhone 15'
```

Several tests drive a real `WKWebView` and evaluate JavaScript against the
template, so they need a booted simulator and are slower than pure unit tests.
Do not skip them when you touch `Resources/katex_template.html` or
`RenderStyle` — they are the only thing that catches a broken skin contract.

Add `-resultBundlePath TestResults.xcresult` when you want a result bundle to
open in Xcode after a failure.

## Linting

```sh
brew install swiftlint     # once
swiftlint lint --strict    # from the repo root
```

CI runs exactly that, so `--strict` must be clean before you open a PR.
Configuration lives in `.swiftlint.yml`; it deliberately disables the noisy
style rules and raises the length limits so that what remains is worth fixing.
If a new rule fires on code you did not write, fix the code or argue the rule in
the PR — do not add a blanket `// swiftlint:disable` for a whole file.

## Branches and pull requests

- Fork the repository and branch off `main`. Name branches `feat/…`, `fix/…`, `chore/…`, or
  `docs/…` followed by a short slug, e.g. `feat/custom-skins`.
- Keep commits focused; one logical change per commit.
- Open the PR against `main` and fill in `.github/pull_request_template.md`.
- CI (`xcodebuild test` + SwiftLint) must be green.
- Attach a screenshot or screen recording for any rendering change — this is a
  visual library and a diff of CSS says very little on its own.
- Update `CHANGELOG.md` under `## [Unreleased]` in the same PR.

## The skin contract

MDLatex ships no skins; apps supply them (see "Skins" in the README). What MDLatex
owns is the contract a skin is written against:

- the page structure (`body.<name>`, `.mdl-page`, `.mdl-content`, `.mdl-stream-tail`),
- the `window.MDLatexSkin` hooks (`apply`, `afterRender`) and when they fire,
- how `url(...)` references are resolved and served (`mdl-resource:`).

Changing any of these breaks existing skins, so it is a **major** version. Cover it
with a test against the sample skin in `Tests/MDLatexTests/Fixtures/` and update the
README's "Writing a skin".

## Versioning and releases

Semantic versioning, tagged `vX.Y.Z` (e.g. `v3.1.0`), which is what SwiftPM
consumers pin against.

- **Patch** — bug fixes, no API change.
- **Minor** — additive API (a new modifier, a new skin hook), source
  compatible.
- **Major** — a breaking public API change.

Release flow: land the PR, move the `## [Unreleased]` section of
`CHANGELOG.md` under the new version with a date (and add its compare link at the
bottom), bump the version in the README's install snippet, then tag the merge commit
`vX.Y.Z`, push the tag, and create a GitHub release from the changelog section.
