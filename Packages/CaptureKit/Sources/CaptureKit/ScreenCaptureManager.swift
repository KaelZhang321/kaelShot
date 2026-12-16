import Foundation
import CoreGraphics
@preconcurrency import ScreenCaptureKit

/// Core screenshot capture engine wrapping ScreenCaptureKit.
public enum ScreenCaptureManager {

    // MARK: - Fullscreen Capture

    public static func captureFullscreen(
        displayID: CGDirectDisplayID = CGMainDisplayID(),
        showsCursor: Bool = false
    ) async throws -> CaptureResult {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == displayID })
            ?? content.displays.first(where: { $0.displayID == CGMainDisplayID() })
            ?? content.displays.first else {
            throw CaptureError.noDisplayFound
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        // Use the display's actual point-to-pixel scale rather than hardcoding
        // @2x — otherwise a non-Retina external monitor gets captured at 2x its
        // native resolution (blurry upscale), and if Apple ever ships a @3x
        // display we silently under-sample.
        let scaleFactor = CGFloat(filter.pointPixelScale)
        config.width = Int(CGFloat(display.width) * scaleFactor)
        config.height = Int(CGFloat(display.height) * scaleFactor)
        config.captureResolution = .best
        config.showsCursor = showsCursor

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: config
        )

        return CaptureResult(
            image: image,
            mode: .fullscreen,
            captureRect: display.frame,
            displayID: display.displayID
        )
    }

    /// Captures every active display concurrently using ScreenCaptureKit,
    /// optionally excluding specific window IDs (such as Quick Access previews).
    /// Preferred over the obsoleted `CGDisplayCreateImage` API on macOS 15+.
    public static func captureAllDisplays(
        excludingWindowIDs: Set<CGWindowID> = [],
        showsCursor: Bool = false
    ) async throws -> [CGDirectDisplayID: CGImage] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let excludedWindows = content.windows.filter { excludingWindowIDs.contains($0.windowID) }

        var images: [CGDirectDisplayID: CGImage] = [:]
        images.reserveCapacity(content.displays.count)

        for display in content.displays {
            let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
            let config = SCStreamConfiguration()
            let scaleFactor = CGFloat(filter.pointPixelScale)
            config.width = max(1, Int((CGFloat(display.width) * scaleFactor).rounded()))
            config.height = max(1, Int((CGFloat(display.height) * scaleFactor).rounded()))
            config.captureResolution = .best
            config.showsCursor = showsCursor

            let image = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )
            images[display.displayID] = image
        }

        return images
    }

    /// Returns `true` when an image is completely black, transparent, or a
    /// uniform dark denied-capture placeholder (such as macOS's solid `#2D2D31`
    /// fallback frame when Screen Recording access is missing/stale) across a
    /// 16x16 sample grid — guards against presenting a black/dark freeze backdrop.
    public static func isVisuallyBlankOrBlack(_ image: CGImage) -> Bool {
        guard image.width > 0, image.height > 0 else { return true }
        let sampleW = min(16, image.width)
        let sampleH = min(16, image.height)
        var pixels = [UInt8](repeating: 0, count: sampleW * sampleH * 4)

        guard let ctx = CGContext(
            data: &pixels,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return true
        }

        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        var hasVisibleNonBlackPixel = false
        var minR: UInt8 = 255
        var maxR: UInt8 = 0
        var minG: UInt8 = 255
        var maxG: UInt8 = 0
        var minB: UInt8 = 255
        var maxB: UInt8 = 0

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = pixels[i]
            let g = pixels[i + 1]
            let b = pixels[i + 2]
            let a = pixels[i + 3]
            if a > 4 && (r > 2 || g > 2 || b > 2) {
                hasVisibleNonBlackPixel = true
            }
            minR = min(minR, r); maxR = max(maxR, r)
            minG = min(minG, g); maxG = max(maxG, g)
            minB = min(minB, b); maxB = max(maxB, b)
        }

        guard hasVisibleNonBlackPixel else {
            return true
        }

        // macOS can return a completely uniform dark charcoal frame (e.g. RGB
        // 45,45,49 / #2D2D31 in Display P3, which converts up to ~75 in DeviceRGB)
        // when capture is denied or compositor output is unavailable. A real
        // desktop frame always has visual variation across windows, menu bar,
        // or wallpaper; reject uniform dark frames.
        let isUniform = (maxR - minR <= 3) && (maxG - minG <= 3) && (maxB - minB <= 3)
        let isDark = max(maxR, max(maxG, maxB)) < 96
        return isUniform && isDark
    }

    // MARK: - Window Capture

    public static func captureWindow(
        windowID: CGWindowID,
        includeShadow: Bool = true,
        showsCursor: Bool = false
    ) async throws -> CaptureResult {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)

        guard let scWindow = content.windows.first(where: { $0.windowID == windowID }) else {
            throw CaptureError.windowNotFound(windowID)
        }

        // Find which display this window is on (needed for displayID metadata
        // and for the no-shadow display-based capture path).
        let windowCenter = CGPoint(x: scWindow.frame.midX, y: scWindow.frame.midY)
        guard let display = content.displays.first(where: { $0.frame.contains(windowCenter) })
            ?? content.displays.first else {
            throw CaptureError.noDisplayFound
        }

        let filter: SCContentFilter
        let config = SCStreamConfiguration()
        config.captureResolution = .best
        config.showsCursor = showsCursor

        if includeShadow {
            // Desktop-independent window filter: ScreenCaptureKit renders the
            // window with its shadow on a transparent background. The filter's
            // contentRect automatically includes the shadow bounds.
            filter = SCContentFilter(desktopIndependentWindow: scWindow)
            config.ignoreShadowsSingleWindow = false
            let scaleFactor = CGFloat(filter.pointPixelScale)
            config.width = Int(filter.contentRect.width * scaleFactor)
            config.height = Int(filter.contentRect.height * scaleFactor)
        } else {
            // Display-based capture including only this window, cropped to the
            // window frame. This avoids the shadow and renders GPU content
            // in-place on the display (no distortion).
            filter = SCContentFilter(display: display, including: [scWindow])

            // `config.sourceRect` must be in the content filter's LOCAL
            // coordinate space — relative to the display's top-left at (0,0).
            var localRect = CGRect(
                x: scWindow.frame.origin.x - display.frame.origin.x,
                y: scWindow.frame.origin.y - display.frame.origin.y,
                width: scWindow.frame.width,
                height: scWindow.frame.height
            )
            let displayBounds = CGRect(x: 0, y: 0, width: display.frame.width, height: display.frame.height)
            localRect = localRect.intersection(displayBounds)
            guard !localRect.isEmpty else {
                throw CaptureError.captureFailed("Window is not visible on the target display")
            }
            config.sourceRect = localRect
            let scaleFactor = CGFloat(filter.pointPixelScale)
            config.width = Int(localRect.width * scaleFactor)
            config.height = Int(localRect.height * scaleFactor)
        }

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: config
        )

        return CaptureResult(
            image: image,
            mode: .window,
            captureRect: scWindow.frame,
            windowName: scWindow.title,
            appName: scWindow.owningApplication?.applicationName,
            appBundleIdentifier: scWindow.owningApplication?.bundleIdentifier,
            displayID: display.displayID
        )
    }

    // MARK: - Multi-Window Capture

    /// Capture multiple windows and composite them onto a transparent canvas at
    /// their screen positions. `windowIDs` should be front-to-back (index 0 =
    /// frontmost) so overlapping windows stack correctly.
    ///
    /// Uses desktop-independent capture with shadows stripped so each layer
    /// keeps the WindowServer alpha silhouette (rounded corners). The
    /// display-based `includeShadow: false` path is intentionally avoided —
    /// it bakes an opaque rectangle and leaves white/jagged corner fringes.
    public static func captureWindows(
        windowIDs: [CGWindowID],
        showsCursor: Bool = false
    ) async throws -> CaptureResult {
        guard !windowIDs.isEmpty else {
            throw CaptureError.captureFailed("No windows selected")
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)

        var layers: [MultiWindowCompositor.Layer] = []
        layers.reserveCapacity(windowIDs.count)
        var displayID = CGMainDisplayID()

        for windowID in windowIDs {
            let result = try await captureWindowForMultiComposite(
                windowID: windowID,
                content: content,
                showsCursor: showsCursor
            )
            layers.append(MultiWindowCompositor.Layer(image: result.image, frame: result.captureRect))
            displayID = result.displayID
        }

        guard let union = MultiWindowCompositor.unionBounds(of: layers.map(\.frame)),
              let image = MultiWindowCompositor.composite(layers: layers) else {
            throw CaptureError.captureFailed("Failed to composite selected windows")
        }

        return CaptureResult(
            image: image,
            mode: .window,
            captureRect: union,
            windowName: "\(windowIDs.count) windows",
            appName: nil,
            appBundleIdentifier: nil,
            displayID: displayID
        )
    }

    /// Single-window capture tuned for multi-window compositing: transparent
    /// backdrop, real window alpha, no drop shadow (so frames stay aligned to
    /// `SCWindow.frame` for layout).
    private static func captureWindowForMultiComposite(
        windowID: CGWindowID,
        content: SCShareableContent,
        showsCursor: Bool
    ) async throws -> CaptureResult {
        guard let scWindow = content.windows.first(where: { $0.windowID == windowID }) else {
            throw CaptureError.windowNotFound(windowID)
        }

        let windowCenter = CGPoint(x: scWindow.frame.midX, y: scWindow.frame.midY)
        guard let display = content.displays.first(where: { $0.frame.contains(windowCenter) })
            ?? content.displays.first else {
            throw CaptureError.noDisplayFound
        }

        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        config.captureResolution = .best
        config.showsCursor = showsCursor
        // Keep the WindowServer alpha mask (rounded corners) but drop the
        // shadow so the bitmap lines up with `scWindow.frame` for compositing.
        config.ignoreShadowsSingleWindow = true
        // Size to the window frame (not contentRect) so the bitmap aspect
        // matches layout and we avoid stretch-induced edge fringe.
        let scaleFactor = CGFloat(filter.pointPixelScale)
        config.width = max(1, Int((scWindow.frame.width * scaleFactor).rounded()))
        config.height = max(1, Int((scWindow.frame.height * scaleFactor).rounded()))

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: config
        )

        return CaptureResult(
            image: image,
            mode: .window,
            captureRect: scWindow.frame,
            windowName: scWindow.title,
            appName: scWindow.owningApplication?.applicationName,
            appBundleIdentifier: scWindow.owningApplication?.bundleIdentifier,
            displayID: display.displayID
        )
    }

    // MARK: - Desktop Background Capture (for window shadow compositing)

    /// Capture the desktop behind a window (excluding the window itself),
    /// cropped to the window area with extra padding for the shadow region.
    public static func captureDesktopBehindWindow(
        windowID: CGWindowID,
        padding: CGFloat
    ) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)

        guard let scWindow = content.windows.first(where: { $0.windowID == windowID }) else {
            throw CaptureError.windowNotFound(windowID)
        }

        let windowCenter = CGPoint(x: scWindow.frame.midX, y: scWindow.frame.midY)
        guard let display = content.displays.first(where: { $0.frame.contains(windowCenter) })
            ?? content.displays.first else {
            throw CaptureError.noDisplayFound
        }

        // Capture the entire display EXCLUDING the target window.
        let filter = SCContentFilter(display: display, excludingWindows: [scWindow])
        let config = SCStreamConfiguration()
        config.captureResolution = .best
        config.showsCursor = false

        // Crop to the window area + padding, in display-local coordinates.
        var cropRect = CGRect(
            x: scWindow.frame.origin.x - display.frame.origin.x - padding,
            y: scWindow.frame.origin.y - display.frame.origin.y - padding,
            width: scWindow.frame.width + padding * 2,
            height: scWindow.frame.height + padding * 2
        )
        let displayBounds = CGRect(x: 0, y: 0, width: display.frame.width, height: display.frame.height)
        cropRect = cropRect.intersection(displayBounds)
        guard !cropRect.isEmpty else {
            throw CaptureError.captureFailed("Window background is not visible")
        }

        config.sourceRect = cropRect
        let scaleFactor = CGFloat(filter.pointPixelScale)
        config.width = Int(cropRect.width * scaleFactor)
        config.height = Int(cropRect.height * scaleFactor)

        return try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: config
        )
    }

    // MARK: - Area Capture

    public static func captureArea(
        rect: CGRect,
        displayID: CGDirectDisplayID = CGMainDisplayID(),
        showsCursor: Bool = false
    ) async throws -> CaptureResult {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == displayID })
            ?? content.displays.first(where: { $0.displayID == CGMainDisplayID() })
            ?? content.displays.first else {
            throw CaptureError.noDisplayFound
        }

        let displayBounds = CGRect(x: 0, y: 0, width: display.frame.width, height: display.frame.height)
        let clampedRect = rect.standardized.intersection(displayBounds)
        guard !clampedRect.isNull, !clampedRect.isEmpty else {
            throw CaptureError.captureFailed("Capture area is outside the target display")
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        let scaleFactor = CGFloat(filter.pointPixelScale)
        config.captureResolution = .best
        config.showsCursor = showsCursor
        config.sourceRect = clampedRect
        config.width = max(1, Int((clampedRect.width * scaleFactor).rounded()))
        config.height = max(1, Int((clampedRect.height * scaleFactor).rounded()))

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: config
        )

        return CaptureResult(
            image: image,
            mode: .area,
            captureRect: clampedRect,
            displayID: display.displayID
        )
    }
}

// MARK: - Errors

public enum CaptureError: Error, LocalizedError {
    case noDisplayFound
    case windowNotFound(CGWindowID)
    case capturePermissionDenied
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noDisplayFound:
            return "No display found for capture."
        case .windowNotFound(let id):
            return "Window with ID \(id) not found."
        case .capturePermissionDenied:
            return "Screen recording permission is required."
        case .captureFailed(let reason):
            return "Capture failed: \(reason)"
        }
    }
}
