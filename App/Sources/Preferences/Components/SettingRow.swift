import SwiftUI

struct SettingRow<Control: View>: View {
    let label: LocalizedStringKey
    var sublabel: LocalizedStringKey? = nil
    var showDivider: Bool = false
    @ViewBuilder let control: Control

    var body: some View {
        VStack(spacing: 0) {
            if showDivider {
                Rectangle()
                    .fill(Color.primary.opacity(0.07))
                    .frame(height: 0.5)
                    .padding(.leading, 16)
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(label)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary)
                    if let sublabel {
                        Text(sublabel)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                control
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 46)
        }
    }
}
