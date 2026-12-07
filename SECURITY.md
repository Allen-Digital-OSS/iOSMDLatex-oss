# Security Policy

## Reporting a vulnerability

Please **do not open a public issue** for a security problem.

Report it privately through GitHub Security Advisories on
[Allen-Digital-OSS/iOSMDLatex-oss](https://github.com/Allen-Digital-OSS/iOSMDLatex-oss/security/advisories/new). Include the affected version or
commit, a description of the impact, and the smallest reproduction you have —
for MDLatex that is usually the Markdown/LaTeX input string that triggers it.

We aim to acknowledge a report within a few working days. Please give us a
chance to ship a fix before disclosing publicly.

## Supported versions

The latest `3.x` tag. Fixes are released as a new patch tag; older tags are not
back-patched.

## Threat model

MDLatex renders **untrusted text** — chat messages and LLM output — as HTML
inside a `WKWebView`. Markdown is parsed with raw-HTML passthrough, so input can
carry arbitrary markup, and that markup reaches `innerHTML`. Two independent
layers stand between that input and script execution:

1. **A CSP nonce.** Every assembled skeleton gets a fresh, unguessable nonce
   from the system CSPRNG (a remount or a reload of the same skeleton reuses it), substituted into both the `<meta>`
   Content-Security-Policy and the skeleton's own inline `<script>` tags. The
   policy is `default-src 'none'` with `script-src 'nonce-…'`, so injected
   markup — which cannot carry the nonce — is refused execution by the engine
   even if it survives sanitisation.
2. **`sanitizeHTML`, a DOM scrub.** Every block of rendered content is scrubbed
   before it reaches an `innerHTML` sink: script and other dangerous elements
   (including `meta`, `base`, form controls and SVG animation) are dropped,
   along with inline event handlers, `id`/`name` attributes, `position: fixed`
   styles and `javascript:` URLs.

Behind both, the navigation delegate only lets the renderer's own skeleton
load (and the pool's `about:blank`) navigate the page, and `onImageTapped`
only delivers `https:` and `data:image/` URLs to the host.

Neither layer is trusted on its own — this is defence in depth, and a bypass of
either one is a vulnerability worth reporting.

## No network access

The renderer is fully offline. KaTeX (JS, CSS and its `woff2` faces), the
`mhchem` extension and the default Plus Jakarta Sans face are **bundled as package
resources** and loaded from the local bundle via a `file:` base URL (fonts and images a skin or theme
registers are served over the private `mdl-resource:` scheme). The CSP
sets `connect-src 'none'` and `default-src 'none'`, so the page cannot fetch,
`XHR`, or open a socket, and there is no CDN in the trust chain.

The one exception is **remote images in the content itself**: `img-src` allows
`https:`, `data:` and `blob:`, because rendered replies legitimately embed
images. Rendering third-party content therefore discloses image loads to the
hosting server, and an image URL can carry text out of the reply. If your app
cannot accept that, pass `ThemeConfiguration(allowsRemoteImages: false)`: the CSP
then refuses every remote image and CSS `url()`.
