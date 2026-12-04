import SwiftUI

// MARK: - Unified Design Tokens (Colors, Typography, Motion)

public enum AppDesign {
    public static let accentBlue = Color(red: 0.04, green: 0.45, blue: 0.85)
    public static let brandDeepBlue = Color(red: 0.01, green: 0.24, blue: 0.56)
    public static let brandBrightBlue = Color(red: 0.06, green: 0.50, blue: 0.86)
    public static let successGreen = Color(red: 0.10, green: 0.68, blue: 0.46)
    public static let warningAmber = Color.orange
    public static let dangerRed = Color.red

    public static var brandGradient: LinearGradient {
        LinearGradient(
            colors: [brandDeepBlue, brandBrightBlue],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

public enum AppTypography {
    public static let appTitle: Font = .system(size: 16, weight: .semibold, design: .rounded)
    public static let sheetTitle: Font = .system(size: 16, weight: .semibold, design: .rounded)
    public static let statusTitle: Font = .system(size: 15, weight: .semibold)
    public static let sectionTitle: Font = .system(size: 13, weight: .semibold)
    public static let controlLabel: Font = .system(size: 13, weight: .medium)
    public static let buttonLabel: Font = .system(size: 12.5, weight: .medium)
    public static let primaryButton: Font = .system(size: 14, weight: .semibold)
    public static let body: Font = .system(size: 12.5, weight: .regular)
    public static let caption: Font = .system(size: 11.5, weight: .regular)
    public static let captionMedium: Font = .system(size: 11.5, weight: .medium)
    public static let badge: Font = .system(size: 10.5, weight: .medium)
    public static let mono: Font = .system(size: 11.5, weight: .regular, design: .monospaced)
    public static let monoSmall: Font = .system(size: 11, weight: .regular, design: .monospaced)
}

public enum AppMotion {
    public static let tabSwitch: Animation = .spring(response: 0.28, dampingFraction: 0.86)
    public static let contentFade: Animation = .easeInOut(duration: 0.22)
    public static let quickFeedback: Animation = .easeInOut(duration: 0.18)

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
    let systemName: String
    let size: CGFloat
    let cornerRadius: CGFloat
    let tintGradient: LinearGradient

    public init(
        systemName: String,
        size: CGFloat = 38,
        cornerRadius: CGFloat = 10,
        tintGradient: LinearGradient = AppDesign.brandGradient
    ) {
        self.systemName = systemName
        self.size = size
        self.cornerRadius = cornerRadius
        self.tintGradient = tintGradient
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(tintGradient)
                .frame(width: size, height: size)
                .shadow(color: AppDesign.accentBlue.opacity(0.22), radius: 5, x: 0, y: 2)

            Image(systemName: systemName)
                .font(.system(size: size * 0.46, weight: .semibold))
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
        HStack(spacing: 11) {
            AppIconBadge(systemName: icon, size: 36, cornerRadius: 10)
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

// MARK: - Apple Liquid Glass (macOS 26+) with macOS 13-15 Translucent Material Fallback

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
                    .glassEffect(.regular.tint(tintColor.opacity(0.28)), in: shape)
            } else {
                content
                    .glassEffect(.regular, in: shape)
            }
        } else {
            content
                .background {
                    shape
                        .fill(.ultraThinMaterial)
                        .overlay {
                            if let tintColor {
                                shape.fill(tintColor.opacity(0.12))
                            }
                        }
                        .overlay {
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.45),
                                        Color.white.opacity(0.12),
                                        Color.black.opacity(0.08)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                        }
                }
                .shadow(color: Color.black.opacity(0.08), radius: 12, x: 0, y: 6)
        }
    }
}

public struct LiquidGlassCapsuleModifier: ViewModifier {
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
                            Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 0.9)
                        }
                }
        }
    }
}

public extension View {
    func liquidGlassCard(cornerRadius: CGFloat = 18, tint: Color? = nil) -> some View {
        modifier(LiquidGlassCardModifier(cornerRadius: cornerRadius, tintColor: tint))
    }

    func liquidGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(LiquidGlassCapsuleModifier(tintColor: tint, interactive: interactive))
    }

    @ViewBuilder
    func liquidGlassProminentButton(tint: Color = AppDesign.accentBlue) -> some View {
        if #available(macOS 26.0, *) {
            self
                .buttonStyle(.glassProminent)
                .tint(tint)
        } else {
            self
                .buttonStyle(.borderedProminent)
                .tint(tint)
        }
    }

    @ViewBuilder
    func liquidGlassButton() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
    }

    /// Unified toggleable glass pill button: native prominent glass (high-contrast white text) when active,
    /// native regular glass when inactive — guarantees reliable macOS hit-testing and crisp readability.
    @ViewBuilder
    func liquidGlassSelectableButton(isActive: Bool, tint: Color = AppDesign.accentBlue) -> some View {
        if isActive {
            self.liquidGlassProminentButton(tint: tint)
        } else {
            self.liquidGlassButton()
        }
    }
}

// MARK: - Ambient Atmospheric Canvas (refracts beautifully through Liquid Glass)

public struct AmbientGlassBackdrop: View {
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
        ZStack {
            Color(nsColor: .windowBackgroundColor)

            // Subtle top-left ZJU sapphire aura
            RadialGradient(
                colors: [primaryGlow.opacity(0.24), primaryGlow.opacity(0.0)],
                center: .topLeading,
                startRadius: 10,
                endRadius: 340
            )

            // Subtle bottom-right accent aura
            RadialGradient(
                colors: [secondaryGlow.opacity(0.18), secondaryGlow.opacity(0.0)],
                center: .bottomTrailing,
                startRadius: 10,
                endRadius: 320
            )
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.55), value: tone)
    }

    private var primaryGlow: Color {
        switch tone {
        case .idle:
            return Color(red: 0.05, green: 0.38, blue: 0.78)
        case .connecting:
            return Color.orange
        case .connected:
            return Color(red: 0.06, green: 0.68, blue: 0.48)
        case .warning:
            return Color.orange
        }
    }

    private var secondaryGlow: Color {
        switch tone {
        case .idle:
            return Color(red: 0.25, green: 0.45, blue: 0.88)
        case .connecting:
            return Color(red: 0.08, green: 0.52, blue: 0.88)
        case .connected:
            return Color(red: 0.04, green: 0.48, blue: 0.84)
        case .warning:
            return Color(red: 0.85, green: 0.45, blue: 0.15)
        }
    }
}
