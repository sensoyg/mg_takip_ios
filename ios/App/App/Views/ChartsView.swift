import Charts
import SwiftUI

struct ChartsView: View {
    @Environment(MgtAppStore.self) private var store

    var embedded: Bool = false

    private enum TimeRange: Int, CaseIterable, Identifiable {
        case day = 1
        case week = 7
        case month = 30
        case quarter = 90
        case year = 365

        var id: Int { rawValue }
        var label: String {
            switch self {
            case .day: return "24 sa"
            case .week: return "7g"
            case .month: return "30g"
            case .quarter: return "90g"
            case .year: return "1y"
            }
        }
    }

    private enum TelemetryGroup: String, CaseIterable, Identifiable {
        case battery = "Batarya"
        case chargePower = "Şarj Gücü"
        case chargeState = "Şarj Durumu"
        case vehicle = "Araç"
        case comfort = "Konfor"
        case state = "Durum"
        case tyres = "Lastikler"

        var id: String { rawValue }

        var metrics: [TelemetryMetric] {
            TelemetryMetric.allCases.filter { $0.group == self }
        }
    }

    private enum TelemetryMetric: String, CaseIterable, Identifiable {
        // Batarya (9)
        case soc
        case rangeKm
        case batteryCapacityKwh
        case auxV
        case battTempC
        case sohPct
        case batteryHeat
        case fuelPct
        case fuelRangeKm

        // Şarj Gücü (9)
        case chargingPowerKw
        case chargingVoltageV
        case chargingCurrentA
        case chargeAcVoltageV
        case chargeAcCurrentA
        case acInputKw
        case chargeRequestedCurrentA
        case expectedPowerKw
        case chargeLossKw

        // Şarj Durumu (9)
        case charging
        case gunConnected
        case chargeCode
        case chargeCurrentLimitA
        case chargeRemainingMin
        case targetSoc
        case chargingDurationMin
        case mileageSinceChargeKm
        case energySinceChargeKwh

        // Araç (5)
        case speedKmh
        case odometerKm
        case journeyDistanceKm
        case engineOn
        case powerMode

        // Konfor (6) — windowsOpen deliberately lives in Durum
        case extTempC
        case intTempC
        case climateOn
        case seatHeatLeft
        case seatHeatRight
        case steeringHeat

        // Durum (7)
        case locked
        case doorsOpen
        case windowsOpen
        case bootOpen
        case bonnetOpen
        case sunroofOpen
        case handbrake

        // Lastikler (8)
        case tyreFlBar
        case tyreFrBar
        case tyreRlBar
        case tyreRrBar
        case tyreFlTempC
        case tyreFrTempC
        case tyreRlTempC
        case tyreRrTempC

        var id: String { rawValue }

        var group: TelemetryGroup {
            switch self {
            case .soc, .rangeKm, .batteryCapacityKwh, .auxV, .battTempC, .sohPct, .batteryHeat, .fuelPct, .fuelRangeKm:
                return .battery
            case .chargingPowerKw, .chargingVoltageV, .chargingCurrentA,
                 .chargeAcVoltageV, .chargeAcCurrentA, .acInputKw,
                 .chargeRequestedCurrentA, .expectedPowerKw, .chargeLossKw:
                return .chargePower
            case .charging, .gunConnected, .chargeCode, .chargeCurrentLimitA,
                 .chargeRemainingMin, .targetSoc, .chargingDurationMin,
                 .mileageSinceChargeKm, .energySinceChargeKwh:
                return .chargeState
            case .speedKmh, .odometerKm, .journeyDistanceKm, .engineOn, .powerMode:
                return .vehicle
            case .extTempC, .intTempC, .climateOn, .seatHeatLeft, .seatHeatRight, .steeringHeat:
                return .comfort
            case .locked, .doorsOpen, .windowsOpen, .bootOpen, .bonnetOpen, .sunroofOpen, .handbrake:
                return .state
            case .tyreFlBar, .tyreFrBar, .tyreRlBar, .tyreRrBar,
                 .tyreFlTempC, .tyreFrTempC, .tyreRlTempC, .tyreRrTempC:
                return .tyres
            }
        }

