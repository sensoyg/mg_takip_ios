import SwiftUI

struct ClimateView: View {
    @Environment(MgtAppStore.self) private var store

    @State private var localTemp: Int = 22
    @State private var seatLeft: Int = 0
    @State private var seatRight: Int = 0
    @State private var seatRearLeft: Int = 0
    @State private var seatRearRight: Int = 0
    @State private var steeringHeat: Int = 0

    @State private var tempDebounceTask: Task<Void, Never>?
    @State private var seatDebounceTask: Task<Void, Never>?
    @State private var rearSeatDebounceTask: Task<Void, Never>?
    @State private var pendingTempValue: Int?
    @State private var pendingFrontSeats: (Int, Int)?
    @State private var pendingRearSeats: (Int, Int)?

    private var sample: MgtSample? { store.currentSample }
    private var climateOn: Bool { sample?.climateOn == 1 }
    private var showSeats: Bool { store.currentVehicle?.isComfortTrim != true }
    private var climateRange: ClosedRange<Int> { store.currentVehicle?.climateRange ?? 17...33 }
    private var hasPendingDebounce: Bool {
        pendingTempValue != nil || pendingFrontSeats != nil || pendingRearSeats != nil
    }

    private var activeTint: Color {
        CarTheme.climateTint(targetC: Double(localTemp), interiorC: sample?.intTempC, exteriorC: sample?.extTempC)
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 8)

            // Cutaway rim-lit black MG4 interior with controls anchored directly to steering wheel & seats
            Image("mg4_climate")
                .resizable()
                .scaledToFit()
                .overlay {
                    if showSeats {
                        GeometryReader { geo in
                            let w = geo.size.width
                            let h = geo.size.height

                            steeringHeatButton
                                .position(x: w * 0.347, y: h * 0.397)

                            seatOverlayButton(side: "Sol ön", level: seatLeft) {
                                let next = seatLeft == 0 ? 3 : seatLeft - 1
                                seatLeft = next
                                scheduleFrontSeatsCommand(left: seatLeft, right: seatRight)
                            }
                            .position(x: w * 0.348, y: h * 0.515)

                            seatOverlayButton(side: "Sağ ön", level: seatRight) {
                                let next = seatRight == 0 ? 3 : seatRight - 1
                                seatRight = next
                                scheduleFrontSeatsCommand(left: seatLeft, right: seatRight)
                            }
                            .position(x: w * 0.663, y: h * 0.515)

                            rearSeatOverlayButton(side: "Sol arka", level: seatRearLeft) {
                                let next = seatRearLeft == 0 ? 3 : 0
                                seatRearLeft = next
                                scheduleRearSeatsCommand(left: seatRearLeft, right: seatRearRight)
                            }
                            .position(x: w * 0.355, y: h * 0.690)

                            rearSeatOverlayButton(side: "Sağ arka", level: seatRearRight) {
                                let next = seatRearRight == 0 ? 3 : 0
                                seatRearRight = next
                                scheduleRearSeatsCommand(left: seatRearLeft, right: seatRearRight)
                            }
                            .position(x: w * 0.655, y: h * 0.690)
                        }
                    }
                }
                .frame(maxWidth: 290, maxHeight: 440)
                .padding(.horizontal, 16)

            Spacer(minLength: 10)

            // Bottom minimalist climate sheet
            VStack(spacing: 16) {
                HStack(spacing: 12) {
                    tempBadge("İç", value: sample?.intTempC)
                    Text("·").foregroundStyle(CarTheme.textTertiary)
                    tempBadge("Dış", value: sample?.extTempC)
                    if showSeats && (steeringHeat > 0 || seatLeft > 0 || seatRight > 0 || seatRearLeft > 0 || seatRearRight > 0) {
                        Text("·").foregroundStyle(CarTheme.textTertiary)
                        Text(activeHeatSummary)
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.heating)
                            .lineLimit(1)
                    }
                }

