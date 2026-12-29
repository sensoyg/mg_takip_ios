import SwiftUI

/// Shared minimalist Tesla/Rivian-inspired design tokens used by both the main
/// SwiftUI app and `MgtWidgetExtension`.
public enum CarTheme {
    // MARK: - Monochrome OLED Palette
    public static let background = Color.black // #000000
    public static let surface = Color(red: 22.0 / 255.0, green: 22.0 / 255.0, blue: 24.0 / 255.0) // #161618
    public static let surfacePressed = Color(red: 34.0 / 255.0, green: 34.0 / 255.0, blue: 38.0 / 255.0)
    public static let hairline = Color.white.opacity(0.08)
    public static let hairlineStrong = Color.white.opacity(0.14)

    public static let textPrimary = Color.white
    public static let textSecondary = Color.white.opacity(0.60)
    public static let textTertiary = Color.white.opacity(0.36)

    // MARK: - Semantic Hardware-State-Only Accents
    public static let charging = Color(red: 48.0 / 255.0, green: 209.0 / 255.0, blue: 88.0 / 255.0) // #30D158
    public static let heating = Color(red: 255.0 / 255.0, green: 107.0 / 255.0, blue: 44.0 / 255.0) // #FF6B2C
    public static let cooling = Color(red: 90.0 / 255.0, green: 200.0 / 255.0, blue: 250.0 / 255.0) // #5AC8FA
    public static let warning = Color(red: 255.0 / 255.0, green: 69.0 / 255.0, blue: 58.0 / 255.0) // #FF453A

    // MARK: - Motion
    public static let spring = Animation.spring(response: 0.34, dampingFraction: 0.85)
    public static let quickSpring = Animation.spring(response: 0.25, dampingFraction: 0.88)

    // MARK: - Semantic Helper
    /// Returns the appropriate climate tint ONLY when climate is actively running.
    public static func climateTint(targetC: Double, interiorC: Double?, exteriorC: Double?) -> Color {
        if let ambient = interiorC ?? exteriorC {
            return targetC < ambient - 0.5 ? cooling : heating
        }
        return targetC <= 20 ? cooling : heating
    }
}

/// Matte charcoal surface (#161618) with a physical 1-pixel translucent white border (8% opacity).
public struct CarSurfaceModifier: ViewModifier {
    public var cornerRadius: CGFloat
    public var isHighlighted: Bool
    public var strokeColor: Color?

    @Environment(\.displayScale) private var displayScale

    public init(cornerRadius: CGFloat = 16, isHighlighted: Bool = false, strokeColor: Color? = nil) {
        self.cornerRadius = cornerRadius
        self.isHighlighted = isHighlighted
        self.strokeColor = strokeColor
    }

    public func body(content: Content) -> some View {
        let pixel = 1.0 / max(1.0, displayScale)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(isHighlighted ? CarTheme.surfacePressed : CarTheme.surface, in: shape)
            .overlay(
                shape.strokeBorder(strokeColor ?? CarTheme.hairline, lineWidth: pixel)
            )
    }
}

public extension View {
    func carSurface(
        cornerRadius: CGFloat = 16,
        highlighted: Bool = false,
        strokeColor: Color? = nil
    ) -> some View {
        modifier(
            CarSurfaceModifier(
                cornerRadius: cornerRadius,
                isHighlighted: highlighted,
                strokeColor: strokeColor
            )
        )
    }

    /// Subtle, eye-friendly native iOS 26 Liquid Glass card.
    /// Uses genuine `.glassEffect` on iOS 26+ (no frosted replacement),
    /// falling back to clean OLED `CarTheme.surface` only on iOS 17–18.
    func carLiquidGlassCard(
        cornerRadius: CGFloat = 16,
        interactive: Bool = true
    ) -> some View {
        modifier(
            CarLiquidGlassCardModifier(
                cornerRadius: cornerRadius,
                interactive: interactive
            )
        )
    }
}

public struct CarLiquidGlassCardModifier: ViewModifier {
    public var cornerRadius: CGFloat
    public var interactive: Bool

