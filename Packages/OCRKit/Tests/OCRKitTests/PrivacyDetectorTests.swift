// Packages/OCRKit/Tests/OCRKitTests/PrivacyDetectorTests.swift
import Testing
@testable import OCRKit

@Suite("PrivacyDetector")
struct PrivacyDetectorTests {
    @Test("Detects email, phone, IP, and developer secrets")
    func detectsSensitiveEntities() {
        let sample = "Contact alice@example.com or +86 138 1234 5678, server 192.168.1.42, token sk-proj1234567890abcdef"
        let matches = PrivacyDetector.matchSensitiveRanges(in: sample)
        let kinds = Set(matches.map(\.0))
        #expect(kinds.contains(.email))
        #expect(kinds.contains(.phoneNumber))
        #expect(kinds.contains(.ipAddress))
        #expect(kinds.contains(.secretToken))
    }

    @Test("Detects Chinese Resident ID and bank card")
    func detectsIDAndBankCard() {
        let sample = "ID: 11010519900307123X Card: 6222 0210 0112 3456"
        let matches = PrivacyDetector.matchSensitiveRanges(in: sample)
        let kinds = Set(matches.map(\.0))
        #expect(kinds.contains(.idNumber))
        #expect(kinds.contains(.bankCard))
    }

    @Test("Does not flag benign text")
    func ignoresBenignText() {
        let sample = "Hello Kael Shot 2026 version 1.0.0"
        let matches = PrivacyDetector.matchSensitiveRanges(in: sample)
        #expect(matches.isEmpty)
    }

    @Test("Detects IPv6 addresses, custom keywords, and respects disabled categories")
    func detectsIPv6CustomKeywordsAndRespectsOptions() {
        let sample = "Host 2001:db8::8a2e:370:7334 internal AcmeSecretProject mail bob@test.io"
        let options = PrivacyDetectionOptions.from(
            disabledKindRawValues: [PrivacyFindingKind.email.rawValue],
            customKeywords: ["AcmeSecretProject"]
        )
        let matches = PrivacyDetector.matchSensitiveRanges(in: sample, options: options)
        let kinds = Set(matches.map(\.0))
        #expect(kinds.contains(.ipAddress))
        #expect(kinds.contains(.customKeyword))
        #expect(!kinds.contains(.email))
    }

    @Test("BarcodeDetector parses valid web URLs and rejects plain text")
    func barcodeURLParsing() {
        #expect(BarcodeDetector.parseURL(from: "https://example.com/path?q=1")?.host == "example.com")
        #expect(BarcodeDetector.parseURL(from: "http://localhost:8080")?.host == "localhost")
        #expect(BarcodeDetector.parseURL(from: "WIFI:S:MyNet;T:WPA;P:pass;;") == nil)
        #expect(BarcodeDetector.parseURL(from: "just plain text") == nil)
    }
}
