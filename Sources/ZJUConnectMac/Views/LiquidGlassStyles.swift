import SwiftUI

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
                    .glassEffect(.regular.tint(tintColor), in: shape)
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
    func liquidGlassProminentButton(tint: Color) -> some View {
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
        .animation(.easeInOut(duration: 0.6), value: tone)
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
