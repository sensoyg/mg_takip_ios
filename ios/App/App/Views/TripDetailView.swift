import Charts
import CoreLocation
import MapKit
import SwiftUI

enum TripChartMetric: String, CaseIterable, Identifiable, Hashable {
    case soc
    case speed
    case power
    case altitude
    case outsideTemp
    case battTemp

    var id: String { rawValue }

    var label: String {
        switch self {
        case .soc: return "Batarya %"
        case .speed: return "Hız"
        case .power: return "Güç"
        case .altitude: return "Yükseklik"
        case .outsideTemp: return "Dış Sıc."
        case .battTemp: return "Batarya Sıc."
        }
    }

    var systemImage: String {
        switch self {
        case .soc: return "battery.75percent"
        case .speed: return "speedometer"
        case .power: return "bolt.fill"
        case .altitude: return "mountain.2.fill"
        case .outsideTemp: return "cloud.fill"
        case .battTemp: return "thermometer.medium"
        }
    }

    var color: Color {
        switch self {
        case .soc: return HistoryPalette.tripBlue
        case .speed: return HistoryPalette.speedLight
        case .power: return CarTheme.charging
        case .altitude: return HistoryPalette.altitudeAmber
        case .outsideTemp: return CarTheme.cooling
        case .battTemp: return CarTheme.heating
        }
    }

    func value(from pt: HistoryPoint) -> Double? {
        switch self {
        case .soc: return pt.soc
        case .speed: return pt.speedKmh
        case .power: return pt.powerKw
        case .altitude: return pt.altitudeM
        case .outsideTemp: return pt.outsideTempC
        case .battTemp: return pt.battTempC
        }
    }

    func formatted(_ raw: Double?) -> String {
        guard let raw, raw.isFinite else { return "—" }
        switch self {
        case .soc: return "%\(Int(raw.rounded()))"
        case .speed: return "\(Int(raw.rounded())) km/s"
        case .power: return "\(CarFormatters.decimal(raw, digits: 1)) kW"
        case .altitude: return "\(Int(raw.rounded())) m"
        case .outsideTemp, .battTemp: return "\(CarFormatters.decimal(raw, digits: 1))°C"
        }
    }
}

private struct NormalizedTripSample: Identifiable {
    let id: String
    let date: Date
    let metric: TripChartMetric
    let normalizedY: Double
    let rawY: Double
}

struct TripDetailView: View {
    @Environment(MgtAppStore.self) private var store
    let trip: HistoryTripItem

    @State private var points: [HistoryPoint] = []
    @State private var isLoading = true
    @State private var errorText: String?

    @State private var isSatellite = false
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var activeMetrics: Set<TripChartMetric> = [.soc]
    @State private var scrubIndex: Int?
    @State private var didTriggerScrubHaptic = false

    private var routeCoordinates: [CLLocationCoordinate2D] {
        points.compactMap(\.coordinate)
    }

    private var activePointIndex: Int? {
        guard !points.isEmpty else { return nil }
        if let idx = scrubIndex, points.indices.contains(idx) {
            return idx
        }
        return nil
    }

    private var scrubbedPoint: HistoryPoint? {
        guard let idx = activePointIndex else { return nil }
        return points[idx]
    }

    private var activeOrderedMetrics: [TripChartMetric] {
        TripChartMetric.allCases.filter { activeMetrics.contains($0) }
    }

    private var availableMetrics: Set<TripChartMetric> {
        var found: Set<TripChartMetric> = []
        for metric in TripChartMetric.allCases {
            if points.contains(where: { metric.value(from: $0) != nil }) {
                found.insert(metric)
            }
        }
        return found
    }

    private var metricRanges: [TripChartMetric: (min: Double, max: Double)] {
        var dict: [TripChartMetric: (Double, Double)] = [:]
        for metric in activeOrderedMetrics {
            let vals = points.compactMap { metric.value(from: $0) }.filter(\.isFinite)
            guard let minV = vals.min(), let maxV = vals.max() else { continue }
            dict[metric] = (minV, maxV)
        }
        return dict
    }

