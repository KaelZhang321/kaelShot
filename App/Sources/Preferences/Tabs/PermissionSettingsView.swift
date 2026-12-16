import AppKit
import SwiftUI
import SharedKit

struct PermissionSettingsView: View {
    @Bindable var viewModel: PreferencesViewModel

    private var hasPendingSystemPrivacyPermissions: Bool {
        !viewModel.screenRecordingGranted
            || !viewModel.accessibilityGranted
            || !viewModel.inputMonitoringGranted
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center) {
                Text("Permissions")
                    .font(.system(size: 22, weight: .bold))
                Spacer()
                Button(action: refresh) {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
            }

            if hasPendingSystemPrivacyPermissions {
                guidanceBanner
            }

            SettingGroup(title: "Privacy & Security") {
                SettingCard {
                    permissionRow(
                        kind: .screenRecording,
                        icon: "display",
                        iconColor: .blue,
                        title: "Screen Recording",
                        subtitle: "Required for screenshots and recording",
                        isGranted: viewModel.screenRecordingGranted
                    )
                    permissionRow(
                        kind: .accessibility,
                        icon: "accessibility",
                        iconColor: .purple,
                        title: "Accessibility",
                        subtitle: "Required for auto-scroll & selected text translation",
                        isGranted: viewModel.accessibilityGranted,
                        showDivider: true
                    )
                    permissionRow(
                        kind: .inputMonitoring,
                        icon: "keyboard",
                        iconColor: .indigo,
                        title: "Input Monitoring",
                        subtitle: "Required to show key presses while recording",
                        isGranted: viewModel.inputMonitoringGranted,
                        showDivider: true
                    )
                    permissionRow(
                        kind: .camera,
                        icon: "video.fill",
                        iconColor: .green,
                        title: "Camera",
                        subtitle: "Required for camera overlay",
                        isGranted: viewModel.cameraGranted,
                        showDivider: true
                    )
                    permissionRow(
                        kind: .microphone,
                        icon: "mic.fill",
                        iconColor: .orange,
                        title: "Microphone",
                        subtitle: "Required for microphone recording",
                        isGranted: viewModel.microphoneGranted,
                        showDivider: true
                    )
                }
            }
        }
        .task {
            await viewModel.refreshPermissions()
            while !Task.isCancelled && hasPendingSystemPrivacyPermissions {
                try? await Task.sleep(for: .milliseconds(2000))
                guard !Task.isCancelled else { break }
                await viewModel.refreshPermissions()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private var guidanceBanner: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.orange.opacity(0.16))
                    .frame(width: 28, height: 28)
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.orange)
            }
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 5) {
                Text("Already enabled in System Settings?")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(
                    PermissionManager.isAdHocSigned
                        ? "This build uses an ad-hoc signature, so macOS rejects toggles saved for earlier builds. In System Settings, remove Kael Shot with \"−\", click \"+\" to add the current app, then click Relaunch."
                        : "Screen Recording and Input Monitoring require relaunching Kael Shot after enabling. If a toggle (such as Accessibility) is already ON from an older build, remove Kael Shot with \"−\", click \"+\" to re-add this app, then click Relaunch."
                )
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button("Relaunch") {
                        viewModel.relaunchApplication()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Reveal App") {
                        PermissionManager.revealCurrentAppInFinder()
                    }
                    .controlSize(.small)
                }
                .padding(.top, 4)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.orange.opacity(0.08), in: shape)
        .overlay(
            shape.stroke(Color.orange.opacity(0.24), lineWidth: 0.75)
        )
    }

    private func permissionRow(
        kind: PermissionKind,
        icon: String,
        iconColor: Color,
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        isGranted: Bool,
        showDivider: Bool = false
    ) -> some View {
        VStack(spacing: 0) {
            if showDivider {
                Rectangle()
                    .fill(Color.primary.opacity(0.07))
                    .frame(height: 0.5)
                    .padding(.leading, 56)
            }
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(iconColor.opacity(0.14))
                    Image(systemName: icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(iconColor)
                }
                .frame(width: 30, height: 30)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 12)

                statusBadge(isGranted)

                if isGranted {
                    Button(action: { viewModel.openPermissionSettings(kind) }) {
                        Text("Open")
                            .frame(minWidth: 52)
                    }
                    .controlSize(.small)
                } else {
                    Button(action: { request(kind) }) {
                        Text(actionTitle(for: kind))
                            .frame(minWidth: 52)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 54)
        }
    }

    private func statusBadge(_ isGranted: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: isGranted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isGranted ? Color.green : Color.orange)
            Text(isGranted ? "Allowed" : "Needs Access")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isGranted ? Color.green : Color.orange)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            (isGranted ? Color.green : Color.orange).opacity(0.12),
            in: Capsule()
        )
    }

    private func actionTitle(for kind: PermissionKind) -> LocalizedStringKey {
        switch kind {
        case .camera, .microphone:
            return "Request"
        case .screenRecording, .accessibility, .inputMonitoring:
            return "Open"
        }
    }

    private func request(_ kind: PermissionKind) {
        Task { await viewModel.requestPermission(kind) }
    }

    private func refresh() {
        Task { await viewModel.refreshPermissions() }
    }
}
