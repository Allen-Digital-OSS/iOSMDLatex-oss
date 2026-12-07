//
//  RenderStyle.swift
//  MDLatex
//
//  Created by Kumar Shubham on 08/10/26.
//

import CryptoKit
import Foundation

/// Why a skin couldn't be built.
public enum RenderStyleError: Error, Equatable {
    /// The name isn't a lowercase CSS class name (`[a-z][a-z0-9-]*`).
    case invalidName(String)
    /// `skin(named:)` found no `<name>.css`; carries the file name looked for.
    case stylesheetNotFound(String)
    /// A relative `url(...)` in the stylesheet names no file inside the
    /// resource directory (missing, escapes it with `../`, protocol-relative
    /// `//host`, or no `resourceBundle` was given); carries the URL as written.
    case resourceNotFound(String)
}

/// How a reply is drawn.
///
/// `.standard` is the plain template. Any other look is a *skin* that the host
/// app supplies: a stylesheet, and optionally a script, that MDLatex inlines
/// into the page. A skin's rules are scoped to its `name`, which is stamped on
/// `<body>` as a class.
///
/// The simplest way to make one is a pair of files in your app bundle:
///
/// ```swift
/// // notebook.css (+ optional notebook.js, fonts and images it references)
/// static let notebook = (try? RenderStyle.skin(named: "notebook")) ?? .standard
/// theme.with(style: notebook)
/// ```
///
/// Fonts and images the stylesheet references by relative `url(...)` are
/// served to the page from the bundle (over MDLatex's `mdl-resource:` scheme).
/// `data:` URLs work too; `https:` works for images only — the page's
/// Content-Security-Policy refuses remote fonts.
///
/// See "Writing a skin" in the README for the page structure and script hooks.
public struct RenderStyle: Hashable, Sendable {

    /// Body class the skin is scoped to; `""` for `.standard`.
    public let name: String

    /// The skin's stylesheet, with every relative `url(...)` rewritten to the
    /// `mdl-resource:` URL that serves the referenced file.
    public let css: String

    /// The skin's script, if any. It may set `window.MDLatexSkin` to an
    /// object with optional `apply(body)` / `afterRender(container)` hooks.
    public let script: String?

    /// Identity of `name`, `css` and `script`. Part of the theme's template
    /// signature, so editing a skin reloads the page that shows it.
    let signature: String

    /// The plain template, with no skin.
    public static let standard = RenderStyle(checkedName: "", css: "", script: nil)

    /// Creates a skin from source text.
    ///
    /// - Parameters:
    ///   - name: Lowercase CSS class name (`[a-z][a-z0-9-]*`) the skin's rules
    ///     are scoped to.
    ///   - css: The stylesheet.
    ///   - script: Optional script; see `script`.
    ///   - resourceBundle: Where relative `url(...)` references in `css`
    ///     (fonts, images) are looked up. Required when `css` has any.
    /// - Throws: `RenderStyleError.invalidName`, or
    ///   `RenderStyleError.resourceNotFound` for a relative `url(...)` that
    ///   can't be resolved inside `resourceBundle`.
    public init(name: String, css: String, script: String? = nil, resourceBundle: Bundle? = nil) throws {
        guard Self.isValidName(name) else { throw RenderStyleError.invalidName(name) }
        let resolved = try Self.rewriteURLs(in: css, bundle: resourceBundle, cssDirectory: nil)
        self.init(checkedName: name, css: resolved, script: script)
    }

    /// Loads the skin `<name>.css` (required) and `<name>.js` (optional) from
    /// `bundle` (inside `subdirectory` for a folder reference). Relative
    /// `url(...)` references resolve next to the stylesheet first, then from
    /// the bundle's resource directory, and must stay inside it.
    ///
    /// Results — failures included — are cached per bundle, subdirectory and
    /// name, so calling this from a view body is cheap; holding the result in
    /// a `static let` is still clearer.
    ///
    /// - Throws: `RenderStyleError.invalidName`, `.stylesheetNotFound` or
    ///   `.resourceNotFound`.
    public static func skin(named name: String, in bundle: Bundle = .main,
                            subdirectory: String? = nil) throws -> RenderStyle {
        let key = "\(bundle.bundlePath)|\(subdirectory ?? "")|\(name)"
        skinCacheLock.lock()
        defer { skinCacheLock.unlock() }
        if let cached = skinCache[key] { return try cached.get() }
        let result = Result { try loadSkin(named: name, in: bundle, subdirectory: subdirectory) }
            .mapError { $0 as? RenderStyleError ?? .stylesheetNotFound("\(name).css") }
        if case .failure(let error) = result {
            MDLatexLog.error("Skin \(name) failed: \(error)")
        }
        skinCache[key] = result
        return try result.get()
    }

    private static func loadSkin(named name: String, in bundle: Bundle,
                                 subdirectory: String?) throws -> RenderStyle {
        guard isValidName(name) else { throw RenderStyleError.invalidName(name) }
        guard let cssURL = bundle.url(forResource: name, withExtension: "css", subdirectory: subdirectory),
              let css = try? String(contentsOf: cssURL, encoding: .utf8) else {
            throw RenderStyleError.stylesheetNotFound("\(name).css")
        }
        let script = bundle.url(forResource: name, withExtension: "js", subdirectory: subdirectory)
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        return RenderStyle(
            checkedName: name,
            css: try rewriteURLs(in: css, bundle: bundle, cssDirectory: cssURL.deletingLastPathComponent()),
            script: script
        )
    }