    private var normalizedSeries: [NormalizedTripSample] {
        let ranges = metricRanges
        var out: [NormalizedTripSample] = []
        for metric in activeOrderedMetrics {
            guard let (minV, maxV) = ranges[metric] else { continue }
            let span = maxV - minV
            for pt in points {
                guard let raw = metric.value(from: pt), raw.isFinite else { continue }
                let norm = span < 1e-6 ? 0.5 : (raw - minV) / span
                let clamped = min(0.96, max(0.04, norm * 0.88 + 0.06))
                out.append(
                    NormalizedTripSample(
                        id: "\(metric.rawValue)-\(pt.id)",
                        date: pt.date,
                        metric: metric,
                        normalizedY: clamped,
                        rawY: raw
                    )
                )
            }
        }
        return out
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top Map (~45% screen height)
            ZStack(alignment: .topTrailing) {
                mapLayer

                MapControlsStack(spacing: 10) {
                    MapFloatingIconButton(
                        systemImage: isSatellite ? "map.fill" : "globe.europe.africa.fill",
                        label: isSatellite ? "Koyu harita" : "Uydu görünümü",
                        isActive: isSatellite
                    ) {
                        CarHaptics.selection()
                        isSatellite.toggle()
                    }

                    MapFloatingIconButton(
                        systemImage: "location.viewfinder",
                        label: "Rotayı ortala"
                    ) {
                        CarHaptics.selection()
                        fitRoute()
                    }
                }
                .padding(.top, 12)
                .padding(.trailing, 14)
            }
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical) { h, _ in max(240, h * 0.44) }

            // Bottom ABRP-style Chart Sheet
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    tripSummaryStrip

