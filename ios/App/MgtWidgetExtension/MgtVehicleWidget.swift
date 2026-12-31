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
        let store = MgtSharedStore.shared
        let cachedEntry = loadEntry()
        guard let session = store.loadSession(),
              session.mode == "server",
              !session.demo,
              !session.accountToken.isEmpty else {
            let minutes = cachedEntry.snapshot.charging == true ? 5 : 15
            let nextUpdate = Calendar.current.date(byAdding: .minute, value: minutes, to: Date()) ?? Date().addingTimeInterval(Double(minutes * 60))
            completion(Timeline(entries: [cachedEntry], policy: .after(nextUpdate)))
            return
        }

        Task {
            var entry = cachedEntry
            let client = MgtServerClient(serverUrl: session.effectiveServerUrl, token: session.accountToken)
            if let overview = try? await client.fetchOverviewQuick(vin: session.vin.isEmpty ? nil : session.vin, timeoutSeconds: 8) {
                let updatedSnap = Self.mergeOverview(overview, into: cachedEntry.snapshot, session: session)
                store.saveSnapshot(updatedSnap)
                store.setLastBackgroundRefreshAt(Date().timeIntervalSince1970 * 1000.0)
                MgtLiveActivityManager.sync(with: updatedSnap)
                entry = loadEntry()
            }
            let minutes = entry.snapshot.charging == true ? 5 : 15
            let nextUpdate = Calendar.current.date(byAdding: .minute, value: minutes, to: Date()) ?? Date().addingTimeInterval(Double(minutes * 60))
            completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
        }
    }

    private static func mergeOverview(
        _ overview: MgtServerOverview,
        into current: WidgetSnapshot,
        session: BackgroundSessionConfig
    ) -> WidgetSnapshot {
        var snap = current
        let s = overview.latestSample
        let hz = overview.latest1hz
        let activeVin = overview.activeVin ?? s?.vin ?? hz?.vin ?? (session.vin.isEmpty ? snap.vin : session.vin)
        let matchingVehicle = overview.vehicles.first { $0.vin == activeVin } ?? overview.vehicles.first

        snap.empty = (s == nil && hz == nil && matchingVehicle == nil) ? current.empty : false
        if let activeVin, !activeVin.isEmpty { snap.vin = activeVin }
        if let title = matchingVehicle?.name?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            snap.title = title
        } else if (snap.title ?? "").isEmpty, !session.vehicleTitle.isEmpty {
            snap.title = session.vehicleTitle
        }

        let sTs = s?.ts ?? 0
        let hzTs = hz?.ts ?? 0
        let hzIsNewer = hzTs > sTs

        if let soc = hzIsNewer ? (hz?.soc ?? s?.soc) : (s?.soc ?? hz?.soc) {
            snap.soc = soc
        }
        if let range = hzIsNewer ? (hz?.rangeKm ?? s?.rangeKm) : (s?.rangeKm ?? hz?.rangeKm) {
            snap.rangeKm = range
        }
        if let target = s?.targetSoc {
            snap.targetSoc = target
        }
        if let locked = s?.locked {
            snap.locked = locked
            snap.lockCommand = locked == 1 ? "unlock" : "lock"
            snap.lockLabel = locked == 1 ? "Kilidi aç" : "Kilitle"
        }
        if let climate = s?.climateOn {
            snap.climateOn = climate
            snap.climateCommand = climate == 1 ? "climate_off" : "climate_on"
            snap.climateLabel = climate == 1 ? "Klima kapat" : "Klima aç"
        }

        let rawCharging = hzIsNewer ? (hz?.charging ?? s?.charging) : (s?.charging ?? hz?.charging)
        if let rawCharging, rawCharging == 0 || rawCharging == 1 {
            let isChg = rawCharging == 1
            snap.charging = isChg
            snap.chargeCommand = isChg ? "charge_stop" : "charge_start"
            snap.chargeLabel = isChg ? "Şarjı durdur" : "Şarjı başlat"
            if !isChg {
                snap.chargingPowerKw = 0
                snap.chargeRemainingMin = nil
                snap.etaLabel = nil
            }
        }
        if let gun = s?.gunConnected, gun == 0 || gun == 1 {
            snap.gunConnected = gun == 1
        }
        if snap.charging == true {
            if let hzPow = hz?.powerKw, hzIsNewer {
                snap.chargingPowerKw = abs(hzPow)
            } else if let sPow = s?.chargingPowerKw {
                snap.chargingPowerKw = abs(sPow)
            }
            if let rem = s?.chargeRemainingMin, rem > 0 {
                snap.chargeRemainingMin = rem
                let eta = Date().addingTimeInterval(rem * 60)
                let f = DateFormatter()
                f.dateFormat = "HH:mm"
                snap.etaLabel = f.string(from: eta)
            }
        }
        if let isDc = hz?.isDc, hzIsNewer {
            snap.isDc = isDc == 1
        } else if let code = s?.chargeCode {
            snap.isDc = code == 10 || code == 11 || code == 12
        }
        if let speed = hzIsNewer ? (hz?.speedKmh ?? s?.speedKmh) : (s?.speedKmh ?? hz?.speedKmh) {
            snap.driving = speed > 1.0
        }
        let newestTs = max(sTs, hzTs)
        snap.updatedAt = newestTs > 0 ? newestTs : (Date().timeIntervalSince1970 * 1000.0)
        return snap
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
                    .frame(maxWidth: .infinity, maxHeight: 64)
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
        VStack(spacing: 10) {
            if snap.empty {
                HStack(spacing: 6) {
                    Text(snap.resolvedTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CarTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                }
                Spacer()
                Text(snap.message ?? "Uygulamayı açıp aracınızı bağlayın.")
                    .font(.caption)
                    .foregroundStyle(CarTheme.textSecondary)
                Spacer()
            } else {
                HStack(alignment: .center, spacing: 6) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Text(snap.resolvedTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(CarTheme.textPrimary)
                                .lineLimit(1)
                            if snap.demo == true {
                                Text("DEMO")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .tracking(0.5)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(CarTheme.surface, in: Capsule())
                                    .overlay(Capsule().strokeBorder(CarTheme.hairlineStrong, lineWidth: 0.75))
                                    .foregroundStyle(CarTheme.textSecondary)
                            }
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text("%\(socInt)")
                                .font(.title2.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(CarTheme.textPrimary)
                            if snap.charging == true {
                                Image(systemName: "bolt.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(CarTheme.charging)
                            }
                            Text(rangeText)
                                .font(.footnote.weight(.medium))
                                .monospacedDigit()
                                .foregroundStyle(CarTheme.textSecondary)
                                .lineLimit(1)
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
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(minWidth: 118, maxWidth: 142, alignment: .leading)
                    .layoutPriority(1)

                    carArtwork
                        .frame(maxWidth: .infinity, maxHeight: 94, alignment: .trailing)
                }
                .frame(maxHeight: .infinity)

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
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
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
                    .frame(maxWidth: .infinity, maxHeight: 154)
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
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(foreground)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 36)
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
        let isCharging = snap.charging == true
        let arcColor: Color = isCharging ? CarTheme.charging : .primary
        let carWidth: CGFloat = 30
        let carHeight: CGFloat = carWidth / 1.38

        return ZStack {
            AccessoryWidgetBackground()

            Circle()
                .stroke(Color.primary.opacity(0.28), lineWidth: 5.5)
                .padding(3)

            Circle()
                .trim(from: 0, to: snap.empty ? 0 : socFraction)
                .stroke(
                    arcColor,
                    style: StrokeStyle(lineWidth: 5.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .padding(3)
                .widgetAccentable()

            MG4FrontSilhouetteShape()
                .fill(Color.primary, style: FillStyle(eoFill: true))
                .frame(width: carWidth, height: carHeight)
                .offset(y: isCharging ? -2 : 0)

            if isCharging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(CarTheme.charging)
                    .offset(y: carHeight * 0.45)
                    .widgetAccentable()
            }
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

/// Symmetrical MG4 EV front silhouette drawn with even-odd cutouts so the
/// windshield and signature angled headlights remain transparent across all
/// iOS Lock Screen vibrant/accented rendering modes.
private struct MG4FrontSilhouetteShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * w, y: rect.minY + y * h)
        }
        func mpt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (1.0 - x) * w, y: rect.minY + y * h)
        }

        var path = Path()

        // 1. Outer body contour (top center -> left side -> underbody -> mirrored right side)
        path.move(to: pt(0.50, 0.08))
        path.addCurve(to: pt(0.215, 0.165), control1: pt(0.36, 0.08), control2: pt(0.26, 0.095))
        path.addCurve(to: pt(0.145, 0.355), control1: pt(0.18, 0.225), control2: pt(0.155, 0.305))
        path.addLine(to: pt(0.115, 0.345))
        path.addCurve(to: pt(0.045, 0.372), control1: pt(0.065, 0.335), control2: pt(0.045, 0.345))
        path.addCurve(to: pt(0.105, 0.408), control1: pt(0.045, 0.398), control2: pt(0.065, 0.408))
        path.addLine(to: pt(0.130, 0.405))
        path.addCurve(to: pt(0.065, 0.590), control1: pt(0.095, 0.445), control2: pt(0.070, 0.505))
        path.addCurve(to: pt(0.080, 0.805), control1: pt(0.060, 0.665), control2: pt(0.064, 0.755))
        path.addLine(to: pt(0.080, 0.905))
        path.addQuadCurve(to: pt(0.125, 0.950), control: pt(0.080, 0.950))
        path.addLine(to: pt(0.205, 0.950))
        path.addQuadCurve(to: pt(0.248, 0.905), control: pt(0.245, 0.950))
        path.addLine(to: pt(0.252, 0.835))
        path.addLine(to: pt(0.50, 0.835))
        // Right half (exact mirror in reverse)
        path.addLine(to: mpt(0.252, 0.835))
        path.addLine(to: mpt(0.248, 0.905))
        path.addQuadCurve(to: mpt(0.205, 0.950), control: mpt(0.245, 0.950))
        path.addLine(to: mpt(0.125, 0.950))
        path.addQuadCurve(to: mpt(0.080, 0.905), control: mpt(0.080, 0.950))
        path.addLine(to: mpt(0.080, 0.805))
        path.addCurve(to: mpt(0.065, 0.590), control1: mpt(0.064, 0.755), control2: mpt(0.060, 0.665))
        path.addCurve(to: mpt(0.130, 0.405), control1: mpt(0.070, 0.505), control2: mpt(0.095, 0.445))
        path.addLine(to: mpt(0.105, 0.408))
        path.addCurve(to: mpt(0.045, 0.372), control1: mpt(0.065, 0.408), control2: mpt(0.045, 0.398))
        path.addCurve(to: mpt(0.115, 0.345), control1: mpt(0.045, 0.345), control2: mpt(0.065, 0.335))
        path.addLine(to: mpt(0.145, 0.355))
        path.addCurve(to: mpt(0.215, 0.165), control1: mpt(0.155, 0.305), control2: mpt(0.18, 0.225))
        path.addCurve(to: pt(0.50, 0.08), control1: mpt(0.26, 0.095), control2: mpt(0.36, 0.08))
        path.closeSubpath()

        // 2. Windshield cutout (even-odd)
        path.move(to: pt(0.50, 0.155))
        path.addCurve(to: pt(0.250, 0.215), control1: pt(0.37, 0.155), control2: pt(0.285, 0.165))
        path.addCurve(to: pt(0.185, 0.362), control1: pt(0.222, 0.258), control2: pt(0.198, 0.320))
        path.addQuadCurve(to: pt(0.218, 0.400), control: pt(0.175, 0.398))
        path.addCurve(to: pt(0.50, 0.382), control1: pt(0.31, 0.388), control2: pt(0.41, 0.382))
        path.addCurve(to: mpt(0.218, 0.400), control1: mpt(0.41, 0.382), control2: mpt(0.31, 0.388))
        path.addQuadCurve(to: mpt(0.185, 0.362), control: mpt(0.175, 0.398))
        path.addCurve(to: mpt(0.250, 0.215), control1: mpt(0.198, 0.320), control2: mpt(0.222, 0.258))
        path.addCurve(to: pt(0.50, 0.155), control1: mpt(0.285, 0.165), control2: mpt(0.37, 0.155))
        path.closeSubpath()

        // 3. Left MG4 sharp LED headlight cutout
        path.move(to: pt(0.115, 0.502))
        path.addCurve(to: pt(0.332, 0.596), control1: pt(0.180, 0.518), control2: pt(0.268, 0.550))
        path.addQuadCurve(to: pt(0.322, 0.618), control: pt(0.342, 0.608))
        path.addCurve(to: pt(0.120, 0.588), control1: pt(0.242, 0.624), control2: pt(0.168, 0.615))
        path.addQuadCurve(to: pt(0.105, 0.522), control: pt(0.102, 0.562))
        path.addQuadCurve(to: pt(0.115, 0.502), control: pt(0.106, 0.500))
        path.closeSubpath()

        // 4. Right MG4 sharp LED headlight cutout (mirrored)
        path.move(to: mpt(0.115, 0.502))
        path.addCurve(to: mpt(0.332, 0.596), control1: mpt(0.180, 0.518), control2: mpt(0.268, 0.550))
        path.addQuadCurve(to: mpt(0.322, 0.618), control: mpt(0.342, 0.608))
        path.addCurve(to: mpt(0.120, 0.588), control1: mpt(0.242, 0.624), control2: mpt(0.168, 0.615))
        path.addQuadCurve(to: mpt(0.105, 0.522), control: mpt(0.102, 0.562))
        path.addQuadCurve(to: mpt(0.115, 0.502), control: mpt(0.106, 0.500))
        path.closeSubpath()

        return path
    }
}
