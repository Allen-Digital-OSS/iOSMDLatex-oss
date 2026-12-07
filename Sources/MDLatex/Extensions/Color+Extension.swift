//
//  Color+Extension.swift
//  MDLatex
//
//  Created by Kumar shubham on 23/12/24.
//

import SwiftUI
import UIKit

extension Color {
    
    /// Converts a SwiftUI `Color` to a hex string.
    /// - Parameters:
    ///   - includeAlpha: Whether to include the alpha channel in the hex. Defaults to `false`.
    /// - Returns: A hex string like `#RRGGBB` or `#RRGGBBAA`. If alpha == 0, returns `"transparent"`.
    ///   If color conversion fails, returns `"#000000"`.
    func toHexString(includeAlpha: Bool = false) -> String {
        // Convert SwiftUI.Color -> UIColor
        let uiColor = UIColor(self)
        
        // Attempt to extract RGBA components
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        
        // If not in sRGB or an unsupported color space, return fallback
        guard uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) else {
            return "#000000" // fallback to black
        }
        
        // If the color is fully transparent, return "transparent"
        if a == 0 {
            return "transparent"
        }
        
        // Convert each component to [0..255] and format. Rounded, not
        // truncated: `Int(0.5 * 255)` would yield 127 (#7F) for a channel
        // that should read 128 (#80), and every non-exact channel would
        // skew one step dark.
        // Clamped: extended-sRGB colours (Display P3 assets, `Color(.displayP3, …)`)
        // report components outside 0…1, and `%02X` of 300 or -4 is not CSS.
        func channel(_ value: CGFloat) -> Int {
            guard value.isFinite else { return 0 }
            return Int((min(max(value, 0), 1) * 255).rounded())
        }

        if includeAlpha {
            return String(format: "#%02X%02X%02X%02X",
                          channel(r), channel(g), channel(b), channel(a))
        } else {
            return String(format: "#%02X%02X%02X", channel(r), channel(g), channel(b))
        }
    }
    
    /// Converts a SwiftUI `Color` to a native `UIColor`.
    /// - Returns: The corresponding `UIColor`.
    func toUIColor() -> UIColor {
        UIColor(self)
    }
}
