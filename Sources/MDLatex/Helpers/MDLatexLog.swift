//
//  MDLatexLog.swift
//  MDLatex
//

import os

/// Unified logging for the renderer.
///
/// Backed by `os.Logger` (subsystem `com.mdlatex`, category `render`) instead
/// of `print` / `debugPrint`, so diagnostics stay out of release stdout and
/// are filterable in Console.app.
///
/// - `debug` is compiled out entirely in non-DEBUG builds; the message is an
///   `@autoclosure`, so its interpolation never runs in release.
/// - `error` always logs.
///
/// Never pass chat / markdown content to either level — log lengths, indices
/// and error descriptions only.
enum MDLatexLog {

    private static let logger = Logger(subsystem: "com.mdlatex", category: "render")

    /// Developer-facing diagnostic. No-op (and unevaluated) outside DEBUG.
    static func debug(_ message: @autoclosure () -> String) {
        #if DEBUG
        // Materialise first: `Logger`'s interpolation argument is itself an
        // escaping autoclosure and can't capture a non-escaping parameter.
        let text = message()
        logger.debug("\(text, privacy: .public)")
        #endif
    }

    /// Developer-facing misuse warning. No-op (and unevaluated) outside DEBUG.
    static func warning(_ message: @autoclosure () -> String) {
        #if DEBUG
        let text = message()
        logger.warning("\(text, privacy: .public)")
        #endif
    }

    /// Failure that matters in the field. Always logged.
    static func error(_ message: @autoclosure () -> String) {
        let text = message()
        logger.error("\(text, privacy: .public)")
    }
}
