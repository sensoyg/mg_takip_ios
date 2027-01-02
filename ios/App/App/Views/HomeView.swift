import CoreLocation
import SwiftUI

struct HomeView: View {
    @Environment(MgtAppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var showUnlockConfirm = false
    @State private var showTrunkConfirm = false
    @State private var homeAddress: String?
    @State private var geocodeThrottle = MgtGeocodeThrottle()
    @State private var lastGeocodedVin: String?
    @State private var compassTracker = MgtSheetLocationTracker()
    @State private var displayedCompassBearing: Double?

    private var vehicle: MgtVehicle? { store.currentVehicle }
    private var sample: MgtSample? { store.currentSample }
    private var locationIconName: String {
        displayedCompassBearing != nil ? "location.north.fill" : "location.fill"
    }
    private var locationIconRotation: Double {
        displayedCompassBearing ?? 0
    }
    private var locationGeocodeKey: String {
        guard let vin = vehicle?.vin, let loc = store.currentLocation else { return "" }
        return String(format: "%@|%.4f|%.4f", vin, loc.lat, loc.lon)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                // 1. Üst Durum Alanı
                topStatusHeader
                    .padding(.horizontal, 20)
                    .padding(.top, 8)

                // 2. Hero Alanı (Temiz, glowsız, geniş boşluklu)
                heroSection
                    .padding(.horizontal, 12)
                    .padding(.vertical, 24)

                if sample?.isCharging == true {
                    Button {
                        CarHaptics.light()
                        store.navigationPath.append(.charge)
                    } label: {
                        activeChargingCard
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 22)
                }

                // 3. Hızlı Aksiyon Şeridi (5 monokrom sade ikon butonu)
                quickActionStrip
                    .padding(.horizontal, 16)
                    .padding(.bottom, 22)

                // 4. İkincil Kontroller (Her öğe ayrı, göz yormayan hafif Liquid Glass kartı)
                secondaryList
                    .padding(.horizontal, 20)
                    .padding(.bottom, 32)
            }
        }
        .scrollIndicators(.hidden)
        .background(CarTheme.background)
        .toolbar(.hidden, for: .navigationBar)
        .refreshable {
            await store.refreshNow(force: true)
        }
        .onAppear {
            if let loc = store.currentLocation {
                compassTracker.updateTarget(CLLocationCoordinate2D(latitude: loc.lat, longitude: loc.lon))
            }
            if scenePhase == .active {
                compassTracker.startIfAuthorized()
            }
        }
        .onDisappear {
            compassTracker.stop()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                compassTracker.startIfAuthorized()
            } else {
                compassTracker.stop()
            }
        }
        .onChange(of: compassTracker.relativeBearingToCar) { _, newBearing in
            guard let newBearing else {
                displayedCompassBearing = nil
                return
            }
            withAnimation(.linear(duration: 0.18)) {
                if let current = displayedCompassBearing {
                    displayedCompassBearing = mgtAccumulatedHeading(current: current, target: newBearing)
                } else {
                    displayedCompassBearing = newBearing
                }
            }
        }
        .task(id: locationGeocodeKey) {
            guard let loc = store.currentLocation else {
                homeAddress = nil
                lastGeocodedVin = nil
                return
            }
            compassTracker.updateTarget(CLLocationCoordinate2D(latitude: loc.lat, longitude: loc.lon))
            let currentVin = vehicle?.vin
            let vinChanged = currentVin != lastGeocodedVin
            guard vinChanged || homeAddress == nil || geocodeThrottle.shouldGeocode(lat: loc.lat, lon: loc.lon) else {
                return
            }
            lastGeocodedVin = currentVin
            geocodeThrottle.record(lat: loc.lat, lon: loc.lon)
            if let resolved = await MgtMapApps.reverseGeocode(lat: loc.lat, lon: loc.lon) {
                let firstStreet = resolved.full.split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                homeAddress = (firstStreet?.isEmpty == false) ? firstStreet : resolved.short
            }
        }
        .confirmationDialog("Kapı kilitleri açılacak. Emin misin?", isPresented: $showUnlockConfirm, titleVisibility: .visible) {
            Button("Kilidi Aç", role: .destructive) {
                Task { await store.sendCommand("unlock", slot: "lock") }
            }
            Button("Vazgeç", role: .cancel) {}
        }
        .confirmationDialog("Bagaj kilidi açılacak. Emin misin?", isPresented: $showTrunkConfirm, titleVisibility: .visible) {
            Button("Bagajı Aç") {
                Task { await store.sendCommand("tailgate", slot: "tailgate") }
            }
            Button("Vazgeç", role: .cancel) {}
        }
    }

    // MARK: - Layer 1: Top Status

    private var topStatusHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                if store.visibleVehicles.count > 1 {
                    Menu {
                        ForEach(store.visibleVehicles) { item in
                            Button {
                                store.selectVehicle(item.vin)
                            } label: {
                                Label(
                                    item.displayTitle,
                                    systemImage: item.vin == vehicle?.vin ? "checkmark" : "car"
                                )
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(vehicle?.displayTitle ?? "MG Takip")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(CarTheme.textPrimary)
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(CarTheme.textSecondary)
                        }
                    }
                } else {
                    Text(vehicle?.displayTitle ?? "MG Takip")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(CarTheme.textPrimary)
                }

                Spacer()

                Button {
                    CarHaptics.light()
                    store.activeSheet = .vehicleInfo
                } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(CarTheme.textSecondary)
                        .frame(width: 44, height: 44, alignment: .trailing)
                }
                .accessibilityLabel("Araç bilgileri")
            }

            HStack(alignment: .center, spacing: 10) {
                MinimalBatteryGlyph(
                    fraction: min(1.0, max(0.0, (sample?.soc ?? 0) / 100.0)),
                    charging: sample?.isCharging == true,
                    lowBattery: (sample?.soc ?? 100) < 20
                )

                Text(sample?.rangeKm.map { "\(Int($0.rounded())) km" } ?? "— km")
                    .font(.system(size: 17, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textPrimary)

                Text("·")
                    .foregroundStyle(CarTheme.textTertiary)

                Text(sample?.soc.map { "%\(Int($0.rounded()))" } ?? "—")
                    .font(.system(size: 17, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textSecondary)

                if store.isRefreshing {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(CarTheme.textSecondary)
                        .padding(.leading, 4)
                }
            }

            if let value = sample, value.soc != nil, let time = value.observedAt("soc") {
                HStack(spacing: 4) {
                    Text("Batarya")
                    Text(Date(timeIntervalSince1970: time / 1000), style: .relative)
                }.font(.caption2).foregroundStyle(CarTheme.textTertiary)
            }
            Text(statusSubtitle)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(statusSubtitleColor)
                .padding(.top, 2)
        }
    }

    private var statusSubtitle: String {
        guard let sample else { return "Bağlantı bekleniyor" }
        var state = "Park halinde"
        if sample.isCharging {
            if let kw = sample.chargingPowerKw, kw > 0 {
                state = "\(sample.isDcCharge ? "DC" : "AC") şarj · \(CarFormatters.decimal(kw, digits: 1)) kW"
            } else {
                state = "Şarj oluyor"
            }
        } else if sample.isMoving {
            state = "Sürüşte · \(Int((sample.speedKmh ?? 0).rounded())) km/s"
        } else if sample.climateOn == 1 {
            state = "Klima açık"
        } else if sample.locked == 1 {
            state = "Park halinde · Kilitli"
        } else if sample.locked == 0 {
            state = "Park halinde · Kilit açık"
        }
        let liveSuffix = store.isMg4ControlLive ? " · MG4Control canlı" : ""
        let field = sample.isCharging ? "charging" : sample.isMoving ? "speedKmh" :
            sample.climateOn == 1 ? "climateOn" : sample.locked != nil ? "locked" : "soc"
        guard let measured = sample.observedAt(field) else { return state + " · Zaman bilinmiyor" }
        let time = CarFormatters.timeString(ms: measured)
        return time == "—" ? "\(state)\(liveSuffix)" : "\(state)\(liveSuffix) · \(time)"
    }

    private var statusSubtitleColor: Color {
        if sample?.isCharging == true { return CarTheme.charging }
        if sample?.climateOn == 1 {
            return CarTheme.climateTint(
                targetC: Double(store.targetClimateTemp),
                interiorC: sample?.intTempC,
                exteriorC: sample?.extTempC
            )
        }
        return CarTheme.textSecondary
    }

    // MARK: - Layer 2: Clean Hero

    private var heroSection: some View {
        Group {
            if let custom = store.currentCustomImage {
                Image(uiImage: custom)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 170, maxHeight: 230)
                    .clipShape(.rect(cornerRadius: 14))
                    .padding(.horizontal, 8)
            } else {
                VehiclePanel(page: .home, sample: sample) {
                    Image("mg4_hero")
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 165, maxHeight: 225)
                }
            }
        }
        .accessibilityLabel(vehicle?.displayTitle ?? "MG4")
    }

    // MARK: - Active Charging Card (only shown while charging)

    private var activeChargingCard: some View {
        let soc = sample?.soc ?? 0
        let target = sample?.targetSoc ?? 80
        let kw = sample?.chargingPowerKw
        let eta: String? = sample?.chargeRemainingMin.map { min in
            CarFormatters.timeHHmm.string(from: Date(timeIntervalSinceNow: min * 60.0))
        }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CarTheme.charging)
                    Text(sample?.isDcCharge == true ? "DC Şarj Oluyor" : "AC Şarj Oluyor")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CarTheme.textPrimary)
                }
                Spacer()
                Text("Sınır %\(Int(target.rounded()))")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textSecondary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.10))
                        .frame(height: 6)
                    Capsule()
                        .fill(CarTheme.charging)
                        .frame(width: max(8, geo.size.width * min(1.0, max(0.0, soc / 100.0))), height: 6)
                }
            }
            .frame(height: 6)

            HStack {
                if let kw, kw > 0 {
                    Text("\(CarFormatters.decimal(kw, digits: 1)) kW")
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textSecondary)
                }
                if let eta {
                    Text("· Bitiş \(eta)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textSecondary)
                }
                Spacer()
                Button("Durdur") {
                    Task { await store.sendCommand("charge_stop", slot: "charge") }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(CarTheme.warning)
                .disabled(!store.settings.allowWrite)
            }
        }
        .padding(16)
        .carSurface(cornerRadius: 16, strokeColor: CarTheme.charging.opacity(0.25))
    }

    // MARK: - Layer 3: 5 Quick Action Buttons (Single Row)

    private var quickActionStrip: some View {
        let locked = sample?.locked == 1
        let climateOn = sample?.climateOn == 1
        let charging = sample?.isCharging == true
        let gun = sample?.gunConnected == 1
        let climateActiveColor = CarTheme.climateTint(
            targetC: Double(store.targetClimateTemp),
            interiorC: sample?.intTempC,
            exteriorC: sample?.extTempC
        )

        return HStack(spacing: 8) {
            HomeQuickButton(
                systemImage: locked ? "lock.fill" : "lock.open",
                title: locked ? "Kilitli" : "Kilit",
                isBusy: store.sendingSlots.contains("lock"),
                activeTint: nil,
                isActive: false,
                enabled: store.settings.allowWrite && (!locked || store.settings.allowSensitive)
            ) {
                if locked {
                    showUnlockConfirm = true
                } else {
                    Task { await store.sendCommand("lock", slot: "lock") }
                }
            }

            HomeQuickButton(
                systemImage: "fan",
                title: climateOn ? "Açık" : "Klima",
                isBusy: store.sendingSlots.contains("climate"),
                activeTint: climateActiveColor,
                isActive: climateOn,
                enabled: store.settings.allowWrite
            ) {
                Task {
                    if climateOn {
                        await store.sendCommand("climate_off", slot: "climate")
                    } else {
                        await store.sendCommand("climate_on", temperatureC: store.targetClimateTemp, slot: "climate")
                    }
                }
            }

            HomeQuickButton(
                systemImage: "bolt.fill",
                title: charging ? "Durdur" : "Şarj",
                isBusy: store.sendingSlots.contains("charge"),
                activeTint: CarTheme.charging,
                isActive: charging,
                enabled: store.settings.allowWrite && (charging || gun)
            ) {
                Task {
                    await store.sendCommand(charging ? "charge_stop" : "charge_start", slot: "charge")
                }
            }

            HomeQuickButton(
                systemImage: "car.side.rear.open",
                title: "Bagaj",
                isBusy: store.sendingSlots.contains("tailgate"),
                activeTint: nil,
                isActive: false,
                enabled: store.settings.allowWrite && store.settings.allowSensitive
            ) {
                showTrunkConfirm = true
            }

            HomeQuickButton(
                systemImage: locationIconName,
                iconRotation: locationIconRotation,
                title: "Konum",
                isBusy: false,
                activeTint: nil,
                isActive: false,
                enabled: true
            ) {
                CarHaptics.light()
                store.navigationPath.append(.location)
            }
        }
    }

    // MARK: - Layer 4: Secondary Controls (Individual Subtle Liquid Glass Cards)

    private var secondaryList: some View {
        CarGlassGroup(spacing: 10) {
            VStack(spacing: 10) {
                glassCardRow(icon: "car.side", title: "Kontrol", subtitle: controlSubtitle, route: .control)
                glassCardRow(icon: "thermometer.medium", title: "Klima", subtitle: climateSubtitle, route: .climate)
                glassCardRow(icon: "bolt", title: "Şarj", subtitle: chargeSubtitle, route: .charge)
                glassCardRow(icon: locationIconName, iconRotation: locationIconRotation, title: "Konum", subtitle: locationSubtitle, route: .location)
                glassCardRow(icon: "map", title: "Sürüşlerim & Geçmiş", subtitle: tripsSubtitle, route: .tripsHistory)
                glassCardRow(icon: "battery.100percent.bolt", title: "Batarya & Raporlar", subtitle: reportsSubtitle, route: .batteryReports)
                glassCardRow(icon: "calendar.badge.clock", title: "Planlama", subtitle: store.quickAction?.name ?? "Otomasyonlar ve hızlı başlat", route: .schedule)
                glassCardRow(icon: "gearshape", title: "Ayarlar", subtitle: "Sunucu, araç, yerler ve veri", route: .settings)
            }
        }
    }

    private func glassCardRow(
        icon: String,
        iconRotation: Double = 0,
        title: String,
        subtitle: String,
        route: MgtRoute
    ) -> some View {
        Button {
            CarHaptics.light()
            store.navigationPath.append(route)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(CarTheme.textSecondary)
                    .rotationEffect(.degrees(iconRotation))
                    .animation(CarTheme.spring, value: iconRotation)
                    .frame(width: 26, alignment: .center)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(CarTheme.textPrimary)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(CarTheme.textTertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .carLiquidGlassCard(cornerRadius: 16, interactive: true)
    }

    private var controlSubtitle: String {
        guard let sample else { return "Kilit, bagaj, lastikler" }
        if sample.locked == 1 { return "Kilitli" }
        if sample.locked == 0 { return "Kilit açık" }
        return "Kilit, bagaj, lastikler"
    }

    private var climateSubtitle: String {
        let temp = sample?.intTempC.map { "\(Int($0.rounded()))°C" } ?? "—"
        return sample?.climateOn == 1 ? "Açık · İç \(temp)" : "İç \(temp)"
    }

    private var chargeSubtitle: String {
        guard let sample else { return "Sınır, eğri ve karşılaştırma" }
        if sample.isCharging { return "Şarj oluyor · Detay ve eğri" }
        if sample.gunConnected == 1 { return "Kablo takılı · Eğri ve geçmiş" }
        if let target = sample.targetSoc { return "Sınır %\(Int(target.rounded())) · Eğri ve geçmiş" }
        return "Sınır, eğri ve karşılaştırma"
    }

    private var locationSubtitle: String {
        guard let loc = store.currentLocation else { return "Haritada bul" }
        let movingSpeed = (loc.speedKmh ?? 0) > 1.0 ? "\(Int((loc.speedKmh ?? 0).rounded())) km/s" : nil
        let placeName = store.matchingSavedPlace(lat: loc.lat, lon: loc.lon)?.name
        if let base = placeName ?? homeAddress, !base.isEmpty {
            return movingSpeed.map { "\(base) · \($0)" } ?? base
        }
        let status = movingSpeed ?? "Park halinde"
        return "\(status) · \(CarFormatters.timeString(ms: loc.ts))"
    }

    private var tripsSubtitle: String {
        if let t = store.serverOverview?.totals {
            return "\(t.tripCount) sürüş · \(t.chargeCount) şarj · \(CarFormatters.decimal(t.distanceKm, digits: 0)) km"
        }
        return "Takvim, zaman çizelgesi ve harita"
    }

    private var reportsSubtitle: String {
        if let soh = store.serverHealth?.latestSohPct {
            return "Sağlık %\(CarFormatters.decimal(soh, digits: 1)) · Batarya ve aylık maliyet"
        }
        return "Batarya sağlığı ve aylık maliyet"
    }
}

// MARK: - Minimal Components

struct MinimalBatteryGlyph: View {
    let fraction: Double
    let charging: Bool
    let lowBattery: Bool

    private var fillColor: Color {
        if charging { return CarTheme.charging }
        if lowBattery { return CarTheme.warning }
        return CarTheme.textPrimary
    }

    var body: some View {
        HStack(spacing: 1.5) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .strokeBorder(CarTheme.textSecondary.opacity(0.65), lineWidth: 1.2)
                    .frame(width: 28, height: 14)

                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(fillColor)
                    .frame(width: max(2, 23.0 * min(1.0, max(0.0, fraction))), height: 9.5)
                    .padding(.leading, 2.5)
            }
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(CarTheme.textSecondary.opacity(0.65))
                .frame(width: 2, height: 5.5)
        }
    }
}

