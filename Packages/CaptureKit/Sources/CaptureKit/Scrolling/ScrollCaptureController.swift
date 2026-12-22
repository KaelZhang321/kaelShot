// Packages/CaptureKit/Sources/CaptureKit/Scrolling/ScrollCaptureController.swift
import CoreGraphics
import Foundation
import os
@preconcurrency import ScreenCaptureKit

public struct ScrollCaptureConfig: Sendable {
    public let captureRect: CGRect
    public let displayID: CGDirectDisplayID
    public let mode: ScrollMode
    public let maxHeight: Int
    /// Global CoreGraphics point (top-left origin) where synthetic scroll events
    /// should be targeted when `mode == .auto`.
    public let screenScrollPoint: CGPoint?
    /// Pixel distance to scroll downward on each auto-scroll step.
    public let autoScrollStepPixels: Int32
    /// Number of consecutive stagnant auto-scroll cycles before auto-stopping at page bottom.
    public let autoScrollIdleFrameLimit: Int

    public init(
        captureRect: CGRect,
        displayID: CGDirectDisplayID,
        mode: ScrollMode = .manual,
        maxHeight: Int = 30_000,
        screenScrollPoint: CGPoint? = nil,
        autoScrollStepPixels: Int32 = 220,
        autoScrollIdleFrameLimit: Int = 4
    ) {
        self.captureRect = captureRect
        self.displayID = displayID
        self.mode = mode
        self.maxHeight = maxHeight
        self.screenScrollPoint = screenScrollPoint
        self.autoScrollStepPixels = max(30, autoScrollStepPixels)
        self.autoScrollIdleFrameLimit = max(1, autoScrollIdleFrameLimit)
    }
}

public enum ScrollMode: String, CaseIterable, Equatable, Hashable, Sendable {
    case manual
    case auto
}

public struct ScrollCaptureProgress: @unchecked Sendable {
    public let currentHeight: Int
    public let maxHeight: Int
    public let frameCount: Int
    public let isIncomplete: Bool
    public let previewImage: CGImage?

    public init(
        currentHeight: Int,
        maxHeight: Int,
        frameCount: Int,
        isIncomplete: Bool = false,
        previewImage: CGImage? = nil
    ) {
        self.currentHeight = currentHeight
        self.maxHeight = maxHeight
        self.frameCount = frameCount
        self.isIncomplete = isIncomplete
        self.previewImage = previewImage
    }
}

public final class ScrollCaptureController: @unchecked Sendable {
    private static let defaultOffsetEstimator = ScrollSnapOffsetEstimator()

    private let config: ScrollCaptureConfig
    private let offsetEstimator: any ScrollVerticalOffsetEstimating
    private let frameProvider: (@Sendable () async -> CGImage?)?
    private let autoScrollEmitter: @Sendable (CGPoint, Int32) -> Void
    private let autoScrollDelay: Duration
    private let stitcher = ScrollStitcher()
    private enum StopState: Sendable {
        case running
        case finished
        case cancelled
    }

    private let stopState = OSAllocatedUnfairLock(initialState: StopState.running)
    private let activeMode: OSAllocatedUnfairLock<ScrollMode>
    private var isStopped: Bool {
        stopState.withLock { $0 != .running }
    }
    private var isAbortedByCancel: Bool {
        stopState.withLock { $0 == .cancelled }
    }
    public var currentMode: ScrollMode {
        activeMode.withLock { $0 }
    }

    /// Switches between manual and auto-scroll live without losing stitched frames.
    public func setMode(_ mode: ScrollMode) {
        activeMode.withLock { $0 = mode }
    }
    private var frameCount = 0

    /// Indicates whether the most recent frame failed to align cleanly.
    /// Cleared automatically when a subsequent frame establishes a valid overlap.
    public private(set) var isIncomplete = false

    /// A/B frame model. `shotA` is the last reliably aligned anchor frame.
    private var shotA: CGImage?
    private var fixedRegions: FixedRegions?

    /// Cached ScreenCaptureKit objects (created once, reused).
    private var cachedFilter: SCContentFilter?
    private var cachedStreamConfig: SCStreamConfiguration?