    public init(cornerRadius: CGFloat = 16, interactive: Bool = true) {
        self.cornerRadius = cornerRadius
        self.interactive = interactive
    }

    public func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .glassEffect(
                    interactive
                        ? .regular.tint(Color.white.opacity(0.03)).interactive()
                        : .regular.tint(Color.white.opacity(0.03)),
                    in: .rect(cornerRadius: cornerRadius)
                )
        } else {
            content
                .modifier(CarSurfaceModifier(cornerRadius: cornerRadius))
        }
    }
}

public struct CarGlassGroup<Content: View>: View {
    private let spacing: CGFloat
    @ViewBuilder private let content: Content

    public init(spacing: CGFloat = 10, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

/// Thin monochrome or semantic divider matching the iOS hairline scale.
public struct CarHairline: View {
    @Environment(\.displayScale) private var displayScale
    private let color: Color

    public init(color: Color = CarTheme.hairline) {
        self.color = color
    }

    public var body: some View {
        Rectangle()
            .fill(color)
            .frame(height: 1.0 / max(1.0, displayScale))
    }
}

/// Cached formatters so SwiftUI/WidgetKit view bodies never allocate DateFormatters.
public enum CarFormatters {
    private static let trLocale = Locale(identifier: "tr_TR")

    public static let timeHHmm: DateFormatter = {
        let f = DateFormatter()
        f.locale = trLocale
        f.dateFormat = "HH:mm"
        return f
    }()

    public static let dayMonth: DateFormatter = {
        let f = DateFormatter()
        f.locale = trLocale
        f.dateFormat = "d MMM"
        return f
    }()

    public static let dayMonthTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = trLocale
        f.dateFormat = "d MMM HH:mm"
        return f
    }()

    public static let weekdayDayMonth: DateFormatter = {
        let f = DateFormatter()
        f.locale = trLocale
        f.dateFormat = "d MMMM, EEEE"
        return f
    }()

    public static let monthYear: DateFormatter = {
        let f = DateFormatter()
        f.locale = trLocale
        f.dateFormat = "LLLL yyyy"
        return f
    }()

    public static let tryCurrency: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = trLocale
        f.numberStyle = .currency
        f.currencyCode = "TRY"
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()

    public static func timeString(ms: Double?) -> String {
        guard let ms, ms > 0 else { return "—" }
        return timeHHmm.string(from: Date(timeIntervalSince1970: ms / 1000.0))
    }

    public static func decimal(_ value: Double?, digits: Int = 1) -> String {
        guard let value, value.isFinite else { return "—" }
        let s = String(format: "%.\(digits)f", value)
        return s.replacingOccurrences(of: ".", with: ",")
    }

    public static func durationMinutes(_ minutes: Double?) -> String {
        guard let minutes, minutes.isFinite, minutes >= 0 else { return "—" }
        let total = Int(minutes.rounded())
        let h = total / 60
        let m = total % 60
        if h <= 0 { return "\(m) dk" }
        if m == 0 { return "\(h) sa" }
        return "\(h) sa \(m) dk"
    }

    public static func distanceMeters(_ meters: Double) -> String {
        if meters < 1000 {
            return "\(Int(meters.rounded())) m"
        }
        return "\(decimal(meters / 1000.0, digits: 1)) km"
    }

    public static func relativeMinutes(fromMs ms: Double?, nowMs: Double = Date().timeIntervalSince1970 * 1000.0) -> String {
        guard let ms, ms > 0 else { return "—" }
        let diffSec = Int(((nowMs - ms) / 1000.0).rounded())
        if diffSec < 0 {
            let aheadMin = max(1, Int((Double(-diffSec) / 60.0).rounded()))
            if aheadMin < 60 { return "\(aheadMin) dk sonra" }
            return "\(aheadMin / 60) sa sonra"
        }
        if diffSec < 45 { return "az önce" }
        let min = diffSec / 60
        if min < 60 { return "\(min) dk önce" }
        let hrs = min / 60
        if hrs < 24 { return "\(hrs) sa önce" }
        return "\(hrs / 24) gün önce"
    }
}