        var title: String {
            switch self {
            case .soc: return "SoC"
            case .rangeKm: return "Menzil"
            case .batteryCapacityKwh: return "Kapasite"
            case .auxV: return "12V Akü"
            case .battTempC: return "Batarya Sıcaklığı"
            case .sohPct: return "Batarya Sağlığı (SoH)"
            case .batteryHeat: return "Pil Isıtma"
            case .fuelPct: return "Yakıt"
            case .fuelRangeKm: return "Yakıt Menzili"
            case .chargingPowerKw: return "Şarj Gücü"
            case .chargingVoltageV: return "Bat. Voltajı"
            case .chargingCurrentA: return "Bat. Akımı"
            case .chargeAcVoltageV: return "AC Voltaj"
            case .chargeAcCurrentA: return "AC Akım"
            case .acInputKw: return "AC Giriş"
            case .chargeRequestedCurrentA: return "DC Talep Akım"
            case .expectedPowerKw: return "Beklenen Güç"
            case .chargeLossKw: return "Isıtma / Kayıp"
            case .charging: return "Şarj Aktif"
            case .gunConnected: return "Kablo Takılı"
            case .chargeCode: return "Şarj Kodu"
            case .chargeCurrentLimitA: return "Akım Limiti"
            case .chargeRemainingMin: return "Kalan Süre"
            case .targetSoc: return "Hedef SoC"
            case .chargingDurationMin: return "Geçen Süre"
            case .mileageSinceChargeKm: return "Şarj Sonr. Yol"
            case .energySinceChargeKwh: return "Alınan Enerji"
            case .speedKmh: return "Hız"
            case .odometerKm: return "Kilometre"
            case .journeyDistanceKm: return "Yolculuk Km"
            case .engineOn: return "Motor"
            case .powerMode: return "Güç Modu"
            case .extTempC: return "Dış Sıcaklık"
            case .intTempC: return "İç Sıcaklık"
            case .climateOn: return "Klima"
            case .seatHeatLeft: return "Sol Koltuk"
            case .seatHeatRight: return "Sağ Koltuk"
            case .steeringHeat: return "Direksiyon"
            case .locked: return "Kilitli"
            case .doorsOpen: return "Açık Kapı"
            case .windowsOpen: return "Açık Cam"
            case .bootOpen: return "Bagaj"
            case .bonnetOpen: return "Kaput"
            case .sunroofOpen: return "Sunroof"
            case .handbrake: return "El Freni"
            case .tyreFlBar: return "Sol Ön"
            case .tyreFrBar: return "Sağ Ön"
            case .tyreRlBar: return "Sol Arka"
            case .tyreRrBar: return "Sağ Arka"
            case .tyreFlTempC: return "Sol Ön Sıc."
            case .tyreFrTempC: return "Sağ Ön Sıc."
            case .tyreRlTempC: return "Sol Arka Sıc."
            case .tyreRrTempC: return "Sağ Arka Sıc."
            }
        }