    public var currentMergedImage: CGImage? { stitcher.mergedImage }

    public var currentPreviewImage: CGImage? { stitcher.makePreviewImage() }

    public init(
        config: ScrollCaptureConfig,
        offsetEstimator: any ScrollVerticalOffsetEstimating = ScrollSnapOffsetEstimator(),
        autoScrollEmitter: (@Sendable (CGPoint, Int32) -> Void)? = nil
    ) {
        self.config = config
        self.activeMode = OSAllocatedUnfairLock(initialState: config.mode)
        self.offsetEstimator = offsetEstimator
        self.frameProvider = nil
        self.autoScrollEmitter = autoScrollEmitter ?? Self.postAutoScrollEvent
        self.autoScrollDelay = .milliseconds(260)
    }

    init(
        config: ScrollCaptureConfig,
        offsetEstimator: any ScrollVerticalOffsetEstimating,
        frameProvider: @escaping @Sendable () async -> CGImage?,
        autoScrollEmitter: @escaping @Sendable (CGPoint, Int32) -> Void,
        autoScrollDelay: Duration
    ) {
        self.config = config
        self.activeMode = OSAllocatedUnfairLock(initialState: config.mode)
        self.offsetEstimator = offsetEstimator
        self.frameProvider = frameProvider
        self.autoScrollEmitter = autoScrollEmitter
        self.autoScrollDelay = autoScrollDelay
    }

    public func start(
        onProgress: @escaping @Sendable (ScrollCaptureProgress) -> Void,
        onComplete: @escaping @Sendable (CGImage?) -> Void
    ) {
        Task.detached(priority: .utility) { [self] in
            let result = await self.runCaptureLoop(onProgress: onProgress)
            onComplete(result)
        }
    }

    /// Finishes capture cleanly, capturing a final terminal frame and returning
    /// the stitched result.
    public func stop() {
        stopState.withLock { state in
            if state == .running {
                state = .finished
            }
        }
    }

    /// Cancels capture immediately without capturing a terminal frame or
    /// returning a stitched image.
    public func cancel() {
        stopState.withLock { $0 = .cancelled }
    }

    // MARK: - Capture Loop

    func runCaptureLoop(
        onProgress: @escaping @Sendable (ScrollCaptureProgress) -> Void
    ) async -> CGImage? {
        // Capture initial frame
        guard let firstFrame = await nextFrame() else {
            return nil
        }
        stitcher.setInitialFrame(firstFrame)
        shotA = firstFrame
        frameCount = 1
        isIncomplete = false

        onProgress(ScrollCaptureProgress(
            currentHeight: stitcher.totalHeight,
            maxHeight: config.maxHeight,
            frameCount: frameCount,
            isIncomplete: false,
            previewImage: stitcher.makePreviewImage()
        ))

        let targetScrollPoint = config.screenScrollPoint ?? CGPoint(
            x: config.captureRect.midX,
            y: config.captureRect.midY
        )
        var stagnantAutoScrollTicks = 0

        // Main capture loop — runs until user clicks Done/Cancel,
        // max height is reached, or auto-scroll reaches the bottom of the page.
        while !isStopped {
            if stitcher.totalHeight >= config.maxHeight { break }

            let mode = currentMode
            if mode == .auto {
                autoScrollEmitter(targetScrollPoint, config.autoScrollStepPixels)
                try? await Task.sleep(for: autoScrollDelay)
            } else {
                stagnantAutoScrollTicks = 0
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard !isStopped else { break }

            guard let shotB = await nextFrame() else { continue }
            let previousHeight = stitcher.totalHeight
            processFrame(shotB, onProgress: onProgress)

            if currentMode == .auto {
                if stitcher.totalHeight > previousHeight {
                    stagnantAutoScrollTicks = 0
                } else {
                    stagnantAutoScrollTicks += 1
                    if stagnantAutoScrollTicks >= config.autoScrollIdleFrameLimit {
                        break
                    }
                }
            }
        }

        if isAbortedByCancel {
            return nil
        }

        // Capture a final terminal frame (adapted from ScrollSnap's ScrollingCaptureSession)
        // so the last scroll gesture before clicking Done is never dropped.
        if stitcher.totalHeight < config.maxHeight, let terminalFrame = await nextFrame() {
            processFrame(terminalFrame, onProgress: onProgress)
        }

        return stitcher.mergedImage
    }

    private func nextFrame() async -> CGImage? {
        if let frameProvider {
            return await frameProvider()
        }
        return await captureFrame()
    }

    private static func postAutoScrollEvent(at point: CGPoint, deltaPixels: Int32) {
        let delta = -abs(deltaPixels)
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 1,
            wheel1: delta,
            wheel2: 0,
            wheel3: 0
        ) else { return }
        event.location = point
        event.post(tap: .cghidEventTap)
    }

