import SwiftUI
import AppKit

// MARK: - Unified macOS Design Tokens (Aligned with Apple macOS Tahoe HIG)

public enum AppDesign {
    /// Dynamic primary accent: default ZJU Sapphire when macOS is Multicolor or locked to Default Blue,
    /// or live macOS system accent color when following System Accent.
    @MainActor
    public static var accentBlue: Color { ThemeManager.shared.accentColor }

    @MainActor
    public static var brandDeepBlue: Color { ThemeManager.shared.brandDeepColor }

    @MainActor
    public static var brandBrightBlue: Color { ThemeManager.shared.brandBrightColor }

    /// Balanced semantic palette (comfortable contrast in both Light & Dark Mode)
    public static let successGreen = Color(red: 0.09, green: 0.65, blue: 0.46)
    public static let warningAmber = Color(red: 0.88, green: 0.53, blue: 0.08)
    public static let dangerRed = Color(red: 0.84, green: 0.24, blue: 0.24)
    public static let proxyViolet = Color(red: 0.46, green: 0.34, blue: 0.84)

    /// Adaptive code-block fill legible in both Light and Dark Mode
    public static let codeBlockBackground = Color.primary.opacity(0.06)

    @MainActor
    public static var brandGradient: LinearGradient {
        LinearGradient(
            colors: [brandDeepBlue, brandBrightBlue],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

public enum AppTypography {
    /// macOS HIG SF Pro scale: clear visual hierarchy without cramped micro-text
    public static let appTitle: Font = .system(size: 16.5, weight: .semibold, design: .rounded)
    public static let sheetTitle: Font = .system(size: 17, weight: .semibold, design: .rounded)
    public static let statusTitle: Font = .system(size: 15.5, weight: .semibold)
    public static let sectionTitle: Font = .system(size: 13.5, weight: .semibold)
    public static let controlLabel: Font = .system(size: 13, weight: .medium)
    public static let buttonLabel: Font = .system(size: 12.5, weight: .medium)
    public static let primaryButton: Font = .system(size: 14, weight: .semibold)
    public static let body: Font = .system(size: 13, weight: .regular)
    public static let caption: Font = .system(size: 12, weight: .regular)
    public static let captionMedium: Font = .system(size: 12, weight: .medium)
    public static let badge: Font = .system(size: 11, weight: .medium)
    public static let mono: Font = .system(size: 12, weight: .regular, design: .monospaced)
    public static let monoLog: Font = .system(size: 11.5, weight: .regular, design: .monospaced)
}

public enum AppMotion {
    public static let tabSwitch: Animation = .spring(response: 0.28, dampingFraction: 0.86)
    public static let contentFade: Animation = .easeInOut(duration: 0.22)
    public static let quickFeedback: Animation = .easeInOut(duration: 0.16)

    public static func directionalSlide(forward: Bool) -> AnyTransition {
        let insertionOffset: CGFloat = forward ? 18 : -18
        let removalOffset: CGFloat = forward ? -18 : 18
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: insertionOffset)),
            removal: .opacity.combined(with: .offset(x: removalOffset))
        )
    }

    public static var subtleRise: AnyTransition {
        .opacity.combined(with: .offset(y: 6))
    }
}

// MARK: - Unified Brand Icon Badge & Sheet Header

public struct AppIconBadge: View {
    @ObservedObject private var theme = ThemeManager.shared
    let systemName: String
    let size: CGFloat
    let cornerRadius: CGFloat
    let customGradient: LinearGradient?

    public init(
        systemName: String,
        size: CGFloat = 38,
        cornerRadius: CGFloat = 10,
        tintGradient: LinearGradient? = nil
    ) {
        self.systemName = systemName
        self.size = size
        self.cornerRadius = cornerRadius
        self.customGradient = tintGradient
    }

    public var body: some View {
        let gradient = customGradient ?? LinearGradient(
            colors: [theme.brandDeepColor, theme.brandBrightColor],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(gradient)
                .frame(width: size, height: size)
                .shadow(color: theme.accentColor.opacity(0.22), radius: 5, x: 0, y: 2)

            Image(systemName: systemName)
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(.white)
        }
    }
}

