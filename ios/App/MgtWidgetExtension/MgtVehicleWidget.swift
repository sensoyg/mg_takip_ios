import AppIntents
import SwiftUI
import UIKit
import WidgetKit

private extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = (int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 3:
            (r, g, b) = ((int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        default:
            (r, g, b) = (53, 211, 153)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }
}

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
                .containerBackground(for: .widget) {
                    Color(hex: "#0A0E14")
                }
        }
        .configurationDisplayName("MG Takip")
        .description("Batarya, menzil ve hızlı araç kontrolleri.")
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

    var body: some View {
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

    private var snap: WidgetSnapshot { entry.snapshot }
    private var accent: Color { snap.charging == true ? Color(hex: "#35D399") : Color(hex: "#3DDC97") }
    private var socInt: Int { Int((snap.soc ?? 0).rounded()) }
    private var socFraction: Double { min(1.0, max(0.0, (snap.soc ?? 0) / 100.0)) }
    private var rangeText: String {
        guard let r = snap.rangeKm, r.isFinite else { return "—" }
        return "\(Int(r.rounded())) km"
    }
    private var statusText: String {
        if snap.empty { return snap.message ?? "Uygulamayı açın" }
        if snap.charging == true {
            if let kw = snap.chargingPowerKw, kw > 0 {
                return String(format: "%@ · %.1f kW", snap.isDc == true ? "DC Şarj" : "AC Şarj", kw)
            }
            return snap.isDc == true ? "DC Şarj" : "Şarj oluyor"
        }
        if snap.climateOn == 1 { return "Klima açık" }
        if snap.driving == true { return "Sürüşte" }
        return snap.locked == 1 ? "Kilitli" : (snap.locked == 0 ? "Açık" : "Hazır")
    }
    private var updatedText: String {
        guard let ts = snap.updatedAt, ts > 0 else { return "" }
        let date = Date(timeIntervalSince1970: ts / 1000.0)
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    @ViewBuilder
    private var carArtwork: some View {
        if let img = entry.customImage {
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
        } else {
            ZStack {
                Image("mg4_hero")
                    .resizable()
                    .scaledToFit()
                Image("mg4_hero_paint")
                    .resizable()
                    .renderingMode(.template)
                    .foregroundStyle(Color(hex: snap.colourHex ?? "#C8D0DC"))
                    .blendMode(.multiply)
                    .scaledToFit()
                Image("mg4_hero_glow")
                    .resizable()
                    .scaledToFit()
                    .opacity(0.65)
            }
        }
    }

    // MARK: - Home Screen

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(snap.title ?? "MG Takip")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                Spacer()
                if snap.locked == 1 {
                    Image(systemName: "lock.fill")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.65))
                } else if snap.locked == 0 {
                    Image(systemName: "lock.open.fill")
                        .font(.caption2)
                        .foregroundStyle(Color(hex: "#FBBF24"))
                }
            }

            if snap.empty {
                Spacer()
                Text(snap.message ?? "Araç bağlı değil")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.65))
                Spacer()
            } else {
                carArtwork
                    .frame(maxWidth: .infinity, maxHeight: 54)

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("%\(socInt)")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                    if snap.charging == true {
                        Image(systemName: "bolt.fill")
                            .font(.caption)
                            .foregroundStyle(accent)
                    }
                    Spacer()
                    Text(rangeText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.75))
                }

                ProgressView(value: socFraction)
                    .tint(accent)

                Text(statusText)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
        }
        .padding(12)
        .widgetURL(URL(string: "mgtakip://open?path=/"))
    }

    private var mediumView: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text(snap.title ?? "MG Takip")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if snap.demo == true {
                        Text("DEMO")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.white.opacity(0.14), in: Capsule())
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }

                if snap.empty {
                    Text(snap.message ?? "Uygulamayı açıp aracınızı bağlayın.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("%\(socInt)")
                            .font(.title.weight(.bold))
                            .foregroundStyle(.white)
                        if snap.charging == true {
                            Image(systemName: "bolt.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(accent)
                        }
                        Text(rangeText)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.75))
                    }

                    ProgressView(value: socFraction)
                        .tint(accent)

                    HStack(spacing: 6) {
                        Text(statusText)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                        if !updatedText.isEmpty {
                            Text("· \(updatedText)")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.45))
                        }
                    }

                    Spacer(minLength: 2)

                    HStack(spacing: 8) {
                        quickActionButton(
                            slot: "lock",
                            command: snap.lockCommand ?? (snap.locked == 1 ? "unlock" : "lock"),
                            systemImage: snap.locked == 1 ? "lock.fill" : "lock.open.fill",
                            active: snap.locked == 1,
                            enabled: snap.lockEnabled ?? true
                        )
                        quickActionButton(
                            slot: "climate",
                            command: snap.climateCommand ?? (snap.climateOn == 1 ? "climate_off" : "climate_on"),
                            systemImage: "fan.fill",
                            active: snap.climateOn == 1,
                            enabled: snap.climateEnabled ?? true
                        )
                        quickActionButton(
                            slot: "charge",
                            command: snap.chargeCommand ?? (snap.charging == true ? "charge_stop" : "charge_start"),
                            systemImage: "bolt.fill",
                            active: snap.charging == true,
                            enabled: snap.chargeEnabled ?? true
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !snap.empty {
                carArtwork
                    .frame(width: 122)
            }
        }
        .padding(14)
        .widgetURL(URL(string: "mgtakip://open?path=/"))
    }

    private var largeView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(snap.title ?? "MG Takip")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(statusText + (updatedText.isEmpty ? "" : " · \(updatedText)"))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                }
                Spacer()
                if snap.charging == true, let eta = snap.etaLabel {
                    Text("Bitiş \(eta)")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(accent.opacity(0.18), in: Capsule())
                        .foregroundStyle(accent)
                }
            }

            if snap.empty {
                Spacer()
                Text(snap.message ?? "Uygulamayı açıp hesabınıza giriş yapın.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                carArtwork
                    .frame(maxWidth: .infinity, maxHeight: 130)
                    .padding(.vertical, 4)

                HStack(alignment: .firstTextBaseline) {
                    Text("%\(socInt)")
                        .font(.system(size: 38, weight: .bold))
                        .foregroundStyle(.white)
                    if snap.charging == true {
                        Image(systemName: "bolt.fill")
                            .foregroundStyle(accent)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(rangeText)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                        if let target = snap.targetSoc {
                            Text("Hedef %\(Int(target.rounded()))")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }
                }

                ProgressView(value: socFraction)
                    .tint(accent)

                Spacer(minLength: 4)

                HStack(spacing: 10) {
                    labeledActionButton(
                        slot: "lock",
                        command: snap.lockCommand ?? (snap.locked == 1 ? "unlock" : "lock"),
                        label: snap.lockLabel ?? (snap.locked == 1 ? "Kilidi aç" : "Kilitle"),
                        systemImage: snap.locked == 1 ? "lock.fill" : "lock.open.fill",
                        active: snap.locked == 1,
                        enabled: snap.lockEnabled ?? true
                    )
                    labeledActionButton(
                        slot: "climate",
                        command: snap.climateCommand ?? (snap.climateOn == 1 ? "climate_off" : "climate_on"),
                        label: snap.climateLabel ?? (snap.climateOn == 1 ? "Klima kapat" : "Klima aç"),
                        systemImage: "fan.fill",
                        active: snap.climateOn == 1,
                        enabled: snap.climateEnabled ?? true
                    )
                    labeledActionButton(
                        slot: "charge",
                        command: snap.chargeCommand ?? (snap.charging == true ? "charge_stop" : "charge_start"),
                        label: snap.chargeLabel ?? (snap.charging == true ? "Durdur" : "Şarj başlat"),
                        systemImage: "bolt.fill",
                        active: snap.charging == true,
                        enabled: snap.chargeEnabled ?? true
                    )
                }
            }
        }
        .padding(16)
        .widgetURL(URL(string: "mgtakip://open?path=/"))
    }

    private func quickActionButton(
        slot: String,
        command: String,
        systemImage: String,
        active: Bool,
        enabled: Bool
    ) -> some View {
        Button(intent: MgtWidgetCommandIntent(vin: snap.vin, command: command, slot: slot)) {
            Group {
                if entry.sendingSlot == slot {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(0.75)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(active ? Color(hex: "#0A0E14") : .white.opacity(enabled ? 0.92 : 0.4))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(
                active ? accent : Color.white.opacity(0.10),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func labeledActionButton(
        slot: String,
        command: String,
        label: String,
        systemImage: String,
        active: Bool,
        enabled: Bool
    ) -> some View {
        Button(intent: MgtWidgetCommandIntent(vin: snap.vin, command: command, slot: slot)) {
            VStack(spacing: 4) {
                if entry.sendingSlot == slot {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(0.8)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                }
                Text(label)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(active ? Color(hex: "#0A0E14") : .white.opacity(enabled ? 0.92 : 0.4))
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                active ? accent : Color.white.opacity(0.10),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: - Lock Screen Accessories

    private var accessoryCircularView: some View {
        Gauge(value: socFraction) {
            Image(systemName: snap.charging == true ? "bolt.fill" : "car.fill")
        } currentValueLabel: {
            Text(snap.empty ? "—" : "\(socInt)")
                .font(.system(.body, design: .rounded).weight(.bold))
        }
        .gaugeStyle(.accessoryCircular)
        .widgetURL(URL(string: "mgtakip://open?path=/"))
    }

    private var accessoryRectangularView: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: snap.charging == true ? "bolt.fill" : "car.fill")
                Text(snap.title ?? "MG Takip")
                    .font(.headline)
                    .lineLimit(1)
            }
            if snap.empty {
                Text("Uygulamayı açın")
                    .font(.caption)
            } else {
                Text("%\(socInt) · \(rangeText)")
                    .font(.subheadline.weight(.semibold))
                ProgressView(value: socFraction)
                Text(statusText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .widgetURL(URL(string: "mgtakip://open?path=/"))
    }

    private var accessoryInlineView: some View {
        Label(
            snap.empty ? "MG Takip" : "MG %\(socInt) · \(rangeText)",
            systemImage: snap.charging == true ? "bolt.fill" : "car.fill"
        )
        .widgetURL(URL(string: "mgtakip://open?path=/"))
    }
}
