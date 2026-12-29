import SwiftUI

struct ClimateView: View {
    @Environment(MgtAppStore.self) private var store

    @State private var localTemp: Int = 22
    @State private var seatLeft: Int = 0
    @State private var seatRight: Int = 0

    private var sample: MgtSample? { store.currentSample }
    private var climateOn: Bool { sample?.climateOn == 1 }
    private var showSeats: Bool { store.currentVehicle?.isComfortTrim != true }
    private var climateRange: ClosedRange<Int> { store.currentVehicle?.climateRange ?? 17...33 }

    private var activeTint: Color {
        CarTheme.climateTint(targetC: Double(localTemp), interiorC: sample?.intTempC, exteriorC: sample?.extTempC)
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 8)

            // Cutaway rim-lit black MG4 interior with seat heat controls
            ZStack {
                Image("mg4_climate")
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 270)
                    .frame(maxHeight: 430)

                if showSeats {
                    HStack(spacing: 42) {
                        seatButton(side: "Sol", level: seatLeft) {
                            let next = seatLeft == 0 ? 3 : seatLeft - 1
                            seatLeft = next
                            Task {
                                await store.sendCommand("heated_seats", seatLeft: seatLeft, seatRight: seatRight, slot: "heated_seats")
                            }
                        }
                        seatButton(side: "Sağ", level: seatRight) {
                            let next = seatRight == 0 ? 3 : seatRight - 1
                            seatRight = next
                            Task {
                                await store.sendCommand("heated_seats", seatLeft: seatLeft, seatRight: seatRight, slot: "heated_seats")
                            }
                        }
                    }
                    .padding(.top, 16)
                }
            }
            .padding(.horizontal, 16)

            Spacer(minLength: 12)

            // Bottom minimalist climate sheet
            VStack(spacing: 18) {
                HStack(spacing: 12) {
                    tempBadge("İç", value: sample?.intTempC)
                    Text("·").foregroundStyle(CarTheme.textTertiary)
                    tempBadge("Dış", value: sample?.extTempC)
                }

                // Temperature stepper
                HStack(spacing: 24) {
                    Button {
                        guard localTemp > climateRange.lowerBound else { return }
                        CarHaptics.selection()
                        localTemp -= 1
                        if climateOn {
                            Task { await store.sendCommand("climate_on", temperatureC: localTemp, slot: "climate") }
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(CarTheme.textPrimary)
                            .frame(width: 48, height: 48)
                            .carSurface(cornerRadius: 24)
                    }
                    .buttonStyle(.plain)
                    .disabled(!store.settings.allowWrite || localTemp <= climateRange.lowerBound)

                    Text("\(localTemp)°")
                        .font(.system(size: 52, weight: .light))
                        .monospacedDigit()
                        .foregroundStyle(climateOn ? activeTint : CarTheme.textPrimary)
                        .frame(minWidth: 96)

                    Button {
                        guard localTemp < climateRange.upperBound else { return }
                        CarHaptics.selection()
                        localTemp += 1
                        if climateOn {
                            Task { await store.sendCommand("climate_on", temperatureC: localTemp, slot: "climate") }
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(CarTheme.textPrimary)
                            .frame(width: 48, height: 48)
                            .carSurface(cornerRadius: 24)
                    }
                    .buttonStyle(.plain)
                    .disabled(!store.settings.allowWrite || localTemp >= climateRange.upperBound)
                }

                HStack(spacing: 10) {
                    // Power toggle
                    Button {
                        Task {
                            if climateOn {
                                await store.sendCommand("climate_off", slot: "climate")
                            } else {
                                await store.sendCommand("climate_on", temperatureC: localTemp, slot: "climate")
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if store.sendingSlots.contains("climate") {
                                ProgressView().controlSize(.small).tint(climateOn ? .black : CarTheme.textPrimary)
                            } else {
                                Image(systemName: "power")
                                    .font(.system(size: 16, weight: .semibold))
                            }
                            Text(climateOn ? "Kapat" : "Aç")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(climateOn ? .black : CarTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(
                            climateOn ? activeTint : CarTheme.surfacePressed,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(climateOn ? Color.clear : CarTheme.hairline, lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!store.settings.allowWrite || store.sendingSlots.contains("climate"))

                    // Defrost button
                    Button {
                        Task { await store.sendCommand("defrost", temperatureC: localTemp, slot: "defrost") }
                    } label: {
                        HStack(spacing: 8) {
                            if store.sendingSlots.contains("defrost") {
                                ProgressView().controlSize(.small).tint(CarTheme.textPrimary)
                            } else {
                                Image(systemName: "windshield.front.and.heat.waves")
                                    .font(.system(size: 16, weight: .medium))
                            }
                            Text("Ön cam")
                                .font(.subheadline.weight(.medium))
                        }
                        .foregroundStyle(CarTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .carSurface(cornerRadius: 14)
                    }
                    .buttonStyle(.plain)
                    .disabled(!store.settings.allowWrite || store.sendingSlots.contains("defrost"))
                }
            }
            .padding(20)
            .carSurface(cornerRadius: 24)
            .padding(.horizontal, 16)
            .padding(.bottom, 18)
        }
        .background(CarTheme.background)
        .navigationTitle("Klima")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            localTemp = min(climateRange.upperBound, max(climateRange.lowerBound, store.targetClimateTemp))
            seatLeft = sample?.seatHeatLeft ?? 0
            seatRight = sample?.seatHeatRight ?? 0
        }
        .onChange(of: sample?.seatHeatLeft) { _, new in
            if let new { seatLeft = new }
        }
        .onChange(of: sample?.seatHeatRight) { _, new in
            if let new { seatRight = new }
        }
    }

    private func tempBadge(_ title: String, value: Double?) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(CarTheme.textSecondary)
            Text(value.map { "\(Int($0.rounded()))°C" } ?? "—")
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(CarTheme.textPrimary)
        }
    }

    private func seatButton(side: String, level: Int, action: @escaping () -> Void) -> some View {
        let isOn = level > 0
        return Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: "carseat.right.and.heat.waves")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(isOn ? CarTheme.heating : CarTheme.textSecondary)
                    .scaleEffect(x: side == "Sol" ? -1 : 1, y: 1)

                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { idx in
                        Capsule()
                            .fill(idx < level ? CarTheme.heating : Color.white.opacity(0.18))
                            .frame(width: 9, height: 3)
                    }
                }
            }
            .frame(width: 56, height: 50)
            .carSurface(
                cornerRadius: 14,
                strokeColor: isOn ? CarTheme.heating.opacity(0.5) : CarTheme.hairlineStrong
            )
        }
        .buttonStyle(.plain)
        .disabled(!store.settings.allowWrite)
        .accessibilityLabel("\(side) koltuk ısıtma seviye \(level)")
    }
}