                    if isLoading {
                        HStack {
                            Spacer()
                            ProgressView().tint(CarTheme.textSecondary)
                            Spacer()
                        }
                        .padding(.vertical, 48)
                    } else if let errorText, points.isEmpty {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(CarTheme.warning)
                            .padding(.vertical, 24)
                    } else if points.count < 2 {
                        Text("Bu yolculuk için grafik noktası bulunmuyor.")
                            .font(.subheadline)
                            .foregroundStyle(CarTheme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 36)
                    } else {
                        liveReadoutRow
                        multiSeriesChart
                        metricPillsBar
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .background(CarTheme.background)
        }
        .background(CarTheme.background)
        .navigationTitle(trip.titleText)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: trip.id) {
            await loadTripPoints()
        }
    }

    // MARK: - Map Layer

    private var mapLayer: some View {
        Map(position: $cameraPosition) {
            if routeCoordinates.count >= 2 {
                MapPolyline(coordinates: routeCoordinates)
                    .stroke(
                        HistoryPalette.tripBlue,
                        style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round)
                    )
            }

            if let start = routeCoordinates.first ?? trip.startCoordinate {
                Annotation("Başlangıç", coordinate: start) {
                    Circle()
                        .fill(CarTheme.charging)
                        .frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(.black.opacity(0.6), lineWidth: 1.5))
                }
            }

            if let end = routeCoordinates.last ?? trip.endCoordinate {
                Annotation("Bitiş", coordinate: end) {
                    Circle()
                        .fill(CarTheme.textPrimary)
                        .frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(.black.opacity(0.6), lineWidth: 1.5))
                }
            }

            if let idx = activePointIndex, let coord = points[idx].coordinate {
                let heading = HistoryPoint.resolvedHeading(at: idx, in: points)
                Annotation("Konum", coordinate: coord) {
                    ZStack {
                        Circle()
                            .fill(Color.black.opacity(0.75))
                            .frame(width: 34, height: 34)
                            .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5))
                        Image(systemName: "location.north.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(CarTheme.warning)
                            .rotationEffect(.degrees(heading))
                    }
                }
            }
        }
        .mapStyle(
            isSatellite
                ? .hybrid(elevation: .flat, pointsOfInterest: .excludingAll)
                : .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll)
        )
        .mapControls {
            MapCompass().mapControlVisibility(.hidden)
        }
    }

    // MARK: - Bottom Panel Sections

    private var tripSummaryStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                if let socA = trip.startSoc, let socB = trip.endSoc {
                    compactChip("Batarya", "%\(Int(socA.rounded())) → %\(Int(socB.rounded()))", tint: HistoryPalette.tripBlue)
                }
                if let avg = trip.avgSpeedKmh {
                    compactChip("Ort. Hız", "\(Int(avg.rounded())) km/s")
                }
                if let wh = trip.whPerKm {
                    compactChip("Tüketim", "\(Int(wh.rounded())) Wh/km")
                }
                if let net = trip.netKwh {
                    compactChip("Net Enerji", "\(CarFormatters.decimal(net, digits: 2)) kWh")
                }
                if let cost = trip.costTry {
                    compactChip("Maliyet", HistoryFormatters.tryText(cost))
                }
                if let asc = trip.ascentM, asc > 0 {
                    compactChip("Tırmanış", "\(Int(asc.rounded())) m")
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func compactChip(_ label: String, _ value: String, tint: Color = CarTheme.textPrimary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(CarTheme.textTertiary)
            Text(value)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .carSurface(cornerRadius: 10)
    }

    private var liveReadoutRow: some View {
        let displayPt = scrubbedPoint ?? points.first
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(displayPt.map { CarFormatters.timeHHmm.string(from: $0.date) } ?? "—")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textSecondary)
                if scrubbedPoint != nil {
                    Text("· Seçili an")
                        .font(.caption2)
                        .foregroundStyle(CarTheme.textTertiary)
                } else {
                    Text("· Grafikte parmağını kaydır")
                        .font(.caption2)
                        .foregroundStyle(CarTheme.textTertiary)
                }
                Spacer()
            }

            if let pt = displayPt {
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(activeOrderedMetrics) { metric in
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(metric.color)
                                    .frame(width: 7, height: 7)
                                Text(metric.formatted(metric.value(from: pt)))
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(metric.color)
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private var multiSeriesChart: some View {
        let primaryMetric = activeOrderedMetrics.first ?? .soc
        let primaryRange = metricRanges[primaryMetric]
        let seriesData = normalizedSeries

        return Chart {
            // Subtle area under primary active metric
            ForEach(seriesData.filter { $0.metric == primaryMetric }) { item in
                AreaMark(
                    x: .value("Zaman", item.date),
                    yStart: .value("Alt", 0.0),
                    yEnd: .value("Değer", item.normalizedY)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [primaryMetric.color.opacity(0.28), primaryMetric.color.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .interpolationMethod(.linear)
            }

            ForEach(seriesData) { item in
                LineMark(
                    x: .value("Zaman", item.date),
                    y: .value("Değer", item.normalizedY),
                    series: .value("Metrik", item.metric.rawValue)
                )
                .foregroundStyle(item.metric.color)
                .lineStyle(StrokeStyle(lineWidth: item.metric == primaryMetric ? 2.5 : 2.0, lineJoin: .round))
                .interpolationMethod(.linear)
            }

            if let pt = scrubbedPoint {
                RuleMark(x: .value("Seçili", pt.date))
                    .foregroundStyle(Color.white.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))

                ForEach(activeOrderedMetrics) { metric in
                    if let (minV, maxV) = metricRanges[metric],
                       let raw = metric.value(from: pt), raw.isFinite {
                        let span = maxV - minV
                        let norm = span < 1e-6 ? 0.5 : (raw - minV) / span
                        let clamped = min(0.96, max(0.04, norm * 0.88 + 0.06))
                        PointMark(
                            x: .value("Zaman", pt.date),
                            y: .value("Değer", clamped)
                        )
                        .foregroundStyle(metric.color)
                        .symbolSize(48)
                    }
                }
            }
        }
        .chartYScale(domain: 0.0...1.0)
        .chartYAxis {
            if let (minV, maxV) = primaryRange {
                let mid = (minV + maxV) * 0.5
                AxisMarks(values: [0.06, 0.5, 0.94]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(CarTheme.hairline)
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            let labelVal = v < 0.2 ? minV : (v > 0.8 ? maxV : mid)
                            Text(primaryMetric.formatted(labelVal))
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(primaryMetric.color.opacity(0.85))
                        }
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(CarTheme.hairline)
                AxisValueLabel(format: .dateTime.hour().minute())
                    .font(.caption2)
                    .foregroundStyle(CarTheme.textTertiary)
            }
        }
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
                                      let date: Date = proxy.value(atX: xPos) else { return }
                                if let nearest = nearestIndex(to: date) {
                                    if scrubIndex != nearest {
                                        if !didTriggerScrubHaptic {
                                            CarHaptics.selection()
                                            didTriggerScrubHaptic = true
                                        }
                                        scrubIndex = nearest
                                    }
                                }
                            }
                            .onEnded { _ in
                                didTriggerScrubHaptic = false
                            }
                    )
            }
        }
        .frame(height: 220)
        .clipped()
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .carSurface(cornerRadius: 16)
    }

    private var metricPillsBar: some View {
        let available = availableMetrics
        let shownMetrics = TripChartMetric.allCases.filter { $0 != .battTemp || available.contains(.battTemp) }
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(shownMetrics) { metric in
                    let isActive = activeMetrics.contains(metric)
                    let hasData = available.contains(metric)
                    Button {
                        guard hasData else { return }
                        CarHaptics.selection()
                        if isActive {
                            if activeMetrics.count > 1 {
                                activeMetrics.remove(metric)
                            }
                        } else {
                            activeMetrics.insert(metric)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: metric.systemImage)
                                .font(.system(size: 12, weight: .semibold))
                            Text(metric.label)
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(isActive ? .black : (hasData ? CarTheme.textPrimary : CarTheme.textTertiary))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            isActive ? metric.color : CarTheme.surface,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    isActive ? Color.clear : CarTheme.hairlineStrong,
                                    lineWidth: 0.75
                                )
                        )
                        .opacity(hasData ? 1.0 : 0.42)
                    }
                    .buttonStyle(.plain)
                    .disabled(!hasData)
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - Helpers

    private func nearestIndex(to target: Date) -> Int? {
        guard !points.isEmpty else { return nil }
        let targetTs = target.timeIntervalSince1970 * 1000.0
        var low = 0
        var high = points.count - 1
        while low < high {
            let mid = (low + high) / 2
            if points[mid].ts < targetTs {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if low > 0 {
            let dPrev = abs(points[low - 1].ts - targetTs)
            let dCurr = abs(points[low].ts - targetTs)
            return dPrev < dCurr ? (low - 1) : low
        }
        return low
    }

    private func fitRoute() {
        var coords = routeCoordinates
        if coords.isEmpty {
            if let s = trip.startCoordinate { coords.append(s) }
            if let e = trip.endCoordinate { coords.append(e) }
        }
        if let region = HistoryFormatters.mapRegion(fitting: coords) {
            withAnimation(CarTheme.quickSpring) {
                cameraPosition = .region(region)
            }
        }
    }

    private func loadTripPoints() async {
        isLoading = true
        errorText = nil
        defer { isLoading = false }

        var raw: [HistoryPoint] = []
        if trip.isServerBacked {
            do {
                let res = try await store.fetchTripDetail(id: trip.id, maxPoints: 360)
                raw = res.points.map { p in
                    HistoryPoint(
                        id: Int64(p.ts),
                        ts: p.ts,
                        date: Date(timeIntervalSince1970: p.ts / 1000.0),
                        lat: p.lat,
                        lon: p.lon,
                        heading: p.heading,
                        altitudeM: p.altitudeM,
                        speedKmh: p.speedKmh,
                        powerKw: p.powerKw,
                        soc: p.soc,
                        battTempC: p.battTempC,
                        outsideTempC: p.outsideTempC
                    )
                }
            } catch {
                errorText = error.localizedDescription
            }
        } else {
            let matching = store.currentSamples.filter { $0.ts >= trip.startTs && $0.ts <= trip.endTs }
            raw = matching.map { s in
                HistoryPoint(
                    id: Int64(s.ts),
                    ts: s.ts,
                    date: Date(timeIntervalSince1970: s.ts / 1000.0),
                    lat: s.lat,
                    lon: s.lon,
                    heading: nil,
                    altitudeM: nil,
                    speedKmh: s.speedKmh,
                    powerKw: s.chargingPowerKw,
                    soc: s.soc,
                    battTempC: nil,
                    outsideTempC: s.extTempC
                )
            }
        }

        let clean = HistoryPoint.deduplicateMonotonic(raw)
        points = clean
        if let firstIdx = clean.firstIndex(where: { $0.coordinate != nil }) {
            scrubIndex = firstIdx
        } else {
            scrubIndex = clean.isEmpty ? nil : 0
        }
        // Ensure at least one active metric has data
        let avail = availableMetrics
        if !avail.isEmpty && activeMetrics.intersection(avail).isEmpty, let fallback = TripChartMetric.allCases.first(where: { avail.contains($0) }) {
            activeMetrics = [fallback]
        }
        fitRoute()
    }
}
