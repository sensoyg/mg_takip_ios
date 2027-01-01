import Charts
import SwiftUI

struct ChargeDetailView: View {
    @Environment(MgtAppStore.self) private var store
    @State private var currentCharge: HistoryChargeItem

    private enum ChargeChartAxis: String, CaseIterable, Identifiable {
        case soc = "SoC"
        case time = "Zaman"
        var id: String { rawValue }
    }

    @State private var points: [HistoryChargePoint] = []
    @State private var isLoading = true
    @State private var errorText: String?
    @State private var showBattTempOverlay = true
    @State private var chartAxis: ChargeChartAxis = .soc
    @State private var scrubIndex: Int?
    @State private var placeTitle: String?

    @State private var costDraft = ""
    @State private var unitPriceDraft = ""
    @State private var isSavingCost = false

    init(charge: HistoryChargeItem) {
        _currentCharge = State(initialValue: charge)
    }

    private static func median(_ vals: [Double]) -> Double {
        let sorted = vals.sorted()
        let mid = sorted.count / 2
        if sorted.count % 2 == 1 {
            return sorted[mid]
        }
        return (sorted[mid - 1] + sorted[mid]) * 0.5
    }

    private var socCurvePoints: [HistoryChargePoint] {
        let valid = points.filter { pt in
            guard let soc = pt.soc, soc.isFinite, soc >= 0, soc <= 100,
                  let kw = pt.powerKw, kw.isFinite, kw >= 0 else {
                return false
            }
            return true
        }
        guard !valid.isEmpty else { return [] }
        let socs = valid.compactMap(\.soc)
        let span = (socs.max() ?? 0) - (socs.min() ?? 0)
        let hasFractional = socs.contains { abs($0 - $0.rounded()) > 0.05 }
        let step: Double = (span <= 10.0 && hasFractional) ? 0.5 : 1.0

        var buckets: [Double: [HistoryChargePoint]] = [:]
        for pt in valid {
            guard let soc = pt.soc else { continue }
            let bin = min(100.0, max(0.0, (soc / step).rounded() * step))
            buckets[bin, default: []].append(pt)
        }

        return buckets.keys.sorted().enumerated().compactMap { idx, binSoc in
            guard let group = buckets[binSoc], !group.isEmpty else { return nil }
            let allKw = group.compactMap(\.powerKw).filter(\.isFinite)
            guard !allKw.isEmpty else { return nil }
            let activeKw = allKw.filter { $0 > 0.2 }
            let kw = Self.median(activeKw.isEmpty ? allKw : activeKw)

            let volts = group.compactMap(\.voltageV).filter(\.isFinite)
            let amps = group.compactMap(\.currentA).filter(\.isFinite).map(abs)
            let bts = group.compactMap(\.battTempC).filter(\.isFinite)
            let ots = group.compactMap(\.outsideTempC).filter(\.isFinite)
            let tsList = group.map(\.ts).filter(\.isFinite).sorted()
            guard let medTs = tsList.isEmpty ? nil : tsList[tsList.count / 2] else { return nil }

            return HistoryChargePoint(
                id: idx,
                ts: medTs,
                date: Date(timeIntervalSince1970: medTs / 1000.0),
                soc: binSoc,
                powerKw: kw,
                voltageV: volts.isEmpty ? nil : volts.reduce(0, +) / Double(volts.count),
                currentA: amps.isEmpty ? nil : amps.reduce(0, +) / Double(amps.count),
                battTempC: bts.isEmpty ? nil : bts.reduce(0, +) / Double(bts.count),
                outsideTempC: ots.isEmpty ? nil : ots.reduce(0, +) / Double(ots.count)
            )
        }
    }