        func unit(pressureUnit: String) -> String {
            switch self {
            case .soc, .sohPct, .fuelPct, .targetSoc: return "%"
            case .rangeKm, .fuelRangeKm, .odometerKm, .journeyDistanceKm, .mileageSinceChargeKm: return "km"
            case .batteryCapacityKwh, .energySinceChargeKwh: return "kWh"
            case .auxV, .chargingVoltageV, .chargeAcVoltageV: return "V"
            case .chargingPowerKw, .acInputKw, .expectedPowerKw, .chargeLossKw: return "kW"
            case .chargingCurrentA, .chargeAcCurrentA, .chargeRequestedCurrentA, .chargeCurrentLimitA: return "A"
            case .chargeRemainingMin, .chargingDurationMin: return "dk"
            case .speedKmh: return "km/s"
            case .extTempC, .intTempC, .battTempC,
                 .tyreFlTempC, .tyreFrTempC, .tyreRlTempC, .tyreRrTempC:
                return "°C"
            case .tyreFlBar, .tyreFrBar, .tyreRlBar, .tyreRrBar: return pressureUnit
            case .doorsOpen, .windowsOpen: return "adet"
            case .seatHeatLeft, .seatHeatRight: return "svy"
            case .chargeCode, .powerMode: return "kod"
            case .batteryHeat, .charging, .gunConnected, .engineOn, .climateOn,
                 .steeringHeat, .locked, .bootOpen, .bonnetOpen, .sunroofOpen, .handbrake:
                return "durum"
            }
        }

        func digits(pressureUnit: String) -> Int {
            switch self {
            case .tyreFlBar, .tyreFrBar, .tyreRlBar, .tyreRrBar:
                return pressureUnit == "bar" ? 2 : 0
            case .auxV, .acInputKw, .chargeLossKw, .energySinceChargeKwh:
                return 2
            case .soc, .sohPct, .battTempC, .batteryCapacityKwh, .chargingPowerKw, .chargingCurrentA,
                 .chargeAcCurrentA, .chargeRequestedCurrentA, .expectedPowerKw,
                 .journeyDistanceKm, .mileageSinceChargeKm, .extTempC, .intTempC:
                return 1
            default:
                return 0
            }
        }

        func value(in s: MgtSample, pressureUnit: String, vehicle: MgtVehicle?) -> Double? {
            switch self {
            case .soc: return s.soc
            case .rangeKm: return s.rangeKm
            case .batteryCapacityKwh: return s.batteryCapacityKwh
            case .auxV: return s.auxV
            case .battTempC: return s.battTempC
            case .sohPct: return s.sohPct
            case .batteryHeat: return s.batteryHeat.map(Double.init)
            case .fuelPct: return s.fuelPct
            case .fuelRangeKm: return s.fuelRangeKm
            case .chargingPowerKw: return s.chargingPowerKw
            case .chargingVoltageV: return s.chargingVoltageV
            case .chargingCurrentA: return s.chargingCurrentA
            case .chargeAcVoltageV: return s.chargeAcVoltageV
            case .chargeAcCurrentA: return s.chargeAcCurrentA
            case .acInputKw: return s.acInputKw
            case .chargeRequestedCurrentA: return s.chargeRequestedCurrentA
            case .expectedPowerKw: return s.expectedPowerKw
            case .chargeLossKw: return s.chargeLossKw
            case .charging: return s.charging.map(Double.init)
            case .gunConnected: return s.gunConnected.map(Double.init)
            case .chargeCode: return s.chargeCode.map(Double.init)
            case .chargeCurrentLimitA: return s.chargeCurrentLimitA.map(Double.init)
            case .chargeRemainingMin: return s.chargeRemainingMin
            case .targetSoc: return s.targetSoc
            case .chargingDurationMin: return s.chargingDurationMin
            case .mileageSinceChargeKm: return s.mileageSinceChargeKm
            case .energySinceChargeKwh: return s.energySinceChargeKwh
            case .speedKmh: return s.speedKmh
            case .odometerKm: return s.odometerKm
            case .journeyDistanceKm: return s.journeyDistanceKm
            case .engineOn: return s.engineOn.map(Double.init)
            case .powerMode: return s.powerMode.map(Double.init)
            case .extTempC: return s.extTempC
            case .intTempC: return s.intTempC
            case .climateOn: return s.climateOn.map(Double.init)
            case .seatHeatLeft: return s.seatHeatLeft.map(Double.init)
            case .seatHeatRight: return s.seatHeatRight.map(Double.init)
            case .steeringHeat: return s.steeringHeat.map(Double.init)
            case .locked: return s.locked.map(Double.init)
            case .doorsOpen: return s.doorsOpen.map(Double.init)
            case .windowsOpen: return s.windowsOpen.map(Double.init)
            case .bootOpen: return s.bootOpen.map(Double.init)
            case .bonnetOpen: return s.bonnetOpen.map(Double.init)
            case .sunroofOpen: return s.sunroofOpen.map(Double.init)
            case .handbrake: return s.resolvedHandbrakeEngaged(for: vehicle).map { $0 ? 1.0 : 0.0 }
            case .tyreFlBar: return convertPressure(s.tyreFlBar, unit: pressureUnit)
            case .tyreFrBar: return convertPressure(s.tyreFrBar, unit: pressureUnit)
            case .tyreRlBar: return convertPressure(s.tyreRlBar, unit: pressureUnit)
            case .tyreRrBar: return convertPressure(s.tyreRrBar, unit: pressureUnit)
            case .tyreFlTempC: return s.tyreFlTempC
            case .tyreFrTempC: return s.tyreFrTempC
            case .tyreRlTempC: return s.tyreRlTempC
            case .tyreRrTempC: return s.tyreRrTempC
            }
        }

