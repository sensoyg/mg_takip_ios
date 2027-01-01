import Charts
import SwiftUI

struct DriveHistoryView: View {
    @Environment(MgtAppStore.self) private var store

    private enum Tab: String, CaseIterable, Identifiable {
        case trips = "Sürüşler"
        case idle = "Bekleme"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .trips
    @State private var selectedDays = 30

    private var filteredSamples: [MgtSample] {
        let cutoff = Date().timeIntervalSince1970 * 1000.0 - Double(selectedDays) * 86_400_000.0
        return store.currentSamples.filter { $0.ts >= cutoff }
    }

    private var trips: [MgtTripSession] {
        MgtAnalytics.buildTrips(from: filteredSamples)
    }

    private var idleSessions: [MgtIdleSession] {
        MgtAnalytics.buildIdleSessions(from: filteredSamples)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    Picker("Görünüm", selection: $tab) {
                        ForEach(Tab.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    Menu {
                        Button("7 gün") { selectedDays = 7 }
                        Button("30 gün") { selectedDays = 30 }
                        Button("90 gün") { selectedDays = 90 }
                    } label: {
                        HStack(spacing: 3) {
                            Text("\(selectedDays)g")
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                        }
                        .foregroundStyle(CarTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .carSurface(cornerRadius: 10)
                    }
                }

                if tab == .trips {
                    if trips.isEmpty {
                        emptyCard("Bu aralıkta sürüş kaydı yok.")
                    } else {
                        HStack(spacing: 10) {
                            stat("Sürüş", "\(trips.count)")
                            stat("Mesafe", "\(CarFormatters.decimal(trips.reduce(0) { $0 + $1.distanceKm }, digits: 1)) km")
                            stat("Süre", CarFormatters.durationMinutes(trips.reduce(0) { $0 + $1.durationMinutes }))
                        }

                        VStack(spacing: 10) {
                            ForEach(trips.prefix(40)) { trip in
                                tripCard(trip)
                            }
                        }
                    }
                } else {
                    if idleSessions.isEmpty {
                        emptyCard("Bu aralıkta klima / bekleme kaydı yok.")
                    } else {
                        VStack(spacing: 10) {
                            ForEach(idleSessions.prefix(40)) { item in
                                idleCard(item)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        .background(CarTheme.background)
        .navigationTitle("Sürüş")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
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

    private func tripCard(_ trip: MgtTripSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(CarFormatters.dayMonthTime.string(from: Date(timeIntervalSince1970: trip.startTs / 1000.0)))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textPrimary)
                    Text(CarFormatters.durationMinutes(trip.durationMinutes))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textSecondary)
                }
                Spacer()
                Text("\(CarFormatters.decimal(trip.distanceKm, digits: 1)) km")
                    .font(.headline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textPrimary)
            }

            HStack(spacing: 14) {
                if let s = trip.startSoc, let e = trip.endSoc {
                    Text("%\(Int(s.rounded())) → %\(Int(e.rounded()))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textSecondary)
                }
                if let cons = trip.consumptionKwhPer100 {
                    Text("\(CarFormatters.decimal(cons, digits: 1)) kWh/100km")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textSecondary)
                }
                if let avg = trip.avgSpeedKmh {
                    Text("Ort \(Int(avg.rounded())) km/s")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textTertiary)
                }
            }

            if trip.samples.count >= 2 {
                Chart(trip.samples) { pt in
                    if let speed = pt.speedKmh {
                        LineMark(
                            x: .value("Saat", Date(timeIntervalSince1970: pt.ts / 1000.0)),
                            y: .value("km/s", speed)
                        )
                        .foregroundStyle(CarTheme.textPrimary.opacity(0.75))
                        .interpolationMethod(.linear)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartPlotStyle { $0.clipped() }
                .frame(height: 30)
                .clipped()
            }
        }
        .padding(14)
        .carSurface(cornerRadius: 14)
    }

    private func idleCard(_ item: MgtIdleSession) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.kind)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CarTheme.textPrimary)
                Text(CarFormatters.dayMonthTime.string(from: Date(timeIntervalSince1970: item.startTs / 1000.0)))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textSecondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(CarFormatters.durationMinutes(item.durationMinutes))
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textPrimary)
                if let temp = item.cabinTempC {
                    Text("İç \(Int(temp.rounded()))°C")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textSecondary)
                }
            }
        }
        .padding(14)
        .carSurface(cornerRadius: 14)
    }

    private func emptyCard(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(CarTheme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
            .carSurface(cornerRadius: 16)
    }
}