                if hasPendingDebounce {
                    HStack(spacing: 6) {
                        Image(systemName: "clock")
                            .font(.caption2)
                        Text("2 sn içinde gönderilecek")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(CarTheme.textSecondary)
                    .transition(.opacity)
                }

                // Temperature stepper
                HStack(spacing: 24) {
                    Button {
                        guard localTemp > climateRange.lowerBound else { return }
                        CarHaptics.selection()
                        localTemp -= 1
                        if climateOn {
                            scheduleTempCommand(localTemp)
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
                            scheduleTempCommand(localTemp)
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
                        tempDebounceTask?.cancel()
                        tempDebounceTask = nil
                        pendingTempValue = nil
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
                        tempDebounceTask?.cancel()
                        tempDebounceTask = nil
                        pendingTempValue = nil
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
            .animation(CarTheme.quickSpring, value: hasPendingDebounce)
        }
        .background(CarTheme.background)
        .navigationTitle("Klima")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            localTemp = min(climateRange.upperBound, max(climateRange.lowerBound, store.targetClimateTemp))
            seatLeft = sample?.seatHeatLeft ?? 0
            seatRight = sample?.seatHeatRight ?? 0
            steeringHeat = sample?.steeringHeat ?? 0
        }
        .onDisappear {
            flushPendingDebouncedCommands()
        }
        .onChange(of: sample?.seatHeatLeft) { _, new in
            if pendingFrontSeats == nil, let new { seatLeft = new }
        }
        .onChange(of: sample?.seatHeatRight) { _, new in
            if pendingFrontSeats == nil, let new { seatRight = new }
        }
        .onChange(of: sample?.steeringHeat) { _, new in
            if let new { steeringHeat = new }
        }
    }

    private func scheduleTempCommand(_ temp: Int) {
        tempDebounceTask?.cancel()
        pendingTempValue = temp
        tempDebounceTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            let target = pendingTempValue ?? temp
            pendingTempValue = nil
            tempDebounceTask = nil
            await store.sendCommand("climate_on", temperatureC: target, slot: "climate")
        }
    }