        private func convertPressure(_ bar: Double?, unit: String) -> Double? {
            guard let bar, bar.isFinite, bar > 0 else { return nil }
            switch unit {
            case "psi": return bar * 14.5038
            case "kPa": return bar * 100.0
            default: return bar
            }
        }

        func formatValue(_ value: Double, pressureUnit: String) -> String {
            let num = CarFormatters.decimal(value, digits: digits(pressureUnit: pressureUnit))
            let u = unit(pressureUnit: pressureUnit)
            if self == .handbrake { return value >= 0.5 ? "Çekili" : "Bırakılı" }
            if u == "%" { return "%\(num)" }
            if u == "durum" { return value >= 0.5 ? "Açık" : "Kapalı" }
            if u == "kod" { return num }
            return "\(num) \(u)"
        }
    }

    private struct PlotPoint: Identifiable {
        let id: String
        let series: String
        let date: Date
        let ts: Double
        let rawValue: Double
        let plotValue: Double
    }

    private static let seriesPalette: [Color] = [
        HistoryPalette.tripBlue,
        CarTheme.charging,
        HistoryPalette.altitudeAmber,
    ]
    private static let zoomOptions: [Double] = [1, 2, 4, 8]

    @State private var selectedGroup: TelemetryGroup = .battery
    @State private var selectedMetrics: [TelemetryMetric] = [.soc]
    @State private var selectedRange: TimeRange = .week
    @State private var zoomFactor: Double = 1.0
    @State private var scrubDate: Date?

    private var pressureUnit: String { store.settings.pressureUnit }

    private var hasFuelData: Bool {
        store.currentSamples.contains { ($0.fuelPct ?? 0) > 0 || ($0.fuelRangeKm ?? 0) > 0 }
    }

    private var hasBattTempData: Bool {
        store.currentSamples.contains { $0.battTempC != nil }
    }

    private var activeScrubTs: Double? {
        guard let scrubDate else { return nil }
        let targetMs = scrubDate.timeIntervalSince1970 * 1000.0
        return filteredSamples.min(by: { abs($0.ts - targetMs) < abs($1.ts - targetMs) })?.ts
    }

    private var visibleGroupMetrics: [TelemetryMetric] {
        let isComfort = store.currentVehicle?.isComfortTrim == true
        let hasSunroof = store.currentVehicle?.hasSunroof == true
        return selectedGroup.metrics.filter { metric in
            if metric == .fuelPct || metric == .fuelRangeKm {
                return hasFuelData
            }
            if metric == .battTempC && !hasBattTempData {
                return false
            }
            if metric == .windowsOpen && isComfort {
                return false
            }
            if metric == .sunroofOpen && !hasSunroof {
                return false
            }
            return true
        }
    }

