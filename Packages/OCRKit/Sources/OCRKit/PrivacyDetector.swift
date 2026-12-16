// Packages/OCRKit/Sources/OCRKit/PrivacyDetector.swift
import CoreGraphics
import CoreImage
import Foundation
import Vision

/// Category of sensitive entity detected locally on-device.
public enum PrivacyFindingKind: String, CaseIterable, Codable, Sendable {
    case phoneNumber
    case email
    case idNumber
    case bankCard
    case ipAddress
    case secretToken
    case face
    case customKeyword

    /// Categories selectable as individual detection toggles in Settings.
    public static let configurableKinds: [PrivacyFindingKind] = [
        .phoneNumber, .email, .idNumber, .bankCard, .ipAddress, .secretToken, .face,
    ]

    public var localizedLabel: String {
        switch self {
        case .phoneNumber: String(localized: "Phone")
        case .email: String(localized: "Email")
        case .idNumber: String(localized: "ID")
        case .bankCard: String(localized: "Card")
        case .ipAddress: String(localized: "IP")
        case .secretToken: String(localized: "Secret")
        case .face: String(localized: "Face")
        case .customKeyword: String(localized: "Keyword")
        }
    }
}

/// User-configurable rules controlling which entity types and custom keywords
/// `PrivacyDetector` redacts locally.
public struct PrivacyDetectionOptions: Equatable, Sendable {
    public var enabledKinds: Set<PrivacyFindingKind>
    public var customKeywords: [String]

    public init(
        enabledKinds: Set<PrivacyFindingKind> = Set(PrivacyFindingKind.allCases),
        customKeywords: [String] = []
    ) {
        self.enabledKinds = enabledKinds
        self.customKeywords = customKeywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public static let all = PrivacyDetectionOptions()

    public static func from(
        disabledKindRawValues: Set<String>,
        customKeywords: [String]
    ) -> PrivacyDetectionOptions {
        let disabled = Set(disabledKindRawValues.compactMap(PrivacyFindingKind.init(rawValue:)))
        let enabled = Set(PrivacyFindingKind.allCases).subtracting(disabled)
        return PrivacyDetectionOptions(enabledKinds: enabled, customKeywords: customKeywords)
    }
}

/// A detected sensitive region in top-left image pixel coordinates (matching `AnnotationKit`).
public struct PrivacyFinding: Equatable, Sendable {
    public let kind: PrivacyFindingKind
    public let boundingBox: CGRect
    public let confidence: Float

    public init(kind: PrivacyFindingKind, boundingBox: CGRect, confidence: Float = 1.0) {
        self.kind = kind
        self.boundingBox = boundingBox
        self.confidence = confidence
    }
}

/// 100% on-device privacy detector using Apple Vision (character-level text bounds + face detection)
/// and pattern matching for phones, emails, IDs, bank cards, IPv4/IPv6, developer secrets, and custom keywords.
public enum PrivacyDetector {
    private static let sharedCIContext = CIContext(options: [.cacheIntermediates: false])

    private struct PatternRule {
        let kind: PrivacyFindingKind
        let regex: NSRegularExpression
    }

