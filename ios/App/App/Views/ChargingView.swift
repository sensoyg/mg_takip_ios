import Charts
import SwiftUI

struct ChargingView: View {
    @Environment(MgtAppStore.self) private var store

    @State private var sliderSoc: Double = 80
    @State private var isDraggingSlider = false
    @State private var selectedKind: ChargeKindFilter = .all
    @State private var selectedDays: Int = 30
    @State private var showCompareSheet = false

    private enum ChargeKindFilter: String, CaseIterable, Identifiable {
        case all = "Tümü"
        case ac = "AC"
        case dc = "DC"
        var id: String { rawValue }
    }

    private var sample: MgtSample? { store.currentSample }
    private var charging: Bool { sample?.isCharging == true }
    private var gunConnected: Bool { sample?.gunConnected == 1 }

    private var localSessionsById: [String: MgtChargeSession] {
        Dictionary(
            uniqueKeysWithValues: MgtAnalytics.buildChargeSessions(from: store.currentSamples).map { ($0.id, $0) }
        )
    }

    private var serverChargesSorted: [MgtServerCharge] {
        store.serverCharges.sorted { $0.startTs > $1.startTs }
    }

    private var allChargeItems: [HistoryChargeItem] {
        if store.isServerMode {
            return serverChargesSorted.map(HistoryChargeItem.fromServer)
        }
        return MgtAnalytics.buildChargeSessions(from: store.currentSamples)
            .map { session in
                HistoryChargeItem.fromLocal(session, costMeta: store.chargeCost(for: session))
            }
            .sorted { $0.startTs > $1.startTs }
    }

    private var filteredCharges: [HistoryChargeItem] {
        let cutoff = Date().timeIntervalSince1970 * 1000.0 - Double(selectedDays) * 86_400_000.0
        return allChargeItems.filter { item in
            guard item.startTs >= cutoff else { return false }
            if selectedKind == .ac { return !item.isDc }
            if selectedKind == .dc { return item.isDc }
            return true
        }
    }

    private var canCompareCharges: Bool {
        store.isServerMode && serverChargesSorted.count >= 2
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                // Hero & headline readout
                VStack(spacing: 10) {
                    if let custom = store.currentCustomImage {
                        Image(uiImage: custom)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: 320, maxHeight: 160)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    } else {
                        VehiclePanel(page: .charge, sample: sample) {
                            Image("mg4_hero")
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 150)
                        }
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(sample?.rangeKm.map { "\(Int($0.rounded())) km" } ?? "— km")
                            .font(.system(size: 32, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.textPrimary)

                        Text(sample?.soc.map { "%\(CarFormatters.decimal($0, digits: 1))" } ?? "—")
                            .font(.title3.weight(.regular))
                            .monospacedDigit()
                            .foregroundStyle(charging ? CarTheme.charging : CarTheme.textSecondary)
                    }

                    Text(chargeHeadline)
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(charging ? CarTheme.charging : CarTheme.textSecondary)
                }
                .padding(.top, 4)

