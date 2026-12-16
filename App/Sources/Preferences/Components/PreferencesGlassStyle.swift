import AppKit
import SwiftUI

/// Layered solid sidebar backdrop aligned with Kael Shot Design Tokens (`#17191F` dark / `#F0F2F5` light).
struct PreferencesSidebarBackdrop: View {
    var body: some View {
        DesignTokens.sidebarBackground
    }
}

extension View {
    /// Clean, high-contrast solid card surface (`#1C1F27` dark / `#FFFFFF` light) with 1px token border.
    @ViewBuilder
    func preferencesGlassCard(cornerRadius: CGFloat = DesignTokens.Radius.lg) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        self
            .background(DesignTokens.cardBackground, in: shape)
            .overlay(
                shape.stroke(DesignTokens.border, lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(0.08), radius: 4, x: 0, y: 1)
    }

    /// Subtle Indigo `#6366F1` selection pill for sidebar navigation rows.
    @ViewBuilder
    func preferencesSidebarSelectionBackground(isSelected: Bool, isHovered: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
        self
            .background(
                shape.fill(
                    isSelected ? DesignTokens.primary.opacity(0.18) :
                    isHovered ? DesignTokens.hoverBackground : Color.clear
                )
            )
            .overlay(
                shape.stroke(
                    isSelected ? DesignTokens.primary.opacity(0.40) : Color.clear,
                    lineWidth: 0.75
                )
            )
    }

    /// Clean rounded action button backdrop used in Settings rows.
    @ViewBuilder
    func preferencesGlassActionBackground(isHovered: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        self
            .background(
                shape.fill(isHovered ? DesignTokens.hoverBackground : DesignTokens.elevatedSurface)
            )
            .overlay(
                shape.stroke(DesignTokens.border, lineWidth: 0.75)
            )
    }
}
