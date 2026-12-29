import AppIntents
import SwiftUI
import UIKit
import WidgetKit

struct MgtVehicleEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let customImage: UIImage?
    let sendingSlot: String?
}

struct MgtVehicleProvider: TimelineProvider {
    func placeholder(in context: Context) -> MgtVehicleEntry {
        MgtVehicleEntry(
            date: Date(),
            snapshot: WidgetSnapshot(
                empty: false,
                title: "MG4 Electric",
                soc: 78,
                rangeKm: 312,
                targetSoc: 80,
                locked: 1,
                climateOn: 0,
                charging: false,
                gunConnected: false,
                updatedAt: Date().timeIntervalSince1970 * 1000,
                lockCommand: "unlock",
                lockLabel: "Kilidi aç",
                lockEnabled: true,
                climateCommand: "climate_on",
                climateLabel: "Klima aç",
                climateEnabled: true,
                chargeCommand: "charge_start",
                chargeLabel: "Şarjı başlat",
                chargeEnabled: true
            ),
            customImage: nil,
            sendingSlot: nil
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (MgtVehicleEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MgtVehicleEntry>) -> Void) {
        let entry = loadEntry()
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }

    private func loadEntry() -> MgtVehicleEntry {
        let store = MgtSharedStore.shared
        let snap = store.loadSnapshot()
        var custom: UIImage? = nil
        if snap.hasCustomImage == true, let vin = snap.vin, let data = store.loadVehicleImageData(for: vin) {
            custom = UIImage(data: data)
        }
        let sending = store.activeSendingState()
        let sendingSlot = (sending != nil && sending?.vin == snap.vin) ? sending?.slot : nil
        return MgtVehicleEntry(date: Date(), snapshot: snap, customImage: custom, sendingSlot: sendingSlot)
    }
}

struct MgtVehicleWidget: Widget {
    let kind: String = "MgtVehicleWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MgtVehicleProvider()) { entry in
            MgtVehicleWidgetView(entry: entry)
        }
        .configurationDisplayName("MG Takip")
        .description("Batarya, menzil ve hızlı araç kontrolleri.")
        .contentMarginsDisabled()
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .systemLarge,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline,
        ])
    }
}

