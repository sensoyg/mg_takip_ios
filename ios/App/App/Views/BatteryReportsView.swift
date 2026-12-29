import Charts
import SwiftUI

struct BatteryReportsView: View {
    enum ReportTab: String, CaseIterable, Identifiable {
        case overview = "Özet"
        case telemetry = "Telemetri"
        case balance = "Klima & Denge"
        var id: String { rawValue }
    }

    private enum MonthlyMetric: String, CaseIterable, Identifiable {
        case distance = "km"
        case cost = "₺"
        case energy = "kWh"
        var id: String { rawValue }
    }

    private struct BalanceSeriesPoint: Identifiable {
        let id: String
        let date: Date
        let series: String
        let minutes: Double
    }

    @Environment(MgtAppStore.self) private var store

    let initialTab: ReportTab
    @State private var selectedTab: ReportTab
    @State private var selectedMonthlyMetric: MonthlyMetric = .distance
    @State private var balanceDays: Int = 30

    init(initialTab: ReportTab = .overview) {
        self.initialTab = initialTab
        _selectedTab = State(initialValue: initialTab)
    }

    private var health: MgtServerHealthReport? { store.serverHealth }
    private var sample: MgtSample? { store.currentSample }
    private var unit: String { store.settings.pressureUnit }

    private var filteredBalanceSamples: [MgtSample] {
        let cutoff = Date().timeIntervalSince1970 * 1000.0 - Double(balanceDays) * 86_400_000.0
        return store.currentSamples.filter { $0.ts >= cutoff }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("Sekme", selection: $selectedTab) {
                    ForEach(ReportTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)

                switch selectedTab {
                case .overview:
                    sohCard
                    batteryTempCard
                    tyresCard
                    monthlyReportsCard
                case .telemetry:
                    ChartsView(embedded: true)
                case .balance:
                    balanceTabContent
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .background(CarTheme.background)
        .navigationTitle(selectedTab == .telemetry ? "Telemetri" : (selectedTab == .balance ? "Klima & Denge" : "Batarya & Raporlar"))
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

    // MARK: - Balance & Idle Sessions Tab

    private var balanceTabContent: some View {
        let dailyPoints = MgtAnalytics.buildDailyBalance(
            from: store.currentSamples,
            days: balanceDays,
            minTripDistanceKm: store.settings.minTripDistanceKm
        )
        let idleSessions = MgtAnalytics.buildIdleSessions(from: filteredBalanceSamples)
        let totalDriveMin = dailyPoints.reduce(0) { $0 + $1.driveMin }
        let totalIdleMin = dailyPoints.reduce(0) { $0 + $1.idleMin }

        let seriesPoints: [BalanceSeriesPoint] = dailyPoints.flatMap { pt in
            [
                BalanceSeriesPoint(id: "\(pt.id)-drive", date: pt.date, series: "Sürüş", minutes: pt.driveMin),
                BalanceSeriesPoint(id: "\(pt.id)-idle", date: pt.date, series: "Klima / Bekleme", minutes: pt.idleMin),
            ]
        }

        return VStack(spacing: 16) {
            // Range selector
            Picker("Aralık", selection: $balanceDays) {
                Text("7g").tag(7)
                Text("30g").tag(30)
                Text("90g").tag(90)
                Text("1y").tag(365)
            }
            .pickerStyle(.segmented)

            // Totals
            HStack(spacing: 10) {
                balanceStatTile("Sürüş", CarFormatters.durationMinutes(totalDriveMin), tint: CarTheme.charging)
                balanceStatTile("Klima / Bekleme", CarFormatters.durationMinutes(totalIdleMin), tint: HistoryPalette.altitudeAmber)
                balanceStatTile("Oturum", "\(idleSessions.count)", tint: CarTheme.textPrimary)
            }

            // Dual-series Chart
            VStack(alignment: .leading, spacing: 12) {
                Text("Günlük Sürüş / Klima Dengesi")
                    .font(.headline)
                    .foregroundStyle(CarTheme.textPrimary)

                if dailyPoints.isEmpty {
                    Text("Seçili aralıkta sürüş veya klima/bekleme kaydı yok.")
                        .font(.subheadline)
                        .foregroundStyle(CarTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                } else {
                    Chart(seriesPoints) { pt in
                        if balanceDays <= 35 {
                            BarMark(
                                x: .value("Gün", pt.date, unit: .day),
                                y: .value("Dakika", pt.minutes)
                            )
                            .foregroundStyle(by: .value("Tür", pt.series))
                            .position(by: .value("Tür", pt.series))
                            .cornerRadius(4)
                        } else {
                            LineMark(
                                x: .value("Gün", pt.date, unit: .day),
                                y: .value("Dakika", pt.minutes)
                            )
                            .foregroundStyle(by: .value("Tür", pt.series))
                            .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.monotone)
                        }
                    }
                    .chartForegroundStyleScale([
                        "Sürüş": CarTheme.charging,
                        "Klima / Bekleme": HistoryPalette.altitudeAmber,
                    ])
                    .chartLegend(position: .bottom, spacing: 12)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.4)).foregroundStyle(CarTheme.hairline)
                            AxisValueLabel().foregroundStyle(CarTheme.textTertiary)
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading) { value in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(CarTheme.hairline)
                            AxisValueLabel {
                                if let m = value.as(Double.self) {
                                    Text("\(Int(m.rounded())) dk")
                                        .font(.caption2)
                                        .monospacedDigit()
                                        .foregroundStyle(CarTheme.textTertiary)
                                }
                            }
                        }
                    }
                    .frame(height: 210)
                }
            }
            .padding(16)
            .carSurface(cornerRadius: 16)

            // Idle / Climate Sessions List
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Klima & Bekleme Oturumları")
                        .font(.headline)
                        .foregroundStyle(CarTheme.textPrimary)
                    Spacer()
                    Text("\(idleSessions.count)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textSecondary)
                }

                if idleSessions.isEmpty {
                    Text("Seçili aralıkta park halinde klima veya bekleme oturumu kaydedilmedi.")
                        .font(.footnote)
                        .foregroundStyle(CarTheme.textSecondary)
                        .padding(.vertical, 12)
                } else {
                    VStack(spacing: 0) {
                        let shown = Array(idleSessions.prefix(40))
                        ForEach(Array(shown.enumerated()), id: \.element.id) { idx, session in
                            VStack(spacing: 4) {
                                HStack {
                                    Text(CarFormatters.dayMonthTime.string(from: Date(timeIntervalSince1970: session.startTs / 1000.0)))
                                        .font(.subheadline.weight(.medium))
                                        .monospacedDigit()
                                        .foregroundStyle(CarTheme.textPrimary)
                                    Spacer()
                                    Text(CarFormatters.durationMinutes(session.durationMinutes))
                                        .font(.subheadline.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(HistoryPalette.altitudeAmber)
                                }
                                HStack(spacing: 8) {
                                    Text(session.kind)
                                    if let temp = session.cabinTempC {
                                        Text("· \(Int(temp.rounded()))°C")
                                    }
                                    if let s = session.startSoc, let e = session.endSoc {
                                        Text("· %\(Int(s.rounded())) → %\(Int(e.rounded()))")
                                    }
                                    Spacer()
                                }
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(CarTheme.textSecondary)
                            }
                            .padding(.vertical, 10)

                            if idx < shown.count - 1 {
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

    private func balanceStatTile(_ label: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(CarTheme.textTertiary)
                .lineLimit(1)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .carSurface(cornerRadius: 12)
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
