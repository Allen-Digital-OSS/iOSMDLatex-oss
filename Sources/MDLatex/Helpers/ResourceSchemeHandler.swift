//
//  ResourceSchemeHandler.swift
//  MDLatex
//
//  Created by Kumar Shubham on 12/10/26.
//

import CryptoKit
import Foundation
import WebKit

/// Files a page may load over `mdl-resource://`: the fonts and images skins
/// reference and the theme's font face. An allowlist — only a file that was
/// registered (and whose path was checked to stay inside its resource
/// directory) is ever served, so reply HTML can't use the scheme to read
/// arbitrary bundle files.
///
/// A URL is `mdl-resource://<root id>/<path inside the root>`, where the root
/// id is a short hash of the resource directory. The URL depends only on the
/// file's location, so a skin's CSS (and its signature) is stable.
final class ResourceRegistry {

    static let scheme = "mdl-resource"
    static let shared = ResourceRegistry()

    private var files: [String: URL] = [:]
    private let lock = NSLock()

    /// Registers `file`, which must lie inside `root`, and returns the URL
    /// the page uses for it. `nil` when `file` is outside `root`.
    func register(_ file: URL, root: URL) -> String? {
        guard let relative = Self.relativePath(of: file, inside: root) else { return nil }
        let rootID = Self.rootID(for: root)
        lock.lock()
        files["\(rootID)/\(relative)"] = file
        lock.unlock()
        let encoded = relative.split(separator: "/")
            .map { String($0).addingPercentEncoding(withAllowedCharacters: Self.pathAllowed) ?? String($0) }
            .joined(separator: "/")
        return "\(Self.scheme)://\(rootID)/\(encoded)"
    }

    /// The registered file a request URL names, or `nil`.
    func file(for url: URL) -> URL? {
        guard url.scheme == Self.scheme, let host = url.host else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return files["\(host.lowercased())\(url.path)"]
    }

    /// `file`'s path below `root`, or `nil` when it isn't strictly inside.
    /// Both are standardized and symlink-resolved first, so `..` segments
    /// and links can't step outside.
    static func relativePath(of file: URL, inside root: URL) -> String? {
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        let filePath = file.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard filePath.hasPrefix(prefix), filePath.count > prefix.count else { return nil }
        return String(filePath.dropFirst(prefix.count))
    }

    private static func rootID(for root: URL) -> String {
        let path = root.standardizedFileURL.resolvingSymlinksInPath().path
        return SHA256.hash(data: Data(path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Path characters left as-is; quotes, parentheses, spaces and
    /// backslashes are encoded so the URL is safe inside CSS `url(...)`.
    private static let pathAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "'\"()\\ /")
        return set
    }()

    static let mimeTypes: [String: String] = [
        "ttf": "font/ttf", "otf": "font/otf", "woff": "font/woff", "woff2": "font/woff2",
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
        "webp": "image/webp", "svg": "image/svg+xml"
    ]

    static func mimeType(for file: URL) -> String {
        mimeTypes[file.pathExtension.lowercased()] ?? "application/octet-stream"
    }
}

/// Serves `mdl-resource://` requests from `ResourceRegistry`. Registered on
/// every pooled WebView's configuration (`WebViewPool.makeWebView`).
///
/// The page's origin is the `file:` bundle URL, so a font from this scheme is
/// a cross-origin load: the response carries `Access-Control-Allow-Origin`.
final class ResourceSchemeHandler: NSObject, WKURLSchemeHandler {

    static let shared = ResourceSchemeHandler(registry: .shared)

    private let registry: ResourceRegistry

    init(registry: ResourceRegistry) {
        self.registry = registry
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              let file = registry.file(for: url),
              let data = try? Data(contentsOf: file),
              let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: [
                    "Content-Type": ResourceRegistry.mimeType(for: file),
                    "Content-Length": String(data.count),
                    "Access-Control-Allow-Origin": "*",
                    "Cache-Control": "max-age=31536000"
                ]
              ) else {
            MDLatexLog.error("mdl-resource: no registered file for request")
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        // Small bundle files read synchronously: the task finishes before
        // `stop` could be called for it.
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}
