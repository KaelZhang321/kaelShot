// Packages/OCRKit/Sources/OCRKit/OCRTextFormatter.swift
import Foundation

/// Text formatting and language-priority helpers for OCR results.
public enum OCRTextFormatter {
    private static let fullWidthToHalfWidthMap: [Character: String] = [
        "，": ",",
        "。": ".",
        "；": ";",
        "：": ":",
        "！": "!",
        "？": "?",
        "（": "(",
        "）": ")",
        "【": "[",
        "】": "]",
        "｛": "{",
        "｝": "}",
        "“": "\"",
        "”": "\"",
        "‘": "'",
        "’": "'",
        "《": "<",
        "》": ">",
        "、": ",",
        "～": "~",
        "—": "-",
        "…": "...",
        "　": " ",
    ]

    /// Converts common full-width Chinese/CJK punctuation marks into their
    /// half-width ASCII equivalents (useful for code, terminal output, and logs).
    public static func convertChineseSymbolsToEnglish(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var result = String()
        result.reserveCapacity(text.count)
        for ch in text {
            if let mapped = fullWidthToHalfWidthMap[ch] {
                result.append(mapped)
            } else {
                result.append(ch)
            }
        }
        return result
    }

    /// Returns true if the string contains at least one CJK Unified Ideograph.
    public static func containsChinese(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF:
                return true
            default:
                return false
            }
        }
    }

    /// Removes horizontal spaces and tabs while preserving line breaks.
    /// Useful for cleaning up spurious inter-character spaces in CJK OCR output.
    public static func removeSpaces(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var result = String()
        result.reserveCapacity(text.count)
        for ch in text {
            if ch == " " || ch == "\t" || ch == "\u{00A0}" || ch == "\u{3000}" {
                continue
            }
            result.append(ch)
        }
        return result
    }

    /// Joins recognized text regions with optional line-break preservation,
    /// full-width punctuation normalization, and space removal.
    public static func join(
        _ regions: [TextRegion],
        keepLineBreaks: Bool,
        convertChineseSymbols: Bool = false,
        removeSpaces: Bool = false
    ) -> String {
        let separator = keepLineBreaks ? "\n" : (removeSpaces ? "" : " ")
        var joined = regions.map(\.text).joined(separator: separator)
        if convertChineseSymbols {
            joined = convertChineseSymbolsToEnglish(joined)
        }
        if removeSpaces {
            joined = Self.removeSpaces(joined)
        }
        return joined
    }

    /// Builds Vision's `recognitionLanguages` priority list from an optional user-selected
    /// primary language code. Returns `nil` when automatic language detection should be used.
    ///
    /// When a non-English primary language (such as `zh-Hans`, `zh-Hant`, `ja-JP`, `ko-KR`)
    /// is selected, `"en-US"` is appended as a secondary language so mixed CJK + English
    /// UI labels, identifiers, and URLs remain legible.
    public static func recognitionLanguages(primaryLanguage: String?) -> [String]? {
        guard let raw = primaryLanguage?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              raw.lowercased() != "auto" else {
            return nil
        }

        let languageCode = Locale.Language(identifier: raw).languageCode?.identifier.lowercased()
        if languageCode == "en" {
            return [raw]
        }
        return [raw, "en-US"]
    }
}
