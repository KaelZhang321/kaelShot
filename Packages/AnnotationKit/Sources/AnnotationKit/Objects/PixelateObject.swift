import Foundation
import CoreGraphics
import CoreImage

public final class PixelateObject: AnnotationObject, @unchecked Sendable {
    private struct RenderCacheKey: Equatable {
        let sourceID: ObjectIdentifier
        let sourceWidth: Int
        let sourceHeight: Int
        let cropRect: CGRect
        let blockSize: CGFloat
        let mode: RedactionMode
    }

    /// Process-wide GPU-backed Core Image context shared across all redaction renders.
    /// Avoids allocating a fresh Metal/CIContext on every canvas redraw.
    private static let sharedCIContext = CIContext(options: [.cacheIntermediates: false])

    public let id = ObjectID()
    public var style: StrokeStyle
    public var rect: CGRect
    public var blockSize: CGFloat = 12
    public var mode: RedactionMode
    /// Optional freehand stroke centerline points (brush mosaic mode).
    /// When `nil`, redaction fills the rectangular `rect`.
    public var strokePoints: [CGPoint]?
    /// Diameter of the brush stroke in image pixels when `strokePoints != nil`.
    public var brushWidth: CGFloat

    private let cacheLock = NSLock()
    private var cachedKey: RenderCacheKey?
    private var cachedImage: CGImage?

    public var isBrushStroke: Bool {
        strokePoints != nil
    }

    public init(rect: CGRect, blockSize: CGFloat = 12, mode: RedactionMode = .pixelate) {
        self.rect = rect
        self.style = StrokeStyle()
        self.blockSize = blockSize
        self.mode = mode
        self.strokePoints = nil
        self.brushWidth = max(16, blockSize * 2.5)
    }

    public init(
        strokePoints: [CGPoint],
        brushWidth: CGFloat = 28,
        blockSize: CGFloat = 12,
        mode: RedactionMode = .pixelate
    ) {
        let clampedBrush = max(4, brushWidth)
        self.strokePoints = strokePoints
        self.brushWidth = clampedBrush
        self.rect = Self.boundingRect(for: strokePoints, brushWidth: clampedBrush)
        self.style = StrokeStyle()
        self.blockSize = blockSize
        self.mode = mode
    }

    public func appendPoint(_ point: CGPoint) {
        var points = strokePoints ?? []
        if let last = points.last, hypot(point.x - last.x, point.y - last.y) < 1.5 {
            return
        }
        points.append(point)
        strokePoints = points
        rect = Self.boundingRect(for: points, brushWidth: brushWidth)
    }

    public var bounds: CGRect { rect }

    public func hitTest(point: CGPoint, threshold: CGFloat) -> Bool {
        guard let points = strokePoints, !points.isEmpty else {
            return rect.insetBy(dx: -threshold, dy: -threshold).contains(point)
        }
        let hitRadius = brushWidth / 2 + threshold
        guard rect.insetBy(dx: -threshold, dy: -threshold).contains(point) else {
            return false
        }
        if points.count == 1 {
            return hypot(point.x - points[0].x, point.y - points[0].y) <= hitRadius
        }
        for i in 0..<(points.count - 1) {
            if Self.distanceToSegment(point: point, a: points[i], b: points[i + 1]) <= hitRadius {
                return true
            }
        }
        return false
    }

