// Packages/CaptureKit/Tests/CaptureKitTests/ScrollSnapOffsetEstimatorTests.swift
//
// Test scenarios adapted from ScrollSnap (https://github.com/Brkgng/ScrollSnap),
// Copyright (c) 2025 Berker Gungor (MIT License).

import AppKit
import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import CaptureKit

@Suite("ScrollSnapOffsetEstimator & Enhanced ScrollStitcher")
struct ScrollSnapOffsetEstimatorTests {
    private let estimator = ScrollSnapOffsetEstimator()

    @Test("Identical frames produce zero offset")
    func identicalFramesReturnZero() {
        let frame = scrollingImage(top: 0)
        let estimate = estimator.estimate(from: frame, to: frame)
        #expect(estimate?.verticalOffset == 0)
    }

    @Test("Stationary header does not hide moving content")
    func stationaryHeaderDoesNotHideMovingContent() {
        let earlier = scrollingImage(top: 0, header: true)
        let later = scrollingImage(top: 40, header: true)
        let estimate = estimator.estimate(from: earlier, to: later)
        #expect(estimate?.verticalOffset == 40)
    }

    @Test("Changing animated column does not corrupt scroll offset")
    func changingColumnDoesNotDetermineOffset() {
        let earlier = scrollingImage(top: 0, animation: true)
        let later = scrollingImage(top: 40, animation: true)
        let estimate = estimator.estimate(from: earlier, to: later)
        #expect(estimate?.verticalOffset == 40)
    }

    @Test("Moving single column does not scroll a stationary page")
    func movingColumnDoesNotScrollStationaryPage() {
        let earlier = rasterizedImage(top: 0, middleColumnAdjustment: 0)
        let later = rasterizedImage(top: 0, middleColumnAdjustment: 0, lastColumnAdjustment: 40)
        let estimate = estimator.estimate(from: earlier, to: later)
        #expect(estimate?.verticalOffset == 0)
    }

    @Test("Narrow single-column content establishes movement")
    func narrowContentDoesNotRequireAllColumns() {
        let earlier = scrollingImage(top: 0, narrow: true)
        let later = scrollingImage(top: 40, narrow: true)
        let estimate = estimator.estimate(from: earlier, to: later)
        #expect(estimate?.verticalOffset == 40)
    }

    @Test("Vertical gradient establishes movement at 1x and 2x scale")
    func verticalGradientEstablishesMovement() {
        for scale in [1, 2] {
            let earlier = horizontalImage(top: 0, scale: scale) { UInt8($0 * 2) }
            let later = horizontalImage(top: 20, scale: scale) { UInt8($0 * 2) }
            let estimate = estimator.estimate(from: earlier, to: later)
            #expect(estimate?.verticalOffset == 20 * scale)
        }
    }

    @Test("Different blank frames are rejected")
    func differentBlankFramesRejected() {
        let earlier = horizontalImage(top: 0) { _ in 80 }
        let later = horizontalImage(top: 0) { _ in 160 }
        #expect(estimator.estimate(from: earlier, to: later) == nil)
    }

    @Test("Unrelated horizontal bands are rejected")
    func unrelatedHorizontalBandsRejected() {
        let earlier = horizontalImage(top: 0) {
            UInt8(truncatingIfNeeded: ($0 / 5) * 73 ^ ($0 / 5) * ($0 / 5) * 19)
        }
        let later = horizontalImage(top: 0) {
            UInt8(truncatingIfNeeded: ($0 / 5) * 97 ^ ($0 / 5) * ($0 / 5) * 31)
        }
        #expect(estimator.estimate(from: earlier, to: later) == nil)
    }

    @Test("One-pixel rasterization difference across columns still matches")
    func onePixelRasterizationDifferenceAccepted() {
        let earlier = rasterizedImage(top: 0, middleColumnAdjustment: 0)
        let later = rasterizedImage(top: 40, middleColumnAdjustment: 1)
        #expect(estimator.estimate(from: earlier, to: later)?.verticalOffset == 40)
    }

    @Test("Conflicting column movements are rejected")
    func differentColumnMovementsRejected() {
        let earlier = rasterizedImage(top: 0, middleColumnAdjustment: 0)
        let later = rasterizedImage(top: 40, middleColumnAdjustment: 3, lastColumnAdjustment: 6)
        #expect(estimator.estimate(from: earlier, to: later) == nil)
    }

    @Test("Subpixel text scrolling remains matchable within 1px")
    func subpixelTextRemainsMatchable() throws {
        let earlier = textImage(top: 0)
        let later = textImage(top: 188.5, xShift: 0.2)
        let estimate = try #require(estimator.estimate(from: earlier, to: later))
        #expect(abs(estimate.verticalOffset - 188) <= 1)
    }

    @Test("Unrelated text sections are rejected")
    func separateTextSectionsRejected() {
        let earlier = textImage(top: 0)
        let later = textImage(top: -400, seed: 1)
        #expect(estimator.estimate(from: earlier, to: later) == nil)
    }