private struct MgtVehicleWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MgtVehicleEntry

    private var isAccessory: Bool {
        family == .accessoryCircular || family == .accessoryRectangular || family == .accessoryInline
    }

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                smallView
            case .systemMedium:
                mediumView
            case .systemLarge:
                largeView
            case .accessoryCircular:
                accessoryCircularView
            case .accessoryRectangular:
                accessoryRectangularView
            case .accessoryInline:
                accessoryInlineView
            default:
                mediumView
            }
        }
        .containerBackground(for: .widget) {
            if isAccessory {
                Color.clear
            } else {
                CarTheme.background
            }
        }
    }

    private var snap: WidgetSnapshot { entry.snapshot }
    private var socInt: Int { Int((snap.soc ?? 0).rounded()) }
    private var socFraction: Double { min(1.0, max(0.0, (snap.soc ?? 0) / 100.0)) }

    private var progressTint: Color {
        snap.charging == true ? CarTheme.charging : CarTheme.textPrimary
    }

    private var rangeText: String {
        guard let r = snap.rangeKm, r.isFinite else { return "—" }
        return "\(Int(r.rounded())) km"
    }

    private var statusText: String {
        if snap.empty { return snap.message ?? "Uygulamayı açın" }
        if snap.charging == true {
            if let kw = snap.chargingPowerKw, kw > 0 {
                return "\(snap.isDc == true ? "DC Şarj" : "AC Şarj") · \(CarFormatters.decimal(kw, digits: 1)) kW"
            }
            return snap.isDc == true ? "DC Şarj" : "Şarj oluyor"
        }
        if snap.climateOn == 1 { return "Klima açık" }
        if snap.driving == true { return "Sürüşte" }
        return snap.locked == 1 ? "Kilitli" : (snap.locked == 0 ? "Açık" : "Hazır")
    }

    private var updatedText: String {
        guard let ts = snap.updatedAt, ts > 0 else { return "" }
        return CarFormatters.timeString(ms: ts)
    }

    private var lockStateColor: Color {
        if snap.locked == 0 { return CarTheme.warning }
        return CarTheme.textTertiary
    }

    @ViewBuilder
    private var carArtwork: some View {
        if let img = entry.customImage {
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
        } else {
            Image("mg4_hero")
                .resizable()
                .scaledToFit()
        }
    }

    // MARK: - Home Screen

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(snap.resolvedTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(CarTheme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if snap.locked == 1 {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(lockStateColor)
                } else if snap.locked == 0 {
                    Image(systemName: "lock.open.fill")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(lockStateColor)
                }
            }

            if snap.empty {
                Spacer()
                Text(snap.message ?? "Araç bağlı değil")
                    .font(.caption2)
                    .foregroundStyle(CarTheme.textTertiary)
                Spacer()
            } else {
                Spacer(minLength: 2)
                carArtwork
                    .frame(maxWidth: .infinity, maxHeight: 56)
                Spacer(minLength: 2)

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("%\(socInt)")
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textPrimary)
                    if snap.charging == true {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(CarTheme.charging)
                    }
                    Spacer(minLength: 2)
                    Text(rangeText)
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textSecondary)
                }

                ProgressView(value: socFraction)
                    .tint(progressTint)

                Text(statusText)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(snap.charging == true ? CarTheme.charging : CarTheme.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(14)
        .widgetURL(URL(string: "mgtakip://open?path=/"))
    }

    private var mediumView: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(snap.resolvedTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CarTheme.textPrimary)
                        .lineLimit(1)
                    if snap.demo == true {
                        Text("DEMO")
                            .font(.system(size: 9, weight: .semibold))
                            .tracking(0.6)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(CarTheme.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(CarTheme.hairlineStrong, lineWidth: 0.75))
                            .foregroundStyle(CarTheme.textSecondary)
                    }
                }

                if snap.empty {
                    Spacer()
                    Text(snap.message ?? "Uygulamayı açıp aracınızı bağlayın.")
                        .font(.caption)
                        .foregroundStyle(CarTheme.textSecondary)
                    Spacer()
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("%\(socInt)")
                            .font(.title.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.textPrimary)
                        if snap.charging == true {
                            Image(systemName: "bolt.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(CarTheme.charging)
                        }
                        Text(rangeText)
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.textSecondary)
                    }

                    ProgressView(value: socFraction)
                        .tint(progressTint)

                    HStack(spacing: 4) {
                        Text(statusText)
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(snap.charging == true ? CarTheme.charging : CarTheme.textSecondary)
                            .lineLimit(1)
                        if !updatedText.isEmpty {
                            Text("· \(updatedText)")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(CarTheme.textTertiary)
                        }
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 8) {
                        quickActionButton(
                            slot: "lock",
                            command: snap.lockCommand ?? (snap.locked == 1 ? "unlock" : "lock"),
                            systemImage: snap.locked == 1 ? "lock.fill" : "lock.open.fill",
                            accentColor: snap.locked == 0 ? CarTheme.warning : nil,
                            enabled: snap.lockEnabled ?? true
                        )
                        quickActionButton(
                            slot: "climate",
                            command: snap.climateCommand ?? (snap.climateOn == 1 ? "climate_off" : "climate_on"),
                            systemImage: "fan",
                            accentColor: snap.climateOn == 1 ? CarTheme.heating : nil,
                            enabled: snap.climateEnabled ?? true
                        )
                        quickActionButton(
                            slot: "charge",
                            command: snap.chargeCommand ?? (snap.charging == true ? "charge_stop" : "charge_start"),
                            systemImage: "bolt.fill",
                            accentColor: snap.charging == true ? CarTheme.charging : nil,
                            enabled: snap.chargeEnabled ?? true
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !snap.empty {
                carArtwork
                    .frame(width: 126)
            }
        }
        .padding(16)
        .widgetURL(URL(string: "mgtakip://open?path=/"))
    }

    private var largeView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(snap.resolvedTitle)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(CarTheme.textPrimary)
                        .lineLimit(1)
                    Text(statusText + (updatedText.isEmpty ? "" : " · \(updatedText)"))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(snap.charging == true ? CarTheme.charging : CarTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                if snap.charging == true, let eta = snap.etaLabel {
                    Text("Bitiş \(eta)")
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(CarTheme.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(CarTheme.charging.opacity(0.45), lineWidth: 1))
                        .foregroundStyle(CarTheme.charging)
                } else if snap.locked == 0 {
                    Image(systemName: "lock.open.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(CarTheme.warning)
                } else if snap.locked == 1 {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(CarTheme.textTertiary)
                }
            }

            if snap.empty {
                Spacer()
                Text(snap.message ?? "Uygulamayı açıp hesabınıza giriş yapın.")
                    .font(.subheadline)
                    .foregroundStyle(CarTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                Spacer(minLength: 4)
                carArtwork
                    .frame(maxWidth: .infinity, maxHeight: 136)
                Spacer(minLength: 4)

                HStack(alignment: .firstTextBaseline) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("%\(socInt)")
                            .font(.system(size: 38, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.textPrimary)
                        if snap.charging == true {
                            Image(systemName: "bolt.fill")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(CarTheme.charging)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(rangeText)
                            .font(.title3.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.textPrimary)
                        if let target = snap.targetSoc {
                            Text("Hedef %\(Int(target.rounded()))")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(CarTheme.textTertiary)
                        }
                    }
                }

                ProgressView(value: socFraction)
                    .tint(progressTint)

                HStack(spacing: 10) {
                    labeledActionButton(
                        slot: "lock",
                        command: snap.lockCommand ?? (snap.locked == 1 ? "unlock" : "lock"),
                        label: snap.lockLabel ?? (snap.locked == 1 ? "Kilidi aç" : "Kilitle"),
                        systemImage: snap.locked == 1 ? "lock.fill" : "lock.open.fill",
                        accentColor: snap.locked == 0 ? CarTheme.warning : nil,
                        enabled: snap.lockEnabled ?? true
                    )
                    labeledActionButton(
                        slot: "climate",
                        command: snap.climateCommand ?? (snap.climateOn == 1 ? "climate_off" : "climate_on"),
                        label: snap.climateLabel ?? (snap.climateOn == 1 ? "Klima kapat" : "Klima aç"),
                        systemImage: "fan",
                        accentColor: snap.climateOn == 1 ? CarTheme.heating : nil,
                        enabled: snap.climateEnabled ?? true
                    )
                    labeledActionButton(
                        slot: "charge",
                        command: snap.chargeCommand ?? (snap.charging == true ? "charge_stop" : "charge_start"),
                        label: snap.chargeLabel ?? (snap.charging == true ? "Durdur" : "Şarj başlat"),
                        systemImage: "bolt.fill",
                        accentColor: snap.charging == true ? CarTheme.charging : nil,
                        enabled: snap.chargeEnabled ?? true
                    )
                }
            }
        }
        .padding(18)
        .widgetURL(URL(string: "mgtakip://open?path=/"))
    }

    private func quickActionButton(
        slot: String,
        command: String,
        systemImage: String,
        accentColor: Color?,
        enabled: Bool
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let isSending = entry.sendingSlot == slot
        let foreground = accentColor ?? (enabled ? CarTheme.textPrimary : CarTheme.textTertiary)
        let borderColor = accentColor?.opacity(0.45) ?? CarTheme.hairline

        return Button(intent: MgtWidgetCommandIntent(vin: snap.vin, command: command, slot: slot)) {
            Group {
                if isSending {
                    ProgressView()
                        .tint(CarTheme.textPrimary)
                        .scaleEffect(0.75)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(foreground)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 34)
            .background(accentColor == nil ? CarTheme.surface : CarTheme.surfacePressed, in: shape)
            .overlay(shape.strokeBorder(borderColor, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func labeledActionButton(
        slot: String,
        command: String,
        label: String,
        systemImage: String,
        accentColor: Color?,
        enabled: Bool
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let isSending = entry.sendingSlot == slot
        let iconColor = accentColor ?? (enabled ? CarTheme.textPrimary : CarTheme.textTertiary)
        let textColor = accentColor ?? (enabled ? CarTheme.textSecondary : CarTheme.textTertiary)
        let borderColor = accentColor?.opacity(0.45) ?? CarTheme.hairline

        return Button(intent: MgtWidgetCommandIntent(vin: snap.vin, command: command, slot: slot)) {
            VStack(spacing: 5) {
                if isSending {
                    ProgressView()
                        .tint(CarTheme.textPrimary)
                        .scaleEffect(0.8)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(iconColor)
                }
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(textColor)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(accentColor == nil ? CarTheme.surface : CarTheme.surfacePressed, in: shape)
            .overlay(shape.strokeBorder(borderColor, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: - Lock Screen Accessories

    private var accessoryCircularView: some View {
        ZStack {
            AccessoryWidgetBackground()
            Gauge(value: socFraction) {
                Image(systemName: snap.charging == true ? "bolt.fill" : "car.fill")
                    .font(.system(size: 10, weight: .semibold))
            } currentValueLabel: {
                Text(snap.empty ? "—" : "\(socInt)")
                    .font(.system(size: 16, weight: .bold))
                    .monospacedDigit()
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(snap.charging == true ? CarTheme.charging : .white)
        }
        .widgetURL(URL(string: "mgtakip://open?path=/"))
    }

    private var accessoryRectangularView: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: snap.charging == true ? "bolt.fill" : "car.fill")
                    .font(.caption)
                Text(snap.resolvedTitle)
                    .font(.headline)
                    .lineLimit(1)
            }
            if snap.empty {
                Text("Uygulamayı açın")
                    .font(.caption)
            } else {
                Text("%\(socInt) · \(rangeText)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                ProgressView(value: socFraction)
                Text(statusText)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .widgetURL(URL(string: "mgtakip://open?path=/"))
    }

    private var accessoryInlineView: some View {
        Label(
            snap.empty ? snap.resolvedTitle : "\(snap.resolvedTitle) %\(socInt) · \(rangeText)",
            systemImage: snap.charging == true ? "bolt.fill" : "car.fill"
        )
        .monospacedDigit()
        .widgetURL(URL(string: "mgtakip://open?path=/"))
    }
}
