import CoreGraphics
import Foundation
import Testing
@testable import CaptureKit

@Suite("ScrollStitcher")
struct ScrollStitcherTests {
    @Test("A slightly changing fixed header is not repeated in the stitched image")
    func changingFixedHeaderIsNotRepeated() throws {
        let first = makeFrame(rowsTopToBottom: [
            .red,
            .orange,
            .yellow,
            .green,
            .cyan,
            .blue,
        ])
        let next = makeFrame(
            rowsTopToBottom: [
                .red,
                .green,
                .cyan,
                .blue,
                .purple,
                .white,
            ],
            changedHeaderPixel: true
        )

        let stitcher = ScrollStitcher()
        stitcher.setInitialFrame(first)
        _ = stitcher.stitch(newFrame: next, detectedOffset: 2)

        let result = try #require(stitcher.mergedImage)
        #expect(result.height == 8)
        #expect(rowsTopToBottom(in: result) == [
            .red,
            .orange,
            .yellow,
            .green,
            .cyan,
            .blue,
            .purple,
            .white,
        ])
    }

    @Test("Downscaled preview image fits within requested bounds while preserving aspect ratio")
    func downscaledPreviewRespectsBounds() throws {
        let stitcher = ScrollStitcher()
        let first = makeFrame(rowsTopToBottom: Array(repeating: .blue, count: 60))
        let second = makeFrame(rowsTopToBottom: Array(repeating: .green, count: 60))
        stitcher.setInitialFrame(first)
        _ = stitcher.stitch(newFrame: second, detectedOffset: 40)

        let full = try #require(stitcher.mergedImage)
        #expect(full.width == 32)
        #expect(full.height == 100)

        let preview = try #require(stitcher.makePreviewImage(maxWidth: 16, maxHeight: 50))
        #expect(preview.width == 16)
        #expect(preview.height == 50)
    }

    @Test("Uniform blank/white frames are detected while textured frames are kept")
    func uniformColorFrameDetection() {
        let blankWhite = makeFrame(rowsTopToBottom: Array(repeating: .white, count: 16))
        let blankRed = makeFrame(rowsTopToBottom: Array(repeating: .red, count: 16))
        let textured = makeFrame(rowsTopToBottom: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .white])

        #expect(ScrollCaptureController.isUniformColor(blankWhite))
        #expect(ScrollCaptureController.isUniformColor(blankRed))
        #expect(!ScrollCaptureController.isUniformColor(textured))
    }

    @Test("Blank or all-black freeze frames are rejected so screen never turns black")
    func blackAndBlankFreezeFramesAreRejected() throws {
        let blackCtx = try #require(CGContext(
            data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 32 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        blackCtx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        blackCtx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let solidBlack = try #require(blackCtx.makeImage())

        let clearCtx = try #require(CGContext(
            data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 32 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let transparent = try #require(clearCtx.makeImage())

        let darkCharcoalCtx = try #require(CGContext(
            data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 32 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        darkCharcoalCtx.setFillColor(CGColor(red: 45.0 / 255.0, green: 45.0 / 255.0, blue: 49.0 / 255.0, alpha: 1))
        darkCharcoalCtx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let solidDarkCharcoal = try #require(darkCharcoalCtx.makeImage())

        let visibleFrame = makeFrame(rowsTopToBottom: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .white])

        #expect(ScreenCaptureManager.isVisuallyBlankOrBlack(solidBlack))
        #expect(ScreenCaptureManager.isVisuallyBlankOrBlack(transparent))
        #expect(ScreenCaptureManager.isVisuallyBlankOrBlack(solidDarkCharcoal))
        #expect(!ScreenCaptureManager.isVisuallyBlankOrBlack(visibleFrame))
    }

    @Test("Auto-scroll emits wheel events, stitches scrolling frames, and stops at bottom")
    func autoScrollStopsAutomaticallyAtBottom() async throws {
        // Build a synthetic sequence: frame0 -> scrolled +40 -> scrolled +80 -> stagnant bottom repeats
        let pageRows: [RowColor] =
            Array(repeating: .red, count: 20)
            + Array(repeating: .orange, count: 20)
            + Array(repeating: .yellow, count: 20)
            + Array(repeating: .green, count: 20)
            + Array(repeating: .cyan, count: 20)
            + Array(repeating: .blue, count: 20)
            + Array(repeating: .purple, count: 20)
            + Array(repeating: .white, count: 20)

        let frame0 = makeFrame(rowsTopToBottom: Array(pageRows[0..<100]))
        let frame1 = makeFrame(rowsTopToBottom: Array(pageRows[30..<130]))
        let frame2 = makeFrame(rowsTopToBottom: Array(pageRows[60..<160]))

        let sequence = [frame0, frame1, frame2, frame2, frame2, frame2]
        let state = AutoScrollTestBox(frames: sequence)

        let config = ScrollCaptureConfig(
            captureRect: CGRect(x: 0, y: 0, width: 32, height: 100),
            displayID: CGMainDisplayID(),
            mode: .auto,
            screenScrollPoint: CGPoint(x: 16, y: 50),
            autoScrollStepPixels: 120,
            autoScrollIdleFrameLimit: 2
        )

        struct FixedStepEstimator: ScrollVerticalOffsetEstimating {
            func estimate(from earlier: CGImage, to later: CGImage) -> ScrollOffsetEstimate? {
                ScrollOffsetEstimate(verticalOffset: 30, confidence: 1, source: .pixelOverlap)
            }
        }

        let controller = ScrollCaptureController(
            config: config,
            offsetEstimator: FixedStepEstimator(),
            frameProvider: { state.nextFrame() },
            autoScrollEmitter: { _, delta in state.recordScroll(delta) },
            autoScrollDelay: .milliseconds(5)
        )

        let stitched = try #require(await controller.runCaptureLoop { _ in })
        #expect(stitched.height == 160)
        #expect(state.scrollEventsCount >= 4)
    }

    @Test("Cancelling scroll capture aborts immediately and returns nil")
    func cancelAbortsWithoutReturningImage() async {
        let frame = makeFrame(rowsTopToBottom: Array(repeating: .red, count: 40) + Array(repeating: .blue, count: 40))
        let config = ScrollCaptureConfig(
            captureRect: CGRect(x: 0, y: 0, width: 32, height: 80),
            displayID: CGMainDisplayID(),
            mode: .manual
        )
        let controller = ScrollCaptureController(
            config: config,
            offsetEstimator: ScrollSnapOffsetEstimator(),
            frameProvider: { frame },
            autoScrollEmitter: { _, _ in },
            autoScrollDelay: .milliseconds(5)
        )
        let result = await controller.runCaptureLoop { _ in
            controller.cancel()
        }
        #expect(result == nil)
    }

    @Test("Switching from manual to auto-scroll live emits scroll events and stitches cleanly")
    func liveModeSwitchFromManualToAutoEmitsScrollEventsAndStitches() async throws {
        let frame1 = makeFrame(rowsTopToBottom: Array(repeating: .red, count: 40) + Array(repeating: .orange, count: 40) + Array(repeating: .yellow, count: 20))
        let frame2 = makeFrame(rowsTopToBottom: Array(repeating: .orange, count: 40) + Array(repeating: .yellow, count: 20) + Array(repeating: .green, count: 40))

        final class MockState: @unchecked Sendable {
            private let lock = NSLock()
            private let frames: [CGImage]
            private var index = 0
            private(set) var scrollEventsCount = 0

            init(frames: [CGImage]) { self.frames = frames }

            func nextFrame() -> CGImage {
                lock.lock()
                defer { lock.unlock() }
                let clamped = min(index, frames.count - 1)
                let frame = frames[clamped]
                if index < frames.count - 1 { index += 1 }
                return frame
            }

            func recordScroll() {
                lock.lock()
                defer { lock.unlock() }
                scrollEventsCount += 1
            }
        }

        let state = MockState(frames: [frame1, frame2])
        let config = ScrollCaptureConfig(
            captureRect: CGRect(x: 0, y: 0, width: 32, height: 100),
            displayID: CGMainDisplayID(),
            mode: .manual,
            autoScrollStepPixels: 120,
            autoScrollIdleFrameLimit: 2
        )

        struct FixedStepEstimator: ScrollVerticalOffsetEstimating {
            func estimate(from earlier: CGImage, to later: CGImage) -> ScrollOffsetEstimate? {
                ScrollOffsetEstimate(verticalOffset: 40, confidence: 1, source: .pixelOverlap)
            }
        }

        let controller = ScrollCaptureController(
            config: config,
            offsetEstimator: FixedStepEstimator(),
            frameProvider: { state.nextFrame() },
            autoScrollEmitter: { _, _ in state.recordScroll() },
            autoScrollDelay: .milliseconds(5)
        )

        let stitched = try #require(await controller.runCaptureLoop { progress in
            if progress.frameCount == 1 {
                controller.setMode(.auto)
            }
        })
        #expect(controller.currentMode == .auto)
        #expect(stitched.height == 140)
        #expect(state.scrollEventsCount >= 2)
    }

    private enum RowColor: Equatable {
        case red, orange, yellow, green, cyan, blue, purple, white

        var components: (CGFloat, CGFloat, CGFloat, CGFloat) {
            switch self {
            case .red: (1, 0, 0, 1)
            case .orange: (1, 0.5, 0, 1)
            case .yellow: (1, 1, 0, 1)
            case .green: (0, 1, 0, 1)
            case .cyan: (0, 1, 1, 1)
            case .blue: (0, 0, 1, 1)
            case .purple: (0.5, 0, 1, 1)
            case .white: (1, 1, 1, 1)
            }
        }
    }

    private func makeFrame(
        rowsTopToBottom: [RowColor],
        changedHeaderPixel: Bool = false
    ) -> CGImage {
        let width = 32
        let height = rowsTopToBottom.count
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        for (topRow, color) in rowsTopToBottom.enumerated() {
            let components = color.components
            context.setFillColor(
                red: components.0,
                green: components.1,
                blue: components.2,
                alpha: components.3
            )
            context.fill(CGRect(x: 0, y: height - topRow - 1, width: width, height: 1))
        }

        if changedHeaderPixel {
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: height - 1, width: 1, height: 1))
        }

        return context.makeImage()!
    }

    private func rowsTopToBottom(in image: CGImage) -> [RowColor] {
        (0..<image.height).map { topRow in
            classify(samplePixel(image, x: image.width / 2, y: image.height - topRow - 1))
        }
    }

    private func samplePixel(
        _ image: CGImage,
        x: Int,
        y: Int
    ) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: -x, y: -y, width: image.width, height: image.height))
        return (
            CGFloat(pixel[0]) / 255,
            CGFloat(pixel[1]) / 255,
            CGFloat(pixel[2]) / 255
        )
    }

    private func classify(_ pixel: (r: CGFloat, g: CGFloat, b: CGFloat)) -> RowColor {
        let candidates: [RowColor] = [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .white]
        return candidates.min { lhs, rhs in
            distance(pixel, from: lhs) < distance(pixel, from: rhs)
        }!
    }

    private func distance(
        _ pixel: (r: CGFloat, g: CGFloat, b: CGFloat),
        from color: RowColor
    ) -> CGFloat {
        let components = color.components
        return abs(pixel.r - components.0)
            + abs(pixel.g - components.1)
            + abs(pixel.b - components.2)
    }
}

private final class AutoScrollTestBox: @unchecked Sendable {
    private let lock = NSLock()
    private let frames: [CGImage]
    private var index = 0
    private var scrollEvents = 0

    init(frames: [CGImage]) {
        self.frames = frames
    }

    func nextFrame() -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        guard !frames.isEmpty else { return nil }
        let frame = frames[min(index, frames.count - 1)]
        index += 1
        return frame
    }

    func recordScroll(_ delta: Int32) {
        lock.lock()
        if delta > 0 {
            scrollEvents += 1
        }
        lock.unlock()
    }

    var scrollEventsCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return scrollEvents
    }
}