public struct UnifiedSheetHeader: View {
    let icon: String
    let title: String
    let subtitle: String?

    public init(icon: String, title: String, subtitle: String? = nil) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
    }

    public var body: some View {
        HStack(spacing: 12) {
            AppIconBadge(systemName: icon, size: 38, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppTypography.sheetTitle)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }
}

// MARK: - Content Surface Card (Apple HIG: Clean Content Layer — Avoids "Glass on Glass")

public struct AdaptiveSurfaceCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat
    let tintColor: Color?

    public init(cornerRadius: CGFloat = 16, tintColor: Color? = nil) {
        self.cornerRadius = cornerRadius
        self.tintColor = tintColor
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let baseFill = colorScheme == .dark
            ? Color.white.opacity(0.065)
            : Color(nsColor: .controlBackgroundColor).opacity(0.86)
        let borderTop = colorScheme == .dark
            ? Color.white.opacity(0.16)
            : Color.white.opacity(0.85)
        let borderBottom = colorScheme == .dark
            ? Color.white.opacity(0.06)
            : Color.black.opacity(0.09)

        content
            .background {
                shape
                    .fill(baseFill)
                    .overlay {
                        if let tintColor {
                            shape.fill(tintColor.opacity(colorScheme == .dark ? 0.14 : 0.08))
                        }
                    }
                    .overlay {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [borderTop, borderBottom],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.9
                        )
                    }
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.24 : 0.05),
                radius: colorScheme == .dark ? 10 : 8,
                x: 0,
                y: 3
            )
    }
}

// MARK: - Apple Liquid Glass Surfaces (Navigation & Control Layer)

public struct LiquidGlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tintColor: Color?

    public init(cornerRadius: CGFloat = 18, tintColor: Color? = nil) {
        self.cornerRadius = cornerRadius
        self.tintColor = tintColor
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            if let tintColor {
                content
                    .glassEffect(.regular.tint(tintColor.opacity(0.22)), in: shape)
            } else {
                content
                    .glassEffect(.regular, in: shape)
            }
        } else {
            content
                .modifier(AdaptiveSurfaceCardModifier(cornerRadius: cornerRadius, tintColor: tintColor))
        }
    }
}

/// Unified subtle hairline divider across all cards & panels
public struct SubtleDivider: View {
    public init() {}
    public var body: some View {
        Divider().opacity(0.30)
    }
}

public struct LiquidGlassCapsuleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let tintColor: Color?
    let interactive: Bool

    public init(tintColor: Color? = nil, interactive: Bool = false) {
        self.tintColor = tintColor
        self.interactive = interactive
    }

    public func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = {
                var g = Glass.regular
                if let tintColor {
                    g = g.tint(tintColor)
                }
                if interactive {
                    g = g.interactive()
                }
                return g
            }()
            content.glassEffect(base, in: Capsule())
        } else {
            content
                .background {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay {
                            if let tintColor {
                                Capsule().fill(tintColor.opacity(0.18))
                            }
                        }
                        .overlay {
                            Capsule().strokeBorder(
                                colorScheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.10),
                                lineWidth: 0.9
                            )
                        }
                }
        }
    }
}

// MARK: - Uniform Fixed-Geometry Dock & Toolbar Button Styles (Zero Size Jump Between States)

