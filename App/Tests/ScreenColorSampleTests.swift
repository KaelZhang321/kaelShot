// App/Tests/ScreenColorSampleTests.swift
import CoreGraphics
import XCTest
@testable import kaelShot

final class ScreenColorSampleTests: XCTestCase {
    func testColorFormatsMatchExpectedOutputs() {
        let sample = ScreenColorSample(red: 43, green: 127, blue: 255, pixelX: 120, pixelY: 84)
        XCTAssertEqual(sample.hexString, "#2B7FFF")
        XCTAssertEqual(sample.rgbString, "rgb(43, 127, 255)")
        XCTAssertEqual(sample.hslString, "hsl(216°, 100%, 58%)")
        XCTAssertEqual(sample.swiftUIString, "Color(red: 0.169, green: 0.498, blue: 1.000)")
        XCTAssertEqual(sample.formatted(as: .hex), "#2B7FFF")
        XCTAssertEqual(sample.formatted(as: .rgb), "rgb(43, 127, 255)")
    }

    func testFormatCycleWrapsAround() {
        XCTAssertEqual(ScreenColorFormat.hex.next, .rgb)
        XCTAssertEqual(ScreenColorFormat.rgb.next, .hsl)
        XCTAssertEqual(ScreenColorFormat.hsl.next, .swiftUI)
        XCTAssertEqual(ScreenColorFormat.swiftUI.next, .hex)
    }

    func testPixelSamplerReadsExactCoordinatesAndExtractsPatch() throws {
        let width = 16
        let height = 16
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Fill top-left pixel (x=3, y=2 in top-left coords -> y = height - 1 - 2 = 13 in CGContext bottom-left coords)
        ctx.setFillColor(red: 1.0, green: 0.5, blue: 0.0, alpha: 1.0)
        ctx.fill(CGRect(x: 3, y: height - 1 - 2, width: 1, height: 1))

        let cgImage = try XCTUnwrap(ctx.makeImage())
        let sampler = try XCTUnwrap(ScreenPixelSampler(image: cgImage))

        let sample = sampler.sample(pixelX: 3, pixelY: 2)
        XCTAssertEqual(sample.red, 255)
        XCTAssertEqual(sample.green, 128)
        XCTAssertEqual(sample.blue, 0)
        XCTAssertEqual(sample.hexString, "#FF8000")

        let patch = try XCTUnwrap(sampler.patch(centeredAtPixelX: 3, pixelY: 2, radius: 5))
        XCTAssertEqual(patch.width, 11)
        XCTAssertEqual(patch.height, 11)
    }
}