                // Control Card
                VStack(spacing: 16) {
                    // Start / Stop button
                    Button {
                        CarHaptics.selection()
                        Task {
                            await store.sendCommand(charging ? "charge_stop" : "charge_start", slot: "charge")
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if store.sendingSlots.contains("charge") {
                                ProgressView().controlSize(.small).tint(charging ? .black : CarTheme.textPrimary)
                            } else {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            Text(charging ? "Şarjı Durdur" : "Şarjı Başlat")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(charging ? .black : CarTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(
                            charging ? CarTheme.charging : CarTheme.surfacePressed,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!store.settings.allowWrite || (!charging && !gunConnected) || store.sendingSlots.contains("charge"))
                    .opacity((!charging && !gunConnected) ? 0.4 : 1.0)

                    CarHairline()

                    // Target SoC Slider
                    VStack(spacing: 8) {
                        HStack {
                            Text("Şarj Sınırı")
                                .font(.subheadline)
                                .foregroundStyle(CarTheme.textSecondary)
                            Spacer()
                            Text("%\(Int(sliderSoc.rounded()))")
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(CarTheme.textPrimary)
                        }

                        Slider(
                            value: $sliderSoc,
                            in: 40...100,
                            step: 10,
                            onEditingChanged: { editing in
                                isDraggingSlider = editing
                                if !editing {
                                    let val = Int(sliderSoc.rounded())
                                    Task {
                                        await store.sendCommand("target_soc", targetSoc: val, slot: "target_soc")
                                    }
                                }
                            }
                        )
                        .tint(charging ? CarTheme.charging : CarTheme.textPrimary)
                        .disabled(!store.settings.allowWrite)
                    }

                    CarHairline()

                    // AC Current Limit
                    VStack(alignment: .leading, spacing: 8) {
                        Text("AC Akım Sınırı")
                            .font(.subheadline)
                            .foregroundStyle(CarTheme.textSecondary)

                        HStack(spacing: 8) {
                            ForEach([6, 8, 16, 0], id: \.self) { amps in
                                let active = (sample?.chargeCurrentLimitA ?? 0) == amps
                                Button {
                                    CarHaptics.selection()
                                    Task {
                                        await store.sendCommand("charge_current", currentLimitA: amps, slot: "charge_current")
                                    }
                                } label: {
                                    Text(amps == 0 ? "Maks" : "\(amps) A")
                                        .font(.footnote.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(active ? .black : CarTheme.textPrimary)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 36)
                                        .background(
                                            active ? CarTheme.textPrimary : CarTheme.surfacePressed,
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        )
                                }
                                .buttonStyle(.plain)
                                .disabled(!store.settings.allowWrite)
                            }
                        }
                    }

                    CarHairline()

                    // Battery Heater Toggle
                    HStack {
                        HStack(spacing: 8) {
                            Image(systemName: "thermometer.sun.fill")
                                .foregroundStyle(sample?.batteryHeat == 1 ? CarTheme.heating : CarTheme.textSecondary)
                            Text("Pil Isıtma")
                                .font(.subheadline)
                                .foregroundStyle(CarTheme.textPrimary)
                        }
                        Spacer()
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { sample?.batteryHeat == 1 },
                                set: { on in
                                    Task {
                                        await store.sendCommand(on ? "battery_heat_on" : "battery_heat_off", slot: "battery_heat")
                                    }
                                }
                            )
                        )
                        .labelsHidden()
                        .tint(CarTheme.heating)
                        .disabled(!store.settings.allowWrite)
                    }
                }
                .padding(16)
                .carSurface(cornerRadius: 18)

                // Technical Live Telemetry (only when charging / plugged)
                if charging || gunConnected {
                    let rows = liveTelemetryRows
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                            techRow(row.label, row.value, showDivider: idx < rows.count - 1)
                        }
                    }
                    .carSurface(cornerRadius: 16)
                }