/// Guarantees identical height, padding, and hit-target across active & inactive states.
/// Uses Apple Liquid Glass for the resting capsule and crisp ZJU Sapphire highlight when active.
public struct UniformDockButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @ObservedObject private var theme = ThemeManager.shared
    let isActive: Bool
    let customAccent: Color?

    public init(isActive: Bool, accent: Color? = nil) {
        self.isActive = isActive
        self.customAccent = accent
    }

    public func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let accent = customAccent ?? theme.accentColor
        configuration.label
            .font(AppTypography.buttonLabel)
            .foregroundStyle(isActive ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 34)
            .background {
                if isActive {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [accent, accent.opacity(0.88)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay {
                            Capsule()
                                .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.85)
                        }
                        .shadow(color: isEnabled ? accent.opacity(0.26) : .clear, radius: 5, x: 0, y: 2)
                } else {
                    dockRestingBackground
                }
            }
            .contentShape(Capsule())
            .scaleEffect(pressed ? 0.97 : 1.0)
            .opacity(!isEnabled ? 0.48 : (pressed ? 0.88 : 1.0))
            .animation(AppMotion.quickFeedback, value: pressed)
            .animation(AppMotion.quickFeedback, value: isActive)
            .animation(AppMotion.quickFeedback, value: isEnabled)
    }

    @ViewBuilder
    private var dockRestingBackground: some View {
        if #available(macOS 26.0, *) {
            Color.clear
                .glassEffect(.regular.interactive(), in: Capsule())
        } else {
            Capsule()
                .fill(colorScheme == .dark ? Color.white.opacity(0.09) : Color(nsColor: .controlBackgroundColor).opacity(0.92))
                .overlay {
                    Capsule()
                        .strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.11),
                            lineWidth: 0.85
                        )
                }
        }
    }
}

/// Compact uniform pill button for toolbars & inline actions: matches `UniformActionButtonStyle(size: .small)` metrics.
public struct UniformCompactPillButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @ObservedObject private var theme = ThemeManager.shared
    let isActive: Bool
    let customAccent: Color?

    public init(isActive: Bool = false, accent: Color? = nil) {
        self.isActive = isActive
        self.customAccent = accent
    }

    public func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let accent = customAccent ?? theme.accentColor
        configuration.label
            .font(AppTypography.captionMedium)
            .foregroundStyle(isActive ? Color.white : Color.primary)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background {
                if isActive {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [accent, accent.opacity(0.88)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay {
                            Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.85)
                        }
                        .shadow(color: isEnabled ? accent.opacity(0.24) : .clear, radius: 4, x: 0, y: 1.5)
                } else {
                    compactRestingBackground
                }
            }
            .contentShape(Capsule())
            .scaleEffect(pressed ? 0.97 : 1.0)
            .opacity(!isEnabled ? 0.48 : (pressed ? 0.88 : 1.0))
            .animation(AppMotion.quickFeedback, value: pressed)
            .animation(AppMotion.quickFeedback, value: isActive)
            .animation(AppMotion.quickFeedback, value: isEnabled)
    }

    @ViewBuilder
    private var compactRestingBackground: some View {
        if #available(macOS 26.0, *) {
            Color.clear
                .glassEffect(.regular.interactive(), in: Capsule())
        } else {
            Capsule()
                .fill(colorScheme == .dark ? Color.white.opacity(0.09) : Color(nsColor: .controlBackgroundColor).opacity(0.92))
                .overlay {
                    Capsule()
                        .strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.11),
                            lineWidth: 0.85
                        )
                }
        }
    }
}

/// Unified capsule action button style shared by MainView CTA and all Sheet action bars
/// (Settings, Guide, Diagnosis, About, Captcha, Port Forwarding) so every button matches the
/// same crisp Liquid Glass capsule geometry as `UniformDockButtonStyle` and `UniformCompactPillButtonStyle`.
public enum UniformActionButtonSize {
    case small
    case regular
    case large

    var height: CGFloat {
        switch self {
        case .small: return 28
        case .regular: return 32
        case .large: return 40
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .small: return 11
        case .regular: return 16
        case .large: return 18
        }
    }

    var minWidth: CGFloat? {
        switch self {
        case .small: return nil
        case .regular: return 74
        case .large: return nil
        }
    }
}

