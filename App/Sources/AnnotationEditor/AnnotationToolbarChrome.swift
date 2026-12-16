import SwiftUI
import AnnotationKit

enum AnnotationToolbarChrome {
    static let toolbarCornerRadius: CGFloat = 14

    static func buttonBackground(
        isActive: Bool = false,
        isPrimary: Bool = false,
        isHovered: Bool = false,
        isEnabled: Bool = true
    ) -> Color {
        if !isEnabled { return Color.clear }
        if isPrimary { return isHovered ? Color.accentColor : Color.accentColor.opacity(0.88) }
        if isActive { return isHovered ? Color.accentColor.opacity(0.92) : Color.accentColor.opacity(0.78) }
        return isHovered ? Color.white.opacity(0.13) : Color.clear
    }

    static func sizeRange(for tool: AnnotationTool, isFontSizeMode: Bool) -> ClosedRange<CGFloat> {
        if isFontSizeMode { return 12...120 }
        switch tool {
        case .pixelate: return 4...48
        case .counter: return 12...40
        case .highlighter: return 10...100
        default: return 1...40
        }
    }

    static func sizeStep(for tool: AnnotationTool, isFontSizeMode: Bool) -> CGFloat {
        if isFontSizeMode { return 1 }
        switch tool {
        case .pixelate, .highlighter: return 2
        default: return 1
        }
    }

    static func sizeHelp(for tool: AnnotationTool, isFontSizeMode: Bool, value: CGFloat) -> String {
        let title: String
        if isFontSizeMode {
            title = String(localized: "Font Size")
        } else {
            switch tool {
            case .pixelate: title = String(localized: "Block Size")
            case .counter: title = String(localized: "Counter Size")
            case .highlighter: title = String(localized: "Highlighter Width")
            default: title = String(localized: "Line Width")
            }
        }
        return "\(title): \(Int(value))"
    }

    static func showsFillToggle(for tool: AnnotationTool, isFontSizeMode: Bool) -> Bool {
        switch tool {
        case .counter, .arrow, .line, .highlighter, .pixelate:
            return false
        default:
            return !isFontSizeMode
        }
    }
}

extension AnnotationTool {
    var toolbarIconName: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .text: return "textformat"
        case .freehand: return "pencil.tip"
        case .pixelate: return "checkerboard.rectangle"
        case .counter: return "number.circle.fill"
        case .highlighter: return "highlighter"
        case .spotlight: return "flashlight.on.fill"
        }
    }

    var toolbarHoverLabel: String {
        switch self {
        case .select: return String(localized: "Select")
        case .arrow: return String(localized: "Arrow")
        case .line: return String(localized: "Line")
        case .rectangle: return String(localized: "Rect")
        case .ellipse: return String(localized: "Oval")
        case .text: return String(localized: "Text")
        case .freehand: return String(localized: "Draw")
        case .pixelate: return String(localized: "Pixel")
        case .counter: return String(localized: "Count")
        case .highlighter: return String(localized: "Mark")
        case .spotlight: return String(localized: "Spotlight")
        }
    }
}

extension View {
    func annotationToolbarSurface() -> some View {
        self
            .liquidGlassToolbar(cornerRadius: AnnotationToolbarChrome.toolbarCornerRadius)
            .environment(\.colorScheme, .dark)
    }
}

struct AnnotationToolbarDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: 1, height: 22)
    }
}

/// "Aa" stands in for the text tool: the `textformat` symbol is localized per language.
struct AnnotationToolGlyph: View {
    let tool: AnnotationTool

    var body: some View {
        if tool == .text {
            Text(verbatim: "Aa")
                .font(.system(size: 13, weight: .semibold))
        } else {
            Image(systemName: tool.toolbarIconName)
                .font(.system(size: 14, weight: .medium))
        }
    }
}

struct AnnotationToolbarToolButton: View {
    let tool: AnnotationTool
    let isActive: Bool
    var tooltipPlacement: FloatingTooltipPlacement = .below
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button {
            FloatingTooltipController.shared.hide()
            action()
        } label: {
            AnnotationToolGlyph(tool: tool)
                .foregroundStyle(isActive ? Color.white : Color.white.opacity(isHovered ? 0.96 : 0.80))
                .frame(width: 32, height: 32)
                .background(
                    shape.fill(
                        AnnotationToolbarChrome.buttonBackground(
                            isActive: isActive,
                            isHovered: isHovered
                        )
                    )
                )
                .overlay(
                    shape.stroke(
                        isActive ? Color.white.opacity(0.24) : Color.clear,
                        lineWidth: 0.5
                    )
                )
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .floatingTooltip(tool.localizedShortcutHelpTitle, placement: tooltipPlacement)
    }
}

struct AnnotationToolbarIconFace: View {
    let systemName: String
    var isActive = false
    var isPrimary = false
    var isHovered = false
    var isEnabled = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Image(systemName: systemName)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(
                (isActive || isPrimary)
                    ? Color.white
                    : Color.white.opacity(isHovered ? 0.96 : 0.80)
            )
            .frame(width: 32, height: 30)
            .background(
                shape.fill(
                    AnnotationToolbarChrome.buttonBackground(
                        isActive: isActive,
                        isPrimary: isPrimary,
                        isHovered: isHovered,
                        isEnabled: isEnabled
                    )
                )
            )
            .overlay(
                shape.stroke(
                    (isActive || isPrimary) ? Color.white.opacity(0.22) : Color.clear,
                    lineWidth: 0.5
                )
            )
            .opacity(isEnabled ? 1 : 0.35)
    }
}