                // History filters & comparison
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Şarj Geçmişi")
                            .font(.headline)
                            .foregroundStyle(CarTheme.textPrimary)
                        Spacer()
                        if store.isServerMode {
                            Button {
                                CarHaptics.selection()
                                showCompareSheet = true
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "chart.line.uptrend.xyaxis")
                                        .font(.caption2.weight(.semibold))
                                    Text("2 Şarjı Karşılaştır")
                                        .font(.caption.weight(.medium))
                                }
                                .foregroundStyle(canCompareCharges ? CarTheme.textPrimary : CarTheme.textTertiary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .carLiquidGlassCard(cornerRadius: 12, interactive: canCompareCharges)
                            }
                            .buttonStyle(.plain)
                            .disabled(!canCompareCharges)
                        }
                    }

                    HStack(spacing: 10) {
                        Picker("Şarj tipi", selection: $selectedKind) {
                            ForEach(ChargeKindFilter.allCases) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)

                        Menu {
                            Button("Son 7 gün") { selectedDays = 7 }
                            Button("Son 30 gün") { selectedDays = 30 }
                            Button("Son 90 gün") { selectedDays = 90 }
                            Button("Son 1 yıl") { selectedDays = 365 }
                        } label: {
                            HStack(spacing: 4) {
                                Text("\(selectedDays)g")
                                    .font(.caption.weight(.medium))
                                    .monospacedDigit()
                                Image(systemName: "chevron.down")
                                    .font(.caption2)
                            }
                            .foregroundStyle(CarTheme.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .carSurface(cornerRadius: 8)
                        }
                    }

                    if filteredCharges.isEmpty {
                        if store.isServerMode && store.isLoadingServerData {
                            ProgressView()
                                .tint(CarTheme.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 28)
                                .carSurface(cornerRadius: 16)
                        } else {
                            Text("Seçili aralıkta şarj kaydı bulunmuyor.")
                                .font(.subheadline)
                                .foregroundStyle(CarTheme.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 24)
                                .carSurface(cornerRadius: 16)
                        }
                    } else {
                        // Summary row
                        HStack(spacing: 10) {
                            summaryStat("Oturum", "\(filteredCharges.count)")
                            summaryStat(
                                "Maks Güç",
                                filteredCharges.compactMap(\.peakKw).max().map { "\(CarFormatters.decimal($0, digits: 1)) kW" } ?? "—"
                            )
                            summaryStat(
                                "Toplam Enerji",
                                {
                                    let vals = filteredCharges.compactMap(\.energyKwh)
                                    guard !vals.isEmpty else { return "—" }
                                    return "\(CarFormatters.decimal(vals.reduce(0, +), digits: 1)) kWh"
                                }()
                            )
                        }

                        // Session list (tappable -> ChargeDetailView)
                        CarGlassGroup(spacing: 10) {
                            VStack(spacing: 10) {
                                ForEach(filteredCharges.prefix(50)) { item in
                                    NavigationLink {
                                        ChargeDetailView(charge: item)
                                    } label: {
                                        chargeSessionCard(item)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .background(CarTheme.background)
        .navigationTitle("Şarj")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            if store.isServerMode {
                await store.refreshServerData()
            } else {
                await store.refreshNow(force: false)
            }
        }
        .task {
            if store.isServerMode && store.serverCharges.isEmpty && !store.isLoadingServerData {
                await store.refreshServerData()
            }
        }
        .onAppear {
            if let t = sample?.targetSoc {
                sliderSoc = min(100, max(40, (t / 10.0).rounded() * 10.0))
            }
        }
        .onChange(of: sample?.targetSoc) { _, new in
            if !isDraggingSlider, let new {
                sliderSoc = min(100, max(40, (new / 10.0).rounded() * 10.0))
            }
        }
        .sheet(isPresented: $showCompareSheet) {
            ChargeCompareSheet(charges: serverChargesSorted)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(CarTheme.background)
        }
    }

    private var chargeHeadline: String {
        if charging {
            var parts = [sample?.isDcCharge == true ? "DC Şarj" : "AC Şarj"]
            if let kw = sample?.chargingPowerKw, kw > 0 {
                parts.append("\(CarFormatters.decimal(kw, digits: 1)) kW")
            }
            if let min = sample?.chargeRemainingMin, min > 0 {
                parts.append("Kalan \(CarFormatters.durationMinutes(min))")
            }
            return parts.joined(separator: " · ")
        }
        if gunConnected { return "Kablo takılı · şarj bekleniyor" }
        return "Kablo takılı değil"
    }

    private var liveTelemetryRows: [(label: String, value: String)] {
        var rows: [(label: String, value: String)] = [
            ("Batarya", batterySummaryText),
        ]
        if sample?.isDcCharge == true {
            if let req = dcRequestText {
                rows.append(("DC Talep", req))
            }
        } else {
            rows.append(("AC Giriş", acInputText))
            if let loss = sample?.chargeLossKw {
                rows.append(("Isıtma / Kayıp", "\(CarFormatters.decimal(loss, digits: 2)) kW"))
            }
        }
        if let dur = sample?.chargingDurationMin, dur > 0 {
            rows.append(("Geçen süre", CarFormatters.durationMinutes(dur)))
        }
        if let km = sample?.mileageSinceChargeKm, km > 0 {
            rows.append(("Bu şarjda alınan yol", "\(CarFormatters.decimal(km, digits: 1)) km"))
        }
        rows.append(("Kalan süre", CarFormatters.durationMinutes(sample?.chargeRemainingMin)))
        return rows
    }

    private var batterySummaryText: String {
        let v = sample?.chargingVoltageV.map { "\(CarFormatters.decimal($0, digits: 0)) V" } ?? "—"
        let a = sample?.chargingCurrentA.map { "\(CarFormatters.decimal($0, digits: 1)) A" } ?? "—"
        let kw = sample?.chargingPowerKw.map { "\(CarFormatters.decimal($0, digits: 1)) kW" } ?? "—"
        return "\(v) · \(a) · \(kw)"
    }

    private var dcRequestText: String? {
        guard let reqA = sample?.chargeRequestedCurrentA, reqA > 0 else { return nil }
        let aText = "\(CarFormatters.decimal(reqA, digits: 1)) A"
        if let expKw = sample?.expectedPowerKw {
            return "\(aText) · \(CarFormatters.decimal(expKw, digits: 1)) kW"
        }
        return aText
    }

    private var acInputText: String {
        guard let v = sample?.chargeAcVoltageV, let a = sample?.chargeAcCurrentA else { return "—" }
        let base = "\(Int(v.rounded())) V · \(CarFormatters.decimal(a, digits: 1)) A"
        if let kw = sample?.acInputKw {
            return "\(base) · \(CarFormatters.decimal(kw, digits: 1)) kW"
        }
        return base
    }

    private func techRow(_ label: String, _ value: String, showDivider: Bool = true) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(label)
                    .font(.subheadline)
                    .foregroundStyle(CarTheme.textSecondary)
                Spacer()
                Text(value)
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textPrimary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            if showDivider { CarHairline().padding(.horizontal, 16) }
        }
    }

    private func summaryStat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(CarTheme.textSecondary)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(CarTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .carSurface(cornerRadius: 12)
    }

    private func chargeSessionCard(_ item: HistoryChargeItem) -> some View {
        let localSamples = item.isServerBacked ? [] : (localSessionsById[item.id]?.samples ?? [])
        let costText: String? = {
            guard let cost = item.costTry, cost.isFinite else { return nil }
            return HistoryFormatters.tryText(cost)
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(CarFormatters.dayMonthTime.string(from: item.startDate))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textPrimary)
                    Text("\(item.isDc ? "DC" : "AC") · \(CarFormatters.durationMinutes(item.durationMinutes))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textSecondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("%\(Int((item.startSoc ?? 0).rounded())) → %\(Int((item.endSoc ?? item.startSoc ?? 0).rounded()))")
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.charging)
                    if let kw = item.peakKw, kw > 0 {
                        Text("Maks \(CarFormatters.decimal(kw, digits: 1)) kW")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.textSecondary)
                    }
                }
            }

            if localSamples.count >= 2 {
                Chart(localSamples) { pt in
                    if let kw = pt.chargingPowerKw, kw > 0 {
                        LineMark(
                            x: .value("Saat", Date(timeIntervalSince1970: pt.ts / 1000.0)),
                            y: .value("kW", kw)
                        )
                        .foregroundStyle(CarTheme.charging)
                        .interpolationMethod(.linear)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartPlotStyle { $0.clipped() }
                .frame(height: 36)
                .clipped()
            }

            HStack(spacing: 8) {
                if let e = item.energyKwh {
                    Text("\(CarFormatters.decimal(e, digits: 1)) kWh")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textSecondary)
                }
                if let costText {
                    Text("· \(costText)")
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textPrimary)
                }
                if let tMax = item.battTempMaxC {
                    Text("· Maks \(Int(tMax.rounded()))°C")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textTertiary)
                }
                Spacer()
                HStack(spacing: 4) {
                    Text("Eğri & Fatura")
                        .font(.caption.weight(.medium))
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(CarTheme.textSecondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .carLiquidGlassCard(cornerRadius: 16, interactive: true)
    }
}

