import Charts
import SwiftUI

struct BatteryReportsView: View {
    @Environment(MgtAppStore.self) private var store

    private enum MonthlyMetric: String, CaseIterable, Identifiable {
        case distance = "km"
        case cost = "₺"
        case energy = "kWh"
        var id: String { rawValue }
    }

    @State private var selectedMonthlyMetric: MonthlyMetric = .distance

    private var health: MgtServerHealthReport? { store.serverHealth }
    private var sample: MgtSample? { store.currentSample }
    private var unit: String { store.settings.pressureUnit }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                sohCard
                batteryTempCard
                tyresCard
                monthlyReportsCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .background(CarTheme.background)
        .navigationTitle("Batarya & Raporlar")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            if store.isServerMode {
                await store.refreshServerData()
            }
        }
        .task {
            if store.isServerMode {
                await store.refreshServerData()
            }
        }
    }

    // MARK: - SoH Health Card

    private var sohCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Batarya Sağlığı (SoH)")
                        .font(.headline)
                        .foregroundStyle(CarTheme.textPrimary)
                    Text(store.isServerMode ? "MG4Control 1 Hz sağlık kaydı" : "Öz-sunucu bağlantısı ile görünür")
                        .font(.caption)
                        .foregroundStyle(CarTheme.textSecondary)
                }
                Spacer()
                Text(health?.latestSohPct.map { "%\(CarFormatters.decimal($0, digits: 1))" } ?? "—")
                    .font(.system(size: 32, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(health?.latestSohPct != nil ? CarTheme.charging : CarTheme.textSecondary)
            }

            if let trend = health?.sohTrend, trend.count >= 2 {
                Chart(trend) { pt in
                    LineMark(
                        x: .value("Tarih", Date(timeIntervalSince1970: pt.ts / 1000.0)),
                        y: .value("SoH", pt.sohPct)
                    )
                    .foregroundStyle(CarTheme.charging)
                    .lineStyle(StrokeStyle(lineWidth: 2.2))
                    .interpolationMethod(.monotone)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 120)
            }
        }
        .padding(16)
        .carSurface(cornerRadius: 16)
    }

    // MARK: - Battery Temperature Card

    private var batteryTempCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Batarya Sıcaklığı")
                .font(.headline)
                .foregroundStyle(CarTheme.textPrimary)

            if let bt = health?.batteryTemp {
                HStack(spacing: 10) {
                    tempStatTile("En Düşük", bt.minC, tint: CarTheme.cooling)
                    tempStatTile("Ortalama", bt.avgC, tint: CarTheme.textPrimary)
                    tempStatTile("En Yüksek", bt.maxC, tint: CarTheme.heating)
                }
            } else {
                Text("Henüz batarya sıcaklık verisi kaydedilmedi.")
                    .font(.footnote)
                    .foregroundStyle(CarTheme.textSecondary)
            }
        }
        .padding(16)
        .carSurface(cornerRadius: 16)
    }

    private func tempStatTile(_ label: String, _ value: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(CarTheme.textTertiary)
            Text("\(CarFormatters.decimal(value, digits: 1))°C")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CarTheme.surfacePressed, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 4 Tyres Summary

    private var tyresCard: some View {
        let srvTyres = health?.tyres
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Lastikler")
                    .font(.headline)
                    .foregroundStyle(CarTheme.textPrimary)
                Spacer()
                Text(unit)
                    .font(.caption)
                    .foregroundStyle(CarTheme.textSecondary)
            }

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    tyreTile("Sol Ön", bar: srvTyres?.fl.bar ?? sample?.tyreFlBar, tempC: srvTyres?.fl.tempC)
                    tyreTile("Sağ Ön", bar: srvTyres?.fr.bar ?? sample?.tyreFrBar, tempC: srvTyres?.fr.tempC)
                }
                HStack(spacing: 10) {
                    tyreTile("Sol Arka", bar: srvTyres?.rl.bar ?? sample?.tyreRlBar, tempC: srvTyres?.rl.tempC)
                    tyreTile("Sağ Arka", bar: srvTyres?.rr.bar ?? sample?.tyreRrBar, tempC: srvTyres?.rr.tempC)
                }
            }
        }
        .padding(16)
        .carSurface(cornerRadius: 16)
    }

    private func tyreTile(_ label: String, bar: Double?, tempC: Double?) -> some View {
        let abnormal = MgtAnalytics.isPressureAbnormal(bar: bar)
        return VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(CarTheme.textTertiary)
            Text(MgtAnalytics.formatPressure(bar: bar, unit: unit))
                .font(.headline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(abnormal ? CarTheme.warning : CarTheme.textPrimary)
            if let tempC {
                Text("\(Int(tempC.rounded()))°C")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textSecondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CarTheme.surfacePressed, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(abnormal ? CarTheme.warning.opacity(0.45) : .clear, lineWidth: 1)
        )
    }

    // MARK: - Monthly Reports Card

    private var monthlyReportsCard: some View {
        let months = (health?.monthly ?? []).sorted { $0.month < $1.month }

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Aylık Raporlar")
                    .font(.headline)
                    .foregroundStyle(CarTheme.textPrimary)
                Spacer()
                if let avg = health?.weightedEnergyPriceTry, avg > 0 {
                    Text("Ort. ₺\(CarFormatters.decimal(avg, digits: 2))/kWh")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textSecondary)
                }
            }

            if months.isEmpty {
                Text("Aylık özet için öz-sunucudan sürüş/şarj verisi bekleniyor.")
                    .font(.footnote)
                    .foregroundStyle(CarTheme.textSecondary)
                    .padding(.vertical, 12)
            } else {
                Picker("Metrik", selection: $selectedMonthlyMetric) {
                    ForEach(MonthlyMetric.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)

                Chart(months) { m in
                    let val: Double = {
                        switch selectedMonthlyMetric {
                        case .distance: return m.distanceKm
                        case .cost: return m.chargeCostTry > 0 ? m.chargeCostTry : m.tripCostTry
                        case .energy: return m.netKwh
                        }
                    }()
                    BarMark(
                        x: .value("Ay", HistoryFormatters.shortMonthLabel(from: m.month)),
                        y: .value(selectedMonthlyMetric.rawValue, val)
                    )
                    .foregroundStyle(selectedMonthlyMetric == .cost ? CarTheme.charging : HistoryPalette.tripBlue)
                    .cornerRadius(6)
                }
                .frame(height: 170)

                VStack(spacing: 0) {
                    ForEach(Array(months.reversed().enumerated()), id: \.element.id) { idx, m in
                        VStack(spacing: 6) {
                            HStack {
                                Text(HistoryFormatters.monthDisplayName(from: m.month))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(CarTheme.textPrimary)
                                Spacer()
                                Text(HistoryFormatters.tryText(m.chargeCostTry > 0 ? m.chargeCostTry : m.tripCostTry))
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(CarTheme.charging)
                            }
                            HStack(spacing: 10) {
                                Text("\(CarFormatters.decimal(m.distanceKm, digits: 0)) km")
                                Text("·")
                                Text("\(CarFormatters.decimal(m.netKwh, digits: 1)) kWh")
                                if let avg = m.avgKwhPer100km {
                                    Text("·")
                                    Text("\(CarFormatters.decimal(avg, digits: 1)) kWh/100km")
                                }
                                Spacer()
                                Text("\(m.tripCount)S / \(m.chargeCount)Ş")
                            }
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.textSecondary)
                        }
                        .padding(.vertical, 10)

                        if idx < months.count - 1 {
                            CarHairline()
                        }
                    }
                }
            }
        }
        .padding(16)
        .carSurface(cornerRadius: 16)
    }
}