    private var filteredSamples: [MgtSample] {
        let cutoff = Date().timeIntervalSince1970 * 1000.0 - Double(selectedRange.rawValue) * 86_400_000.0
        let sorted = store.currentSamples
            .filter { $0.ts >= cutoff && $0.ts.isFinite }
            .sorted { $0.ts < $1.ts }
        var out: [MgtSample] = []
        out.reserveCapacity(sorted.count)
        for sample in sorted {
            let bucket = Int64(sample.ts.rounded())
            if let last = out.last, Int64(last.ts.rounded()) == bucket {
                out[out.count - 1] = sample
            } else {
                out.append(sample)
            }
        }
        return out
    }

    private var isNormalized: Bool {
        guard selectedMetrics.count > 1 else { return false }
        let units = Set(selectedMetrics.map { $0.unit(pressureUnit: pressureUnit) })
        return units.count > 1
    }

    private var rawSeriesByMetric: [(metric: TelemetryMetric, points: [(ts: Double, value: Double)])] {
        let samples = filteredSamples
        let unit = pressureUnit
        let vehicle = store.currentVehicle
        return selectedMetrics.map { metric in
            let pts = samples.compactMap { s -> (ts: Double, value: Double)? in
                guard let v = metric.value(in: s, pressureUnit: unit, vehicle: vehicle), v.isFinite else { return nil }
                return (s.ts, v)
            }
            return (metric, pts)
        }
    }

    private var plotPoints: [PlotPoint] {
        let normalize = isNormalized
        var out: [PlotPoint] = []
        for entry in rawSeriesByMetric {
            guard !entry.points.isEmpty else { continue }
            let vals = entry.points.map(\.value)
            let minV = vals.min() ?? 0
            let maxV = vals.max() ?? 0
            let span = maxV - minV
            for pt in entry.points {
                let plotVal: Double = normalize
                    ? (span > 0 ? ((pt.value - minV) / span) * 100.0 : 50.0)
                    : pt.value
                out.append(
                    PlotPoint(
                        id: "\(entry.metric.rawValue)-\(Int64(pt.ts))",
                        series: entry.metric.title,
                        date: Date(timeIntervalSince1970: pt.ts / 1000.0),
                        ts: pt.ts,
                        rawValue: pt.value,
                        plotValue: plotVal
                    )
                )
            }
        }
        return out
    }

    private var totalSpanSeconds: TimeInterval {
        guard let first = plotPoints.map(\.date).min(),
              let last = plotPoints.map(\.date).max() else {
            return Double(selectedRange.rawValue) * 86_400.0
        }
        return max(300, last.timeIntervalSince(first))
    }

    private var visibleDomainLength: TimeInterval {
        max(300, totalSpanSeconds / max(1.0, zoomFactor))
    }

    private var activeSeriesDomain: [String] {
        selectedMetrics.map(\.title)
    }

    private var activeSeriesColors: [Color] {
        Array(Self.seriesPalette.prefix(selectedMetrics.count))
    }