private struct ChargeComparePlotPoint: Identifiable {
    let id: String
    let series: String
    let soc: Int
    let kw: Double
}

private struct ChargeCompareSheet: View {
    @Environment(MgtAppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let charges: [MgtServerCharge]

    @State private var selectedIdA: String
    @State private var selectedIdB: String
    @State private var response: MgtServerChargeCompareResponse?
    @State private var isLoading = false
    @State private var errorText: String?

    init(charges: [MgtServerCharge]) {
        self.charges = charges
        _selectedIdA = State(initialValue: charges.first?.id ?? "")
        _selectedIdB = State(initialValue: charges.dropFirst().first?.id ?? charges.first?.id ?? "")
    }

    private var plotPoints: [ChargeComparePlotPoint] {
        guard let response else { return [] }
        let pointsA = response.a.bins.compactMap { bin -> ChargeComparePlotPoint? in
            guard let kw = bin.kw, kw.isFinite else { return nil }
            return ChargeComparePlotPoint(id: "A-\(bin.soc)", series: "Şarj A", soc: bin.soc, kw: kw)
        }
        let pointsB = response.b.bins.compactMap { bin -> ChargeComparePlotPoint? in
            guard let kw = bin.kw, kw.isFinite else { return nil }
            return ChargeComparePlotPoint(id: "B-\(bin.soc)", series: "Şarj B", soc: bin.soc, kw: kw)
        }
        return (pointsA + pointsB).sorted { $0.soc < $1.soc }
    }

    private func label(for charge: MgtServerCharge) -> String {
        let date = CarFormatters.dayMonthTime.string(from: Date(timeIntervalSince1970: charge.startTs / 1000.0))
        let kind = charge.isDc ? "DC" : "AC"
        let s = Int((charge.startSoc ?? 0).rounded())
        let e = Int((charge.endSoc ?? charge.startSoc ?? 0).rounded())
        return "\(date) · \(kind) %\(s)→%\(e)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Pickers
                    VStack(spacing: 0) {
                        HStack {
                            HStack(spacing: 8) {
                                Circle().fill(CarTheme.charging).frame(width: 8, height: 8)
                                Text("Şarj A")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(CarTheme.textPrimary)
                            }
                            Spacer()
                            Picker("Şarj A", selection: $selectedIdA) {
                                ForEach(charges) { c in
                                    Text(label(for: c)).tag(c.id)
                                }
                            }
                            .labelsHidden()
                            .tint(CarTheme.charging)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)

                        CarHairline().padding(.horizontal, 16)

                        HStack {
                            HStack(spacing: 8) {
                                Circle().fill(HistoryPalette.tripBlue).frame(width: 8, height: 8)
                                Text("Şarj B")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(CarTheme.textPrimary)
                            }
                            Spacer()
                            Picker("Şarj B", selection: $selectedIdB) {
                                ForEach(charges) { c in
                                    Text(label(for: c)).tag(c.id)
                                }
                            }
                            .labelsHidden()
                            .tint(HistoryPalette.tripBlue)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    .carSurface(cornerRadius: 16)

                    // Chart Card
                    VStack(alignment: .leading, spacing: 12) {
                        Text("SoC → kW Eğri Karşılaştırması")
                            .font(.headline)
                            .foregroundStyle(CarTheme.textPrimary)

                        if selectedIdA == selectedIdB {
                            Text("Karşılaştırma için iki farklı şarj oturumu seçin.")
                                .font(.subheadline)
                                .foregroundStyle(CarTheme.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 36)
                        } else if isLoading {
                            ProgressView()
                                .tint(CarTheme.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 48)
                        } else if let errorText {
                            Text(errorText)
                                .font(.footnote)
                                .foregroundStyle(CarTheme.warning)
                                .padding(.vertical, 24)
                        } else if plotPoints.isEmpty {
                            Text("Seçili oturumlar için yeterli eğri noktası bulunamadı.")
                                .font(.subheadline)
                                .foregroundStyle(CarTheme.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 36)
                        } else {
                            Chart(plotPoints) { pt in
                                LineMark(
                                    x: .value("SoC", pt.soc),
                                    y: .value("Güç (kW)", pt.kw)
                                )
                                .foregroundStyle(by: .value("Oturum", pt.series))
                                .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                                .interpolationMethod(.linear)
                            }
                            .chartForegroundStyleScale([
                                "Şarj A": CarTheme.charging,
                                "Şarj B": HistoryPalette.tripBlue
                            ])
                            .chartXScale(domain: 0...100)
                            .chartXAxis {
                                AxisMarks(values: [0, 20, 40, 60, 80, 100]) { value in
                                    AxisGridLine().foregroundStyle(CarTheme.hairline)
                                    AxisValueLabel {
                                        if let v = value.as(Int.self) {
                                            Text("%\(v)")
                                                .font(.caption2)
                                                .monospacedDigit()
                                                .foregroundStyle(CarTheme.textSecondary)
                                        }
                                    }
                                }
                            }
                            .chartYAxis {
                                AxisMarks { value in
                                    AxisGridLine().foregroundStyle(CarTheme.hairline)
                                    AxisValueLabel {
                                        if let v = value.as(Double.self) {
                                            Text("\(Int(v.rounded())) kW")
                                                .font(.caption2)
                                                .monospacedDigit()
                                                .foregroundStyle(CarTheme.textSecondary)
                                        }
                                    }
                                }
                            }
                            .chartLegend(position: .bottom, spacing: 12)
                            .chartPlotStyle { $0.clipped() }
                            .frame(height: 240)
                            .clipped()
                        }
                    }
                    .padding(16)
                    .carSurface(cornerRadius: 16)

                    // Side-by-side summary table
                    if let response, selectedIdA != selectedIdB {
                        let a = response.a.charge
                        let b = response.b.charge
                        VStack(spacing: 0) {
                            compareHeaderRow
                            CarHairline().padding(.horizontal, 14)
                            compareRow("Tip", a.isDc ? "DC" : "AC", b.isDc ? "DC" : "AC")
                            compareRow(
                                "SoC",
                                "%\(Int((a.startSoc ?? 0).rounded()))→%\(Int((a.endSoc ?? a.startSoc ?? 0).rounded()))",
                                "%\(Int((b.startSoc ?? 0).rounded()))→%\(Int((b.endSoc ?? b.startSoc ?? 0).rounded()))"
                            )
                            compareRow(
                                "Süre",
                                CarFormatters.durationMinutes(a.durationMinutes),
                                CarFormatters.durationMinutes(b.durationMinutes)
                            )
                            compareRow(
                                "Enerji",
                                a.energyKwh.map { "\(CarFormatters.decimal($0, digits: 1)) kWh" } ?? "—",
                                b.energyKwh.map { "\(CarFormatters.decimal($0, digits: 1)) kWh" } ?? "—"
                            )
                            compareRow(
                                "Maks Güç",
                                a.peakKw.map { "\(CarFormatters.decimal($0, digits: 1)) kW" } ?? "—",
                                b.peakKw.map { "\(CarFormatters.decimal($0, digits: 1)) kW" } ?? "—"
                            )
                            compareRow(
                                "Ort. Güç",
                                a.avgKw.map { "\(CarFormatters.decimal($0, digits: 1)) kW" } ?? "—",
                                b.avgKw.map { "\(CarFormatters.decimal($0, digits: 1)) kW" } ?? "—"
                            )
                            if a.battTempMaxC != nil || b.battTempMaxC != nil {
                                compareRow(
                                    "Bat. Sıc. Maks",
                                    a.battTempMaxC.map { "\(CarFormatters.decimal($0, digits: 1))°C" } ?? "—",
                                    b.battTempMaxC.map { "\(CarFormatters.decimal($0, digits: 1))°C" } ?? "—"
                                )
                            }
                            compareRow(
                                "Maliyet",
                                HistoryFormatters.tryText(a.costTry),
                                HistoryFormatters.tryText(b.costTry),
                                showDivider: false
                            )
                        }
                        .carSurface(cornerRadius: 16)
                    }
                }
                .padding(20)
            }
            .scrollIndicators(.hidden)
            .background(CarTheme.background)
            .navigationTitle("Şarj Karşılaştırma")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Kapat") { dismiss() }
                        .foregroundStyle(CarTheme.textPrimary)
                }
            }
            .task(id: "\(selectedIdA)|\(selectedIdB)") {
                await loadComparison()
            }
        }
        .preferredColorScheme(.dark)
    }

    private var compareHeaderRow: some View {
        HStack {
            Text("Metrik")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CarTheme.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Şarj A")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CarTheme.charging)
                .frame(maxWidth: .infinity, alignment: .trailing)
            Text("Şarj B")
                .font(.caption.weight(.semibold))
                .foregroundStyle(HistoryPalette.tripBlue)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func compareRow(_ label: String, _ valA: String, _ valB: String, showDivider: Bool = true) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(CarTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(valA)
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                Text(valB)
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            if showDivider { CarHairline().padding(.horizontal, 14) }
        }
    }

    private func loadComparison() async {
        guard !selectedIdA.isEmpty, !selectedIdB.isEmpty, selectedIdA != selectedIdB else {
            response = nil
            errorText = nil
            return
        }
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            response = try await store.compareCharges(idA: selectedIdA, idB: selectedIdB)
        } catch {
            errorText = error.localizedDescription
            response = nil
        }
    }
}
