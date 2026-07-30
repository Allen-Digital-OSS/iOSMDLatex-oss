//
//  MarkdownLatexView+FluentModifiers.swift
//  MDLatex
//
//  Created by Kumar shubham on 24/12/24.
//

import SwiftUI

// MARK: - Fluent Modifiers
extension MarkdownLatexView {
    /// Toggles animation config for chunk-based rendering.
    /// Legacy convenience — defaults `mode` to `.chunk`. Prefer
    /// `animation(_:)` to pass a full config (mode + msPerWord).
    @discardableResult
    func animationEnabled(_ value: Bool, chunkRenderingDuration: TimeInterval = 0.3) -> Self {
        var view = self
        view.animationConfig = AnimationConfiguration(isEnabled: value, chunkRenderingDuration: chunkRenderingDuration)
        return view
    }

    /// Sets the full animation configuration, preserving `mode` and
    /// `msPerWord`. `MDLatex.render(animation:)` routes through this so
    /// callers' `.token` / `.words` selections actually reach the view.
    @discardableResult
    func animation(_ config: AnimationConfiguration) -> Self {
        var view = self
        view.animationConfig = config
        return view
    }
    
    /// `.token` mode: marks the stream complete so the residual tail is
    /// force-committed and `onComplete` fires. No-op otherwise.
    @discardableResult
    func streamingComplete(_ value: Bool) -> Self {
        var view = self
        view.isStreamingComplete = value
        return view
    }

    /// Sets the desired content width
    @discardableResult
    func contentWidth(_ value: CGFloat) -> Self {
        var view = self
        view.width = value
        return view
    }
    
    /// Called when the entire content is done rendering (one-go) or last chunk
    @discardableResult
    func onComplete(_ handler: @escaping (String) -> Void) -> Self {
        var view = self
        view.onLoadingComplete = handler
        return view
    }
    
    /// Called after each chunk for chunk-based animations
    @discardableResult
    func onChunkRendered(_ handler: @escaping (String,Int) -> Void) -> Self {
        var view = self
        view.onChunkRendered = handler
        return view
    }
    
    /// Called when an image in the rendered content is tapped
    @discardableResult
    func onImageTapped(_ handler: @escaping (String) -> Void) -> Self {
        var view = self
        view.onImageTapped = handler
        return view
    }
    
    /// Customizes the theme configuration
    @discardableResult
    func themeConfiguration(backgroundColor: Color,
                            fontColor: Color,
                            fontSize: CGFloat,
                            fontFamily: String,
                            userInteractionEnabled: Bool) -> Self {
        var view = self
        view.themeConfig = ThemeConfiguration(
            backgroundColor: backgroundColor,
            fontColor: fontColor,
            fontSize: fontSize,
            fontFamily: fontFamily,
            userInteractionEnabled: userInteractionEnabled
        )
        return view
    }
}
