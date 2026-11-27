// Packages/CaptureKit/Sources/CaptureKit/Scrolling/ScrollStitcher.swift
//
// Backtracking viewport tracking and boundary-strip refresh logic adapted from
// ScrollSnap (https://github.com/Brkgng/ScrollSnap), Copyright (c) 2025 Berker Gungor (MIT).

import CoreGraphics
import AppKit

public enum StitchResult: Equatable, Sendable {
    case stitched(yOffset: Int)
    case noChange
    case reversedScroll
    case alignmentFailed
}

/// Incrementally stitches captured frames into a single tall image.
/// The vertical offset is estimated externally (by `ScrollCaptureController` using
/// `ScrollSnapOffsetEstimator`) and passed in.
///
/// Features:
/// - Sticky header and sticky footer exclusion (footer is composited once at the bottom).
/// - Viewport position tracking so upward scroll backtracking never crops or duplicates content.
/// - Boundary-strip refresh (from ScrollSnap) so freshly painted rows near the bottom edge
///   replace earlier partially painted rows once they scroll safely inside the viewport.
public final class ScrollStitcher: @unchecked Sendable {
    private var body: CGImage?
    private var lastFrame: CGImage?
    private var headerHeight = 0
    private var footerHeight = 0
    private var viewportPosition = 0
    private var lastAppendHeight = 0
    private(set) var totalHeight: Int = 0

    public init() {}

    /// The stitched page including the sticky footer, if any.
    public var mergedImage: CGImage? {
        guard let body else { return nil }
        guard footerHeight > 0, let lastFrame,
              let footer = lastFrame.cropping(to: CGRect(
                  x: 0, y: lastFrame.height - footerHeight,
                  width: lastFrame.width, height: footerHeight
              )) else { return body }
        return Self.stack(top: body, bottom: footer)
    }

    public func setInitialFrame(_ frame: CGImage) {
        body = frame
        lastFrame = frame
        headerHeight = 0
        footerHeight = 0
        viewportPosition = 0
        lastAppendHeight = 0
        totalHeight = frame.height
    }

    /// Marks the top `height` rows as a sticky header so boundary refresh never overwrites them.
    public func setHeaderHeight(_ height: Int) {
        guard let body, height >= 0, height < body.height - footerHeight else { return }
        headerHeight = height
    }

    /// Excludes the bottom `height` rows of every frame from the stitched body.
    public func setFooterHeight(_ height: Int) {
        guard let body, height > 0, height < body.height else { return }
        footerHeight = height
        self.body = body.cropping(to: CGRect(x: 0, y: 0, width: body.width, height: body.height - height))
    }

    /// Stitch a new frame that is scrolled `detectedOffset` pixel rows relative to the previous frame
    /// (positive = down, negative = up).
    public func stitch(newFrame: CGImage, detectedOffset: Int) -> StitchResult {
        guard let body else {
            setInitialFrame(newFrame)
            return .stitched(yOffset: 0)
        }
        guard detectedOffset != 0 else { return .noChange }

        let contentBottom = newFrame.height - footerHeight
        let scrollableHeight = contentBottom - headerHeight
        guard contentBottom > 0, scrollableHeight > 0 else {
            return .alignmentFailed
        }

        if detectedOffset < 0 {
            // Backtracking keeps all captured extent; only advance viewport position upward.
            viewportPosition = max(0, viewportPosition + detectedOffset)
            lastAppendHeight = 0
            lastFrame = newFrame
            return .reversedScroll
        }

        // Reject jumps with no vertical overlap to prevent leaving gaps in the stitched image.
        guard detectedOffset < contentBottom else {
            return .alignmentFailed
        }

        let nextPosition = viewportPosition + detectedOffset
        let growth = nextPosition + contentBottom - body.height

        if growth <= 0 {
            // Scrolled back down over already-captured content after backtracking.
            viewportPosition = nextPosition
            lastAppendHeight = 0
            lastFrame = newFrame
            return .noChange
        }

        // Refresh only recent pixels well inside the scrollable viewport, after lazy content paints.
        let refreshHeight = (lastAppendHeight > 0
                             && lastAppendHeight + growth <= scrollableHeight / 2
                             && refreshHeightFitsBody(body: body, refresh: lastAppendHeight))
            ? lastAppendHeight
            : 0

        let stripHeight = growth + refreshHeight
        guard stripHeight > 0,
              stripHeight <= contentBottom - headerHeight,
              let newRows = newFrame.cropping(to: CGRect(
                  x: 0, y: contentBottom - stripHeight,
                  width: newFrame.width, height: stripHeight
              )) else {
            return .alignmentFailed
        }

        let baseTop: CGImage
        if refreshHeight > 0 {
            guard let trimmed = body.cropping(to: CGRect(
                x: 0, y: 0,
                width: body.width, height: body.height - refreshHeight
            )) else {
                return .alignmentFailed
            }
            baseTop = trimmed
        } else {
            baseTop = body
        }

        guard let stacked = Self.stack(top: baseTop, bottom: newRows) else {
            return .alignmentFailed
        }

        self.body = stacked
        self.lastFrame = newFrame
        self.viewportPosition = nextPosition
        self.lastAppendHeight = growth
        self.totalHeight = stacked.height + footerHeight
        return .stitched(yOffset: growth)
    }

    private func refreshHeightFitsBody(body: CGImage, refresh: Int) -> Bool {
        body.height - refresh > headerHeight
    }

    private static func stack(top: CGImage, bottom: CGImage) -> CGImage? {
        let width = top.width
        let height = top.height + bottom.height
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: top.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }

        // CGContext origin is bottom-left.
        ctx.draw(top, in: CGRect(x: 0, y: bottom.height, width: width, height: top.height))
        ctx.draw(bottom, in: CGRect(x: 0, y: 0, width: width, height: bottom.height))
        return ctx.makeImage()
    }
}