    private var timeCurvePoints: [HistoryChargePoint] {
        let sorted = points.filter { $0.ts.isFinite && $0.ts > 0 }.sorted { $0.ts < $1.ts }
        var merged: [HistoryChargePoint] = []
        merged.reserveCapacity(sorted.count)
        for pt in sorted {
            let absAmp = pt.currentA.map(abs)
            let keyTs = Int64(pt.ts.rounded())
            if let prev = merged.last, Int64(prev.ts.rounded()) == keyTs {
                merged[merged.count - 1] = HistoryChargePoint(
                    id: prev.id,
                    ts: pt.ts,
                    date: Date(timeIntervalSince1970: pt.ts / 1000.0),
                    soc: pt.soc ?? prev.soc,
                    powerKw: pt.powerKw ?? prev.powerKw,
                    voltageV: pt.voltageV ?? prev.voltageV,
                    currentA: absAmp ?? prev.currentA,
                    battTempC: pt.battTempC ?? prev.battTempC,
                    outsideTempC: pt.outsideTempC ?? prev.outsideTempC
                )
            } else {
                merged.append(
                    HistoryChargePoint(
                        id: merged.count,
                        ts: pt.ts,
                        date: Date(timeIntervalSince1970: pt.ts / 1000.0),
                        soc: pt.soc,
                        powerKw: pt.powerKw,
                        voltageV: pt.voltageV,
                        currentA: absAmp,
                        battTempC: pt.battTempC,
                        outsideTempC: pt.outsideTempC
                    )
                )
            }
        }
        return merged
    }

    private var plottedPoints: [HistoryChargePoint] {
        chartAxis == .soc ? socCurvePoints : timeCurvePoints
    }

    private var hasTempSeries: Bool {
        plottedPoints.contains(where: { $0.battTempC != nil })
    }

    private var maxPowerKw: Double {
        max(1.0, plottedPoints.compactMap(\.powerKw).max() ?? currentCharge.peakKw ?? 10.0)
    }

    private var tempBounds: (min: Double, max: Double)? {
        let vals = plottedPoints.compactMap(\.battTempC).filter(\.isFinite)
        guard let lo = vals.min(), let hi = vals.max() else { return nil }
        return (lo, hi)
    }