    private func scheduleFrontSeatsCommand(left: Int, right: Int) {
        seatDebounceTask?.cancel()
        pendingFrontSeats = (left, right)
        seatDebounceTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            let target = pendingFrontSeats ?? (left, right)
            pendingFrontSeats = nil
            seatDebounceTask = nil
            await store.sendCommand(
                "heated_seats",
                seatLeft: target.0,
                seatRight: target.1,
                slot: "heated_seats"
            )
        }
    }

    private func scheduleRearSeatsCommand(left: Int, right: Int) {
        rearSeatDebounceTask?.cancel()
        pendingRearSeats = (left, right)
        rearSeatDebounceTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            let target = pendingRearSeats ?? (left, right)
            pendingRearSeats = nil
            rearSeatDebounceTask = nil
            await store.sendCommand(
                "heated_seats_rear",
                seatRearLeft: target.0,
                seatRearRight: target.1,
                slot: "heated_seats_rear"
            )
        }
    }

    private func flushPendingDebouncedCommands() {
        let appStore = store
        if let targetTemp = pendingTempValue {
            tempDebounceTask?.cancel()
            tempDebounceTask = nil
            pendingTempValue = nil
            Task {
                await appStore.sendCommand("climate_on", temperatureC: targetTemp, slot: "climate")
            }
        }
        if let front = pendingFrontSeats {
            seatDebounceTask?.cancel()
            seatDebounceTask = nil
            pendingFrontSeats = nil
            Task {
                await appStore.sendCommand(
                    "heated_seats",
                    seatLeft: front.0,
                    seatRight: front.1,
                    slot: "heated_seats"
                )
            }
        }
        if let rear = pendingRearSeats {
            rearSeatDebounceTask?.cancel()
            rearSeatDebounceTask = nil
            pendingRearSeats = nil
            Task {
                await appStore.sendCommand(
                    "heated_seats_rear",
                    seatRearLeft: rear.0,
                    seatRearRight: rear.1,
                    slot: "heated_seats_rear"
                )
            }
        }
    }

    private var activeHeatSummary: String {
        var parts: [String] = []
        if steeringHeat > 0 { parts.append("Direksiyon") }
        if seatLeft > 0 { parts.append("Ön Sol \(seatLeft)") }
        if seatRight > 0 { parts.append("Ön Sağ \(seatRight)") }
        if seatRearLeft > 0 { parts.append("Arka Sol") }
        if seatRearRight > 0 { parts.append("Arka Sağ") }
        return parts.joined(separator: " · ")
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

    private var steeringHeatButton: some View {
        let isOn = steeringHeat > 0
        let isBusy = store.sendingSlots.contains("steering_wheel_heat")
        return Button {
            CarHaptics.selection()
            let next = isOn ? 0 : 1
            steeringHeat = next
            Task {
                await store.sendCommand(
                    "steering_wheel_heat",
                    seatLeft: next,
                    steeringHeat: next,
                    slot: "steering_wheel_heat"
                )
            }
        } label: {
            ZStack {
                Circle()
                    .fill(isOn ? CarTheme.heating.opacity(0.24) : Color.black.opacity(0.32))
                    .frame(width: 44, height: 44)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isOn ? CarTheme.heating.opacity(0.85) : Color.white.opacity(0.28),
                                lineWidth: isOn ? 1.5 : 0.9
                            )
                    )

                if isBusy {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(CarTheme.textPrimary)
                } else {
                    Image(systemName: "steeringwheel")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(isOn ? CarTheme.heating : Color.white.opacity(0.82))
                }
            }
            .frame(width: 48, height: 48)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!store.settings.allowWrite || isBusy)
        .accessibilityLabel(isOn ? "Direksiyon ısıtma açık, kapat" : "Direksiyon ısıtma kapalı, aç")
    }

    private func seatOverlayButton(side: String, level: Int, action: @escaping () -> Void) -> some View {
        let isOn = level > 0
        return Button {
            CarHaptics.selection()
            action()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: "heat.waves")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(isOn ? CarTheme.heating : Color.white.opacity(0.68))

                HStack(spacing: 3.5) {
                    ForEach(0..<3, id: \.self) { idx in
                        Capsule()
                            .fill(idx < level ? CarTheme.heating : Color.white.opacity(0.28))
                            .frame(width: 9, height: 3.2)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background(
                isOn ? CarTheme.heating.opacity(0.18) : Color.black.opacity(0.26),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isOn ? CarTheme.heating.opacity(0.75) : Color.white.opacity(0.20),
                        lineWidth: isOn ? 1.2 : 0.75
                    )
            )
            .frame(minWidth: 54, minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!store.settings.allowWrite)
        .accessibilityLabel("\(side) koltuk ısıtma seviye \(level)")
    }

    private func rearSeatOverlayButton(side: String, level: Int, action: @escaping () -> Void) -> some View {
        let isOn = level > 0
        return Button {
            CarHaptics.selection()
            action()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: "heat.waves")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isOn ? CarTheme.heating : Color.white.opacity(0.64))

                Capsule()
                    .fill(isOn ? CarTheme.heating : Color.white.opacity(0.26))
                    .frame(width: 14, height: 3.2)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                isOn ? CarTheme.heating.opacity(0.18) : Color.black.opacity(0.26),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isOn ? CarTheme.heating.opacity(0.75) : Color.white.opacity(0.20),
                        lineWidth: isOn ? 1.2 : 0.75
                    )
            )
            .frame(minWidth: 46, minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!store.settings.allowWrite)
        .accessibilityLabel(isOn ? "\(side) koltuk ısıtma açık, kapat" : "\(side) koltuk ısıtma kapalı, aç")
    }
}
