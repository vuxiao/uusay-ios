import SwiftUI

// MARK: - Native Liquid Glass Helpers (with Reduce Transparency support)

public extension View {
    @ViewBuilder
    func uusayGlassCapsule(interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(UUSAYGlassModifier(shapeKind: .capsule, interactive: interactive, tint: tint))
    }

    @ViewBuilder
    func uusayGlassCircle(interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(UUSAYGlassModifier(shapeKind: .circle, interactive: interactive, tint: tint))
    }

    @ViewBuilder
    func uusayGlassRect(cornerRadius: CGFloat = UUSAYTheme.popoverCornerRadius, interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(UUSAYGlassModifier(shapeKind: .rect(cornerRadius), interactive: interactive, tint: tint))
    }
}

private enum UUSAYGlassShapeKind {
    case capsule
    case circle
    case rect(CGFloat)
}

private struct UUSAYGlassModifier: ViewModifier {
    let shapeKind: UUSAYGlassShapeKind
    let interactive: Bool
    let tint: Color?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let baseGlass: Glass = {
            var g = Glass.regular
            if let tint { g = g.tint(tint) }
            if interactive { g = g.interactive() }
            return g
        }()

        switch shapeKind {
        case .capsule:
            if reduceTransparency {
                content
                    .background(Capsule().fill(UUSAYTheme.elevatedBackground(scheme)))
                    .overlay(Capsule().strokeBorder(UUSAYTheme.hairline(scheme), lineWidth: 0.75))
            } else {
                content.glassEffect(baseGlass, in: Capsule())
            }
        case .circle:
            if reduceTransparency {
                content
                    .background(Circle().fill(UUSAYTheme.elevatedBackground(scheme)))
                    .overlay(Circle().strokeBorder(UUSAYTheme.hairline(scheme), lineWidth: 0.75))
            } else {
                content.glassEffect(baseGlass, in: Circle())
            }
        case .rect(let radius):
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            if reduceTransparency {
                content
                    .background(shape.fill(UUSAYTheme.elevatedBackground(scheme)))
                    .overlay(shape.strokeBorder(UUSAYTheme.hairline(scheme), lineWidth: 0.75))
            } else {
                content.glassEffect(baseGlass, in: shape)
            }
        }
    }
}

// MARK: - Glass Orb Button (>= 44x44 pt HIG baseline)

public struct GlassOrbButton: View {
    let symbolName: String
    let accessibilityLabel: String
    var badgeDotColor: Color? = nil
    var tint: Color? = nil
    var size: CGFloat = 44
    let action: () -> Void

    public init(
        symbolName: String,
        accessibilityLabel: String,
        badgeDotColor: Color? = nil,
        tint: Color? = nil,
        size: CGFloat = 44,
        action: @escaping () -> Void
    ) {
        self.symbolName = symbolName
        self.accessibilityLabel = accessibilityLabel
        self.badgeDotColor = badgeDotColor
        self.tint = tint
        self.size = size
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: symbolName)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(tint == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
                    .frame(width: size, height: size)
                    .contentShape(Circle())

                if let badgeDotColor {
                    Circle()
                        .fill(badgeDotColor)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 1.5))
                        .offset(x: -7, y: 7)
                }
            }
        }
        .buttonStyle(.plain)
        .frame(minWidth: UUSAYTheme.minTouchTarget, minHeight: UUSAYTheme.minTouchTarget)
        .uusayGlassCircle(interactive: true, tint: tint)
        .accessibilityLabel(accessibilityLabel)
    }
}

// MARK: - Minimal Two-Line Sidebar Icon (=)

public struct SidebarLinesIcon: View {
    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Capsule()
                .frame(width: 17, height: 2)
            Capsule()
                .frame(width: 12, height: 2)
        }
        .foregroundStyle(.primary)
    }
}

// MARK: - Bespoke UUSAY Prism Mark (Vector Emblem)

public struct UUSAYPrismMark: View {
    var size: CGFloat = 28
    var accent: Color = Color(red: 0.16, green: 0.44, blue: 0.96)

    public init(size: CGFloat = 28, accent: Color = Color(red: 0.16, green: 0.44, blue: 0.96)) {
        self.size = size
        self.accent = accent
    }

    public var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            accent.opacity(0.95),
                            Color(red: 0.04, green: 0.08, blue: 0.20),
                        ],
                        center: .topLeading,
                        startRadius: size * 0.05,
                        endRadius: size * 0.85
                    )
                )
            UPrismShape()
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.96),
                            Color(red: 0.54, green: 0.88, blue: 1.0),
                            Color.white.opacity(0.75),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    style: StrokeStyle(lineWidth: max(2.0, size * 0.12), lineCap: .round, lineJoin: .round)
                )
                .padding(size * 0.24)
        }
        .frame(width: size, height: size)
        .overlay(
            Circle()
                .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.75)
        )
    }
}