    private var scrubbedPoint: HistoryChargePoint? {
        guard let idx = scrubIndex, plottedPoints.indices.contains(idx) else { return nil }
        return plottedPoints[idx]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerCard

                // Charging Curve Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Text("Şarj Eğrisi")
                            .font(.headline)
                            .foregroundStyle(CarTheme.textPrimary)
                        Spacer()
                        if points.count >= 2 {
                            Picker("Eksen", selection: $chartAxis) {
                                ForEach(ChargeChartAxis.allCases) { axis in
                                    Text(axis.rawValue).tag(axis)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 132)
                            .onChange(of: chartAxis) { _, _ in
                                scrubIndex = nil
                            }
                        }
                        if hasTempSeries {
                            Button {
                                CarHaptics.selection()
                                showBattTempOverlay.toggle()
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(CarTheme.heating)
                                        .frame(width: 7, height: 7)
                                    Text("Batarya °C")
                                        .font(.caption2.weight(.semibold))
                                }
                                .foregroundStyle(showBattTempOverlay ? .black : CarTheme.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    showBattTempOverlay ? CarTheme.heating : CarTheme.surfacePressed,
                                    in: Capsule()
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if isLoading {
                        ProgressView()
                            .tint(CarTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 48)
                    } else if let errorText, points.isEmpty {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(CarTheme.warning)
                            .padding(.vertical, 24)
                    } else if plottedPoints.count < 2 {
                        Text(
                            points.count >= 2 && chartAxis == .soc
                                ? "SoC aralığı dar; Zaman görünümünü seçebilirsiniz."
                                : "Bu şarj oturumu için yeterli eğri verisi yok."
                        )
                            .font(.subheadline)
                            .foregroundStyle(CarTheme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 36)
                    } else {
                        if let pt = scrubbedPoint ?? plottedPoints.first {
                            HStack(spacing: 12) {
                                Text(CarFormatters.timeHHmm.string(from: pt.date))
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(CarTheme.textSecondary)
                                if let soc = pt.soc {
                                    Text("%\(Int(soc.rounded()))")
                                        .font(.caption.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(CarTheme.textPrimary)
                                }
                                if let kw = pt.powerKw {
                                    Text("\(CarFormatters.decimal(kw, digits: 1)) kW")
                                        .font(.caption.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(CarTheme.charging)
                                }
                                if let v = pt.voltageV, let a = pt.currentA {
                                    Text("\(Int(v.rounded()))V · \(CarFormatters.decimal(abs(a), digits: 0))A")
                                        .font(.caption2)
                                        .monospacedDigit()
                                        .foregroundStyle(CarTheme.textTertiary)
                                }
                                if let t = pt.battTempC {
                                    Text("\(CarFormatters.decimal(t, digits: 1))°C")
                                        .font(.caption.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(CarTheme.heating)
                                }
                                Spacer()
                            }
                        }

                        if chartAxis == .soc {
                            socCurveChart
                        } else {
                            timeCurveChart
                        }
                    }
                }
                .padding(16)
                .carSurface(cornerRadius: 16)

                // Summary Metrics Grid
                summaryGrid

                // Inline Invoice Cost Editor
                costEditorCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .background(CarTheme.background)
        .navigationTitle(currentCharge.isDc ? "DC Şarj Detayı" : "AC Şarj Detayı")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: currentCharge.id) {
            seedDrafts()
            await loadDetail()
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(currentCharge.isDc ? "DC Hızlı Şarj" : "AC Şarj")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CarTheme.charging)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(CarTheme.charging.opacity(0.14), in: Capsule())
                Spacer()
                Text(CarFormatters.dayMonthTime.string(from: currentCharge.startDate))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textSecondary)
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("%\(Int((currentCharge.startSoc ?? 0).rounded())) → %\(Int((currentCharge.endSoc ?? currentCharge.startSoc ?? 0).rounded()))")
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textPrimary)
                Spacer()
                if let e = currentCharge.energyKwh {
                    Text("\(CarFormatters.decimal(e, digits: 2)) kWh")
                        .font(.headline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.charging)
                }
            }

            if let placeTitle, !placeTitle.isEmpty {
                Label(placeTitle, systemImage: "mappin.and.ellipse")
                    .font(.caption)
                    .foregroundStyle(CarTheme.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(16)
        .carSurface(cornerRadius: 16)
    }

    @ViewBuilder
    private var socCurveChart: some View {
        let curve = socCurvePoints
        let maxKw = maxPowerKw * 1.1
        let tBounds = tempBounds
        let rawMinSoc = curve.compactMap(\.soc).min() ?? 0.0
        let rawMaxSoc = curve.compactMap(\.soc).max() ?? 100.0
        let baseMin = max(0.0, floor(rawMinSoc) - 2.0)
        let baseMax = min(100.0, ceil(rawMaxSoc) + 2.0)
        let domainMin = (baseMax - baseMin < 5.0) ? max(0.0, min(baseMin, baseMax - 5.0)) : baseMin
        let domainMax = (baseMax - domainMin < 5.0) ? min(100.0, domainMin + 5.0) : baseMax

        Chart {
            ForEach(curve) { pt in
                if let soc = pt.soc, let kw = pt.powerKw {
                    AreaMark(
                        x: .value("SoC", soc),
                        yStart: .value("Alt", 0.0),
                        yEnd: .value("Güç", kw)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [CarTheme.charging.opacity(0.28), CarTheme.charging.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.linear)

                    LineMark(
                        x: .value("SoC", soc),
                        y: .value("Güç", kw),
                        series: .value("Seri", "kW")
                    )
                    .foregroundStyle(CarTheme.charging)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.linear)
                }

                if showBattTempOverlay, let tb = tBounds, let soc = pt.soc, let temp = pt.battTempC {
                    let span = max(1.0, tb.max - tb.min)
                    let scaledTemp = ((temp - tb.min) / span) * (maxKw * 0.72) + (maxKw * 0.14)
                    LineMark(
                        x: .value("SoC", soc),
                        y: .value("Güç", scaledTemp),
                        series: .value("Seri", "temp")
                    )
                    .foregroundStyle(CarTheme.heating)
                    .lineStyle(StrokeStyle(lineWidth: 1.8, dash: [4, 3]))
                    .interpolationMethod(.linear)
                }
            }

            if let pt = scrubbedPoint, let soc = pt.soc {
                RuleMark(x: .value("Seçili", soc))
                    .foregroundStyle(Color.white.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                if let kw = pt.powerKw {
                    PointMark(x: .value("SoC", soc), y: .value("Güç", kw))
                        .foregroundStyle(CarTheme.charging)
                        .symbolSize(48)
                }
            }
        }
        .chartXScale(domain: domainMin...domainMax)
        .chartYScale(domain: 0...maxKw)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(CarTheme.hairline)
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text("%\(Int(v.rounded()))")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.textTertiary)
                    }
                }
            }
        }
        .chartXAxisLabel("Batarya (%)", position: .bottom, alignment: .trailing)
        .chartYAxisLabel("kW", position: .leading)
        .chartPlotStyle { plotArea in
            plotArea.clipped()
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard let plotFrame = proxy.plotFrame else { return }
                                let frame = geo[plotFrame]
                                let xPos = value.location.x - frame.origin.x
                                guard xPos >= 0, xPos <= frame.width,
                                      let socVal: Double = proxy.value(atX: xPos) else { return }
                                if let nearest = curve.enumerated().min(by: {
                                    abs(($0.element.soc ?? -999) - socVal) < abs(($1.element.soc ?? -999) - socVal)
                                })?.offset {
                                    scrubIndex = nearest
                                }
                            }
                    )
            }
        }
        .frame(height: 220)
        .clipped()
    }

    @ViewBuilder
    private var timeCurveChart: some View {
        let curve = timeCurvePoints
        let maxKw = maxPowerKw * 1.1
        let tBounds = tempBounds

        Chart {
            ForEach(curve) { pt in
                if let kw = pt.powerKw {
                    AreaMark(
                        x: .value("Saat", pt.date),
                        yStart: .value("Alt", 0.0),
                        yEnd: .value("Güç", kw)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [CarTheme.charging.opacity(0.28), CarTheme.charging.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.linear)

                    LineMark(
                        x: .value("Saat", pt.date),
                        y: .value("Güç", kw),
                        series: .value("Seri", "kW")
                    )
                    .foregroundStyle(CarTheme.charging)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.linear)
                }

                if showBattTempOverlay, let tb = tBounds, let temp = pt.battTempC {
                    let span = max(1.0, tb.max - tb.min)
                    let scaledTemp = ((temp - tb.min) / span) * (maxKw * 0.72) + (maxKw * 0.14)
                    LineMark(
                        x: .value("Saat", pt.date),
                        y: .value("Güç", scaledTemp),
                        series: .value("Seri", "temp")
                    )
                    .foregroundStyle(CarTheme.heating)
                    .lineStyle(StrokeStyle(lineWidth: 1.8, dash: [4, 3]))
                    .interpolationMethod(.linear)
                }
            }

            if let pt = scrubbedPoint {
                RuleMark(x: .value("Seçili", pt.date))
                    .foregroundStyle(Color.white.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                if let kw = pt.powerKw {
                    PointMark(x: .value("Saat", pt.date), y: .value("Güç", kw))
                        .foregroundStyle(CarTheme.charging)
                        .symbolSize(48)
                }
            }
        }
        .chartYScale(domain: 0...maxKw)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(CarTheme.hairline)
                AxisValueLabel(format: .dateTime.hour().minute())
                    .font(.caption2)
                    .foregroundStyle(CarTheme.textTertiary)
            }
        }
        .chartXAxisLabel("Saat", position: .bottom, alignment: .trailing)
        .chartYAxisLabel("kW", position: .leading)
        .chartPlotStyle { plotArea in
            plotArea.clipped()
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard let plotFrame = proxy.plotFrame else { return }
                                let frame = geo[plotFrame]
                                let xPos = value.location.x - frame.origin.x
                                guard xPos >= 0, xPos <= frame.width,
                                      let targetDate: Date = proxy.value(atX: xPos) else { return }
                                let targetMs = targetDate.timeIntervalSince1970 * 1000.0
                                if let nearest = curve.enumerated().min(by: {
                                    abs($0.element.ts - targetMs) < abs($1.element.ts - targetMs)
                                })?.offset {
                                    scrubIndex = nearest
                                }
                            }
                    )
            }
        }
        .frame(height: 220)
        .clipped()
    }

    private var summaryGrid: some View {
        let hasBattTemp = currentCharge.battTempStartC != nil || currentCharge.battTempMaxC != nil
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                statTile("Maks Güç", currentCharge.peakKw.map { "\(CarFormatters.decimal($0, digits: 1)) kW" } ?? "—")
                statTile("Ort. Güç", currentCharge.avgKw.map { "\(CarFormatters.decimal($0, digits: 1)) kW" } ?? "—")
            }
            HStack(spacing: 10) {
                statTile("Süre", CarFormatters.durationMinutes(currentCharge.durationMinutes))
                statTile("Maliyet", HistoryFormatters.tryText(currentCharge.costTry))
            }
            if hasBattTemp || currentCharge.outsideTempC != nil {
                HStack(spacing: 10) {
                    if hasBattTemp {
                        statTile("Batarya Sıc.", tempRangeText)
                    }
                    if let outT = currentCharge.outsideTempC {
                        statTile("Dış Sıcaklık", "\(CarFormatters.decimal(outT, digits: 1))°C")
                    }
                }
            }
        }
    }

    private var tempRangeText: String {
        if let start = currentCharge.battTempStartC, let end = currentCharge.battTempEndC {
            return "\(Int(start.rounded()))° → \(Int(end.rounded()))°C"
        }
        if let maxT = currentCharge.battTempMaxC {
            return "Maks \(Int(maxT.rounded()))°C"
        }
        return "—"
    }

    private func statTile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(CarTheme.textTertiary)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(CarTheme.textPrimary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .carSurface(cornerRadius: 12)
    }

    private var costEditorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Fatura Maliyeti (₺)")
                    .font(.headline)
                    .foregroundStyle(CarTheme.textPrimary)
                Spacer()
                if currentCharge.costOverride {
                    Text("Düzenlendi")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(CarTheme.charging)
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Toplam (₺)").font(.caption2).foregroundStyle(CarTheme.textSecondary)
                    TextField("Örn. 245,50", text: Binding(
                        get: { costDraft },
                        set: { costDraft = $0; if !$0.isEmpty { unitPriceDraft = "" } }
                    ))
                        .keyboardType(.decimalPad)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textPrimary)
                        .padding(12)
                        .background(CarTheme.surfacePressed, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Birim (₺/kWh)").font(.caption2).foregroundStyle(CarTheme.textSecondary)
                    TextField("Örn. 10,50", text: Binding(
                        get: { unitPriceDraft },
                        set: { unitPriceDraft = $0; if !$0.isEmpty { costDraft = "" } }
                    ))
                        .keyboardType(.decimalPad)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textPrimary)
                        .padding(12)
                        .background(CarTheme.surfacePressed, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            Button {
                Task { await saveInvoiceCost() }
            } label: {
                HStack {
                    Spacer()
                    if isSavingCost {
                        ProgressView().tint(.black)
                    } else {
                        Text("Faturayı Kaydet")
                            .font(.subheadline.weight(.semibold))
                    }
                    Spacer()
                }
                .foregroundStyle(.black)
                .frame(height: 46)
                .background(CarTheme.textPrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isSavingCost)
        }
        .padding(16)
        .carSurface(cornerRadius: 16)
    }

    private func seedDrafts() {
        if let total = currentCharge.costTry {
            costDraft = CarFormatters.decimal(total, digits: 2)
        }
        if let unit = currentCharge.unitPriceTry {
            unitPriceDraft = CarFormatters.decimal(unit, digits: 2)
        }
    }

    private func loadDetail() async {
        isLoading = true
        errorText = nil
        scrubIndex = nil
        defer { isLoading = false }

        if let lat = currentCharge.lat, let lon = currentCharge.lon {
            placeTitle = await store.resolvePlaceNameAsync(lat: lat, lon: lon)
        }

        if currentCharge.isServerBacked {
            do {
                let res = try await store.fetchChargeDetail(id: currentCharge.id, maxPoints: 360)
                currentCharge = HistoryChargeItem.fromServer(res.charge)
                seedDrafts()
                points = res.points.enumerated().map { idx, p in
                    HistoryChargePoint(
                        id: idx,
                        ts: p.ts,
                        date: Date(timeIntervalSince1970: p.ts / 1000.0),
                        soc: p.soc,
                        powerKw: p.powerKw,
                        voltageV: p.voltageV,
                        currentA: p.currentA,
                        battTempC: p.battTempC,
                        outsideTempC: p.outsideTempC
                    )
                }
            } catch {
                errorText = error.localizedDescription
            }
        } else {
            let matching = store.currentSamples.filter { $0.ts >= currentCharge.startTs && $0.ts <= currentCharge.endTs }
            points = matching.enumerated().map { idx, s in
                HistoryChargePoint(
                    id: idx,
                    ts: s.ts,
                    date: Date(timeIntervalSince1970: s.ts / 1000.0),
                    soc: s.soc,
                    powerKw: s.chargingPowerKw,
                    voltageV: s.chargingVoltageV,
                    currentA: s.chargingCurrentA,
                    battTempC: nil,
                    outsideTempC: s.extTempC
                )
            }
        }
    }

    private func saveInvoiceCost() async {
        let total = HistoryFormatters.parseDecimal(costDraft)
        let unit = HistoryFormatters.parseDecimal(unitPriceDraft)
        guard total != nil || unit != nil else {
            store.showToast("Toplam tutar veya birim fiyat girin.", isError: true)
            return
        }

        isSavingCost = true
        defer { isSavingCost = false }

        if currentCharge.isServerBacked {
            do {
                let updated = try await store.updateChargeCost(
                    id: currentCharge.id,
                    costTry: total,
                    unitPriceTry: total == nil ? unit : nil,
                    currency: "TRY"
                )
                currentCharge = HistoryChargeItem.fromServer(updated)
                seedDrafts()
            } catch {
                store.showToast(error.localizedDescription, isError: true)
            }
        } else {
            let energy = currentCharge.energyKwh
            let resolvedUnit = unit ?? (total != nil && (energy ?? 0) > 0 ? total! / energy! : nil)
            store.saveChargeCost(
                vin: currentCharge.vin,
                sessionStart: currentCharge.startTs,
                energyKwh: energy,
                unitPrice: resolvedUnit
            )
            let updatedCost = (energy != nil && resolvedUnit != nil) ? energy! * resolvedUnit! : total
            currentCharge = HistoryChargeItem(
                id: currentCharge.id,
                vin: currentCharge.vin,
                isServerBacked: false,
                startTs: currentCharge.startTs,
                endTs: currentCharge.endTs,
                isDc: currentCharge.isDc,
                startSoc: currentCharge.startSoc,
                endSoc: currentCharge.endSoc,
                peakKw: currentCharge.peakKw,
                avgKw: currentCharge.avgKw,
                energyKwh: energy,
                durationMinutes: currentCharge.durationMinutes,
                lat: currentCharge.lat,
                lon: currentCharge.lon,
                battTempStartC: currentCharge.battTempStartC,
                battTempEndC: currentCharge.battTempEndC,
                battTempMaxC: currentCharge.battTempMaxC,
                outsideTempC: currentCharge.outsideTempC,
                costTry: updatedCost,
                unitPriceTry: resolvedUnit,
                costOverride: true,
                currency: "TRY",
                sohPct: currentCharge.sohPct,
                pointCount: currentCharge.pointCount
            )
            seedDrafts()
        }
    }
}