    private init(checkedName name: String, css: String, script: String?) {
        self.name = name
        self.css = css
        self.script = script
        let digest = SHA256.hash(data: Data("\(name)\u{0}\(css)\u{0}\(script ?? "")".utf8))
        self.signature = name + ":" + digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public static func == (lhs: RenderStyle, rhs: RenderStyle) -> Bool {
        lhs.signature == rhs.signature
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(signature)
    }

    // MARK: - Template

    /// The skin's inline `<style>` / `<script>` tags for the skeleton's skin
    /// slot ("" for `.standard`), with `nonce` on the script. A literal
    /// `</style` or `</script` inside the source is escaped so it can't end
    /// its tag early.
    func headTags(nonce: String) -> String {
        guard !name.isEmpty else { return "" }
        var tags = "<style>\(Self.escapeClosingTag("style", in: css))</style>"
        if let script, !script.isEmpty {
            tags += "\n<script nonce=\"\(nonce)\">\(Self.escapeClosingTag("script", in: script))</script>"
        }
        return tags
    }

    /// `headTags(nonce:)` with the `__CSP_NONCE__` placeholder.
    var headTags: String { headTags(nonce: "__CSP_NONCE__") }

    // MARK: - Helpers

    private static let skinCacheLock = NSLock()
    private static var skinCache: [String: Result<RenderStyle, RenderStyleError>] = [:]

    private static func isValidName(_ name: String) -> Bool {
        name.range(of: "^[a-z][a-z0-9-]*$", options: .regularExpression) != nil
    }

    static func escapeClosingTag(_ tag: String, in source: String) -> String {
        source.replacingOccurrences(of: "</(\(tag))", with: "<\\\\/$1",
                                    options: [.regularExpression, .caseInsensitive])
    }

    /// Rewrites every relative `url(...)` in `css` to the `mdl-resource:` URL
    /// that serves the file (see `ResourceRegistry`). URLs with a scheme
    /// (`data:`, `https:`, …) and fragment-only references (`#id`) are left
    /// as written; anything else that can't be resolved inside the bundle's
    /// resource directory throws `resourceNotFound`.
    static func rewriteURLs(in css: String, bundle: Bundle?, cssDirectory: URL?) throws -> String {
        guard let regex = try? NSRegularExpression(pattern: #"url\(\s*(['"]?)([^'")]+)\1\s*\)"#) else { return css }
        var result = css
        let matches = regex.matches(in: css, range: NSRange(css.startIndex..., in: css))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: css),
                  let pathRange = Range(match.range(at: 2), in: css) else { continue }
            let written = String(css[pathRange]).trimmingCharacters(in: .whitespaces)
            if written.hasPrefix("#") || hasScheme(written) { continue }
            guard let bundle else { throw RenderStyleError.resourceNotFound(written) }
            let root = bundle.resourceURL ?? bundle.bundleURL
            guard let fileURL = resolve(written, in: bundle, root: root, cssDirectory: cssDirectory),
                  let resourceURL = ResourceRegistry.shared.register(fileURL, root: root) else {
                throw RenderStyleError.resourceNotFound(written)
            }
            result.replaceSubrange(range, with: "url(\"\(resourceURL)\")")
        }
        return result
    }

    private static func hasScheme(_ url: String) -> Bool {
        url.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression) != nil
    }

    /// The file `written` names inside `root`, or `nil`. A query or fragment
    /// is dropped first; protocol-relative (`//host/…`) URLs and any path that
    /// leaves `root` are rejected.
    static func resolve(_ written: String, in bundle: Bundle, root: URL, cssDirectory: URL?) -> URL? {
        guard !written.hasPrefix("//") else { return nil }
        var path = written
        if let cut = path.firstIndex(where: { $0 == "?" || $0 == "#" }) { path = String(path[..<cut]) }
        path = path.removingPercentEncoding ?? path
        guard !path.isEmpty else { return nil }
        let fileManager = FileManager.default
        for base in [cssDirectory, root].compactMap({ $0 }) {
            let candidate = base.appendingPathComponent(path).standardizedFileURL
            guard ResourceRegistry.relativePath(of: candidate, inside: root) != nil else { continue }
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: candidate.path, isDirectory: &isDirectory), !isDirectory.boolValue {
                return candidate
            }
        }
        // Xcode flattens grouped resources into the bundle root. Only for a
        // plain relative path — never as a way around a `..` that escaped.
        guard !path.split(separator: "/").contains("..") else { return nil }
        let file = (path as NSString).lastPathComponent as NSString
        guard let found = bundle.url(forResource: file.deletingPathExtension,
                                     withExtension: file.pathExtension.isEmpty ? nil : file.pathExtension),
              ResourceRegistry.relativePath(of: found, inside: root) != nil else { return nil }
        return found
    }
}