private struct HomeQuickButton: View {
    let systemImage: String
    var iconRotation: Double = 0
    let title: String
    let isBusy: Bool
    let activeTint: Color?
    let isActive: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isActive && activeTint != nil ? activeTint!.opacity(0.16) : CarTheme.surface)
                        .frame(height: 50)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    isActive && activeTint != nil ? activeTint!.opacity(0.45) : CarTheme.hairline,
                                    lineWidth: 0.75
                                )
                        )

                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .tint(CarTheme.textPrimary)
                    } else {
                        Image(systemName: systemImage)
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(isActive && activeTint != nil ? activeTint! : CarTheme.textPrimary)
                            .rotationEffect(.degrees(iconRotation))
                            .animation(CarTheme.spring, value: iconRotation)
                    }
                }
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(isActive && activeTint != nil ? activeTint! : CarTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .opacity(enabled ? 1.0 : 0.35)
        }
        .buttonStyle(.plain)
        .disabled(!enabled || isBusy)
        .accessibilityLabel(title)
    }
}

// MARK: - Vehicle Info Sheet

struct VehicleInfoSheet: View {
    @Environment(MgtAppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var nameDraft = ""

    private var nextDataLabel: String {
        if store.isServerMode {
            if store.serverOverview?.poller?.paused == true || store.settings.dataPaused {
                return "Duraklatıldı"
            }
            return CarFormatters.timeString(ms: store.serverOverview?.poller?.nextPollAt ?? store.nextPollAt)
        }
        return CarFormatters.timeString(ms: store.nextPollAt)
    }

    var body: some View {
        let sample = store.currentSample
        NavigationStack {
            List {
                if let vin = store.currentVehicle?.vin {
                    Section("Araç Adı") {
                        TextField("Özel isim (ör. Siyah MG4)", text: $nameDraft)
                            .foregroundStyle(CarTheme.textPrimary)
                        HStack {
                            Button("Kaydet") {
                                CarHaptics.success()
                                store.setVehicleDisplayName(nameDraft, for: vin)
                                dismiss()
                            }
                            .fontWeight(.semibold)
                            .foregroundStyle(CarTheme.textPrimary)

                            Spacer()

                            if !store.customDisplayName(for: vin).isEmpty {
                                Button("Sıfırla", role: .destructive) {
                                    nameDraft = ""
                                    store.setVehicleDisplayName("", for: vin)
                                }
                            }
                        }
                    }
                    .listRowBackground(CarTheme.surface)
                }

                Section {
                    infoRow("Son veri", CarFormatters.timeString(ms: sample?.ts))
                    infoRow("Bir sonraki veri", nextDataLabel)
                    if store.isServerMode, let mg4Ts = store.serverOverview?.mg4controlLastSeenAt {
                        infoRow("MG4Control son veri", CarFormatters.timeString(ms: mg4Ts))
                    }
                    infoRow(
                        "Kilometre",
                        sample?.odometerKm.map { "\(Int($0.rounded())) km" } ?? "—"
                    )
                    infoRow(
                        "12V yardımcı akü",
                        sample?.auxV.map { "\(CarFormatters.decimal($0, digits: 1)) V" } ?? "—"
                    )
                    if let bt = sample?.battTempC {
                        infoRow("Batarya sıcaklığı", "\(CarFormatters.decimal(bt, digits: 1)) °C")
                    }
                    if let soh = sample?.sohPct ?? store.serverHealth?.latestSohPct {
                        infoRow("Batarya sağlığı (SoH)", "%\(CarFormatters.decimal(soh, digits: 1))")
                    }
                    if let mode = sample?.driveMode, !mode.isEmpty {
                        let regen = sample?.regenLevel.flatMap { $0.isEmpty ? nil : $0 }
                        infoRow("Sürüş / Rejen", regen.map { "\(mode) · \($0)" } ?? mode)
                    }
                    infoRow("VIN", store.currentVehicle.map { "…\($0.vin.suffix(6))" } ?? "—")
                }
                .listRowBackground(CarTheme.surface)

                Section("Bilinen iSmart Notları") {
                    Text("iSmart, klimanın ayarlandığı sıcaklığı kendi sunucusunda tutmaz. Başka bir cihazdan farklı derece gönderildiğinde mevcut derece ekranda görünmeyebilir.")
                        .font(.footnote)
                        .foregroundStyle(CarTheme.textSecondary)
                    Text("Ön cam ısıtma durum bilgisi iSmart tarafından bildirilmez ve yalnızca ön camı kapatma komutu yoktur; durdurmak için klimayı kapatmak gerekir.")
                        .font(.footnote)
                        .foregroundStyle(CarTheme.textSecondary)
                }
                .listRowBackground(CarTheme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(CarTheme.background)
            .navigationTitle(store.currentVehicle?.displayTitle ?? "Araç Bilgisi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Kapat") { dismiss() }
                        .foregroundStyle(CarTheme.textPrimary)
                }
            }
            .onAppear {
                if let vin = store.currentVehicle?.vin {
                    nameDraft = store.customDisplayName(for: vin)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(CarTheme.textSecondary)
            Spacer()
            Text(value)
                .monospacedDigit()
                .foregroundStyle(CarTheme.textPrimary)
        }
    }
}