struct AnnotationToolbarIconButton: View {
    let systemName: String
    let help: LocalizedStringKey
    var isActive = false
    var isPrimary = false
    var isEnabled = true
    var tooltipPlacement: FloatingTooltipPlacement = .below
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button {
            FloatingTooltipController.shared.hide()
            action()
        } label: {
            AnnotationToolbarIconFace(
                systemName: systemName,
                isActive: isActive,
                isPrimary: isPrimary,
                isHovered: isHovered,
                isEnabled: isEnabled
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .floatingTooltip(help, placement: tooltipPlacement)
    }
}

struct AnnotationToolbarSegmentedControl<Option: Hashable, Label: View>: View {
    let options: [Option]
    @Binding var selection: Option
    let itemWidth: CGFloat
    let help: LocalizedStringKey
    let itemHelp: (Option) -> Text
    @ViewBuilder let label: (Option) -> Label

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isSelected = selection == option
                let itemShape = RoundedRectangle(cornerRadius: 6, style: .continuous)
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        selection = option
                    }
                } label: {
                    label(option)
                        .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.72))
                        .frame(width: itemWidth, height: 26)
                        .background(
                            itemShape.fill(isSelected ? Color.white.opacity(0.18) : Color.clear)
                        )
                        .overlay(
                            itemShape.stroke(isSelected ? Color.white.opacity(0.18) : Color.clear, lineWidth: 0.5)
                        )
                        .contentShape(itemShape)
                }
                .buttonStyle(.plain)
                .help(itemHelp(option))
            }
        }
        .padding(2)
        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 0.5)
        )
        .help(help)
    }
}

struct AnnotationToolbarRedactionModeControl: View {
    @Binding var selection: RedactionMode

    var body: some View {
        AnnotationToolbarSegmentedControl(
            options: RedactionMode.allCases,
            selection: $selection,
            itemWidth: 48,
            help: "Redaction Mode",
            itemHelp: { Text($0.label) }
        ) { mode in
            Text(mode.label)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }
}

struct AnnotationToolbarRedactionShapeControl: View {
    @Binding var selection: RedactionShape

    var body: some View {
        AnnotationToolbarSegmentedControl(
            options: RedactionShape.allCases,
            selection: $selection,
            itemWidth: 32,
            help: "Redaction Shape",
            itemHelp: { shape in
                Text(shape == .rectangle ? "Rectangle Redaction" : "Brush Redaction")
            }
        ) { shape in
            Image(systemName: shape == .rectangle ? "rectangle.dashed" : "paintbrush.pointed.fill")
                .font(.system(size: 12, weight: .semibold))
        }
    }
}

struct AnnotationToolbarStrokePatternControl: View {
    @Binding var selection: StrokePattern

    var body: some View {
        AnnotationToolbarSegmentedControl(
            options: StrokePattern.allCases,
            selection: $selection,
            itemWidth: 30,
            help: "Stroke Pattern",
            itemHelp: { Text($0.rawValue.capitalized) }
        ) { pattern in
            StrokePatternGlyph(pattern: pattern)
        }
    }
}

struct AnnotationToolbarTextEffects: View {
    @Binding var fill: Bool
    @Binding var outline: Bool
    @Binding var trace: Bool

    var body: some View {
        HStack(spacing: 4) {
            TextEffectButton(label: String(localized: "Fill"), help: "Text Fill", isOn: $fill) {
                Image(systemName: "square.fill")
                    .font(.system(size: 13, weight: .semibold))
            }
            TextEffectButton(label: String(localized: "Box"), help: "Text Box Outline", isOn: $outline) {
                Image(systemName: "square")
                    .font(.system(size: 13, weight: .semibold))
            }
            TextEffectButton(label: String(localized: "Trace"), help: "Text Trace", isOn: $trace) {
                Text(verbatim: "Aa")
                    .font(.system(size: 12, weight: .semibold))
            }
        }
    }

    private struct TextEffectButton<Icon: View>: View {
        let label: String
        let help: LocalizedStringKey
        @Binding var isOn: Bool
        @ViewBuilder let icon: () -> Icon

        @State private var isHovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            Button {
                isOn.toggle()
            } label: {
                icon()
                    .foregroundStyle(isOn ? Color.white : Color.white.opacity(isHovered ? 0.96 : 0.78))
                    .frame(width: 32, height: 30)
                    .background(
                        shape.fill(
                            AnnotationToolbarChrome.buttonBackground(
                                isActive: isOn,
                                isHovered: isHovered
                            )
                        )
                    )
                    .overlay(
                        shape.stroke(isOn ? Color.white.opacity(0.22) : Color.clear, lineWidth: 0.5)
                    )
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
            .help(help)
        }
    }
}
