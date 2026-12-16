// App/Sources/DesignSystem/DesignTokens.swift
import AppKit
import SharedKit
import SwiftUI

extension Notification.Name {
    static let appAppearanceChanged = Notification.Name("appAppearanceChanged")
}

/// Centralized UI/UX design tokens aligned with the Kael Shot design specification:
/// - Floating overlays/toolbars use translucent Liquid Glass (`LiquidGlassStyle`).
/// - Primary windows (Preferences, History Center, Editor chrome, AI panel) use
///   high-contrast solid layered surfaces with Indigo `#6366F1` brand accent.
enum DesignTokens {
    // MARK: - Brand & Semantic Colors

    /// Brand primary `#6366F1`
    static let primary = Color(hex: 0x6366F1)
    /// Brand hover / selection outline `#818CF8`
    static let primaryHover = Color(hex: 0x818CF8)
    /// Success feedback `#22C55E`
    static let success = Color(hex: 0x22C55E)
    /// Privacy warning / conflict alert `#F59E0B`
    static let warning = Color(hex: 0xF59E0B)
    /// Destructive action `#EF4444`
    static let danger = Color(hex: 0xEF4444)

    /// Subtle AI-only gradient (`#6366F1 → #8B5CF6 → #A78BFA`).
    static let aiGradientColors: [Color] = [
        Color(hex: 0x6366F1),
        Color(hex: 0x8B5CF6),
        Color(hex: 0xA78BFA),
    ]

    static var aiGradient: LinearGradient {
        LinearGradient(
            colors: aiGradientColors,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    // MARK: - Adaptive Solid Surfaces (Dark Default / Light Adaptive)

    /// Main window background (`#111318` dark / `#F7F8FA` light)
    static let appBackground = Color(nsColor: .dynamic(dark: 0x111318, light: 0xF7F8FA))
    /// Sidebar background (`#17191F` dark / `#F0F2F5` light)
    static let sidebarBackground = Color(nsColor: .dynamic(dark: 0x17191F, light: 0xF0F2F5))
    /// Card / list container (`#1C1F27` dark / `#FFFFFF` light)
    static let cardBackground = Color(nsColor: .dynamic(dark: 0x1C1F27, light: 0xFFFFFF))
    /// Popover / elevated panel (`#242833` dark / `#FFFFFF` light)
    static let elevatedSurface = Color(nsColor: .dynamic(dark: 0x242833, light: 0xFFFFFF))
    /// Hover surface (`#2C303B` dark / `#EEF0F5` light)
    static let hoverBackground = Color(nsColor: .dynamic(dark: 0x2C303B, light: 0xEEF0F5))
    /// Divider / border (`#343946` dark / `#E2E5EB` light)
    static let border = Color(nsColor: .dynamic(dark: 0x343946, light: 0xE2E5EB))

    /// Primary text (`#F3F4F6` dark / `#20232B` light)
    static let textPrimary = Color(nsColor: .dynamic(dark: 0xF3F4F6, light: 0x20232B))
    /// Secondary text (`#A1A7B5` dark / `#687080` light)
    static let textSecondary = Color(nsColor: .dynamic(dark: 0xA1A7B5, light: 0x687080))
    /// Disabled / muted text (`#626978` dark / `#A5ACB8` light)
    static let textDisabled = Color(nsColor: .dynamic(dark: 0x626978, light: 0xA5ACB8))

    // MARK: - AppKit Colors (Capture Overlay & Selection)

    static let selectionBorderNS = NSColor(srgbRed: 0x81 / 255.0, green: 0x8C / 255.0, blue: 0xF8 / 255.0, alpha: 1.0)
    static let selectionInnerStrokeNS = NSColor.white.withAlphaComponent(0.42)
    static let selectionDimMaskNS = NSColor.black.withAlphaComponent(0.50)
    static let primaryNS = NSColor(srgbRed: 0x63 / 255.0, green: 0x66 / 255.0, blue: 0xF1 / 255.0, alpha: 1.0)
    static let appBackgroundNS = NSColor.dynamic(dark: 0x111318, light: 0xF7F8FA)

    // MARK: - Spacing Scale (4px base)

    enum Space {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
        static let xxxl: CGFloat = 32
    }

    // MARK: - Corner Radii

    enum Radius {
        static let sm: CGFloat = 4
        static let md: CGFloat = 8
        static let lg: CGFloat = 12
        static let xl: CGFloat = 16
        static let xxl: CGFloat = 20
    }

    // MARK: - Motion Curves

    enum Motion {
        static var reduceMotion: Bool {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }

        static var hover: Animation? {
            reduceMotion ? nil : .easeOut(duration: 0.10)
        }

        static var press: Animation? {
            reduceMotion ? nil : .easeOut(duration: 0.08)
        }

        static var toolbarAppear: Animation? {
            reduceMotion ? nil : .easeOut(duration: 0.18)
        }

        static var panelExpand: Animation? {
            reduceMotion ? nil : .easeOut(duration: 0.22)
        }

        static var pageSwitch: Animation? {
            reduceMotion ? nil : .easeInOut(duration: 0.18)
        }
    }
}

/// Applies the user's chosen `AppAppearance` (Dark / Light / Follow System) globally to `NSApp`.
@MainActor
enum AppAppearanceManager {
    static func apply(_ appearance: AppAppearance) {
        switch appearance {
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .system:
            NSApp.appearance = nil
        }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

extension NSColor {
    static func hex(_ value: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255.0,
            green: CGFloat((value >> 8) & 0xFF) / 255.0,
            blue: CGFloat(value & 0xFF) / 255.0,
            alpha: alpha
        )
    }

    static func dynamic(dark: UInt32, light: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? .hex(dark) : .hex(light)
        }
    }
}
