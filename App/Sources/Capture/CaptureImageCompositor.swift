// App/Sources/Capture/CaptureImageCompositor.swift
import AppKit
import CoreGraphics
import CoreImage

/// Pure, stateless image compositing utilities extracted from `CaptureCoordinator`:
/// - Frosted-glass backdrop + rounded-corner drop-shadow compositing for window captures
/// - System arrow cursor compositing onto frozen area captures
enum CaptureImageCompositor {
    private static let sharedCIContext = CIContext(options: [.cacheIntermediates: false])

    /// Composite a window screenshot over a frosted-glass version of the real
    /// desktop background, with uniform padding, rounded corners, and a soft
    /// drop shadow.
    static func compositeWindowWithFrostedGlass(
        windowImage: CGImage,
        desktopBackground: CGImage
    ) -> CGImage? {
        let outW = desktopBackground.width
        let outH = desktopBackground.height
        guard outW > 0, outH > 0 else { return nil }

        let imgW = CGFloat(windowImage.width)
        let imgH = CGFloat(windowImage.height)
        let canvasSize = CGSize(width: outW, height: outH)
        let shadowRadius: CGFloat = 20
        let cornerRadius: CGFloat = 12

        // Centre the window in the canvas
        let offsetX = (CGFloat(outW) - imgW) / 2
        let offsetY = (CGFloat(outH) - imgH) / 2
        let imageRect = CGRect(x: offsetX, y: offsetY, width: imgW, height: imgH)
        let roundedPath = CGPath(roundedRect: imageRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

        guard let backdrop = frostedGlassBackdrop(from: desktopBackground, targetSize: canvasSize) else {
            return nil
        }

        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: outW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }

        let canvasRect = CGRect(x: 0, y: 0, width: outW, height: outH)

        // 1. Draw frosted desktop backdrop
        ctx.draw(backdrop, in: canvasRect)

        // 2. Draw soft shadow clipped OUTSIDE the rounded rect so white fill
        //    never bleeds into the rounded corner edges.
        ctx.saveGState()
        let outerPath = CGMutablePath()
        outerPath.addRect(canvasRect)
        outerPath.addPath(roundedPath)
        ctx.addPath(outerPath)
        ctx.clip(using: .evenOdd)
        ctx.setShadow(
            offset: CGSize(width: 0, height: -4),
            blur: shadowRadius,
            color: NSColor.black.withAlphaComponent(0.25).cgColor
        )
        ctx.addPath(roundedPath)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // 3. Draw window clipped to rounded corners
        ctx.saveGState()
        ctx.addPath(roundedPath)
        ctx.clip()
        ctx.draw(windowImage, in: imageRect)
        ctx.restoreGState()

        return ctx.makeImage()
    }

    /// Blur and slightly saturate a desktop background image for the frosted
    /// glass effect behind window captures.
    static func frostedGlassBackdrop(from image: CGImage, targetSize: CGSize) -> CGImage? {
        let srcW = CGFloat(image.width)
        let srcH = CGFloat(image.height)
        guard srcW > 0, srcH > 0 else { return nil }

        var ci = CIImage(cgImage: image)

        // Aspect-fill to target size with slight overshoot to avoid blur edges.
        let coverScale = max(targetSize.width / srcW, targetSize.height / srcH) * 1.05
        ci = ci.transformed(by: CGAffineTransform(scaleX: coverScale, y: coverScale))
        let tx = (targetSize.width - ci.extent.width) / 2 - ci.extent.minX
        let ty = (targetSize.height - ci.extent.height) / 2 - ci.extent.minY
        ci = ci.transformed(by: CGAffineTransform(translationX: tx, y: ty))

        // Boost saturation slightly for richer colours.
        if let f = CIFilter(name: "CIColorControls", parameters: [
            kCIInputImageKey: ci,
            kCIInputSaturationKey: 1.4,
            kCIInputBrightnessKey: 0.0,
            kCIInputContrastKey: 0.98,
        ]), let out = f.outputImage {
            ci = out
        }

        // Heavy Gaussian blur for frosted glass look.
        let clamped = ci.clampedToExtent()
        if let f = CIFilter(name: "CIGaussianBlur", parameters: [
            kCIInputImageKey: clamped,
            kCIInputRadiusKey: 80.0,
        ]), let out = f.outputImage {
            ci = out
        }

        return sharedCIContext.createCGImage(ci, from: CGRect(origin: .zero, size: targetSize))
    }

    /// Composites the standard arrow cursor onto a cropped frozen area capture.
    @MainActor
    static func compositeCursor(
        on image: CGImage,
        cursorLocation: CGPoint,
        selectionRect: CGRect
    ) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, selectionRect.width > 0, selectionRect.height > 0 else {
            return nil
        }

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        let canvasRect = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(image, in: canvasRect)

        let cursor = NSCursor.arrow
        var cursorImageRect = NSRect(origin: .zero, size: cursor.image.size)
        guard let cursorImage = cursor.image.cgImage(
            forProposedRect: &cursorImageRect,
            context: nil,
            hints: nil
        ) else {
            return context.makeImage()
        }

        let scaleX = CGFloat(width) / selectionRect.width
        let scaleY = CGFloat(height) / selectionRect.height
        let cursorSize = cursor.image.size
        let cursorWidth = cursorSize.width * scaleX
        let cursorHeight = cursorSize.height * scaleY
        let pointX = (cursorLocation.x - selectionRect.minX) * scaleX
        let pointY = (cursorLocation.y - selectionRect.minY) * scaleY
        let hotSpot = cursor.hotSpot
        let drawRect = CGRect(
            x: pointX - hotSpot.x * scaleX,
            y: pointY - (cursorSize.height - hotSpot.y) * scaleY,
            width: cursorWidth,
            height: cursorHeight
        )

        context.draw(cursorImage, in: drawRect)
        return context.makeImage()
    }
}
