// App/Sources/Preferences/Tabs/ScreenshotSettingsView.swift
import SwiftUI
import SharedKit

struct ScreenshotSettingsView: View {
    @Bindable var viewModel: PreferencesViewModel

    @State private var showingAddPreset = false
    @State private var newPresetType = 0  // 0 = aspect ratio, 1 = fixed size
    @State private var newWidth = ""
    @State private var newHeight = ""
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Screenshots")
                .font(.system(size: 22, weight: .bold))

            SettingGroup(title: "After Capture") {
                SettingCard {
                    SettingRow(label: "Show Preview", sublabel: "Display thumbnail with quick actions") {
                        Toggle("", isOn: $viewModel.screenshotShowPreview)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    SettingRow(label: "Copy to Clipboard", sublabel: "Copy screenshot immediately", showDivider: true) {
                        Toggle("", isOn: $viewModel.screenshotAutoCopy)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    SettingRow(
                        label: "Clipboard Content",
                        sublabel: clipboardContentDescription,
                        showDivider: true
                    ) {
                        Picker("", selection: $viewModel.screenshotClipboardContent) {
                            Text("Image").tag(ScreenshotClipboardContent.image)
                            Text("File Path").tag(ScreenshotClipboardContent.filePath)
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    if viewModel.screenshotClipboardContent == .image {
                        SettingRow(
                            label: "Clipboard Format",
                            sublabel: "Used whenever a screenshot is copied",
                            showDivider: true
                        ) {
                            Picker("", selection: $viewModel.screenshotClipboardFormat) {
                                Text("PNG").tag(ScreenshotClipboardFormat.png)
                                Text("JPEG").tag(ScreenshotClipboardFormat.jpeg)
                                Text("TIFF").tag(ScreenshotClipboardFormat.tiff)
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    SettingRow(label: "Auto Save", sublabel: "Save to file automatically", showDivider: true) {
                        Toggle("", isOn: $viewModel.screenshotAutoSave)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
            }

            SettingGroup(title: "Capture") {
                SettingCard {
                    SettingRow(label: "Show Cursor", sublabel: "Include the mouse pointer in screenshots") {
                        Toggle("", isOn: $viewModel.screenshotShowsCursor)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    SettingRow(label: "Capture Window Shadow", sublabel: "Include shadow in window captures", showDivider: true) {
                        Toggle("", isOn: $viewModel.captureWindowShadow)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    SettingRow(label: "Hide Kael Shot Windows", sublabel: "Temporarily hide Settings and History while capturing", showDivider: true) {
                        Toggle("", isOn: $viewModel.hideOwnWindowsOnCapture)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    // TODO: Re-enable the rows below once underlying
                    // behaviors are implemented (showMagnifier,
                    // rememberLastCaptureArea).
                }
            }

            SettingGroup(title: "Timestamp") {
                SettingCard {
                    SettingRow(label: "Add Timestamp", sublabel: "Draw the capture time onto screenshots") {
                        Toggle("", isOn: $viewModel.screenshotTimestampEnabled)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }

                    if viewModel.screenshotTimestampEnabled {
                        SettingRow(label: "Position", showDivider: true) {
                            Picker("", selection: $viewModel.screenshotTimestampPosition) {
                                ForEach(ScreenshotTimestampPosition.allCases, id: \.self) { position in
                                    Text(LocalizedStringKey(position.displayName)).tag(position)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 150)
                        }

                        SettingRow(label: "Format", showDivider: true) {
                            Picker("", selection: $viewModel.screenshotTimestampFormat) {
                                ForEach(ScreenshotTimestampFormat.allCases, id: \.self) { format in
                                    Text(LocalizedStringKey(format.displayName)).tag(format)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 150)
                        }

                        SettingRow(label: "Color", showDivider: true) {
                            TextField("#FFFFFF", text: $viewModel.screenshotTimestampColorHex)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 88)
                        }

                        SettingRow(label: "Font Size", showDivider: true) {
                            HStack(spacing: 8) {
                                Text("\(viewModel.screenshotTimestampFontSize) pt")
                                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                                    .frame(minWidth: 42, alignment: .trailing)
                                Stepper(
                                    "",
                                    value: $viewModel.screenshotTimestampFontSize,
                                    in: ScreenshotTimestampOptions.fontSizeRange
                                )
                                .labelsHidden()
                            }
                        }
                    }
                }
            }

            SettingGroup(title: "Beautify") {
                SettingCard {
                    SettingRow(
                        label: "Beautify Every Screenshot",
                        sublabel: "Uses the background, padding, corners and shadow last set in the editor's Beautify panel"
                    ) {
                        Toggle("", isOn: $viewModel.autoBeautifyScreenshots)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
            }

            SettingGroup(title: "Pinned Screenshots") {
                SettingCard {
                    SettingRow(
                        label: "Corner Radius",
                        sublabel: "Rounded corner radius applied to floating pins"
                    ) {
                        HStack(spacing: 8) {
                            Slider(
                                value: $viewModel.pinCornerRadius,
                                in: AppSettings.pinCornerRadiusRange,
                                step: 1
                            )
                            .frame(width: 110)
                            Text("\(Int(viewModel.pinCornerRadius)) pt")
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                                .frame(minWidth: 36, alignment: .trailing)
                        }
                    }
                    SettingRow(
                        label: "Default Opacity",
                        sublabel: "Initial transparency for newly pinned screenshots",
                        showDivider: true
                    ) {
                        HStack(spacing: 8) {
                            Slider(
                                value: $viewModel.pinDefaultOpacity,
                                in: AppSettings.pinDefaultOpacityRange,
                                step: 0.05
                            )
                            .frame(width: 110)
                            Text("\(Int((viewModel.pinDefaultOpacity * 100).rounded()))%")
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                                .frame(minWidth: 36, alignment: .trailing)
                        }
                    }
                }
            }

            SettingGroup(title: "Self-Timer") {
                SettingCard {
                    SettingRow(
                        label: "Default Duration",
                        sublabel: "Delay before the screenshot fires"
                    ) {
                        HStack(spacing: 8) {
                            Text("\(viewModel.selfTimerDurationSeconds)s")
                                .font(.system(size: 13, weight: .medium).monospacedDigit())
                                .frame(minWidth: 32, alignment: .trailing)
                            Stepper(
                                "",
                                value: $viewModel.selfTimerDurationSeconds,
                                in: AppSettings.selfTimerDurationRange
                            )
                            .labelsHidden()
                        }
                    }
                    SettingRow(
                        label: "Tick Sound",
                        sublabel: "Play a sound on each second of the countdown",
                        showDivider: true
                    ) {
                        Toggle("", isOn: $viewModel.selfTimerPlayTickSound)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }

                Text("Useful for capturing menus, hover states, and other UI that disappears the moment you move the mouse.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }

            captureToolbarSection

            SettingGroup(title: "Capture Presets") {
                SettingCard {
                    SettingRow(
                        label: "Capture Presets",
                        sublabel: "Constrain area capture to preset aspect ratios or fixed sizes"
                    ) {
                        Toggle("", isOn: $viewModel.capturePresetsEnabled)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }

                if viewModel.capturePresetsEnabled {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Press **R** to cycle presets during area capture", systemImage: "keyboard")
                        Label("**Right-click** to open the preset picker", systemImage: "cursorarrow.click.2")
                        Label("**Shift + R** to cycle in reverse", systemImage: "arrow.left.arrow.right")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)

                    SettingCard {
                    // Built-in aspect ratios (skip .freeform)
                    let aspectRatios = CapturePreset.builtinAspectRatios.filter {
                        if case .freeform = $0 { return false }
                        return true
                    }
                    ForEach(Array(aspectRatios.enumerated()), id: \.element.id) { index, preset in
                        let isHidden = viewModel.hiddenBuiltinPresets.contains(preset)
                        SettingRow(
                            label: LocalizedStringKey(preset.displayName),
                            showDivider: index > 0
                        ) {
                            Toggle("", isOn: Binding(
                                get: { !isHidden },
                                set: { isOn in
                                    if isOn {
                                        viewModel.hiddenBuiltinPresets.remove(preset)
                                    } else {
                                        viewModel.hiddenBuiltinPresets.insert(preset)
                                    }
                                }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }
                    }

                    // Built-in fixed sizes
                    ForEach(Array(CapturePreset.builtinFixedSizes.enumerated()), id: \.element.id) { index, preset in
                        let isHidden = viewModel.hiddenBuiltinPresets.contains(preset)
                        SettingRow(
                            label: LocalizedStringKey(preset.displayName),
                            showDivider: true
                        ) {
                            Toggle("", isOn: Binding(
                                get: { !isHidden },
                                set: { isOn in
                                    if isOn {
                                        viewModel.hiddenBuiltinPresets.remove(preset)
                                    } else {
                                        viewModel.hiddenBuiltinPresets.insert(preset)
                                    }
                                }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }
                    }

                    // Custom presets
                    ForEach(viewModel.customCapturePresets) { preset in
                        SettingRow(
                            label: LocalizedStringKey(preset.displayName),
                            showDivider: true
                        ) {
                            Button {
                                viewModel.customCapturePresets.removeAll { $0.id == preset.id }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                    Button("Add Custom Preset") {
                        showingAddPreset = true
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.accentColor)
                    .padding(.leading, 2)
                } // if capturePresetsEnabled
            }

        }
        .sheet(isPresented: $showingAddPreset) {
            addPresetSheet
        }
    }

    private var captureToolbarSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Capture Toolbar")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)

                Spacer()

                Button("Reset to Default") {
                    withAnimation(.snappy(duration: 0.2)) {
                        viewModel.resetCaptureToolbarActions()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
            }

            // Live miniature preview of the bottom capture toolbar
            captureToolbarPreview

            SettingCard {
                let order = viewModel.captureToolbarOrder
                ForEach(Array(order.enumerated()), id: \.element.id) { index, action in
                    captureToolbarRow(
                        action: action,
                        index: index,
                        total: order.count
                    )
                }
            }

            Text("Enabled actions appear directly on the bottom capture toolbar in this order. Disabled actions remain accessible in the More (···) menu.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
    }

    private var captureToolbarPreview: some View {
        let visible = viewModel.visibleCaptureToolbarActions
        let hasOverflow = visible.count < viewModel.captureToolbarOrder.count
        return HStack(spacing: 4) {
            ForEach(visible) { action in
                Group {
                    if let textGlyph = action.compactTextGlyph {
                        Text(verbatim: textGlyph)
                            .font(.system(size: 11, weight: .bold))
                    } else {
                        Image(systemName: action.systemImage)
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                }
                .foregroundStyle(.white)
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(action == .copy ? Color(red: 0.13, green: 0.70, blue: 0.40) : Color.white.opacity(0.08))
                )
                .help(LocalizedStringKey(action.localizationKey))
            }

            if hasOverflow {
                Rectangle()
                    .fill(Color.white.opacity(0.16))
                    .frame(width: 1, height: 14)
                    .padding(.horizontal, 2)

                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 24, height: 24)
            }

            Image(systemName: "xmark")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.72))
                .frame(width: 24, height: 24)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .center)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(red: 0.10, green: 0.11, blue: 0.13))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
        )
    }

    private func captureToolbarRow(
        action: CaptureToolbarAction,
        index: Int,
        total: Int
    ) -> some View {
        let isEnabled = viewModel.isCaptureToolbarActionEnabled(action)
        let tint = captureToolbarTint(for: action)

        return VStack(spacing: 0) {
            if index > 0 {
                Rectangle()
                    .fill(Color.primary.opacity(0.07))
                    .frame(height: 0.5)
                    .padding(.leading, 48)
            }

            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tint.opacity(isEnabled ? 0.16 : 0.08))
                    if let textGlyph = action.compactTextGlyph {
                        Text(verbatim: textGlyph)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(isEnabled ? tint : .secondary)
                    } else {
                        Image(systemName: action.systemImage)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isEnabled ? tint : .secondary)
                    }
                }
                .frame(width: 26, height: 26)

                Text(LocalizedStringKey(action.localizationKey))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isEnabled ? .primary : .secondary)

                Spacer(minLength: 8)

                HStack(spacing: 2) {
                    Button {
                        withAnimation(.snappy(duration: 0.18)) {
                            viewModel.moveCaptureToolbarAction(action, by: -1)
                        }
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(index == 0)
                    .help("Move Earlier")

                    Button {
                        withAnimation(.snappy(duration: 0.18)) {
                            viewModel.moveCaptureToolbarAction(action, by: 1)
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(index == total - 1)
                    .help("Move Later")
                }

                Toggle(
                    "",
                    isOn: Binding(
                        get: { viewModel.isCaptureToolbarActionEnabled(action) },
                        set: { enabled in
                            withAnimation(.easeOut(duration: 0.14)) {
                                viewModel.setCaptureToolbarActionEnabled(action, enabled: enabled)
                            }
                        }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private func captureToolbarTint(for action: CaptureToolbarAction) -> Color {
        switch action {
        case .copy: Color(red: 0.14, green: 0.74, blue: 0.44)
        case .save: .blue
        case .pin: .orange
        case .ocr: .purple
        case .translate: .blue
        case .qrCode: .mint
        case .aiAssistant: DesignTokens.primaryHover
        case .colorPicker: .cyan
        case .scrolling: .teal
        case .recording: .red
        case .timer: .indigo
        case .area, .fullscreen, .window: .secondary
        }
    }

    private var clipboardContentDescription: LocalizedStringKey {
        switch viewModel.screenshotClipboardContent {
        case .image:
            "Copy image data to the clipboard"
        case .filePath:
            "Copy the saved path, or keep a temporary file for 24 hours"
        }
    }

    // MARK: - Add Preset Sheet

    @ViewBuilder
    private var addPresetSheet: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Add Custom Preset")
                .font(.system(size: 17, weight: .semibold))

            Picker("", selection: $newPresetType) {
                Text("Aspect Ratio").tag(0)
                Text("Fixed Size").tag(1)
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(newPresetType == 0 ? LocalizedStringKey("Width ratio") : LocalizedStringKey("Width (px)"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        TextField("e.g. 16", text: $newWidth)
                            .textFieldStyle(.roundedBorder)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(newPresetType == 0 ? LocalizedStringKey("Height ratio") : LocalizedStringKey("Height (px)"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        TextField("e.g. 9", text: $newHeight)
                            .textFieldStyle(.roundedBorder)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(LocalizedStringKey("Name (optional)"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField("e.g. Widescreen", text: $newName)
                        .textFieldStyle(.roundedBorder)
                }
            }

            HStack {
                Button("Cancel") {
                    showingAddPreset = false
                    resetNewPresetFields()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Add") {
                    addCustomPreset()
                    showingAddPreset = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(Int(newWidth) == nil || Int(newHeight) == nil)
            }
        }
        .padding(24)
        .frame(width: 360)
    }

    // MARK: - Helpers

    private func addCustomPreset() {
        guard let w = Int(newWidth), let h = Int(newHeight) else { return }
        let name: String? = newName.trimmingCharacters(in: .whitespaces).isEmpty ? nil : newName.trimmingCharacters(in: .whitespaces)
        let preset: CapturePreset = newPresetType == 0
            ? .aspectRatio(width: w, height: h, name: name)
            : .fixedSize(width: w, height: h, name: name)
        viewModel.customCapturePresets.append(preset)
        resetNewPresetFields()
    }

    private func resetNewPresetFields() {
        newPresetType = 0
        newWidth = ""
        newHeight = ""
        newName = ""
    }
}