    @Test("Down-up-down backtracking preserves exact stitched height without duplication")
    func downUpDownBacktrackingPreservesHeight() throws {
        let stitcher = ScrollStitcher()
        let frame0 = scrollingImage(top: 0)
        stitcher.setInitialFrame(frame0)

        #expect(stitcher.stitch(newFrame: scrollingImage(top: 30), detectedOffset: 30) == .stitched(yOffset: 30))
        #expect(stitcher.stitch(newFrame: scrollingImage(top: 20), detectedOffset: -10) == .reversedScroll)
        #expect(stitcher.stitch(newFrame: scrollingImage(top: 0), detectedOffset: -20) == .reversedScroll)
        #expect(stitcher.stitch(newFrame: scrollingImage(top: 15), detectedOffset: 15) == .noChange)
        #expect(stitcher.stitch(newFrame: scrollingImage(top: 45), detectedOffset: 30) == .stitched(yOffset: 15))

        let result = try #require(stitcher.mergedImage)
        #expect(result.height == 145)
    }

    @Test("Later frame refreshes recently appended unpainted bottom strip")
    func laterFrameRefreshesUnpaintedBottomStrip() throws {
        let partialBase = scrollingImage(top: 20)
        let ctx = try #require(CGContext(
            data: nil,
            width: 40,
            height: 100,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(partialBase, in: CGRect(x: 0, y: 0, width: 40, height: 100))
        // Paint bottom 10 rows pure black to simulate lazy/unpainted content
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 10))
        let unfinished = try #require(ctx.makeImage())

        let stitcher = ScrollStitcher()
        let f0 = scrollingImage(top: 0)
        let f2 = scrollingImage(top: 40)
        stitcher.setInitialFrame(f0)

        let offset1 = try #require(estimator.estimate(from: f0, to: unfinished)?.verticalOffset)
        #expect(offset1 == 20)
        #expect(stitcher.stitch(newFrame: unfinished, detectedOffset: offset1) == .stitched(yOffset: 20))

        let offset2 = try #require(estimator.estimate(from: unfinished, to: f2)?.verticalOffset)
        #expect(offset2 == 20)
        #expect(stitcher.stitch(newFrame: f2, detectedOffset: offset2) == .stitched(yOffset: 20))

        let result = try #require(stitcher.mergedImage)
        #expect(result.height == 140)

        let outputRep = NSBitmapImageRep(cgImage: result)
        let expectedRep = NSBitmapImageRep(cgImage: scrollingImage(top: 100))
        let actualColor = try #require(outputRep.colorAt(x: 10, y: 110)?.usingColorSpace(.sRGB))
        let expectedColor = try #require(expectedRep.colorAt(x: 10, y: 10)?.usingColorSpace(.sRGB))
        #expect(abs(actualColor.redComponent - expectedColor.redComponent) <= 12.0 / 255.0)
    }

    // MARK: - Synthetic Test Image Builders

    private func scrollingImage(
        top: Int,
        scale: Int = 1,
        header: Bool = false,
        animation: Bool = false,
        narrow: Bool = false
    ) -> CGImage {
        let width = 40 * scale
        let height = 100 * scale
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                var value = UInt8(truncatingIfNeeded: ((x / scale) * 17) ^ ((y / scale + top) * 131))
                if header && y < 20 * scale { value = 80 }
                if animation && x >= width * 2 / 3 { value = UInt8(truncatingIfNeeded: top + 40) }
                if narrow && x >= width / 3 { value = 255 }
                let index = y * context.bytesPerRow + x * 4
                bytes[index] = value
                bytes[index + 1] = value
                bytes[index + 2] = value
                bytes[index + 3] = 255
            }
        }
        return context.makeImage()!
    }

    private func horizontalImage(top: Int, scale: Int = 1, rowValue: (Int) -> UInt8) -> CGImage {
        let width = 96 * scale
        let height = 100 * scale
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            let value = rowValue(y / scale + top)
            for x in 0..<width {
                bytes[y * width + x] = value
            }
        }
        return context.makeImage()!
    }

    private func rasterizedImage(top: Int, middleColumnAdjustment: Int, lastColumnAdjustment: Int = 0) -> CGImage {
        let width = 96
        let height = 100
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                let adjustment = x < width / 3 ? 0 : (x < width * 2 / 3 ? middleColumnAdjustment : lastColumnAdjustment)
                let row = Double(y + top + adjustment)
                let value = 110 + 50 * sin(Double(x) * 0.27) + 30 * sin(row * 0.031)
                    + 20 * sin(row * 0.083 + Double(x) * 0.014)
                bytes[y * width + x] = UInt8(value.rounded())
            }
        }
        return context.makeImage()!
    }

    private func textImage(top: CGFloat, seed: Int = 0, xShift: CGFloat = 0) -> CGImage {
        let width = 515
        let height = 537
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 0.06, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let words = "garden river stone meadow cloud lantern path bridge morning leaves orange winter quiet blue silver window paper basket green field"
            .split(separator: " ")
        let font = CTFontCreateWithName("Helvetica" as CFString, 11, nil)
        for column in 0..<3 {
            context.saveGState()
            context.clip(to: CGRect(x: column * width / 3, y: 0, width: width / 3 + 1, height: height))
            var state = UInt64(column == 0 ? 1 : seed + 1)
            func next() -> Int {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return Int(state >> 32)
            }
            for row in 0..<64 {
                let count = 6 + next() % 10
                let line = (0..<count).map { _ in words[next() % words.count] }.joined(separator: " ")
                let text = NSAttributedString(string: line, attributes: [
                    .font: font,
                    .foregroundColor: NSColor(white: 0.7, alpha: 1),
                ])
                context.textPosition = CGPoint(x: 10 + xShift, y: CGFloat(height - 20 - row * 16) + top)
                CTLineDraw(CTLineCreateWithAttributedString(text), context)
            }
            context.restoreGState()
        }
        return context.makeImage()!
    }
}
