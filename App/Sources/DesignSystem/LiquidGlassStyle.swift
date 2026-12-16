// App/Sources/DesignSystem/LiquidGlassStyle.swift
import SwiftUI

/// Unified macOS 26 / 27 Liquid Glass surface helpers with graceful macOS 15 fallbacks.
///
/// Uses native SwiftUI `.glassEffect(_:in:)` and `GlassEffectContainer` when running on
/// macOS 26+ (including macOS 27), giving floating toolbars, HUDs, cards, and settings
/// panels true optical refraction, specular highlights, and adaptive light/dark legibility.
struct LiquidGlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: Content

    init(spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
#if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
#else
        content
#endif
    }
}

extension View {
    /// Rounded Liquid Glass card surface (concentric continuous corners).
    @ViewBuilder
    func liquidGlassCard(
        cornerRadius: CGFloat = 14,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
#if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let base: Glass = {
                var glass = Glass.regular
                if let tint {
                    glass = glass.tint(tint)
                }
                if interactive {
                    glass = glass.interactive()
                }
                return glass
            }()
            self
                .glassEffect(base, in: shape)
                .overlay(
                    shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay(
                    shape.stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
                )
        }
#else
        self
            .background(.ultraThinMaterial, in: shape)
            .overlay(
                shape.stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
            )
#endif
    }

    /// Floating capsule Liquid Glass surface for toasts, HUD pills, and control bars.
    @ViewBuilder
    func liquidGlassCapsule(
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
#if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let base: Glass = {
                var glass = Glass.regular
                if let tint {
                    glass = glass.tint(tint)
                }
                if interactive {
                    glass = glass.interactive()
                }
                return glass
            }()
            self
                .glassEffect(base, in: Capsule())
                .overlay(
                    Capsule().stroke(Color.primary.opacity(0.09), lineWidth: 0.5)
                )
        } else {
            self
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
                )
        }
#else
        self
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
            )
#endif
    }

    /// Circular Liquid Glass surface for floating icon controls.
    @ViewBuilder
    func liquidGlassCircle(
        tint: Color? = nil,
        interactive: Bool = true
    ) -> some View {
#if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let base: Glass = {
                var glass = Glass.regular
                if let tint {
                    glass = glass.tint(tint)
                }
                if interactive {
                    glass = glass.interactive()
                }
                return glass
            }()
            self
                .glassEffect(base, in: Circle())
                .overlay(
                    Circle().stroke(Color.primary.opacity(0.09), lineWidth: 0.5)
                )
        } else {
            self
                .background(.regularMaterial, in: Circle())
                .overlay(
                    Circle().stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
                )
        }
#else
        self
            .background(.regularMaterial, in: Circle())
            .overlay(
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
            )
#endif
    }

    /// Floating dark-overlay Liquid Glass toolbar chrome (annotation & All-in-One bars).
    /// Combines a deep smoky obsidian base with macOS 26/27 Liquid Glass refraction and
    /// a subtle top-lit specular border so white glyphs stay crisp over both light and dark screens.
    @ViewBuilder
    func liquidGlassToolbar(cornerRadius: CGFloat = 14) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let borderGradient = LinearGradient(
            colors: [
                Color.white.opacity(0.28),
                Color.white.opacity(0.11),
                Color.white.opacity(0.06),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
#if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self
                .background(
                    shape.fill(Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.76))
                )
                .glassEffect(
                    .regular.tint(Color(red: 0.07, green: 0.08, blue: 0.10).opacity(0.55)),
                    in: shape
                )
                .clipShape(shape)
                .overlay(
                    shape.stroke(borderGradient, lineWidth: 0.75)
                )
        } else {
            self
                .background(
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.72))
                    }
                )
                .clipShape(shape)
                .overlay(
                    shape.stroke(borderGradient, lineWidth: 0.75)
                )
        }
#else
        self
            .background(
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.72))
                }
            )
            .clipShape(shape)
            .overlay(
                shape.stroke(borderGradient, lineWidth: 0.75)
            )
#endif
    }
}