private struct UPrismShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width
        let h = rect.height
        p.move(to: CGPoint(x: w * 0.14, y: h * 0.12))
        p.addLine(to: CGPoint(x: w * 0.14, y: h * 0.52))
        p.addCurve(
            to: CGPoint(x: w * 0.86, y: h * 0.52),
            control1: CGPoint(x: w * 0.14, y: h * 0.98),
            control2: CGPoint(x: w * 0.86, y: h * 0.98)
        )
        p.addLine(to: CGPoint(x: w * 0.86, y: h * 0.12))
        return p
    }
}

// MARK: - Living Aurora Wash (Top refraction during thinking + subtle bottom permission aura)

public struct AuroraThinkingWash: View {
    let active: Bool
    let mode: AutonomyMode
    let rootTakeover: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(active: Bool, mode: AutonomyMode, rootTakeover: Bool) {
        self.active = active
        self.mode = mode
        self.rootTakeover = rootTakeover
    }

    public var body: some View {
        let colors = UUSAYTheme.auroraPalette(for: mode, rootTakeover: rootTakeover, scheme: scheme)
        Group {
            if !reduceTransparency {
                if active && !reduceMotion {
                    TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
                        let t = timeline.date.timeIntervalSinceReferenceDate
                        let sx = Float(0.45 + 0.18 * sin(t * 0.9))
                        let sy = Float(0.42 + 0.14 * cos(t * 0.7))
                        MeshGradient(
                            width: 3,
                            height: 3,
                            points: [
                                SIMD2<Float>(0.0, 0.0), SIMD2<Float>(0.5, 0.0), SIMD2<Float>(1.0, 0.0),
                                SIMD2<Float>(0.0, 0.5), SIMD2<Float>(sx, sy), SIMD2<Float>(1.0, 0.5),
                                SIMD2<Float>(0.0, 1.0), SIMD2<Float>(0.5, 1.0), SIMD2<Float>(1.0, 1.0),
                            ],
                            colors: [
                                colors[0].opacity(1.2), colors[1].opacity(1.1), colors[2].opacity(1.2),
                                colors[1].opacity(0.65), colors[2].opacity(0.55), colors[0].opacity(0.60),
                                .clear, .clear, .clear,
                            ]
                        )
                    }
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0.0),
                                .init(color: .black.opacity(0.65), location: 0.55),
                                .init(color: .clear, location: 1.0),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .transition(.opacity)
                } else {
                    LinearGradient(
                        colors: [colors[0].opacity(active ? 0.85 : 0.0), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .transition(.opacity)
                }
            }
        }
        .frame(height: 280)
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.55), value: active)
    }
}

public struct BottomPermissionAura: View {
    let mode: AutonomyMode
    let rootTakeover: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(mode: AutonomyMode, rootTakeover: Bool) {
        self.mode = mode
        self.rootTakeover = rootTakeover
    }

    public var body: some View {
        let colors = UUSAYTheme.auroraPalette(for: mode, rootTakeover: rootTakeover, scheme: scheme)
        if !reduceTransparency {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: colors[1].opacity(scheme == .dark ? 0.45 : 0.35), location: 0.55),
                    .init(color: colors[0].opacity(scheme == .dark ? 0.72 : 0.55), location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 145)
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.4), value: mode)
            .animation(.easeInOut(duration: 0.4), value: rootTakeover)
        }
    }
}

// MARK: - Breathing Thinking Dots

public struct BreathingDotsView: View {
    var color: Color = .secondary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(color: Color = .secondary) {
        self.color = color
    }

    public var body: some View {
        if reduceMotion {
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(color).frame(width: 5, height: 5)
                }
            }
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                HStack(spacing: 3.5) {
                    ForEach(0..<3, id: \.self) { idx in
                        let wave = 0.5 + 0.5 * sin(t * 4.2 - Double(idx) * 0.9)
                        Circle()
                            .fill(color.opacity(0.35 + 0.65 * wave))
                            .frame(width: 5, height: 5)
                            .scaleEffect(0.82 + 0.32 * wave)
                    }
                }
            }
        }
    }
}

// MARK: - Top Safe-Area Toast Banner

public struct ToastMessage: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let text: String
    public let isError: Bool

    public init(text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}

public struct ToastBannerView: View {
    let toast: ToastMessage

    public init(toast: ToastMessage) {
        self.toast = toast
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(toast.isError ? Color.orange : Color.accentColor)
            Text(toast.text)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .uusayGlassCapsule()
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        .padding(.horizontal, 36)
    }
}