public struct UniformActionButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @ObservedObject private var theme = ThemeManager.shared

    let prominent: Bool
    let customTint: Color?
    let size: UniformActionButtonSize

    public init(
        prominent: Bool,
        tint: Color? = nil,
        size: UniformActionButtonSize = .regular
    ) {
        self.prominent = prominent
        self.customTint = tint
        self.size = size
    }

    public func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let tint = customTint ?? theme.accentColor
        configuration.label
            .font(size == .large ? AppTypography.primaryButton : (size == .small ? AppTypography.captionMedium : AppTypography.buttonLabel))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, size.horizontalPadding)
            .frame(minWidth: size.minWidth, maxWidth: size == .large ? .infinity : nil)
            .frame(height: size.height)
            .background {
                if prominent {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [tint, tint.opacity(0.88)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay {
                            Capsule()
                                .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.85)
                        }
                        .shadow(
                            color: isEnabled ? tint.opacity(size == .large ? 0.34 : 0.26) : .clear,
                            radius: size == .large ? 7 : 5,
                            x: 0,
                            y: 2
                        )
                } else {
                    secondaryBackground
                }
            }
            .contentShape(Capsule())
            .scaleEffect(pressed ? 0.97 : 1.0)
            .opacity(!isEnabled ? 0.48 : (pressed ? 0.88 : 1.0))
            .animation(AppMotion.quickFeedback, value: pressed)
            .animation(AppMotion.quickFeedback, value: isEnabled)
    }

    @ViewBuilder
    private var secondaryBackground: some View {
        if #available(macOS 26.0, *) {
            Color.clear
                .glassEffect(.regular.interactive(), in: Capsule())
        } else {
            Capsule()
                .fill(colorScheme == .dark ? Color.white.opacity(0.09) : Color(nsColor: .controlBackgroundColor).opacity(0.92))
                .overlay {
                    Capsule()
                        .strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.11),
                            lineWidth: 0.85
                        )
                }
        }
    }
}

public extension View {
    /// Clean adaptive content card (preferred for forms, info cards, logs, guide cards, diagnosis tables).
    func adaptiveSurfaceCard(cornerRadius: CGFloat = 16, tint: Color? = nil) -> some View {
        modifier(AdaptiveSurfaceCardModifier(cornerRadius: cornerRadius, tintColor: tint))
    }

    /// Liquid Glass surface for floating hero/navigation elements.
    func liquidGlassCard(cornerRadius: CGFloat = 18, tint: Color? = nil) -> some View {
        modifier(LiquidGlassCardModifier(cornerRadius: cornerRadius, tintColor: tint))
    }

    func liquidGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(LiquidGlassCapsuleModifier(tintColor: tint, interactive: interactive))
    }

    func liquidGlassProminentButton(
        tint: Color? = nil,
        size: UniformActionButtonSize = .regular
    ) -> some View {
        self.buttonStyle(UniformActionButtonStyle(prominent: true, tint: tint, size: size))
    }

    func liquidGlassButton(size: UniformActionButtonSize = .regular) -> some View {
        self.buttonStyle(UniformActionButtonStyle(prominent: false, size: size))
    }
}

// MARK: - Subtle Ambient Atmospheric Canvas

public struct AmbientGlassBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var theme = ThemeManager.shared

    public enum Tone {
        case idle
        case connecting
        case connected
        case warning
    }

    let tone: Tone

    public init(tone: Tone) {
        self.tone = tone
    }

    public var body: some View {
        let primaryAlpha: Double = colorScheme == .dark ? 0.17 : 0.13
        let secondaryAlpha: Double = colorScheme == .dark ? 0.13 : 0.09

        GeometryReader { geo in
            let radius = max(360, max(geo.size.width, geo.size.height) * 0.68)
            ZStack {
                Color(nsColor: .windowBackgroundColor)

                RadialGradient(
                    colors: [primaryGlow.opacity(primaryAlpha), primaryGlow.opacity(0.0)],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: radius
                )

                RadialGradient(
                    colors: [secondaryGlow.opacity(secondaryAlpha), secondaryGlow.opacity(0.0)],
                    center: .bottomTrailing,
                    startRadius: 10,
                    endRadius: radius
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea(.all)
        .animation(.easeInOut(duration: 0.55), value: tone)
    }

    private var primaryGlow: Color {
        switch tone {
        case .idle:
            return theme.accentColor
        case .connecting:
            return AppDesign.warningAmber
        case .connected:
            return AppDesign.successGreen
        case .warning:
            return AppDesign.warningAmber
        }
    }

    private var secondaryGlow: Color {
        switch tone {
        case .idle:
            return theme.isUsingCustomSystemAccent ? theme.brandBrightColor : AppDesign.proxyViolet
        case .connecting:
            return theme.accentColor
        case .connected:
            return theme.accentColor
        case .warning:
            return AppDesign.dangerRed
        }
    }
}
