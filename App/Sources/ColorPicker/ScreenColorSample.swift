// App/Sources/ColorPicker/ScreenColorSample.swift
import AppKit
import CoreGraphics
import Foundation

/// Output formats supported by kaelShot's Screen Color Picker.
enum ScreenColorFormat: String, CaseIterable, Sendable {
    case hex
    case rgb
    case hsl
    case swiftUI

    var badgeTitle: String {
        switch self {
        case .hex: "HEX"
        case .rgb: "RGB"
        case .hsl: "HSL"
        case .swiftUI: "SwiftUI"
        }
    }

    var next: ScreenColorFormat {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self) else { return .hex }
        return all[(index + 1) % all.count]
    }
}

/// An sRGB pixel sample with formatting helpers for HEX, RGB, HSL, and SwiftUI literals.
struct ScreenColorSample: Equatable, Sendable {
    let red: UInt8
    let green: UInt8
    let blue: UInt8
    let pixelX: Int
    let pixelY: Int

    var hexString: String {
        String(format: "#%02X%02X%02X", red, green, blue)
    }

    var rgbString: String {
        "rgb(\(red), \(green), \(blue))"
    }

    var hslString: String {
        let r = Double(red) / 255.0
        let g = Double(green) / 255.0
        let b = Double(blue) / 255.0
        let maxVal = max(r, max(g, b))
        let minVal = min(r, min(g, b))
        let delta = maxVal - minVal
        let lightness = (maxVal + minVal) / 2.0

        let saturation: Double
        if delta == 0 {
            saturation = 0
        } else {
            saturation = delta / (1.0 - abs(2.0 * lightness - 1.0))
        }

        var hueDegrees: Double = 0
        if delta > 0 {
            if maxVal == r {
                hueDegrees = 60.0 * (((g - b) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxVal == g {
                hueDegrees = 60.0 * (((b - r) / delta) + 2.0)
            } else {
                hueDegrees = 60.0 * (((r - g) / delta) + 4.0)
            }
            if hueDegrees < 0 {
                hueDegrees += 360.0
            }
        }

        let h = Int(hueDegrees.rounded()) % 360
        let s = Int((saturation * 100.0).rounded())
        let l = Int((lightness * 100.0).rounded())
        return "hsl(\(h)°, \(s)%, \(l)%)"
    }

    var swiftUIString: String {
        let r = Double(red) / 255.0
        let g = Double(green) / 255.0
        let b = Double(blue) / 255.0
        return String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", r, g, b)
    }

    func formatted(as format: ScreenColorFormat) -> String {
        switch format {
        case .hex: hexString
        case .rgb: rgbString
        case .hsl: hslString
        case .swiftUI: swiftUIString
        }
    }

    var nsColor: NSColor {
        NSColor(
            srgbRed: CGFloat(red) / 255.0,
            green: CGFloat(green) / 255.0,
            blue: CGFloat(blue) / 255.0,
            alpha: 1.0
        )
    }

    /// Relative luminance for picking a readable crosshair color over light or dark pixels.
    var isLight: Bool {
        let luminance = 0.2126 * Double(red) + 0.7152 * Double(green) + 0.0722 * Double(blue)
        return luminance > 150
    }
}

/// Fast, immutable sRGB RGBA pixel buffer backed by a captured `CGImage`.
final class ScreenPixelSampler {
    let image: CGImage
    let width: Int
    let height: Int
    private let bytesPerRow: Int
    private let pixels: [UInt8]

    init?(image: CGImage) {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: height * bytesPerRow)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: &buffer,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ) else {
            return nil
        }

        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        self.image = image
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.pixels = buffer
    }

    /// Samples a pixel using top-left image coordinates `(pixelX, pixelY)`.
    func sample(pixelX: Int, pixelY: Int) -> ScreenColorSample {
        let clampedX = min(max(pixelX, 0), width - 1)
        let clampedY = min(max(pixelY, 0), height - 1)
        let offset = clampedY * bytesPerRow + clampedX * 4
        return ScreenColorSample(
            red: pixels[offset],
            green: pixels[offset + 1],
            blue: pixels[offset + 2],
            pixelX: clampedX,
            pixelY: clampedY
        )
    }

    /// Extracts a square `(2 * radius + 1)` pixel grid centered at `(pixelX, pixelY)` in top-left image coordinates.
    func patch(centeredAtPixelX centerX: Int, pixelY centerY: Int, radius: Int = 5) -> CGImage? {
        let gridSize = radius * 2 + 1
        let patchBytesPerRow = gridSize * 4
        var patchPixels = [UInt8](repeating: 0, count: gridSize * patchBytesPerRow)

        for dy in -radius...radius {
            let srcY = centerY + dy
            let dstY = dy + radius
            for dx in -radius...radius {
                let srcX = centerX + dx
                let dstX = dx + radius
                let dstOffset = dstY * patchBytesPerRow + dstX * 4
                if srcX >= 0, srcX < width, srcY >= 0, srcY < height {
                    let srcOffset = srcY * bytesPerRow + srcX * 4
                    patchPixels[dstOffset] = pixels[srcOffset]
                    patchPixels[dstOffset + 1] = pixels[srcOffset + 1]
                    patchPixels[dstOffset + 2] = pixels[srcOffset + 2]
                    patchPixels[dstOffset + 3] = 255
                } else {
                    patchPixels[dstOffset] = 24
                    patchPixels[dstOffset + 1] = 24
                    patchPixels[dstOffset + 2] = 28
                    patchPixels[dstOffset + 3] = 255
                }
            }
        }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(patchPixels) as CFData) else {
            return nil
        }

        return CGImage(
            width: gridSize,
            height: gridSize,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: patchBytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}