    public func render(in ctx: CGContext) {
        ctx.saveGState()
        applyBrushClipIfNeeded(in: ctx)
        switch mode {
        case .solid:
            ctx.setAlpha(style.opacity)
            ctx.setFillColor(style.color.cgColor)
            ctx.fill(rect)
        case .pixelate, .blur:
            ctx.setFillColor(CGColor(gray: 0.5, alpha: 0.3))
            ctx.fill(rect)
            ctx.setStrokeColor(CGColor(gray: 0.5, alpha: 0.2))
            ctx.setLineWidth(0.5)
            var x = rect.minX
            while x <= rect.maxX {
                ctx.move(to: CGPoint(x: x, y: rect.minY))
                ctx.addLine(to: CGPoint(x: x, y: rect.maxY))
                x += blockSize
            }
            var y = rect.minY
            while y <= rect.maxY {
                ctx.move(to: CGPoint(x: rect.minX, y: y))
                ctx.addLine(to: CGPoint(x: rect.maxX, y: y))
                y += blockSize
            }
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// Apply the selected redaction filter on the source image region.
    /// `rect` is in image coordinates (top-left origin, matching source image pixel dimensions).
    /// The CGContext is assumed to be in a flipped coordinate system (isFlipped NSView).
    public func renderWithSource(in ctx: CGContext, sourceImage: CGImage) {
        guard rect.width > 0, rect.height > 0 else { return }

        if mode == .solid {
            render(in: ctx)
            return
        }

        // Redaction bounds already use source-image pixel coordinates with a top-left origin.
        let cropRect = CGRect(
            x: rect.origin.x,
            y: rect.origin.y,
            width: rect.width,
            height: rect.height
        ).intersection(CGRect(
            x: 0,
            y: 0,
            width: CGFloat(sourceImage.width),
            height: CGFloat(sourceImage.height)
        ))

        guard !cropRect.isEmpty else { return }

        let cacheKey = RenderCacheKey(
            sourceID: ObjectIdentifier(sourceImage),
            sourceWidth: sourceImage.width,
            sourceHeight: sourceImage.height,
            cropRect: cropRect,
            blockSize: blockSize,
            mode: mode
        )

        if let cached = cachedRedactedImage(for: cacheKey) {
            draw(cached, in: cropRect, context: ctx)
            return
        }

        guard let cropped = sourceImage.cropping(to: cropRect),
              let redacted = Self.makeRedactedImage(from: cropped, blockSize: blockSize, mode: mode)
        else { return }

        storeCachedRedactedImage(redacted, for: cacheKey)
        draw(redacted, in: cropRect, context: ctx)
    }

    private func applyBrushClipIfNeeded(in ctx: CGContext) {
        guard let points = strokePoints, !points.isEmpty else { return }
        let path = CGMutablePath()
        if points.count == 1 {
            let p = points[0]
            let r = max(2, brushWidth / 2)
            path.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            ctx.addPath(path)
            ctx.clip()
        } else {
            path.move(to: points[0])
            for point in points.dropFirst() {
                path.addLine(to: point)
            }
            let stroked = path.copy(
                strokingWithWidth: max(4, brushWidth),
                lineCap: .round,
                lineJoin: .round,
                miterLimit: 2
            )
            ctx.addPath(stroked)
            ctx.clip()
        }
    }

    private static func boundingRect(for points: [CGPoint], brushWidth: CGFloat) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x
        var minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            if p.x < minX { minX = p.x }
            if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }
            if p.y > maxY { maxY = p.y }
        }
        let radius = max(2, brushWidth / 2)
        return CGRect(
            x: (minX - radius).rounded(.down),
            y: (minY - radius).rounded(.down),
            width: ((maxX + radius).rounded(.up) - (minX - radius).rounded(.down)),
            height: ((maxY + radius).rounded(.up) - (minY - radius).rounded(.down))
        )
    }

    private static func distanceToSegment(point: CGPoint, a: CGPoint, b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq <= 0.0001 {
            return hypot(point.x - a.x, point.y - a.y)
        }
        let t = max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / lenSq))
        let projX = a.x + t * dx
        let projY = a.y + t * dy
        return hypot(point.x - projX, point.y - projY)
    }

    private func cachedRedactedImage(for key: RenderCacheKey) -> CGImage? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard cachedKey == key else { return nil }
        return cachedImage
    }

    private func storeCachedRedactedImage(_ image: CGImage, for key: RenderCacheKey) {
        cacheLock.lock()
        cachedKey = key
        cachedImage = image
        cacheLock.unlock()
    }

    private static func makeRedactedImage(
        from image: CGImage,
        blockSize: CGFloat,
        mode: RedactionMode
    ) -> CGImage? {
        switch mode {
        case .pixelate:
            // GPU-accelerated Core Image CIPixellate primary path with CPU block-sampling fallback.
            makeCIPixellatedImage(from: image, blockSize: blockSize)
                ?? makeCPUPixelatedImage(from: image, blockSize: blockSize)
        case .blur:
            // Pixelating with block averaging first removes sub-block spatial detail,
            // so the Gaussian blur cannot be inverted to recover text.
            makeCPUPixelatedImage(from: image, blockSize: blockSize)
                .flatMap { makeBlurredImage(from: $0, radius: max(4, blockSize * 0.9)) }
        case .solid:
            nil
        }
    }

    private func draw(_ image: CGImage, in rect: CGRect, context ctx: CGContext) {
        ctx.saveGState()
        applyBrushClipIfNeeded(in: ctx)
        ctx.interpolationQuality = mode == .pixelate ? .none : .high
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    private static func makeCIPixellatedImage(from image: CGImage, blockSize: CGFloat) -> CGImage? {
        let effectiveScale = CGFloat(max(4, Int(blockSize.rounded())) * 2)
        let ciImage = CIImage(cgImage: image)
        let extent = ciImage.extent
        guard !extent.isEmpty,
              let filter = CIFilter(name: "CIPixellate") else {
            return nil
        }
        // Align pixelation cells cleanly from (0, 0) of the cropped region
        // and clamp edges so border blocks never bleed transparent pixels.
        filter.setValue(ciImage.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(effectiveScale, forKey: kCIInputScaleKey)
        filter.setValue(CIVector(x: 0, y: 0), forKey: kCIInputCenterKey)
        guard let outputImage = filter.outputImage?.cropped(to: extent) else {
            return nil
        }
        return sharedCIContext.createCGImage(outputImage, from: extent)
    }

    private static func makeCPUPixelatedImage(from image: CGImage, blockSize: CGFloat) -> CGImage? {
        let block = max(4, Int(blockSize.rounded()))
        let tinyWidth = max(1, image.width / block)
        let tinyHeight = max(1, image.height / block)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        guard let downsampledContext = CGContext(
            data: nil,
            width: tinyWidth,
            height: tinyHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        downsampledContext.interpolationQuality = .low
        downsampledContext.draw(image, in: CGRect(x: 0, y: 0, width: tinyWidth, height: tinyHeight))
        guard let downsampled = downsampledContext.makeImage() else { return nil }

        let chunkyWidth = max(1, tinyWidth / 2)
        let chunkyHeight = max(1, tinyHeight / 2)
        guard let chunkyContext = CGContext(
            data: nil,
            width: chunkyWidth,
            height: chunkyHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        chunkyContext.interpolationQuality = .low
        chunkyContext.draw(downsampled, in: CGRect(x: 0, y: 0, width: chunkyWidth, height: chunkyHeight))
        guard let chunky = chunkyContext.makeImage() else { return nil }

        guard let outputContext = CGContext(
            data: nil,
            width: max(1, image.width),
            height: max(1, image.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        outputContext.interpolationQuality = .none
        outputContext.draw(chunky, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return outputContext.makeImage()
    }

    private static func makeBlurredImage(from image: CGImage, radius: CGFloat) -> CGImage? {
        let ciImage = CIImage(cgImage: image)
        let filter = CIFilter(name: "CIGaussianBlur")
        filter?.setValue(ciImage.clampedToExtent(), forKey: kCIInputImageKey)
        filter?.setValue(radius, forKey: kCIInputRadiusKey)
        guard let outputImage = filter?.outputImage?.cropped(to: ciImage.extent) else { return nil }
        return sharedCIContext.createCGImage(outputImage, from: ciImage.extent)
    }

    public func move(by delta: CGSize) {
        rect.origin.x += delta.width
        rect.origin.y += delta.height
        if var points = strokePoints {
            for i in points.indices {
                points[i].x += delta.width
                points[i].y += delta.height
            }
            strokePoints = points
        }
    }

    public func copy() -> any AnnotationObject {
        let copy: PixelateObject
        if let points = strokePoints {
            copy = PixelateObject(
                strokePoints: points,
                brushWidth: brushWidth,
                blockSize: blockSize,
                mode: mode
            )
        } else {
            copy = PixelateObject(rect: rect, blockSize: blockSize, mode: mode)
        }
        copy.style = style
        return copy
    }
}
