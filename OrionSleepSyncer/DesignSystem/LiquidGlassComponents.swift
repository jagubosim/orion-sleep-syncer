import SwiftUI

/// Ambient deep midnight backdrop with soft nocturnal aurora glows so iOS 26 Liquid Glass
/// chrome refracts real depth and luminosity.
public struct NocturnalBackdrop: View {
    public init() {}

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    NocturnalTheme.deepMidnight,
                    NocturnalTheme.twilightNavy,
                    Color(red: 0.032, green: 0.042, blue: 0.118)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    NocturnalTheme.nebulaIndigo.opacity(0.62),
                    Color.clear
                ],
                center: UnitPoint(x: 0.14, y: 0.08),
                startRadius: 20,
                endRadius: 340
            )

            RadialGradient(
                colors: [
                    NocturnalTheme.auroraCyan.opacity(0.28),
                    Color.clear
                ],
                center: UnitPoint(x: 0.88, y: 0.32),
                startRadius: 10,
                endRadius: 290
            )

            RadialGradient(
                colors: [
                    NocturnalTheme.lunarViolet.opacity(0.30),
                    Color.clear
                ],
                center: UnitPoint(x: 0.25, y: 0.86),
                startRadius: 20,
                endRadius: 320
            )
        }
        .ignoresSafeArea()
    }
}

/// Primary floating Liquid Glass panel using native iOS 26 `.glassEffect`.
public struct GlassSurfaceCard<Content: View>: View {
    private let tint: Color?
    private let cornerRadius: CGFloat
    private let padding: CGFloat
    private let content: Content

    public init(
        tint: Color? = nil,
        cornerRadius: CGFloat = 24,
        padding: CGFloat = 18,
        @ViewBuilder content: () -> Content
    ) {
        self.tint = tint
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let glass: Glass = tint.map { Glass.regular.tint($0.opacity(0.16)) } ?? .regular

        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(glass, in: shape)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.18),
                            Color.white.opacity(0.04)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
            )
    }
}

/// Compact Liquid Glass status or countdown badge.
public struct GlassPillBadge: View {
    let icon: String
    let text: String
    let tint: Color

    public init(icon: String, text: String, tint: Color) {
        self.icon = icon
        self.text = text
        self.tint = tint
    }

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .glassEffect(.regular.tint(tint.opacity(0.18)), in: Capsule())
    }
}

/// Reusable circular Liquid Glass score / progress gauge.
public struct NocturnalScoreRing: View {
    let progress: Double
    let primaryText: String
    let secondaryText: String
    let gradientColors: [Color]
    let diameter: CGFloat
    let lineWidth: CGFloat

    public init(
        progress: Double,
        primaryText: String,
        secondaryText: String,
        gradientColors: [Color] = [NocturnalTheme.stageDeep, NocturnalTheme.accentCyan, NocturnalTheme.stageREM],
        diameter: CGFloat = 104,
        lineWidth: CGFloat = 9
    ) {
        self.progress = min(1, max(0, progress))
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.gradientColors = gradientColors
        self.diameter = diameter
        self.lineWidth = lineWidth
    }

    public var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.10), lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    AngularGradient(
                        colors: gradientColors + [gradientColors.first ?? NocturnalTheme.accentCyan],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: (gradientColors.first ?? NocturnalTheme.accentCyan).opacity(0.45), radius: 8)

            VStack(spacing: 2) {
                Text(primaryText)
                    .font(.system(size: diameter * 0.28, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                Text(secondaryText)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.68))
                    .textCase(.uppercase)
                    .tracking(0.6)
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

public struct SectionEyebrow: View {
    let title: String
    let trailing: String?

    public init(_ title: String, trailing: String? = nil) {
        self.title = title
        self.trailing = trailing
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.62))
                .textCase(.uppercase)
                .tracking(1.1)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }
}