    private func processFrame(
        _ shotB: CGImage,
        onProgress: @escaping @Sendable (ScrollCaptureProgress) -> Void
    ) {
        guard let anchor = shotA else { return }

        // Fast-path skip if pixel buffers are byte-identical (user not scrolling).
        if let dataA = anchor.dataProvider?.data,
           let dataB = shotB.dataProvider?.data {
            let lengthA = CFDataGetLength(dataA)
            if lengthA > 0,
               lengthA == CFDataGetLength(dataB),
               let ptrA = CFDataGetBytePtr(dataA),
               let ptrB = CFDataGetBytePtr(dataB),
               memcmp(ptrA, ptrB, lengthA) == 0 {
                return
            }
        }

        // Skip uniform / blank white-screen transition frames (e.g. QQ, WeChat,
        // or web lazy-load flashes) before locking sticky regions or aligning.
        if Self.isUniformColor(shotB) {
            return
        }

        if fixedRegions == nil {
            let regions = FixedRegions.detect(frame1: anchor, frame2: shotB)
            fixedRegions = regions
            stitcher.setHeaderHeight(regions.header)
            stitcher.setFooterHeight(regions.footer)
        }

        let previouslyIncomplete = isIncomplete

        guard let regions = fixedRegions,
              let offset = Self.verticalOffset(
                  from: anchor,
                  to: shotB,
                  ignoring: regions,
                  estimator: offsetEstimator
              ) else {
            // Retain the last reliable anchor so a subsequent frame can recover.
            isIncomplete = true
            if !previouslyIncomplete {
                onProgress(ScrollCaptureProgress(
                    currentHeight: stitcher.totalHeight,
                    maxHeight: config.maxHeight,
                    frameCount: frameCount,
                    isIncomplete: true
                ))
            }
            return
        }

        if offset == 0 || abs(offset) < 3 {
            // Ignore zero offset and tiny 1-2px subpixel jitter while clearing stale warnings.
            isIncomplete = false
            if previouslyIncomplete {
                onProgress(ScrollCaptureProgress(
                    currentHeight: stitcher.totalHeight,
                    maxHeight: config.maxHeight,
                    frameCount: frameCount,
                    isIncomplete: false
                ))
            }
            return
        }

        switch stitcher.stitch(newFrame: shotB, detectedOffset: offset) {
        case .stitched:
            shotA = shotB
            isIncomplete = false
            frameCount += 1
            onProgress(ScrollCaptureProgress(
                currentHeight: stitcher.totalHeight,
                maxHeight: config.maxHeight,
                frameCount: frameCount,
                isIncomplete: false,
                previewImage: stitcher.makePreviewImage()
            ))
        case .reversedScroll, .noChange:
            // Keep anchor aligned with the user's actual viewport during backtracking.
            shotA = shotB
            isIncomplete = false
            if previouslyIncomplete {
                onProgress(ScrollCaptureProgress(
                    currentHeight: stitcher.totalHeight,
                    maxHeight: config.maxHeight,
                    frameCount: frameCount,
                    isIncomplete: false
                ))
            }
        case .alignmentFailed:
            isIncomplete = true
            if !previouslyIncomplete {
                onProgress(ScrollCaptureProgress(
                    currentHeight: stitcher.totalHeight,
                    maxHeight: config.maxHeight,
                    frameCount: frameCount,
                    isIncomplete: true
                ))
            }
        }
    }

