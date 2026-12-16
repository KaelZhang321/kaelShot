import Foundation

/// Configurable actions shown on the All-in-One capture toolbar.
/// Users can choose which frequently used actions appear directly on the bar
/// and customize their order in Settings → Screenshots.
public enum CaptureToolbarAction: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case copy
    case save
    case pin
    case ocr
    case translate
    case qrCode
    case aiAssistant
    case colorPicker
    case scrolling
    case recording
    case timer
    case area
    case fullscreen
    case window

    public var id: String { rawValue }

    /// Default ordering of capture toolbar actions.
    public static let defaultOrder: [CaptureToolbarAction] = [
        .copy,
        .save,
        .pin,
        .ocr,
        .translate,
        .qrCode,
        .aiAssistant,
        .colorPicker,
        .scrolling,
        .recording,
        .timer,
        .area,
        .fullscreen,
        .window,
    ]

    /// Actions tucked into the overflow (`···`) menu by default so the primary
    /// bottom toolbar stays compact and focused on the most frequent actions.
    public static let defaultHidden: Set<CaptureToolbarAction> = [
        .timer,
        .area,
        .fullscreen,
        .window,
    ]

    /// English localization key matching `Localizable.xcstrings`.
    public var localizationKey: String {
        switch self {
        case .copy: "Copy"
        case .save: "Save"
        case .pin: "Pin"
        case .ocr: "Extract Text"
        case .translate: "Translate"
        case .qrCode: "Scan QR Code"
        case .aiAssistant: "AI Assistant"
        case .colorPicker: "Color Picker"
        case .scrolling: "Scrolling Capture"
        case .recording: "Recording"
        case .timer: "Self-Timer"
        case .area: "Area"
        case .fullscreen: "Fullscreen"
        case .window: "Window"
        }
    }

    public var systemImage: String {
        switch self {
        case .copy: "doc.on.doc"
        case .save: "square.and.arrow.down"
        case .pin: "pin"
        case .ocr: "text.viewfinder"
        case .translate: "translate"
        case .qrCode: "qrcode.viewfinder"
        case .aiAssistant: "sparkles"
        case .colorPicker: "eyedropper.halffull"
        case .scrolling: "arrow.down.to.line.compact"
        case .recording: "video"
        case .timer: "timer"
        case .area: "viewfinder"
        case .fullscreen: "display"
        case .window: "macwindow"
        }
    }

    /// Optional text glyph used instead of an SF Symbol on the compact capture bar.
    /// Returns `nil` so OCR renders its dedicated `text.viewfinder` symbol instead of
    /// colliding with the `"Aa"` Text Annotation tool on the right rail.
    public var compactTextGlyph: String? {
        nil
    }

    /// Normalizes a persisted order array so every `CaptureToolbarAction` appears
    /// exactly once (preserving custom ordering and appending any newly added cases).
    public static func normalizedOrder(_ rawOrder: [CaptureToolbarAction]) -> [CaptureToolbarAction] {
        var seen = Set<CaptureToolbarAction>()
        var result: [CaptureToolbarAction] = []
        result.reserveCapacity(defaultOrder.count)

        for action in rawOrder where seen.insert(action).inserted {
            result.append(action)
        }
        for action in defaultOrder where seen.insert(action).inserted {
            result.append(action)
        }
        return result
    }
}