    private static let textRules: [PatternRule] = {
        let specs: [(PrivacyFindingKind, String)] = [
            // Developer secrets & tokens (check first so long tokens aren't split)
            (.secretToken, #"(?:sk-[A-Za-z0-9_\-]{16,}|gh[pousr]_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|eyJ[A-Za-z0-9_\-]{10,}\.eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,})"#),
            (.secretToken, #"(?i)(?:api[_\-]?key|secret|token|password|passwd)\s*[:=]\s*['\"]?[A-Za-z0-9_\-\./+=]{8,}['\"]?"#),
            // Email addresses
            (.email, #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#),
            // Chinese mainland 18-digit Resident ID
            (.idNumber, #"(?<!\d)[1-9]\d{5}(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[\dXx](?!\d)"#),
            // Mobile & landline phones (CN 11-digit & international)
            (.phoneNumber, #"(?<!\d)(?:\+?86[\s\-]?)?1[3-9]\d[\s\-]?\d{4}[\s\-]?\d{4}(?!\d)"#),
            (.phoneNumber, #"(?<!\d)\+\d{1,3}[\s\-]?\(?\d{2,4}\)?[\s\-]?\d{3,4}[\s\-]?\d{3,4}(?!\d)"#),
            // Bank / credit card numbers (16-19 digits, optional space/dash grouping)
            (.bankCard, #"(?<!\d)(?:\d{4}[\s\-]){3}\d{3,4}(?:[\s\-]?\d{1,3})?(?!\d)"#),
            // IPv6 addresses (full & compressed forms like 2001:db8::1 or fe80::1ff:fe23:4567:890a)
            (.ipAddress, #"(?<![A-Fa-f0-9:])(?:[A-Fa-f0-9]{1,4}:){7}[A-Fa-f0-9]{1,4}(?![A-Fa-f0-9:])|(?<![A-Fa-f0-9:])(?:[A-Fa-f0-9]{1,4}:){1,7}:(?![A-Fa-f0-9:])|(?<![A-Fa-f0-9:])::(?:[A-Fa-f0-9]{1,4}:){0,6}[A-Fa-f0-9]{1,4}(?![A-Fa-f0-9:])|(?<![A-Fa-f0-9:])(?:[A-Fa-f0-9]{1,4}:){1,6}:[A-Fa-f0-9]{1,4}(?![A-Fa-f0-9:])|(?<![A-Fa-f0-9:])(?:[A-Fa-f0-9]{1,4}:){1,5}(?::[A-Fa-f0-9]{1,4}){1,2}(?![A-Fa-f0-9:])|(?<![A-Fa-f0-9:])(?:[A-Fa-f0-9]{1,4}:){1,4}(?::[A-Fa-f0-9]{1,4}){1,3}(?![A-Fa-f0-9:])"#),
            // IPv4 addresses
            (.ipAddress, #"\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)\b"#),
        ]
        return specs.compactMap { kind, pattern in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
            return PatternRule(kind: kind, regex: regex)
        }
    }()

    /// Pure text matcher exposed for unit testing and reuse.
    public static func matchSensitiveRanges(
        in text: String,
        options: PrivacyDetectionOptions = .all
    ) -> [(PrivacyFindingKind, Range<String.Index>)] {
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var results: [(PrivacyFindingKind, Range<String.Index>)] = []

        for rule in textRules where options.enabledKinds.contains(rule.kind) {
            for match in rule.regex.matches(in: text, options: [], range: nsRange) {
                guard let swiftRange = Range(match.range, in: text) else { continue }
                let overlapped = results.contains { existing in
                    existing.1.overlaps(swiftRange)
                }
                if !overlapped {
                    results.append((rule.kind, swiftRange))
                }
            }
        }

        // User-defined custom sensitive keywords (case-insensitive substring matching)
        if !options.customKeywords.isEmpty {
            for keyword in options.customKeywords {
                var searchStart = text.startIndex
                while searchStart < text.endIndex,
                      let range = text.range(
                        of: keyword,
                        options: [.caseInsensitive, .diacriticInsensitive],
                        range: searchStart..<text.endIndex
                      ) {
                    let overlapped = results.contains { $0.1.overlaps(range) }
                    if !overlapped {
                        results.append((.customKeyword, range))
                    }
                    searchStart = range.upperBound
                }
            }
        }
        return results
    }

    /// Detects sensitive text entities and faces/avatars locally in `image`.
    /// Returned bounding boxes are in top-left image pixel coordinates.
    public static func detect(
        in image: CGImage,
        languages: [String]? = nil,
        includeFaces: Bool = true,
        options: PrivacyDetectionOptions = .all
    ) async -> [PrivacyFinding] {
        await Task.detached(priority: .userInitiated) {
            let imageWidth = CGFloat(image.width)
            let imageHeight = CGFloat(image.height)
            guard imageWidth > 1, imageHeight > 1 else { return [] }

            var findings: [PrivacyFinding] = []
            let handler = VNImageRequestHandler(cgImage: image, options: [:])

            let textRequest = VNRecognizeTextRequest()
            textRequest.recognitionLevel = .accurate
            textRequest.usesLanguageCorrection = false
            if let languages, !languages.isEmpty {
                textRequest.recognitionLanguages = languages
            } else {
                textRequest.automaticallyDetectsLanguage = true
            }

            var requests: [VNRequest] = [textRequest]
            let shouldDetectFaces = includeFaces && options.enabledKinds.contains(.face)
            let faceRequest: VNDetectFaceRectanglesRequest? = shouldDetectFaces ? VNDetectFaceRectanglesRequest() : nil
            if let faceRequest {
                requests.append(faceRequest)
            }

            try? handler.perform(requests)

            // 1. Character-accurate sensitive text regions
            if let textObservations = textRequest.results {
                for observation in textObservations {
                    guard let candidate = observation.topCandidates(1).first else { continue }
                    let matches = matchSensitiveRanges(in: candidate.string, options: options)
                    for (kind, range) in matches {
                        let normalizedRect: CGRect
                        if let box = try? candidate.boundingBox(for: range) {
                            normalizedRect = box.boundingBox
                        } else {
                            normalizedRect = observation.boundingBox
                        }
                        let pixelRect = topLeftPixelRect(
                            fromVisionNormalized: normalizedRect,
                            imageWidth: imageWidth,
                            imageHeight: imageHeight,
                            padX: 6,
                            padY: 4
                        )
                        if pixelRect.width >= 4, pixelRect.height >= 4 {
                            findings.append(PrivacyFinding(
                                kind: kind,
                                boundingBox: pixelRect,
                                confidence: observation.confidence
                            ))
                        }
                    }
                }
            }

            // 2. Faces / chat avatars
            if let faceObservations = faceRequest?.results {
                for face in faceObservations where face.confidence >= 0.5 {
                    let raw = topLeftPixelRect(
                        fromVisionNormalized: face.boundingBox,
                        imageWidth: imageWidth,
                        imageHeight: imageHeight,
                        padX: 0,
                        padY: 0
                    )
                    let padX = raw.width * 0.14
                    let padY = raw.height * 0.16
                    let padded = raw.insetBy(dx: -padX, dy: -padY)
                        .intersection(CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
                    if padded.width >= 8, padded.height >= 8 {
                        findings.append(PrivacyFinding(
                            kind: .face,
                            boundingBox: padded,
                            confidence: face.confidence
                        ))
                    }
                }
            }

            return deduplicate(findings)
        }.value
    }

    /// Formats a compact localized summary string such as `"Phone ×1, Email ×2"`.
    public static func summaryText(for findings: [PrivacyFinding]) -> String {
        var counts: [PrivacyFindingKind: Int] = [:]
        for finding in findings {
            counts[finding.kind, default: 0] += 1
        }
        return PrivacyFindingKind.allCases.compactMap { kind -> String? in
            guard let count = counts[kind], count > 0 else { return nil }
            return "\(kind.localizedLabel) ×\(count)"
        }.joined(separator: " · ")
    }

    /// Renders a non-interactive pixelated copy of `image` covering `findings`
    /// (used for privacy pre-redaction before cloud AI calls or automated workflows).
    public static func renderRedactedImage(
        _ image: CGImage,
        findings: [PrivacyFinding],
        blockSize: CGFloat = 14
    ) -> CGImage {
        guard !findings.isEmpty else { return image }
        let width = image.width
        let height = image.height
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }

        // Draw original image in CGContext bottom-left coordinates
        let fullRect = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.draw(image, in: fullRect)

        let ciImage = CIImage(cgImage: image)
        let filter = CIFilter(name: "CIPixellate")
        filter?.setValue(ciImage, forKey: kCIInputImageKey)
        filter?.setValue(max(8, blockSize), forKey: kCIInputScaleKey)
        let pixelated = filter?.outputImage?.cropped(to: ciImage.extent)
        let pixelatedCG = pixelated.flatMap { sharedCIContext.createCGImage($0, from: ciImage.extent) }

        for finding in findings {
            let topLeft = finding.boundingBox
            // Convert top-left rect to CGContext bottom-left coordinates
            let cgRect = CGRect(
                x: topLeft.origin.x,
                y: CGFloat(height) - topLeft.maxY,
                width: topLeft.width,
                height: topLeft.height
            ).intersection(fullRect)
            guard !cgRect.isEmpty else { continue }

            ctx.saveGState()
            let clipPath = CGPath(roundedRect: cgRect, cornerWidth: 4, cornerHeight: 4, transform: nil)
            ctx.addPath(clipPath)
            ctx.clip()
            if let pixelatedCG {
                ctx.draw(pixelatedCG, in: fullRect)
            } else {
                ctx.setFillColor(CGColor(gray: 0.12, alpha: 1.0))
                ctx.fill(cgRect)
            }
            ctx.restoreGState()
        }

        return ctx.makeImage() ?? image
    }

    private static func topLeftPixelRect(
        fromVisionNormalized rect: CGRect,
        imageWidth: CGFloat,
        imageHeight: CGFloat,
        padX: CGFloat,
        padY: CGFloat
    ) -> CGRect {
        let x = rect.origin.x * imageWidth
        let y = (1.0 - rect.origin.y - rect.size.height) * imageHeight
        let w = rect.size.width * imageWidth
        let h = rect.size.height * imageHeight
        return CGRect(x: x - padX, y: y - padY, width: w + padX * 2, height: h + padY * 2)
            .intersection(CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
    }

    private static func deduplicate(_ findings: [PrivacyFinding]) -> [PrivacyFinding] {
        var kept: [PrivacyFinding] = []
        for finding in findings {
            let duplicate = kept.contains { existing in
                let inter = existing.boundingBox.intersection(finding.boundingBox)
                guard !inter.isNull else { return false }
                let interArea = inter.width * inter.height
                let minArea = min(
                    existing.boundingBox.width * existing.boundingBox.height,
                    finding.boundingBox.width * finding.boundingBox.height
                )
                return minArea > 0 && (interArea / minArea) > 0.72
            }
            if !duplicate {
                kept.append(finding)
            }
        }
        return kept
    }
}
