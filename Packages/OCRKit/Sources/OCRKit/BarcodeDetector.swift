// Packages/OCRKit/Sources/OCRKit/BarcodeDetector.swift
import CoreGraphics
import Foundation
import Vision

/// A QR code or barcode decoded 100% locally on-device via Apple Vision.
public struct DetectedBarcode: Identifiable, Equatable, Sendable {
    public let id: String
    public let payload: String
    public let symbology: String
    public let url: URL?

    public var isURL: Bool { url != nil }

    public init(payload: String, symbology: String) {
        self.payload = payload
        self.symbology = symbology
        self.id = "\(symbology):\(payload)"
        self.url = BarcodeDetector.parseURL(from: payload)
    }
}

public enum BarcodeDetector {
    /// Extracts a valid http/https URL if `payload` represents a web link.
    public static func parseURL(from payload: String) -> URL? {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host?.isEmpty == false else {
            return nil
        }
        return url
    }

    /// Detects QR codes and standard barcodes locally in `image`.
    public static func detect(in image: CGImage) async -> [DetectedBarcode] {
        await Task.detached(priority: .utility) {
            guard image.width > 8, image.height > 8 else { return [] }
            let request = VNDetectBarcodesRequest()
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do {
                try handler.perform([request])
            } catch {
                return []
            }
            guard let observations = request.results, !observations.isEmpty else {
                return []
            }
            var seen = Set<String>()
            var results: [DetectedBarcode] = []
            for obs in observations {
                guard let payload = obs.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !payload.isEmpty else { continue }
                if seen.insert(payload).inserted {
                    results.append(DetectedBarcode(
                        payload: payload,
                        symbology: obs.symbology.rawValue
                    ))
                }
            }
            return results
        }.value
    }
}
