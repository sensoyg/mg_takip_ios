import SwiftUI

struct ControlView: View {
    @Environment(MgtAppStore.self) private var store
    @State private var showUnlockConfirm = false
    @State private var showTrunkConfirm = false
    @State private var showHornConfirm = false
    @State private var showVentConfirm = false
    @State private var showWindowsOpenConfirm = false

    private var sample: MgtSample? { store.currentSample }
    private var unit: String { store.settings.pressureUnit }
    private var isComfort: Bool { store.currentVehicle?.isComfortTrim == true }
    private var supportsRemoteWindows: Bool { store.currentVehicle?.supportsRemoteWindows == true }
    private var hasSunroof: Bool { store.currentVehicle?.hasSunroof == true }
    private var isLocked: Bool { sample?.locked == 1 }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                // Top-down rim-lit black MG4 with 4 corner tyre pressure + temperature pills
                ZStack {
                    VehiclePanel(page: .control, sample: sample) {
                        Image("mg4_control")
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 260)
                            .frame(minHeight: 330, maxHeight: 400)
                    }

                    VStack {
                        HStack {
                            tyrePill("Sol ön", field: "tyreFl", bar: sample?.tyreFlBar, tempC: sample?.tyreFlTempC ?? store.serverHealth?.tyres?.fl.tempC)
                            Spacer()
                            tyrePill("Sağ ön", field: "tyreFr", bar: sample?.tyreFrBar, tempC: sample?.tyreFrTempC ?? store.serverHealth?.tyres?.fr.tempC)
                        }
                        Spacer()
                        HStack {
                            tyrePill("Sol arka", field: "tyreRl", bar: sample?.tyreRlBar, tempC: sample?.tyreRlTempC ?? store.serverHealth?.tyres?.rl.tempC)
                            Spacer()
                            tyrePill("Sağ arka", field: "tyreRr", bar: sample?.tyreRrBar, tempC: sample?.tyreRrTempC ?? store.serverHealth?.tyres?.rr.tempC)
                        }
                    }
                    .padding(.vertical, 64)
                    .padding(.horizontal, 8)
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)

                // Primary 3-button controls
                HStack(spacing: 10) {
                    controlButton(
                        icon: isLocked ? "lock.open" : "lock.fill",
                        label: isLocked ? "Kilidi Aç" : "Kilitle",
                        busy: store.sendingSlots.contains("lock"),
                        enabled: store.settings.allowWrite && (!isLocked || store.settings.allowSensitive)
                    ) {
                        if isLocked {
                            showUnlockConfirm = true
                        } else {
                            Task { await store.sendCommand("lock", slot: "lock") }
                        }
                    }

                    controlButton(
                        icon: "car.side.rear.open",
                        label: "Bagaj",
                        busy: store.sendingSlots.contains("tailgate"),
                        enabled: store.settings.allowWrite && store.settings.allowSensitive
                    ) {
                        showTrunkConfirm = true
                    }

                    controlButton(
                        icon: "speaker.wave.2",
                        label: "Korna + Far",
                        busy: store.sendingSlots.contains("find_car"),
                        enabled: store.settings.allowWrite && store.settings.allowSensitive
                    ) {
                        showHornConfirm = true
                    }
                }
                .padding(.horizontal, 20)

                // Window controls (only when supported by vehicle hardware)
                if !isComfort && supportsRemoteWindows {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("CAM KONTROLÜ")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(CarTheme.textTertiary)
                            .padding(.leading, 4)

                        HStack(spacing: 10) {
                            controlButton(
                                icon: "arrow.up.to.line",
                                label: "Kapat",
                                busy: store.sendingSlots.contains("windows"),
                                enabled: store.settings.allowWrite
                            ) {
                                Task { await store.sendCommand("windows_close", slot: "windows") }
                            }

                            controlButton(
                                icon: "wind",
                                label: "Havalandır",
                                busy: store.sendingSlots.contains("windows"),
                                enabled: store.settings.allowWrite && store.settings.allowSensitive
                            ) {
                                showVentConfirm = true
                            }

                            controlButton(
                                icon: "arrow.down.to.line",
                                label: "Aç",
                                busy: store.sendingSlots.contains("windows"),
                                enabled: store.settings.allowWrite && store.settings.allowSensitive
                            ) {
                                showWindowsOpenConfirm = true
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }

                // Body & Vehicle Telemetry List
                VStack(spacing: 0) {
                    statusRow(
                        "Kapılar", field: "doorsOpen",
                        MgtAnalytics.openBodyLabel(count: sample?.doorsOpen, mask: sample?.doorsOpenMask, noun: "kapı"),
                        alert: (sample?.doorsOpen ?? 0) > 0
                    )
                    if !isComfort {
                        statusRow(
                            "Camlar", field: "windowsOpen",
                            MgtAnalytics.openBodyLabel(count: sample?.windowsOpen, mask: sample?.windowsOpenMask, noun: "cam"),
                            alert: (sample?.windowsOpen ?? 0) > 0
                        )
                    }
                    if hasSunroof, let sunroof = sample?.sunroofOpen {
                        statusRow(
                            "Sunroof", field: "sunroofOpen",
                            sunroof == 1 ? "Açık" : "Kapalı",
                            alert: sunroof == 1
                        )
                    }
                    statusRow(
                        "Bagaj", field: "bootOpen",
                        sample?.bootOpen.map { $0 == 1 ? "Açık" : "Kapalı" } ?? "—",
                        alert: sample?.bootOpen == 1
                    )
                    statusRow(
                        "Kaput", field: "bonnetOpen",
                        sample?.bonnetOpen.map { $0 == 1 ? "Açık" : "Kapalı" } ?? "—",
                        alert: sample?.bonnetOpen == 1
                    )
                    statusRow(
                        "El freni", field: "handbrake",
                        sample?.resolvedHandbrakeEngaged(for: store.currentVehicle).map { $0 ? "Çekili" : "Bırakılı" } ?? "—"
                    )
                    statusRow(
                        "12V akü", field: "auxV",
                        sample?.auxV.map { "\(CarFormatters.decimal($0, digits: 1)) V" } ?? "—"
                    )
                    statusRow(
                        "Kilometre", field: "odometerKm",
                        sample?.odometerKm.map { "\(Int($0.rounded())) km" } ?? "—",
                        showDivider: false
                    )
                }
                .carSurface(cornerRadius: 16)
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
        }
        .scrollIndicators(.hidden)
        .background(CarTheme.background)
        .refreshable { await store.refreshVehicle() }
        .navigationTitle("Kontrol")
        .navigationBarTitleDisplayMode(.inline)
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
        .confirmationDialog("Korna çalıp farlar yanacak. Emin misin?", isPresented: $showHornConfirm, titleVisibility: .visible) {
            Button("Çalıştır") {
                Task { await store.sendCommand("find_car", slot: "find_car") }
            }
            Button("Vazgeç", role: .cancel) {}
        }
        .confirmationDialog("Camlar havalandırma aralığına indirilecek. Emin misin?", isPresented: $showVentConfirm, titleVisibility: .visible) {
            Button("Havalandır") {
                Task { await store.sendCommand("windows_ventilate", slot: "windows") }
            }
            Button("Vazgeç", role: .cancel) {}
        }
        .confirmationDialog("Tüm camlar açılacak. Emin misin?", isPresented: $showWindowsOpenConfirm, titleVisibility: .visible) {
            Button("Camları Aç", role: .destructive) {
                Task { await store.sendCommand("windows_open", slot: "windows") }
            }
            Button("Vazgeç", role: .cancel) {}
        }
    }

    private func sensorTime(_ field: String) -> some View {
        let measured = sample?.observedAt(field)
        return Group {
            if let measured {
                VStack(alignment: .leading, spacing: 1) {
                    if Date().timeIntervalSince1970 * 1000 - measured > 900_000 {
                        Text("Son bilinen")
                    }
                    Text(Date(timeIntervalSince1970: measured / 1000), style: .relative)
                }
            } else {
                Text("Zaman bilinmiyor")
            }
        }
        .font(.caption2)
        .foregroundStyle(CarTheme.textTertiary)
    }

    private func tyrePill(_ label: String, field: String, bar: Double?, tempC: Double?) -> some View {
        let abnormal = MgtAnalytics.isPressureAbnormal(bar: bar)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(MgtAnalytics.formatPressure(bar: bar, unit: unit))
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(abnormal ? CarTheme.warning : CarTheme.textPrimary)
                if let tempC, tempC.isFinite {
                    Text("\(Int(tempC.rounded()))°C")
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textSecondary)
                }
            }
            Text(label)
                .font(.caption2)
                .foregroundStyle(CarTheme.textTertiary)
            if bar != nil { sensorTime(field + "Bar") }
            if tempC != nil, sample?.observedAt(field + "TempC") != sample?.observedAt(field + "Bar") {
                HStack(spacing: 3) { Text("°C").font(.caption2); sensorTime(field + "TempC") }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .carSurface(cornerRadius: 12, strokeColor: abnormal ? CarTheme.warning.opacity(0.45) : CarTheme.hairline)
    }

    private func controlButton(
        icon: String,
        label: String,
        busy: Bool,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                if busy {
                    ProgressView()
                        .controlSize(.small)
                        .tint(CarTheme.textPrimary)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(CarTheme.textPrimary)
                }
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(CarTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 68)
            .carSurface(cornerRadius: 14)
            .opacity(enabled ? 1.0 : 0.35)
        }
        .buttonStyle(.plain)
        .disabled(!enabled || busy)
    }

    private func statusRow(_ label: String, field: String, _ value: String, alert: Bool = false, showDivider: Bool = true) -> some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.subheadline).foregroundStyle(CarTheme.textSecondary)
                    sensorTime(field)
                }
                Spacer()
                Text(value)
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(alert ? CarTheme.warning : CarTheme.textPrimary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            if showDivider {
                CarHairline().padding(.horizontal, 16)
            }
        }
    }
}
