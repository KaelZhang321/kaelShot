// Packages/CaptureKit/Sources/CaptureKit/Scrolling/ScrollCaptureController.swift
import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit

public struct ScrollCaptureConfig: Sendable {
    public let captureRect: CGRect
    public let displayID: CGDirectDisplayID
    public let mode: ScrollMode
    public let maxHeight: Int

    public init(
        captureRect: CGRect,
        displayID: CGDirectDisplayID,
        mode: ScrollMode = .manual,
        maxHeight: Int = 30_000
    ) {
        self.captureRect = captureRect
        self.displayID = displayID
        self.mode = mode
        self.maxHeight = maxHeight
    }
}

public enum ScrollMode: Sendable {
    case auto
    case manual
}

public struct ScrollCaptureProgress: Sendable {
    public let currentHeight: Int
    public let maxHeight: Int
    public let frameCount: Int
}

public final class ScrollCaptureController: @unchecked Sendable {
    private static let defaultOffsetEstimator = ScrollSnapOffsetEstimator()

    private let config: ScrollCaptureConfig
    private let offsetEstimator: any ScrollVerticalOffsetEstimating
    private let stitcher = ScrollStitcher()
    private var isCancelled = false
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

    public init(
        config: ScrollCaptureConfig,
        offsetEstimator: any ScrollVerticalOffsetEstimating = ScrollSnapOffsetEstimator()
    ) {
        self.config = config
        self.offsetEstimator = offsetEstimator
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

    public func stop() {
        isCancelled = true
    }

    // MARK: - Capture Loop

    private func runCaptureLoop(
        onProgress: @escaping @Sendable (ScrollCaptureProgress) -> Void
    ) async -> CGImage? {
        // Capture initial frame
        guard let firstFrame = await captureFrame() else {
            return nil
        }
        stitcher.setInitialFrame(firstFrame)
        shotA = firstFrame
        frameCount = 1
        isIncomplete = false

        onProgress(ScrollCaptureProgress(
            currentHeight: stitcher.totalHeight,
            maxHeight: config.maxHeight,
            frameCount: frameCount
        ))

        // Main capture loop — runs until user clicks Done (isCancelled)
        // or max height is reached. No auto-stop on pause/jitter.
        while !isCancelled {
            if stitcher.totalHeight >= config.maxHeight { break }

            try? await Task.sleep(for: .milliseconds(150))
            guard !isCancelled else { break }

            guard let shotB = await captureFrame() else { continue }
            processFrame(shotB, onProgress: onProgress)
        }

        // Capture a final terminal frame (adapted from ScrollSnap's ScrollingCaptureSession)
        // so the last scroll gesture before clicking Done is never dropped.
        if stitcher.totalHeight < config.maxHeight, let terminalFrame = await captureFrame() {
            processFrame(terminalFrame, onProgress: onProgress)
        }

        return stitcher.mergedImage
    }

    private func processFrame(
        _ shotB: CGImage,
        onProgress: @escaping @Sendable (ScrollCaptureProgress) -> Void
    ) {
        guard let anchor = shotA else { return }

        // Fast-path skip if pixel buffers are byte-identical (user not scrolling).
        if let dataA = anchor.dataProvider?.data,
           let dataB = shotB.dataProvider?.data,
           CFDataGetLength(dataA) == CFDataGetLength(dataB),
           memcmp(CFDataGetBytePtr(dataA)!, CFDataGetBytePtr(dataB)!, CFDataGetLength(dataA)) == 0 {
            return
        }

        if fixedRegions == nil {
            let regions = FixedRegions.detect(frame1: anchor, frame2: shotB)
            fixedRegions = regions
            stitcher.setHeaderHeight(regions.header)
            stitcher.setFooterHeight(regions.footer)
        }

        guard let regions = fixedRegions,
              let offset = Self.verticalOffset(
                  from: anchor,
                  to: shotB,
                  ignoring: regions,
                  estimator: offsetEstimator
              ) else {
            // Retain the last reliable anchor so a subsequent frame can recover.
            isIncomplete = true
            return
        }

        if offset == 0 {
            isIncomplete = false
            return
        }

        // Ignore tiny 1-2px subpixel jitter while allowing legitimate upward backtracking
        // and downward scrolling.
        guard abs(offset) >= 3 else {
            isIncomplete = false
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
                frameCount: frameCount
            ))
        case .reversedScroll, .noChange:
            // Keep anchor aligned with the user's actual viewport during backtracking.
            shotA = shotB
            isIncomplete = false
        case .alignmentFailed:
            isIncomplete = true
        }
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