    /// Detects whether an image is visually a single uniform/blank color (such as
    /// a white-screen flash during rapid scrolling in Electron, QQ, WeChat, or browsers).
    public static func isUniformColor(_ image: CGImage, tolerance: Int = 6) -> Bool {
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
            return false
        }

        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        var minR = Int(pixels[0]), maxR = minR
        var minG = Int(pixels[1]), maxG = minG
        var minB = Int(pixels[2]), maxB = minB

        for i in stride(from: 4, to: pixels.count, by: 4) {
            let r = Int(pixels[i])
            let g = Int(pixels[i + 1])
            let b = Int(pixels[i + 2])
            if r < minR { minR = r } else if r > maxR { maxR = r }
            if g < minG { minG = g } else if g > maxG { maxG = g }
            if b < minB { minB = b } else if b > maxB { maxB = b }

            if (maxR - minR) > tolerance
                || (maxG - minG) > tolerance
                || (maxB - minB) > tolerance {
                return false
            }
        }

        return true
    }

    // MARK: - Frame Capture

    private func captureFrame() async -> CGImage? {
        do {
            if cachedFilter == nil {
                let content = try await SCShareableContent.excludingDesktopWindows(
                    false, onScreenWindowsOnly: true
                )
                guard let display = content.displays.first(where: {
                    $0.displayID == config.displayID
                }) ?? content.displays.first else {
                    return nil
                }

                let excludedBundleIDs: Set<String> = [
                    Bundle.main.bundleIdentifier ?? "",
                    "com.apple.dock",
                    "com.apple.controlcenter",
                    "com.apple.notificationcenterui",
                    "com.apple.Spotlight",
                ]
                let excludedWindows = content.windows.filter { window in
                    guard let bundleID = window.owningApplication?.bundleIdentifier else {
                        return false
                    }
                    return excludedBundleIDs.contains(bundleID)
                }

                let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
                let streamConfig = SCStreamConfiguration()
                streamConfig.captureResolution = .best
                streamConfig.showsCursor = false
                streamConfig.sourceRect = config.captureRect
                let scale = CGFloat(filter.pointPixelScale)
                streamConfig.width = Int(config.captureRect.width * scale)
                streamConfig.height = Int(config.captureRect.height * scale)

                cachedFilter = filter
                cachedStreamConfig = streamConfig
            }

            guard let filter = cachedFilter, let cfg = cachedStreamConfig else {
                return nil
            }

            return try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: cfg
            )
        } catch {
            return nil
        }
    }

    // MARK: - Hybrid Offset Detection

    /// Rows that stay put while the page scrolls.
    public struct FixedRegions: Equatable, Sendable {
        public var header = 0
        public var footer = 0

        public init(header: Int = 0, footer: Int = 0) {
            self.header = header
            self.footer = footer
        }

        public static func detect(frame1: CGImage, frame2: CGImage) -> FixedRegions {
            FixedRegions(
                header: HeaderDetector.detectHeaderHeight(frame1: frame1, frame2: frame2),
                footer: HeaderDetector.detectFooterHeight(frame1: frame1, frame2: frame2)
            )
        }

        public func scrollingArea(in frame: CGImage) -> CGRect? {
            let rect = CGRect(
                x: 0, y: header,
                width: frame.width, height: frame.height - header - footer
            )
            return rect.height > 0 ? rect : nil
        }
    }

    /// How many pixel rows `later` is scrolled down relative to `earlier`
    /// (negative when scrolled up), measured inside the scrolling area using
    /// Vision + multi-column pixel-overlap verification.
    static func verticalOffset(
        from earlier: CGImage,
        to later: CGImage,
        ignoring fixed: FixedRegions,
        estimator: any ScrollVerticalOffsetEstimating = defaultOffsetEstimator
    ) -> Int? {
        guard let area = fixed.scrollingArea(in: earlier),
              let a = earlier.cropping(to: area),
              let b = later.cropping(to: area) else { return nil }
        return estimator.estimate(from: a, to: b)?.verticalOffset
    }
}
