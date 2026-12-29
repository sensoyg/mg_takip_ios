import Charts
import SwiftUI

struct ChargingView: View {
    @Environment(MgtAppStore.self) private var store

    @State private var sliderSoc: Double = 80
    @State private var isDraggingSlider = false
    @State private var selectedKind: ChargeKindFilter = .all
    @State private var selectedDays: Int = 30
    @State private var editingSession: MgtChargeSession?

    private enum ChargeKindFilter: String, CaseIterable, Identifiable {
        case all = "Tümü"
        case ac = "AC"
        case dc = "DC"
        var id: String { rawValue }
    }

    private var sample: MgtSample? { store.currentSample }
    private var charging: Bool { sample?.isCharging == true }
    private var gunConnected: Bool { sample?.gunConnected == true }
    private var sessions: [MgtChargeSession] {
        let cutoff = Date().timeIntervalSince1970 * 1000.0 - Double(selectedDays) * 86_400_000.0
        return MgtAnalytics.buildChargeSessions(from: store.currentSamples).filter { session in
            guard session.startTs >= cutoff else { return false }
            if selectedKind == .ac { return !session.isDc }
            if selectedKind == .dc { return session.isDc }
            return true
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                // Hero & headline readout
                VStack(spacing: 10) {
                    Image("mg4_hero")
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 150)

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
                    VStack(spacing: 0) {
                        techRow("Güç", sample?.chargingPowerKw.map { "\(CarFormatters.decimal($0, digits: 1)) kW" } ?? "—")
                        techRow("Batarya voltajı", sample?.chargingVoltageV.map { "\(CarFormatters.decimal($0, digits: 0)) V" } ?? "—")
                        techRow("Batarya akımı", sample?.chargingCurrentA.map { "\(CarFormatters.decimal($0, digits: 1)) A" } ?? "—")
                        if sample?.isDcCharge != true {
                            techRow("AC giriş", acInputText)
                        }
                        techRow("Kalan süre", CarFormatters.durationMinutes(sample?.chargeRemainingMin), showDivider: false)
                    }
                    .carSurface(cornerRadius: 16)
                }

                // History filters
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Şarj Geçmişi")
                            .font(.headline)
                            .foregroundStyle(CarTheme.textPrimary)
                        Spacer()
                        Menu {
                            Button("Son 7 gün") { selectedDays = 7 }
                            Button("Son 30 gün") { selectedDays = 30 }
                            Button("Son 90 gün") { selectedDays = 90 }
                            Button("Son 1 yıl") { selectedDays = 365 }
                        } label: {
                            HStack(spacing: 4) {
                                Text("\(selectedDays) gün")
                                    .font(.caption.weight(.medium))
                                    .monospacedDigit()
                                Image(systemName: "chevron.down")
                                    .font(.caption2)
                            }
                            .foregroundStyle(CarTheme.textSecondary)
                        }
                    }

                    Picker("Şarj tipi", selection: $selectedKind) {
                        ForEach(ChargeKindFilter.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    if sessions.isEmpty {
                        Text("Seçili aralıkta şarj kaydı bulunmuyor.")
                            .font(.subheadline)
                            .foregroundStyle(CarTheme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 24)
                            .carSurface(cornerRadius: 16)
                    } else {
                        // Summary row
                        HStack(spacing: 10) {
                            summaryStat("Oturum", "\(sessions.count)")
                            summaryStat("Maks Güç", sessions.compactMap(\.peakKw).max().map { "\(CarFormatters.decimal($0, digits: 1)) kW" } ?? "—")
                            summaryStat("Toplam Süre", CarFormatters.durationMinutes(sessions.reduce(0) { $0 + $1.durationMinutes }))
                        }

                        // Session list
                        VStack(spacing: 10) {
                            ForEach(sessions.prefix(30)) { session in
                                chargeSessionCard(session)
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
        .sheet(item: $editingSession) { session in
            ChargeCostSheet(session: session)
                .presentationDetents([.medium])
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

    private var acInputText: String {
        guard let v = sample?.chargeAcVoltageV, let a = sample?.chargeAcCurrentA else { return "—" }
        return "\(Int(v.rounded())) V · \(CarFormatters.decimal(a, digits: 1)) A"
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
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .carSurface(cornerRadius: 12)
    }

    private func chargeSessionCard(_ session: MgtChargeSession) -> some View {
        let saved = store.chargeCost(for: session)
        let energy = saved?.energyKwh ?? session.estimatedEnergyKwh
        let costText: String? = {
            if let e = energy, let p = saved?.unitPrice {
                return CarFormatters.tryCurrency.string(from: NSNumber(value: e * p))
            }
            return nil
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(CarFormatters.dayMonthTime.string(from: Date(timeIntervalSince1970: session.startTs / 1000.0)))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textPrimary)
                    Text("\(session.isDc ? "DC" : "AC") · \(CarFormatters.durationMinutes(session.durationMinutes))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textSecondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("%\(Int((session.startSoc ?? 0).rounded())) → %\(Int((session.endSoc ?? session.startSoc ?? 0).rounded()))")
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.charging)
                    if let kw = session.peakKw, kw > 0 {
                        Text("Maks \(CarFormatters.decimal(kw, digits: 1)) kW")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.textSecondary)
                    }
                }
            }

            if session.samples.count >= 2 {
                Chart(session.samples) { pt in
                    if let kw = pt.chargingPowerKw, kw > 0 {
                        LineMark(
                            x: .value("Saat", Date(timeIntervalSince1970: pt.ts / 1000.0)),
                            y: .value("kW", kw)
                        )
                        .foregroundStyle(CarTheme.charging)
                        .interpolationMethod(.monotone)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 36)
            }

            HStack {
                if let e = energy {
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
                Spacer()
                Button("Maliyet") {
                    editingSession = session
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(CarTheme.textSecondary)
            }
        }
        .padding(14)
        .carSurface(cornerRadius: 14)
    }
}

private struct ChargeCostSheet: View {
    @Environment(MgtAppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let session: MgtChargeSession

    @State private var energyText = ""
    @State private var priceText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Enerji & Birim Fiyat") {
                    TextField("Alınan enerji (kWh)", text: $energyText)
                        .keyboardType(.decimalPad)
                        .monospacedDigit()
                    TextField("Birim fiyat (TL / kWh)", text: $priceText)
                        .keyboardType(.decimalPad)
                        .monospacedDigit()
                }
                .listRowBackground(CarTheme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(CarTheme.background)
            .navigationTitle("Şarj Maliyeti")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("İptal") { dismiss() }
                        .foregroundStyle(CarTheme.textSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Kaydet") {
                        let energy = Double(energyText.replacingOccurrences(of: ",", with: "."))
                        let price = Double(priceText.replacingOccurrences(of: ",", with: "."))
                        store.saveChargeCost(vin: session.vin, sessionStart: session.startTs, energyKwh: energy, unitPrice: price)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(CarTheme.textPrimary)
                }
            }
            .onAppear {
                let saved = store.chargeCost(for: session)
                if let e = saved?.energyKwh ?? session.estimatedEnergyKwh {
                    energyText = CarFormatters.decimal(e, digits: 2)
                }
                if let p = saved?.unitPrice {
                    priceText = CarFormatters.decimal(p, digits: 2)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
