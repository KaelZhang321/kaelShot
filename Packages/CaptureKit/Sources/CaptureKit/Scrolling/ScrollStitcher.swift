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

/// Incrementally stitches captured frames into a single tall image using chunked strips.
/// The vertical offset is estimated externally (by `ScrollCaptureController` using
/// `ScrollSnapOffsetEstimator`) and passed in.
///
/// Features:
/// - Chunked strip storage (O(1) append per frame; single composite allocation on export).
/// - Lightweight downscaled preview synthesis for live HUD updates without copying the full canvas.
/// - Sticky header and sticky footer exclusion (footer is composited once at the bottom).
/// - Viewport position tracking so upward scroll backtracking never crops or duplicates content.
/// - Boundary-strip refresh (from ScrollSnap) so freshly painted rows near the bottom edge
///   replace earlier partially painted rows once they scroll safely inside the viewport.
public final class ScrollStitcher: @unchecked Sendable {
    private var strips: [CGImage] = []
    private var bodyWidth = 0
    private var bodyHeight = 0
    private var lastFrame: CGImage?
    private var headerHeight = 0
    private var footerHeight = 0
    private var viewportPosition = 0
    private var lastAppendHeight = 0
    private(set) var totalHeight: Int = 0

    public init() {}

    /// The stitched page including the sticky footer, if any.
    public var mergedImage: CGImage? {
        composite(scale: 1.0)
    }

    /// Generates a lightweight scaled preview suitable for the live scrolling HUD,
    /// avoiding full-resolution canvas reallocation on every scroll tick.
    public func makePreviewImage(maxWidth: Int = 260, maxHeight: Int = 1400) -> CGImage? {
        let footerImage = currentFooterImage()
        let fullHeight = bodyHeight + (footerImage?.height ?? 0)
        guard bodyWidth > 0, fullHeight > 0, maxWidth > 0, maxHeight > 0 else { return nil }
        let scale = min(
            1.0,
            CGFloat(maxWidth) / CGFloat(bodyWidth),
            CGFloat(maxHeight) / CGFloat(fullHeight)
        )
        return composite(scale: scale)
    }

    public func setInitialFrame(_ frame: CGImage) {
        strips = [frame]
        bodyWidth = frame.width
        bodyHeight = frame.height
        lastFrame = frame
        headerHeight = 0
        footerHeight = 0
        viewportPosition = 0
        lastAppendHeight = 0
        totalHeight = frame.height
    }

    /// Marks the top `height` rows as a sticky header so boundary refresh never overwrites them.
    public func setHeaderHeight(_ height: Int) {
        guard !strips.isEmpty, height >= 0, height < bodyHeight - footerHeight else { return }
        headerHeight = height
    }

    /// Excludes the bottom `height` rows of every frame from the stitched body.
    public func setFooterHeight(_ height: Int) {
        guard !strips.isEmpty, height > 0, height < bodyHeight else { return }
        guard trimBottom(rows: height) else { return }
        footerHeight = height
        totalHeight = bodyHeight + footerHeight
    }

    /// Stitch a new frame that is scrolled `detectedOffset` pixel rows relative to the previous frame
    /// (positive = down, negative = up).
    public func stitch(newFrame: CGImage, detectedOffset: Int) -> StitchResult {
        guard !strips.isEmpty else {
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
        let growth = nextPosition + contentBottom - bodyHeight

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
                             && refreshHeightFitsBody(refresh: lastAppendHeight))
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

        if refreshHeight > 0 {
            guard trimBottom(rows: refreshHeight) else {
                return .alignmentFailed
            }
        }

        strips.append(newRows)
        bodyHeight += newRows.height
        lastFrame = newFrame
        viewportPosition = nextPosition
        lastAppendHeight = growth
        totalHeight = bodyHeight + footerHeight
        return .stitched(yOffset: growth)
    }

    private func refreshHeightFitsBody(refresh: Int) -> Bool {
        bodyHeight - refresh > headerHeight
    }

    private func currentFooterImage() -> CGImage? {
        guard footerHeight > 0, let lastFrame else { return nil }
        return lastFrame.cropping(to: CGRect(
            x: 0, y: lastFrame.height - footerHeight,
            width: lastFrame.width, height: footerHeight
        ))
    }

    @discardableResult
    private func trimBottom(rows: Int) -> Bool {
        guard rows > 0, rows < bodyHeight else { return false }

        var remaining = rows
        var updatedStrips = strips
        while remaining > 0, let last = updatedStrips.popLast() {
            if remaining >= last.height {
                remaining -= last.height
            } else {
                let keepHeight = last.height - remaining
                guard let trimmed = last.cropping(to: CGRect(
                    x: 0, y: 0,
                    width: last.width, height: keepHeight
                )) else {
                    return false
                }
                updatedStrips.append(trimmed)
                remaining = 0
            }
        }

        guard remaining == 0 else { return false }
        strips = updatedStrips
        bodyHeight -= rows
        return true
    }

    private func composite(scale: CGFloat) -> CGImage? {
        guard let firstStrip = strips.first, bodyWidth > 0, bodyHeight > 0 else { return nil }
        let footer = currentFooterImage()
        let fullHeight = bodyHeight + (footer?.height ?? 0)

        let outWidth = max(1, Int((CGFloat(bodyWidth) * scale).rounded()))
        let outHeight = max(1, Int((CGFloat(fullHeight) * scale).rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: outWidth,
            height: outHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: firstStrip.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }

        ctx.interpolationQuality = scale < 1.0 ? .medium : .none

        // CGContext origin is bottom-left; draw strips top-to-bottom.
        let heightScale = CGFloat(outHeight) / CGFloat(fullHeight)
        var currentTop = 0
        for strip in strips {
            let stripBottomFromTop = currentTop + strip.height
            let drawY = CGFloat(fullHeight - stripBottomFromTop) * heightScale
            let drawH = CGFloat(strip.height) * heightScale
            ctx.draw(strip, in: CGRect(x: 0, y: drawY, width: CGFloat(outWidth), height: drawH))
            currentTop = stripBottomFromTop
        }

        if let footer {
            let drawH = CGFloat(footer.height) * heightScale
            ctx.draw(footer, in: CGRect(x: 0, y: 0, width: CGFloat(outWidth), height: drawH))
        }

        return ctx.makeImage()
    }
}