    var body: some View {
        if embedded {
            chartContent
        } else {
            ScrollView {
                chartContent
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            .background(CarTheme.background)
            .navigationTitle("Grafikler")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var chartContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            rangePickerRow
            chartCard
            if selectedMetrics.count == 1, let single = rawSeriesByMetric.first, !single.points.isEmpty {
                singleMetricStats(metric: single.metric, values: single.points.map(\.value))
            }
            groupAndMetricSelector
        }
    }

    // MARK: - Range & Zoom Controls

    private var rangePickerRow: some View {
        VStack(spacing: 10) {
            Picker("Aralık", selection: $selectedRange) {
                ForEach(TimeRange.allCases) { r in
                    Text(r.label).tag(r)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: selectedRange) { _, _ in
                scrubDate = nil
            }

            HStack(spacing: 8) {
                Text("Yakınlaştır")
                    .font(.caption)
                    .foregroundStyle(CarTheme.textTertiary)

                ForEach(Self.zoomOptions, id: \.self) { z in
                    let active = abs(zoomFactor - z) < 0.01
                    Button {
                        CarHaptics.selection()
                        zoomFactor = z
                        if z == 1 { scrubDate = nil }
                    } label: {
                        Text("\(Int(z))×")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(active ? .black : CarTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                active ? CarTheme.textPrimary : CarTheme.surfacePressed,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if zoomFactor > 1.0 {
                    Button {
                        CarHaptics.selection()
                        zoomFactor = 1.0
                        scrubDate = nil
                    } label: {
                        Text("Tüm aralık")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(HistoryPalette.tripBlue)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Chart Card

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            readoutHeader

            if plotPoints.isEmpty {
                Text("Seçili metrikler için bu aralıkta veri bulunmuyor.")
                    .font(.subheadline)
                    .foregroundStyle(CarTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 230)
            } else {
                chartBody
                    .frame(height: 250)

                if isNormalized {
                    Text("Farklı birimler · %0–100 ölçeğinde normalize edildi")
                        .font(.caption2)
                        .foregroundStyle(CarTheme.textTertiary)
                } else if zoomFactor > 1.0 {
                    Text("Zaman eksenini yatay kaydırabilir veya basılı tutup değer okuyabilirsiniz.")
                        .font(.caption2)
                        .foregroundStyle(CarTheme.textTertiary)
                }
            }
        }
        .padding(16)
        .carSurface(cornerRadius: 16)
    }

    private var readoutHeader: some View {
        let unit = pressureUnit
        let selectedTs = activeScrubTs
        return VStack(alignment: .leading, spacing: 8) {
            if let selectedTs {
                Text(CarFormatters.dayMonthTime.string(from: Date(timeIntervalSince1970: selectedTs / 1000.0)))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textSecondary)
            }

            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(Array(rawSeriesByMetric.enumerated()), id: \.element.metric.id) { idx, entry in
                        let color = Self.seriesPalette[min(idx, Self.seriesPalette.count - 1)]
                        let displayVal: Double? = {
                            if let selectedTs {
                                return nearestPoint(in: entry.points, toTs: selectedTs)?.value
                            }
                            return entry.points.last?.value
                        }()
                        HStack(spacing: 6) {
                            Circle().fill(color).frame(width: 8, height: 8)
                            Text(entry.metric.title)
                                .font(.caption)
                                .foregroundStyle(CarTheme.textSecondary)
                            Text(displayVal.map { entry.metric.formatValue($0, pressureUnit: unit) } ?? "—")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(CarTheme.textPrimary)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    @ViewBuilder
    private var chartBody: some View {
        let selectedTs = activeScrubTs
        let base = Chart {
            ForEach(plotPoints) { pt in
                LineMark(
                    x: .value("Zaman", pt.date),
                    y: .value("Değer", pt.plotValue)
                )
                .foregroundStyle(by: .value("Seri", pt.series))
                .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.linear)
            }

            if let selectedTs {
                RuleMark(x: .value("Seçili", Date(timeIntervalSince1970: selectedTs / 1000.0)))
                    .foregroundStyle(CarTheme.textSecondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
        .chartForegroundStyleScale(domain: activeSeriesDomain, range: activeSeriesColors)
        .chartLegend(.hidden)
        .chartXSelection(value: $scrubDate)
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
                    if let v = value.as(Double.self) {
                        Text(isNormalized ? "\(Int(v.rounded()))" : CarFormatters.decimal(v, digits: selectedMetrics.first?.digits(pressureUnit: pressureUnit) ?? 1))
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.textTertiary)
                    }
                }
            }
        }
        .chartPlotStyle { plotArea in
            plotArea.clipped()
        }

        if zoomFactor > 1.0 {
            base
                .chartScrollableAxes(.horizontal)
                .chartXVisibleDomain(length: visibleDomainLength)
                .clipped()
        } else {
            base
                .clipped()
        }
    }

    private func nearestPoint(in points: [(ts: Double, value: Double)], toTs: Double) -> (ts: Double, value: Double)? {
        points.min(by: { abs($0.ts - toTs) < abs($1.ts - toTs) })
    }

    // MARK: - Single Metric Stats

    private func singleMetricStats(metric: TelemetryMetric, values: [Double]) -> some View {
        let lastVal = values.last ?? 0
        let minVal = values.min() ?? 0
        let maxVal = values.max() ?? 0
        let avgVal = values.reduce(0, +) / Double(values.count)
        let unit = pressureUnit

        return HStack(spacing: 8) {
            metricStatTile("Son", metric.formatValue(lastVal, pressureUnit: unit))
            metricStatTile("En Düşük", metric.formatValue(minVal, pressureUnit: unit))
            metricStatTile("Ortalama", metric.formatValue(avgVal, pressureUnit: unit))
            metricStatTile("En Yüksek", metric.formatValue(maxVal, pressureUnit: unit))
        }
    }

    private func metricStatTile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(CarTheme.textTertiary)
                .lineLimit(1)
            Text(value)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(CarTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .carSurface(cornerRadius: 12)
    }

    // MARK: - Group & Metric Chips

    private var groupAndMetricSelector: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Metrikler")
                    .font(.headline)
                    .foregroundStyle(CarTheme.textPrimary)
                Spacer()
                Text("\(selectedMetrics.count)/3 seçili")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textSecondary)
            }

            // 7 Group Tabs
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(TelemetryGroup.allCases) { group in
                        let active = selectedGroup == group
                        let hasSelected = group.metrics.contains(where: { selectedMetrics.contains($0) })
                        Button {
                            CarHaptics.selection()
                            selectedGroup = group
                        } label: {
                            HStack(spacing: 5) {
                                Text(group.rawValue)
                                    .font(.caption.weight(.semibold))
                                if hasSelected {
                                    Circle()
                                        .fill(active ? .black : CarTheme.charging)
                                        .frame(width: 5, height: 5)
                                }
                            }
                            .foregroundStyle(active ? .black : CarTheme.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                active ? CarTheme.textPrimary : CarTheme.surfacePressed,
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollIndicators(.hidden)

            // Metric Chips in Selected Group
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], spacing: 8) {
                ForEach(visibleGroupMetrics) { metric in
                    let selIdx = selectedMetrics.firstIndex(of: metric)
                    let dotColor = selIdx.map { Self.seriesPalette[min($0, Self.seriesPalette.count - 1)] }
                    Button {
                        toggleMetric(metric)
                    } label: {
                        HStack(spacing: 6) {
                            if let dotColor {
                                Circle()
                                    .fill(dotColor)
                                    .frame(width: 7, height: 7)
                            }
                            Text(metric.title)
                                .font(.caption.weight(selIdx != nil ? .semibold : .medium))
                                .foregroundStyle(selIdx != nil ? CarTheme.textPrimary : CarTheme.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                        .background(
                            selIdx != nil ? CarTheme.surfacePressed : CarTheme.surface,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(dotColor?.opacity(0.65) ?? CarTheme.hairline, lineWidth: selIdx != nil ? 1.0 : 0.6)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .carSurface(cornerRadius: 16)
    }

    private func toggleMetric(_ metric: TelemetryMetric) {
        CarHaptics.selection()
        if let idx = selectedMetrics.firstIndex(of: metric) {
            if selectedMetrics.count > 1 {
                selectedMetrics.remove(at: idx)
            }
        } else {
            if selectedMetrics.count >= 3 {
                selectedMetrics.removeFirst()
            }
            selectedMetrics.append(metric)
        }
    }
}
