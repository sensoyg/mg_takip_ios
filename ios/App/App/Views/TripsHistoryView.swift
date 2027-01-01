import CoreLocation
import MapKit
import SwiftUI

// MARK: - Shared OLED History Palette & Helpers

enum HistoryPalette {
    static let tripBlue = Color(red: 77.0 / 255.0, green: 163.0 / 255.0, blue: 255.0 / 255.0) // #4DA3FF
    static let speedLight = Color(red: 229.0 / 255.0, green: 231.0 / 255.0, blue: 235.0 / 255.0) // #E5E7EB
    static let altitudeAmber = Color(red: 245.0 / 255.0, green: 166.0 / 255.0, blue: 35.0 / 255.0) // #F5A623
}

enum HistoryFormatters {
    private static let trLocale = Locale(identifier: "tr_TR")

    static let ddMMyyyy: DateFormatter = {
        let f = DateFormatter()
        f.locale = trLocale
        f.dateFormat = "dd.MM.yyyy"
        return f
    }()

    static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let monthKeyParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM"
        return f
    }()

    static let shortMonthYear: DateFormatter = {
        let f = DateFormatter()
        f.locale = trLocale
        f.dateFormat = "MMM yy"
        return f
    }()

    static let monthYearTitle: DateFormatter = {
        let f = DateFormatter()
        f.locale = trLocale
        f.dateFormat = "LLLL yyyy"
        return f
    }()

    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let start = calendar.startOfDay(for: date)
        return dayKeyFormatter.string(from: start)
    }

    static func monthTitle(for date: Date) -> String {
        let raw = CarFormatters.monthYear.string(from: date)
        return raw.prefix(1).uppercased(with: trLocale) + raw.dropFirst()
    }

    static func monthDisplayName(from key: String) -> String {
        guard let date = monthKeyParser.date(from: key) else { return key }
        let raw = monthYearTitle.string(from: date)
        return raw.prefix(1).uppercased(with: trLocale) + raw.dropFirst()
    }

    static func shortMonthLabel(from key: String) -> String {
        guard let date = monthKeyParser.date(from: key) else { return key }
        return shortMonthYear.string(from: date)
    }

    static func tryText(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return CarFormatters.tryCurrency.string(from: NSNumber(value: value)) ?? "₺\(CarFormatters.decimal(value, digits: 2))"
    }

    static func kmText(_ km: Double) -> String {
        guard km.isFinite, km >= 0 else { return "—" }
        if km < 1.0 {
            return "\(Int((km * 1000.0).rounded())) m"
        }
        return "\(CarFormatters.decimal(km, digits: 1)) km"
    }

    static func parseDecimal(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.replacingOccurrences(of: ",", with: ".")
        guard let val = Double(normalized), val.isFinite else { return nil }
        return val
    }

    static func validCoordinate(lat: Double?, lon: Double?) -> CLLocationCoordinate2D? {
        guard let lat, let lon, MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    static func mapRegion(fitting coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        guard let first = coordinates.first else { return nil }
        if coordinates.count == 1 {
            return MKCoordinateRegion(
                center: first,
                span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)
            )
        }
        var minLat = first.latitude
        var maxLat = first.latitude
        var minLon = first.longitude
        var maxLon = first.longitude
        for coord in coordinates.dropFirst() {
            minLat = min(minLat, coord.latitude)
            maxLat = max(maxLat, coord.latitude)
            minLon = min(minLon, coord.longitude)
            maxLon = max(maxLon, coord.longitude)
        }
        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) * 0.5,
            longitude: (minLon + maxLon) * 0.5
        )
        let latDelta = max(0.008, (maxLat - minLat) * 1.45)
        let lonDelta = max(0.008, (maxLon - minLon) * 1.45)
        return MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: latDelta, longitudeDelta: lonDelta)
        )
    }
}

// MARK: - Floating Map Overlay Controls (Native iOS 26 Liquid Glass)

struct MapFloatingIconButton: View {
    let systemImage: String
    let label: String
    var isActive: Bool = false
    var activeTint: Color = HistoryPalette.tripBlue
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isActive ? activeTint : CarTheme.textPrimary)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(MapFloatingCircleSurface())
        .accessibilityLabel(label)
    }
}

private struct MapFloatingCircleSurface: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .glassEffect(.regular.interactive(), in: .circle)
        } else {
            content
                .background(CarTheme.surface, in: Circle())
                .overlay(Circle().strokeBorder(CarTheme.hairlineStrong, lineWidth: 0.75))
        }
    }
}

struct MapControlsStack<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: spacing) {
                VStack(spacing: spacing) {
                    content
                }
            }
        } else {
            VStack(spacing: spacing) {
                content
            }
        }
    }
}

// MARK: - Unified Trip / Charge View Models (Self-Hosted + Local/Demo)

struct HistoryTripItem: Identifiable, Hashable {
    let id: String
    let vin: String
    let isServerBacked: Bool
    let startTs: Double
    let endTs: Double
    let distanceKm: Double
    let durationMinutes: Double
    let startSoc: Double?
    let endSoc: Double?
    let avgSpeedKmh: Double?
    let maxSpeedKmh: Double?
    let netKwh: Double?
    let consumedKwh: Double?
    let regenKwh: Double?
    let avgKwhPer100km: Double?
    let costTry: Double?
    let startLat: Double?
    let startLon: Double?
    let endLat: Double?
    let endLon: Double?
    let ascentM: Double?
    let descentM: Double?
    let outsideTempAvgC: Double?
    let battTempAvgC: Double?

    var startDate: Date { Date(timeIntervalSince1970: startTs / 1000.0) }
    var endDate: Date { Date(timeIntervalSince1970: endTs / 1000.0) }

    var startCoordinate: CLLocationCoordinate2D? {
        HistoryFormatters.validCoordinate(lat: startLat, lon: startLon)
    }

    var endCoordinate: CLLocationCoordinate2D? {
        HistoryFormatters.validCoordinate(lat: endLat, lon: endLon)
    }

    var whPerKm: Double? {
        if let avg = avgKwhPer100km, avg.isFinite, avg >= 0 {
            return avg * 10.0
        }
        if let net = netKwh, net.isFinite, distanceKm > 0.1 {
            return (net / distanceKm) * 1000.0
        }
        return nil
    }

    var titleText: String {
        "\(HistoryFormatters.kmText(distanceKm)) (\(CarFormatters.durationMinutes(durationMinutes)))"
    }

    static func fromServer(_ t: MgtServerTrip) -> HistoryTripItem {
        let resolvedEnd = t.endTs ?? (t.startTs + max(0, t.durationS) * 1000.0)
        return HistoryTripItem(
            id: t.id,
            vin: t.vin,
            isServerBacked: true,
            startTs: t.startTs,
            endTs: resolvedEnd,
            distanceKm: max(0, t.distanceKm),
            durationMinutes: t.durationMinutes,
            startSoc: t.startSoc,
            endSoc: t.endSoc,
            avgSpeedKmh: t.avgSpeedKmh,
            maxSpeedKmh: t.maxSpeedKmh,
            netKwh: t.netKwh,
            consumedKwh: t.consumedKwh,
            regenKwh: t.regenKwh,
            avgKwhPer100km: t.avgKwhPer100km,
            costTry: t.costTry,
            startLat: t.startLat,
            startLon: t.startLon,
            endLat: t.endLat,
            endLon: t.endLon,
            ascentM: t.ascentM,
            descentM: t.descentM,
            outsideTempAvgC: t.outsideTempAvgC,
            battTempAvgC: t.battTempAvgC
        )
    }

    static func fromLocal(_ s: MgtTripSession) -> HistoryTripItem {
        let firstGeo = s.samples.first { HistoryFormatters.validCoordinate(lat: $0.lat, lon: $0.lon) != nil }
        let lastGeo = s.samples.last { HistoryFormatters.validCoordinate(lat: $0.lat, lon: $0.lon) != nil }
        let estimatedNet: Double? = {
            if let a = s.startSoc, let b = s.endSoc, a > b {
                let cap = s.samples.compactMap(\.batteryCapacityKwh).last ?? 61.7
                return ((a - b) / 100.0) * cap
            }
            return nil
        }()
        let temps = s.samples.compactMap(\.extTempC)
        let avgTemp = temps.isEmpty ? nil : temps.reduce(0, +) / Double(temps.count)
        let resolvedEnd = s.endTs ?? (s.samples.last?.ts ?? s.startTs)
        return HistoryTripItem(
            id: s.id,
            vin: s.vin,
            isServerBacked: false,
            startTs: s.startTs,
            endTs: resolvedEnd,
            distanceKm: max(0, s.distanceKm),
            durationMinutes: s.durationMinutes,
            startSoc: s.startSoc,
            endSoc: s.endSoc,
            avgSpeedKmh: s.avgSpeedKmh,
            maxSpeedKmh: s.maxSpeedKmh,
            netKwh: estimatedNet,
            consumedKwh: estimatedNet,
            regenKwh: nil,
            avgKwhPer100km: s.consumptionKwhPer100,
            costTry: nil,
            startLat: firstGeo?.lat,
            startLon: firstGeo?.lon,
            endLat: lastGeo?.lat,
            endLon: lastGeo?.lon,
            ascentM: nil,
            descentM: nil,
            outsideTempAvgC: avgTemp,
            battTempAvgC: nil
        )
    }
}

struct HistoryChargeItem: Identifiable, Hashable {
    let id: String
    let vin: String
    let isServerBacked: Bool
    let startTs: Double
    let endTs: Double
    let isDc: Bool
    let startSoc: Double?
    let endSoc: Double?
    let peakKw: Double?
    let avgKw: Double?
    let energyKwh: Double?
    let durationMinutes: Double
    let lat: Double?
    let lon: Double?
    let battTempStartC: Double?
    let battTempEndC: Double?
    let battTempMaxC: Double?
    let outsideTempC: Double?
    let costTry: Double?
    let unitPriceTry: Double?
    let costOverride: Bool
    let currency: String
    let sohPct: Double?
    let pointCount: Int

    var startDate: Date { Date(timeIntervalSince1970: startTs / 1000.0) }
    var endDate: Date { Date(timeIntervalSince1970: endTs / 1000.0) }

    var coordinate: CLLocationCoordinate2D? {
        HistoryFormatters.validCoordinate(lat: lat, lon: lon)
    }

    var localCostKey: String {
        "\(vin).\(Int64(startTs.rounded()))"
    }

    static func fromServer(_ c: MgtServerCharge) -> HistoryChargeItem {
        let resolvedEnd = c.endTs ?? (c.startTs + max(0, c.durationS) * 1000.0)
        return HistoryChargeItem(
            id: c.id,
            vin: c.vin,
            isServerBacked: true,
            startTs: c.startTs,
            endTs: resolvedEnd,
            isDc: c.isDc,
            startSoc: c.startSoc,
            endSoc: c.endSoc,
            peakKw: c.peakKw,
            avgKw: c.avgKw,
            energyKwh: c.energyKwh,
            durationMinutes: c.durationMinutes,
            lat: c.lat,
            lon: c.lon,
            battTempStartC: c.battTempStartC,
            battTempEndC: c.battTempEndC,
            battTempMaxC: c.battTempMaxC,
            outsideTempC: c.outsideTempC,
            costTry: c.costTry,
            unitPriceTry: c.unitPriceTry,
            costOverride: c.costOverride,
            currency: c.currency,
            sohPct: c.sohPct,
            pointCount: c.pointCount
        )
    }

    static func fromLocal(_ s: MgtChargeSession, costMeta: MgtChargeCostMeta?) -> HistoryChargeItem {
        let geo = s.samples.first { HistoryFormatters.validCoordinate(lat: $0.lat, lon: $0.lon) != nil }
        let powers = s.samples.compactMap(\.chargingPowerKw).filter { $0 > 0 }
        let avgKw = powers.isEmpty ? nil : powers.reduce(0, +) / Double(powers.count)
        let energy = costMeta?.energyKwh ?? s.estimatedEnergyKwh
        let costTry: Double? = {
            if let e = energy, let u = costMeta?.unitPrice, u >= 0 {
                return e * u
            }
            return nil
        }()
        let temps = s.samples.compactMap(\.extTempC)
        let avgOutside = temps.isEmpty ? nil : temps.reduce(0, +) / Double(temps.count)
        let resolvedEnd = s.endTs ?? (s.samples.last?.ts ?? s.startTs)
        return HistoryChargeItem(
            id: s.id,
            vin: s.vin,
            isServerBacked: false,
            startTs: s.startTs,
            endTs: resolvedEnd,
            isDc: s.isDc,
            startSoc: s.startSoc,
            endSoc: s.endSoc,
            peakKw: s.peakKw,
            avgKw: avgKw,
            energyKwh: energy,
            durationMinutes: s.durationMinutes,
            lat: geo?.lat,
            lon: geo?.lon,
            battTempStartC: nil,
            battTempEndC: nil,
            battTempMaxC: nil,
            outsideTempC: avgOutside,
            costTry: costTry,
            unitPriceTry: costMeta?.unitPrice,
            costOverride: costMeta?.energyKwh != nil || costMeta?.unitPrice != nil,
            currency: "TRY",
            sohPct: nil,
            pointCount: s.samples.count
        )
    }
}

struct HistoryPoint: Identifiable, Equatable {
    let id: Int64
    let ts: Double
    let date: Date
    let lat: Double?
    let lon: Double?
    let heading: Double?
    let altitudeM: Double?
    let speedKmh: Double?
    let powerKw: Double?
    let soc: Double?
    let battTempC: Double?
    let outsideTempC: Double?

    var coordinate: CLLocationCoordinate2D? {
        HistoryFormatters.validCoordinate(lat: lat, lon: lon)
    }

    static func deduplicateMonotonic(_ raw: [HistoryPoint]) -> [HistoryPoint] {
        guard !raw.isEmpty else { return [] }
        let sorted = raw.filter { $0.ts.isFinite && $0.ts > 0 }.sorted { $0.ts < $1.ts }
        var out: [HistoryPoint] = []
        out.reserveCapacity(sorted.count)
        for pt in sorted {
            let bucketId = Int64(pt.ts.rounded())
            if let prev = out.last, prev.id == bucketId {
                out[out.count - 1] = HistoryPoint(
                    id: bucketId,
                    ts: pt.ts,
                    date: Date(timeIntervalSince1970: pt.ts / 1000.0),
                    lat: pt.lat ?? prev.lat,
                    lon: pt.lon ?? prev.lon,
                    heading: pt.heading ?? prev.heading,
                    altitudeM: pt.altitudeM ?? prev.altitudeM,
                    speedKmh: pt.speedKmh ?? prev.speedKmh,
                    powerKw: pt.powerKw ?? prev.powerKw,
                    soc: pt.soc ?? prev.soc,
                    battTempC: pt.battTempC ?? prev.battTempC,
                    outsideTempC: pt.outsideTempC ?? prev.outsideTempC
                )
            } else {
                out.append(
                    HistoryPoint(
                        id: bucketId,
                        ts: pt.ts,
                        date: Date(timeIntervalSince1970: pt.ts / 1000.0),
                        lat: pt.lat,
                        lon: pt.lon,
                        heading: pt.heading,
                        altitudeM: pt.altitudeM,
                        speedKmh: pt.speedKmh,
                        powerKw: pt.powerKw,
                        soc: pt.soc,
                        battTempC: pt.battTempC,
                        outsideTempC: pt.outsideTempC
                    )
                )
            }
        }
        return out
    }

    static func bearingDegrees(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let lat1 = a.latitude * .pi / 180.0
        let lat2 = b.latitude * .pi / 180.0
        let dLon = (b.longitude - a.longitude) * .pi / 180.0
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let deg = atan2(y, x) * 180.0 / .pi
        return (deg + 360.0).truncatingRemainder(dividingBy: 360.0)
    }

    static func resolvedHeading(at index: Int, in points: [HistoryPoint]) -> Double {
        guard points.indices.contains(index) else { return 0 }
        if let explicit = points[index].heading, explicit.isFinite {
            return explicit
        }
        guard let currentCoord = points[index].coordinate else { return 0 }
        if index + 1 < points.count {
            for nextIdx in (index + 1)..<points.count {
                if let nextCoord = points[nextIdx].coordinate,
                   abs(nextCoord.latitude - currentCoord.latitude) > 1e-6 ||
                   abs(nextCoord.longitude - currentCoord.longitude) > 1e-6 {
                    return bearingDegrees(from: currentCoord, to: nextCoord)
                }
            }
        }
        if index > 0 {
            for prevIdx in (0..<index).reversed() {
                if let prevCoord = points[prevIdx].coordinate,
                   abs(prevCoord.latitude - currentCoord.latitude) > 1e-6 ||
                   abs(prevCoord.longitude - currentCoord.longitude) > 1e-6 {
                    return bearingDegrees(from: prevCoord, to: currentCoord)
                }
            }
        }
        return 0
    }
}

struct HistoryChargePoint: Identifiable, Equatable {
    let id: Int
    let ts: Double
    let date: Date
    let soc: Double?
    let powerKw: Double?
    let voltageV: Double?
    let currentA: Double?
    let battTempC: Double?
    let outsideTempC: Double?
}

// MARK: - Supporting Calendar / Route Structs

private struct DayRouteSegment: Identifiable {
    let id: String
    let coordinates: [CLLocationCoordinate2D]
}

private struct DayTimelineTarget: Identifiable, Hashable {
    let date: Date
    var id: String { HistoryFormatters.dayKey(for: date) }
}

private struct CalendarDayCell: Identifiable {
    let id: String
    let date: Date
    let dayNumber: Int
    let isCurrentMonth: Bool
    let hasTrip: Bool
    let hasCharge: Bool
}

// MARK: - ABRP Screen 1: Map + Monthly Calendar

struct TripsHistoryView: View {
    @Environment(MgtAppStore.self) private var store

    @State private var displayedMonth: Date = Calendar.current.startOfMonth(for: Date())
    @State private var selectedDay: Date = Calendar.current.startOfDay(for: Date())
    @State private var hasAutoSelectedInitialDay = false
    @State private var mapSatellite = false
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var cachedServerCoords: [String: [CLLocationCoordinate2D]] = [:]
    @State private var dayRouteSegments: [DayRouteSegment] = []
    @State private var isLoadingRoutes = false
    @State private var pushedTimelineDay: DayTimelineTarget?

    private static let turkishWeekdays: [(id: Int, label: String)] = [
        (0, "P"), (1, "S"), (2, "Ç"), (3, "P"), (4, "C"), (5, "C"), (6, "P")
    ]

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "tr_TR")
        c.firstWeekday = 2 // Monday-first
        return c
    }

    private var allTrips: [HistoryTripItem] {
        if store.isServerMode {
            return store.serverTrips.map(HistoryTripItem.fromServer)
        }
        return MgtAnalytics.buildTrips(
            from: store.currentSamples,
            minDistanceKm: store.settings.minTripDistanceKm
        ).map(HistoryTripItem.fromLocal)
    }

    private var allCharges: [HistoryChargeItem] {
        if store.isServerMode {
            return store.serverCharges.map(HistoryChargeItem.fromServer)
        }
        return MgtAnalytics.buildChargeSessions(from: store.currentSamples).map { session in
            HistoryChargeItem.fromLocal(session, costMeta: store.chargeCost(for: session))
        }
    }

    private var tripsByDay: [String: [HistoryTripItem]] {
        Dictionary(grouping: allTrips) { HistoryFormatters.dayKey(for: $0.startDate, calendar: calendar) }
    }

    private var chargesByDay: [String: [HistoryChargeItem]] {
        Dictionary(grouping: allCharges) { HistoryFormatters.dayKey(for: $0.startDate, calendar: calendar) }
    }

    private var selectedDayKey: String {
        HistoryFormatters.dayKey(for: selectedDay, calendar: calendar)
    }

    private var selectedDayTrips: [HistoryTripItem] {
        (tripsByDay[selectedDayKey] ?? []).sorted { $0.startTs < $1.startTs }
    }

    private var selectedDayCharges: [HistoryChargeItem] {
        (chargesByDay[selectedDayKey] ?? []).sorted { $0.startTs < $1.startTs }
    }

    private var selectedDayTaskKey: String {
        let ids = selectedDayTrips.map(\.id).joined(separator: ",")
        return "\(selectedDayKey)|\(store.isServerMode)|\(ids)|\(store.currentSamples.count)"
    }

    var body: some View {
        GeometryReader { proxy in
            let totalHeight = max(460, proxy.size.height)
            let sheetHeight = max(350, min(totalHeight * 0.56, totalHeight - 190))
            let mapHeight = max(210, totalHeight - sheetHeight + 28)

            ZStack(alignment: .bottom) {
                mapSection
                    .frame(maxWidth: .infinity)
                    .frame(height: mapHeight)
                    .frame(maxHeight: .infinity, alignment: .top)

                calendarSheet
                    .frame(maxWidth: .infinity)
                    .frame(height: sheetHeight)
            }
        }
        .background(CarTheme.background)
        .navigationTitle("Sürüşlerim & Geçmiş")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(CarTheme.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if store.isServerMode {
                    Button {
                        Task {
                            cachedServerCoords.removeAll()
                            await store.refreshServerData()
                        }
                    } label: {
                        if store.isLoadingServerData {
                            ProgressView().controlSize(.small).tint(CarTheme.textPrimary)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .foregroundStyle(CarTheme.textPrimary)
                        }
                    }
                    .disabled(store.isLoadingServerData)
                    .accessibilityLabel("Geçmişi yenile")
                }
            }
        }
        .navigationDestination(item: $pushedTimelineDay) { target in
            DayTimelineView(
                day: target.date,
                trips: (tripsByDay[target.id] ?? []).sorted { $0.startTs < $1.startTs },
                charges: (chargesByDay[target.id] ?? []).sorted { $0.startTs < $1.startTs },
                preloadedRoutes: cachedServerCoords
            )
        }
        .task {
            if store.isServerMode && store.serverTrips.isEmpty && store.serverCharges.isEmpty && !store.isLoadingServerData {
                await store.refreshServerData()
            }
            autoSelectLatestActiveDayIfNeeded()
        }
        .onChange(of: store.serverTrips.count) { _, _ in
            autoSelectLatestActiveDayIfNeeded()
        }
        .onChange(of: store.serverCharges.count) { _, _ in
            autoSelectLatestActiveDayIfNeeded()
        }
        .task(id: selectedDayTaskKey) {
            await loadSelectedDayRoutes()
        }
    }

    // MARK: Map Section

    private var mapSection: some View {
        ZStack(alignment: .topTrailing) {
            Map(position: $cameraPosition) {
                ForEach(dayRouteSegments) { segment in
                    if segment.coordinates.count >= 2 {
                        MapPolyline(coordinates: segment.coordinates)
                            .stroke(
                                mapSatellite ? Color.white.opacity(0.85) : Color.black.opacity(0.75),
                                style: StrokeStyle(lineWidth: 6.5, lineCap: .round, lineJoin: .round)
                            )
                        MapPolyline(coordinates: segment.coordinates)
                            .stroke(
                                HistoryPalette.tripBlue,
                                style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round)
                            )
                    }
                    if let first = segment.coordinates.first {
                        Annotation("", coordinate: first) {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 10, height: 10)
                                .overlay(Circle().strokeBorder(HistoryPalette.tripBlue, lineWidth: 2))
                        }
                    }
                    if segment.coordinates.count >= 2, let last = segment.coordinates.last {
                        Annotation("", coordinate: last) {
                            Circle()
                                .fill(HistoryPalette.tripBlue)
                                .frame(width: 10, height: 10)
                                .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
                        }
                    }
                }

                ForEach(selectedDayCharges) { charge in
                    if let coord = charge.coordinate {
                        Annotation("", coordinate: coord) {
                            ZStack {
                                Circle()
                                    .fill(CarTheme.charging)
                                    .frame(width: 22, height: 22)
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.black)
                            }
                            .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))
                        }
                    }
                }
            }
            .mapStyle(
                mapSatellite
                    ? .hybrid(elevation: .flat, pointsOfInterest: .excludingAll)
                    : .standard(elevation: .flat, pointsOfInterest: .excludingAll)
            )

            // Floating Top-Right Controls
            MapControlsStack(spacing: 10) {
                MapFloatingIconButton(
                    systemImage: mapSatellite ? "map" : "globe.americas.fill",
                    label: mapSatellite ? "Standart haritaya geç" : "Uydu görünümüne geç",
                    isActive: mapSatellite,
                    activeTint: HistoryPalette.tripBlue
                ) {
                    mapSatellite.toggle()
                    CarHaptics.selection()
                }

                MapFloatingIconButton(
                    systemImage: "scope",
                    label: "Rotayı ortala"
                ) {
                    fitCameraToSelectedDay()
                    CarHaptics.light()
                }
            }
            .padding(.top, 12)
            .padding(.trailing, 14)

            // Subtle Status Badge (top-left)
            if isLoadingRoutes {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini).tint(CarTheme.textPrimary)
                    Text("Rota yükleniyor")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(CarTheme.textPrimary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(CarTheme.surface.opacity(0.92), in: Capsule())
                .overlay(Capsule().strokeBorder(CarTheme.hairlineStrong, lineWidth: 0.75))
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.top, 12)
                .padding(.leading, 14)
            } else if dayRouteSegments.isEmpty && selectedDayCharges.allSatisfy({ $0.coordinate == nil }) {
                Text("Bu gün için rota verisi yok")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(CarTheme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(CarTheme.surface.opacity(0.92), in: Capsule())
                    .overlay(Capsule().strokeBorder(CarTheme.hairline, lineWidth: 0.75))
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.top, 12)
                    .padding(.leading, 14)
            }
        }
    }

    // MARK: Bottom Rounded Sheet + Monthly Calendar

    private var calendarSheet: some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 28,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 28,
            style: .continuous
        )

        return VStack(spacing: 0) {
            Capsule()
                .fill(CarTheme.hairlineStrong)
                .frame(width: 36, height: 4)
                .padding(.top, 10)
                .padding(.bottom, 8)

            // Month navigation header
            HStack {
                Text(HistoryFormatters.monthTitle(for: displayedMonth))
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(CarTheme.textPrimary)

                Spacer()

                HStack(spacing: 2) {
                    Button {
                        shiftMonth(by: -1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(CarTheme.textPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Önceki ay")

                    Button {
                        shiftMonth(by: 1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(CarTheme.textPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Sonraki ay")
                }
            }
            .padding(.horizontal, 18)

            // Weekday labels (Monday-first Turkish)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                ForEach(Self.turkishWeekdays, id: \.id) { day in
                    Text(day.label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(CarTheme.textTertiary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 20)
                }
            }
            .padding(.horizontal, 12)

            // Calendar grid
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                    ForEach(buildCalendarCells()) { cell in
                        calendarCellButton(cell)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 2)
            }
            .scrollIndicators(.hidden)

            CarHairline()
                .padding(.horizontal, 18)

            // Selected day summary + CTA to Screen 2
            daySummaryFooter
        }
        .background(CarTheme.surface, in: shape)
        .overlay(
            shape.strokeBorder(CarTheme.hairline, lineWidth: 0.75)
                .padding(.bottom, -2)
        )
    }

    private func calendarCellButton(_ cell: CalendarDayCell) -> some View {
        let isSelected = calendar.isDate(cell.date, inSameDayAs: selectedDay)

        return Button {
            if isSelected {
                pushedTimelineDay = DayTimelineTarget(date: cell.date)
                CarHaptics.light()
            } else {
                selectedDay = cell.date
                if !cell.isCurrentMonth {
                    displayedMonth = calendar.startOfMonth(for: cell.date)
                }
                CarHaptics.selection()
            }
        } label: {
            VStack(spacing: 3) {
                Text("\(cell.dayNumber)")
                    .font(.subheadline.weight(isSelected ? .bold : .medium))
                    .monospacedDigit()
                    .foregroundStyle(
                        isSelected
                            ? Color.black
                            : (cell.isCurrentMonth ? CarTheme.textPrimary : CarTheme.textTertiary)
                    )
                    .frame(width: 32, height: 32)
                    .background(isSelected ? Color.white : Color.clear, in: Circle())

                HStack(spacing: 3) {
                    if cell.hasTrip {
                        Circle()
                            .fill(HistoryPalette.tripBlue)
                            .frame(width: 5, height: 5)
                    }
                    if cell.hasCharge {
                        Circle()
                            .fill(CarTheme.charging)
                            .frame(width: 5, height: 5)
                    }
                }
                .frame(height: 6)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel(for: cell, isSelected: isSelected))
    }

    private var daySummaryFooter: some View {
        VStack(spacing: 6) {
            if let err = store.serverError, store.isServerMode, allTrips.isEmpty, allCharges.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(CarTheme.warning)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(CarTheme.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    Button("Yenile") {
                        Task { await store.refreshServerData() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CarTheme.textPrimary)
                }
                .padding(.horizontal, 18)
                .padding(.top, 6)
            }

            Button {
                pushedTimelineDay = DayTimelineTarget(date: selectedDay)
                CarHaptics.light()
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(HistoryFormatters.ddMMyyyy.string(from: selectedDay))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.textPrimary)

                        Text(daySummarySubtitle)
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.textSecondary)
                    }

                    Spacer()

                    HStack(spacing: 6) {
                        Text("Günlük Çizelge")
                            .font(.footnote.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(CarTheme.textPrimary, in: Capsule())
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, 8)
        }
    }

    private var daySummarySubtitle: String {
        let tripCount = selectedDayTrips.count
        let chargeCount = selectedDayCharges.count
        if tripCount == 0 && chargeCount == 0 {
            return "Kayıt yok"
        }
        var parts: [String] = []
        if tripCount > 0 { parts.append("\(tripCount) sürüş") }
        if chargeCount > 0 { parts.append("\(chargeCount) şarj") }
        let km = selectedDayTrips.reduce(0.0) { $0 + $1.distanceKm }
        if km > 0 { parts.append(HistoryFormatters.kmText(km)) }
        return parts.joined(separator: " · ")
    }

    // MARK: Calendar Helpers

    private func shiftMonth(by delta: Int) {
        if let shifted = calendar.date(byAdding: .month, value: delta, to: displayedMonth) {
            displayedMonth = calendar.startOfMonth(for: shifted)
            CarHaptics.selection()
        }
    }

    private func buildCalendarCells() -> [CalendarDayCell] {
        let monthStart = calendar.startOfMonth(for: displayedMonth)
        let weekday = calendar.component(.weekday, from: monthStart) // 1=Sun..7=Sat
        let leadingOffset = (weekday + 5) % 7 // Mon=0..Sun=6
        guard let gridStart = calendar.date(byAdding: .day, value: -leadingOffset, to: monthStart) else {
            return []
        }

        let currentMonth = calendar.component(.month, from: monthStart)
        let currentYear = calendar.component(.year, from: monthStart)
        let tKeys = Set(tripsByDay.keys)
        let cKeys = Set(chargesByDay.keys)

        return (0..<42).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: gridStart) else {
                return nil
            }
            let normalized = calendar.startOfDay(for: date)
            let key = HistoryFormatters.dayKey(for: normalized, calendar: calendar)
            let isInMonth = calendar.component(.month, from: normalized) == currentMonth
                && calendar.component(.year, from: normalized) == currentYear
            return CalendarDayCell(
                id: key,
                date: normalized,
                dayNumber: calendar.component(.day, from: normalized),
                isCurrentMonth: isInMonth,
                hasTrip: tKeys.contains(key),
                hasCharge: cKeys.contains(key)
            )
        }
    }

    private func accessibilityLabel(for cell: CalendarDayCell, isSelected: Bool) -> String {
        var parts = [HistoryFormatters.ddMMyyyy.string(from: cell.date)]
        if cell.hasTrip { parts.append("sürüş var") }
        if cell.hasCharge { parts.append("şarj var") }
        if isSelected { parts.append("seçili, günlük çizelgeyi açmak için dokun") }
        return parts.joined(separator: ", ")
    }

    private func autoSelectLatestActiveDayIfNeeded() {
        guard !hasAutoSelectedInitialDay else { return }
        let todayKey = HistoryFormatters.dayKey(for: Date(), calendar: calendar)
        if tripsByDay[todayKey] != nil || chargesByDay[todayKey] != nil {
            hasAutoSelectedInitialDay = true
            return
        }
        let latestTs = max(
            allTrips.map(\.startTs).max() ?? 0,
            allCharges.map(\.startTs).max() ?? 0
        )
        guard latestTs > 0 else { return }
        let latestDate = calendar.startOfDay(for: Date(timeIntervalSince1970: latestTs / 1000.0))
        selectedDay = latestDate
        displayedMonth = calendar.startOfMonth(for: latestDate)
        hasAutoSelectedInitialDay = true
    }

    // MARK: Route Loading

    private func loadSelectedDayRoutes() async {
        let trips = selectedDayTrips
        guard !trips.isEmpty else {
            dayRouteSegments = []
            isLoadingRoutes = false
            fitCameraToSelectedDay()
            return
        }

        if !store.isServerMode {
            let localSamples = store.currentSamples
            let segments: [DayRouteSegment] = trips.compactMap { trip in
                let coords = localSamples
                    .filter { $0.vin == trip.vin && $0.ts >= trip.startTs && $0.ts <= trip.endTs }
                    .sorted { $0.ts < $1.ts }
                    .compactMap { HistoryFormatters.validCoordinate(lat: $0.lat, lon: $0.lon) }
                if coords.count >= 2 {
                    return DayRouteSegment(id: trip.id, coordinates: coords)
                }
                let fallback = [trip.startCoordinate, trip.endCoordinate].compactMap { $0 }
                guard !fallback.isEmpty else { return nil }
                return DayRouteSegment(id: trip.id, coordinates: fallback)
            }
            dayRouteSegments = segments
            isLoadingRoutes = false
            fitCameraToSelectedDay()
            return
        }

        // Server mode: show immediate cached/endpoint segments, then enrich missing trips from /api/v1/trips/{id}
        var initial: [DayRouteSegment] = []
        var missing: [HistoryTripItem] = []
        for trip in trips {
            if let cached = cachedServerCoords[trip.id], !cached.isEmpty {
                initial.append(DayRouteSegment(id: trip.id, coordinates: cached))
            } else {
                let endpoints = [trip.startCoordinate, trip.endCoordinate].compactMap { $0 }
                if !endpoints.isEmpty {
                    initial.append(DayRouteSegment(id: trip.id, coordinates: endpoints))
                }
                if missing.count < 8 {
                    missing.append(trip)
                }
            }
        }
        dayRouteSegments = initial
        fitCameraToSelectedDay()

        guard !missing.isEmpty else {
            isLoadingRoutes = false
            return
        }

        isLoadingRoutes = true
        defer { isLoadingRoutes = false }

        var updated = cachedServerCoords
        for trip in missing {
            if Task.isCancelled { return }
            do {
                let detail = try await store.fetchTripDetail(id: trip.id, maxPoints: 180)
                let coords = detail.points
                    .sorted { $0.ts < $1.ts }
                    .compactMap { HistoryFormatters.validCoordinate(lat: $0.lat, lon: $0.lon) }
                if !coords.isEmpty {
                    updated[trip.id] = coords
                }
            } catch {
                // Keep endpoint fallback silently so a single trip detail failure doesn't block the map.
                continue
            }
        }

        if Task.isCancelled { return }
        cachedServerCoords = updated
        dayRouteSegments = trips.compactMap { trip in
            if let coords = updated[trip.id], !coords.isEmpty {
                return DayRouteSegment(id: trip.id, coordinates: coords)
            }
            let endpoints = [trip.startCoordinate, trip.endCoordinate].compactMap { $0 }
            guard !endpoints.isEmpty else { return nil }
            return DayRouteSegment(id: trip.id, coordinates: endpoints)
        }
        fitCameraToSelectedDay()
    }

    private func fitCameraToSelectedDay() {
        var coords = dayRouteSegments.flatMap(\.coordinates)
        coords.append(contentsOf: selectedDayCharges.compactMap(\.coordinate))
        if let region = HistoryFormatters.mapRegion(fitting: coords) {
            cameraPosition = .region(region)
        } else if let loc = store.currentLocation,
                  let coord = HistoryFormatters.validCoordinate(lat: loc.lat, lon: loc.lon) {
            cameraPosition = .region(
                MKCoordinateRegion(
                    center: coord,
                    span: MKCoordinateSpan(latitudeDelta: 0.025, longitudeDelta: 0.025)
                )
            )
        }
    }
}

private extension Calendar {
    func startOfMonth(for date: Date) -> Date {
        let comps = dateComponents([.year, .month], from: date)
        return self.date(from: comps) ?? startOfDay(for: date)
    }
}

// MARK: - ABRP Screen 2: Daily Timeline

private enum TimelineEventKind: Identifiable {
    case placeAnchor(id: String, icon: String, name: String, timeText: String, socText: String?, topConnector: TimelineConnector, bottomConnector: TimelineConnector)
    case tripCard(HistoryTripItem)
    case chargeCard(HistoryChargeItem, placeTitle: String)

    var id: String {
        switch self {
        case .placeAnchor(let id, _, _, _, _, _, _): return "anchor-\(id)"
        case .tripCard(let t): return "trip-\(t.id)"
        case .chargeCard(let c, _): return "charge-\(c.id)"
        }
    }
}

private enum TimelineConnector {
    case none
    case solid
    case dashed
}

private struct DayTimelineView: View {
    @Environment(MgtAppStore.self) private var store

    let day: Date
    let trips: [HistoryTripItem]
    let charges: [HistoryChargeItem]
    let preloadedRoutes: [String: [CLLocationCoordinate2D]]

    @State private var placeLabels: [String: String] = [:]

    private var totalTripMin: Double {
        trips.reduce(0) { $0 + $1.durationMinutes }
    }

    private var totalDistanceKm: Double {
        trips.reduce(0) { $0 + $1.distanceKm }
    }

    private var totalChargeMin: Double {
        charges.reduce(0) { $0 + $1.durationMinutes }
    }

    private var totalChargedKwh: Double {
        charges.reduce(0) { $0 + ($1.energyKwh ?? 0) }
    }

    private var averageSpeedKmh: Double? {
        if totalTripMin > 0 && totalDistanceKm > 0 {
            return totalDistanceKm / (totalTripMin / 60.0)
        }
        let speeds = trips.compactMap(\.avgSpeedKmh)
        return speeds.isEmpty ? nil : speeds.reduce(0, +) / Double(speeds.count)
    }

    private var averageWhPerKm: Double? {
        let totalNet = trips.compactMap(\.netKwh).reduce(0, +)
        if totalNet > 0 && totalDistanceKm > 0.1 {
            return (totalNet / totalDistanceKm) * 1000.0
        }
        let values = trips.compactMap(\.whPerKm)
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private var totalDailyTripCostTry: Double? {
        let tripCosts = trips.compactMap(\.costTry)
        return tripCosts.isEmpty ? nil : tripCosts.reduce(0, +)
    }

    private var totalDailyChargeCostTry: Double? {
        let chargeCosts = charges.compactMap(\.costTry)
        return chargeCosts.isEmpty ? nil : chargeCosts.reduce(0, +)
    }

    private var chargeSummarySubtitle: String {
        if charges.isEmpty { return "—" }
        let base = "\(CarFormatters.durationMinutes(totalChargeMin)) · \(CarFormatters.decimal(totalChargedKwh, digits: 1)) kWh"
        if let cost = totalDailyChargeCostTry, cost > 0 {
            return "\(base) · \(HistoryFormatters.tryText(cost))"
        }
        return base
    }

    private var previewCoordinates: [CLLocationCoordinate2D] {
        var coords: [CLLocationCoordinate2D] = []
        for trip in trips {
            if let pre = preloadedRoutes[trip.id], !pre.isEmpty {
                coords.append(contentsOf: pre)
            } else {
                if let a = trip.startCoordinate { coords.append(a) }
                if let b = trip.endCoordinate { coords.append(b) }
            }
        }
        return coords
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                // Subtle non-interactive peeking map header (ABRP Screen 2 feel)
                if let region = HistoryFormatters.mapRegion(fitting: previewCoordinates) {
                    Map(initialPosition: .region(region), interactionModes: []) {
                        ForEach(trips) { trip in
                            let pts = preloadedRoutes[trip.id] ?? [trip.startCoordinate, trip.endCoordinate].compactMap { $0 }
                            if pts.count >= 2 {
                                MapPolyline(coordinates: pts)
                                    .stroke(HistoryPalette.tripBlue.opacity(0.9), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            }
                        }
                    }
                    .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                    .frame(height: 84)
                    .allowsHitTesting(false)
                }

                // Expanded #161618 sheet surface
                VStack(alignment: .leading, spacing: 20) {
                    Capsule()
                        .fill(CarTheme.hairlineStrong)
                        .frame(width: 36, height: 4)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 10)

                    // 2x2 unboxed summary grid
                    summaryGrid
                        .padding(.horizontal, 20)

                    CarHairline()
                        .padding(.horizontal, 20)

                    // Chronological vertical timeline
                    let rows = buildTimelineEvents()
                    if rows.isEmpty {
                        emptyState
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { row in
                                timelineRowView(row)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    CarTheme.surface,
                    in: UnevenRoundedRectangle(
                        topLeadingRadius: 28,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: 28,
                        style: .continuous
                    )
                )
                .padding(.top, previewCoordinates.isEmpty ? 0 : -18)
            }
        }
        .scrollIndicators(.hidden)
        .background(CarTheme.surface)
        .navigationTitle(HistoryFormatters.ddMMyyyy.string(from: day))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(CarTheme.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task(id: HistoryFormatters.dayKey(for: day)) {
            await resolveAllPlaces()
        }
    }

    private var summaryGrid: some View {
        let columns = [
            GridItem(.flexible(), alignment: .leading),
            GridItem(.flexible(), alignment: .leading),
        ]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
            summaryMetric(
                icon: "car.fill",
                iconColor: HistoryPalette.tripBlue,
                value: "\(trips.count) sürüş",
                subtitle: trips.isEmpty
                    ? "—"
                    : "\(CarFormatters.durationMinutes(totalTripMin)) (\(HistoryFormatters.kmText(totalDistanceKm)))"
            )
            summaryMetric(
                icon: "bolt.fill",
                iconColor: CarTheme.charging,
                value: "\(charges.count) şarj",
                subtitle: chargeSummarySubtitle
            )
            summaryMetric(
                icon: "speedometer",
                iconColor: CarTheme.textPrimary,
                value: averageSpeedKmh.map { "\(Int($0.rounded())) km/s" } ?? "—",
                subtitle: averageWhPerKm.map { "\(Int($0.rounded())) Wh/km" } ?? "Ortalama hız"
            )
            summaryMetric(
                icon: "turkishlirasign.circle",
                iconColor: CarTheme.textPrimary,
                value: HistoryFormatters.tryText(totalDailyTripCostTry),
                subtitle: "Günlük sürüş maliyeti"
            )
        }
    }

    private func summaryMetric(icon: String, iconColor: Color, value: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(subtitle)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textSecondary)
                    .lineLimit(2)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(CarTheme.textSecondary)
            Text("Bu günde sürüş veya şarj kaydı yok.")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(CarTheme.textPrimary)
            if store.settings.minTripDistanceKm > 0 {
                Text("Minimum sürüş mesafesi filtresi: \(CarFormatters.decimal(store.settings.minTripDistanceKm, digits: 1)) km")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textTertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, 24)
    }

    // MARK: Timeline Rows

    @ViewBuilder
    private func timelineRowView(_ row: TimelineEventKind) -> some View {
        switch row {
        case .placeAnchor(_, let icon, let name, let timeText, let socText, let topConn, let botConn):
            HStack(alignment: .center, spacing: 12) {
                timelineGutter(top: topConn, bottom: botConn) {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CarTheme.textPrimary)
                        .frame(width: 26, height: 26)
                        .background(CarTheme.surfacePressed, in: Circle())
                        .overlay(Circle().strokeBorder(CarTheme.hairlineStrong, lineWidth: 0.75))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CarTheme.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Text(timeText)
                        if let socText {
                            Text("· \(socText)")
                        }
                    }
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 54)

        case .tripCard(let trip):
            HStack(alignment: .center, spacing: 12) {
                timelineGutter(top: .solid, bottom: .solid) {
                    EmptyView()
                }

                NavigationLink {
                    TripDetailView(trip: trip)
                } label: {
                    tripCardContent(trip)
                }
                .buttonStyle(.plain)
                .padding(.vertical, 6)
            }

        case .chargeCard(let charge, let placeTitle):
            HStack(alignment: .center, spacing: 12) {
                timelineGutter(top: .dashed, bottom: .dashed) {
                    EmptyView()
                }

                NavigationLink {
                    ChargeDetailView(charge: charge)
                } label: {
                    chargeCardContent(charge, placeTitle: placeTitle)
                }
                .buttonStyle(.plain)
                .padding(.vertical, 6)
            }
        }
    }

    private func timelineGutter<Node: View>(
        top: TimelineConnector,
        bottom: TimelineConnector,
        @ViewBuilder node: () -> Node
    ) -> some View {
        ZStack {
            VStack(spacing: 0) {
                connectorLine(top)
                    .frame(maxHeight: .infinity)
                connectorLine(bottom)
                    .frame(maxHeight: .infinity)
            }
            node()
        }
        .frame(width: 34)
    }

    @ViewBuilder
    private func connectorLine(_ kind: TimelineConnector) -> some View {
        switch kind {
        case .none:
            Color.clear.frame(width: 2)
        case .solid:
            Rectangle()
                .fill(HistoryPalette.tripBlue.opacity(0.65))
                .frame(width: 2)
        case .dashed:
            TimelineDashedLine()
                .stroke(
                    CarTheme.textTertiary.opacity(0.7),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [3, 5])
                )
                .frame(width: 2)
        }
    }

    private func tripCardContent(_ trip: HistoryTripItem) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(HistoryPalette.tripBlue)
                    .frame(width: 40, height: 40)
                Image(systemName: "car.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.white)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(trip.titleText)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textPrimary)
                    .lineLimit(1)

                Text(tripSubtitle(trip))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CarTheme.textTertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(minHeight: 62)
        .background(CarTheme.surfacePressed, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(CarTheme.hairline, lineWidth: 0.75)
        )
    }

    private func chargeCardContent(_ charge: HistoryChargeItem, placeTitle: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(CarTheme.charging)
                    .frame(width: 40, height: 40)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.black)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(placeTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CarTheme.textPrimary)
                        .lineLimit(1)
                    Text(charge.isDc ? "DC" : "AC")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(CarTheme.charging)
                }

                Text(chargeSubtitle(charge))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.textSecondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CarTheme.textTertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(minHeight: 62)
        .background(CarTheme.surfacePressed, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(CarTheme.charging.opacity(0.22), lineWidth: 0.75)
        )
    }

    private func tripSubtitle(_ trip: HistoryTripItem) -> String {
        var parts: [String] = []
        if let avg = trip.avgSpeedKmh, avg > 0 {
            parts.append("\(Int(avg.rounded())) km/s")
        }
        if let wh = trip.whPerKm, wh >= 0 {
            parts.append("\(Int(wh.rounded())) Wh/km")
        }
        if let cost = trip.costTry, cost > 0 {
            parts.append(HistoryFormatters.tryText(cost))
        }
        if parts.isEmpty {
            return CarFormatters.timeString(ms: trip.startTs)
        }
        return parts.joined(separator: " · ")
    }

    private func chargeSubtitle(_ charge: HistoryChargeItem) -> String {
        var parts = [CarFormatters.timeString(ms: charge.startTs)]
        if let s = charge.startSoc, let e = charge.endSoc {
            parts.append("%\(Int(s.rounded())) → %\(Int(e.rounded())) (\(CarFormatters.durationMinutes(charge.durationMinutes)))")
        } else {
            parts.append(CarFormatters.durationMinutes(charge.durationMinutes))
        }
        if let kw = charge.peakKw ?? charge.avgKw, kw > 0 {
            parts.append("\(CarFormatters.decimal(kw, digits: 1)) kW")
        }
        if let cost = charge.costTry, cost > 0 {
            parts.append(HistoryFormatters.tryText(cost))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Chronological Event Merging & Place Resolution

    private enum RawEvent {
        case trip(HistoryTripItem)
        case charge(HistoryChargeItem)

        var startTs: Double {
            switch self {
            case .trip(let t): return t.startTs
            case .charge(let c): return c.startTs
            }
        }
    }

    private func buildTimelineEvents() -> [TimelineEventKind] {
        var events: [RawEvent] = trips.map { .trip($0) } + charges.map { .charge($0) }
        events.sort { $0.startTs < $1.startTs }
        guard !events.isEmpty else { return [] }

        var rows: [TimelineEventKind] = []
        var lastAnchorCoord: CLLocationCoordinate2D?
        var lastEventWasTrip = false

        for (index, event) in events.enumerated() {
            let isFirst = index == 0
            switch event {
            case .trip(let trip):
                let startLabel = displayName(lat: trip.startLat, lon: trip.startLon, fallback: "Başlangıç")
                let startIcon = iconName(lat: trip.startLat, lon: trip.startLon)
                let startSocText = trip.startSoc.map { "%\(Int($0.rounded()))" }
                rows.append(
                    .placeAnchor(
                        id: "t-start-\(trip.id)",
                        icon: startIcon,
                        name: startLabel,
                        timeText: CarFormatters.timeString(ms: trip.startTs),
                        socText: startSocText,
                        topConnector: isFirst ? .none : (lastEventWasTrip ? .dashed : .dashed),
                        bottomConnector: .solid
                    )
                )
                rows.append(.tripCard(trip))

                let endLabel = displayName(lat: trip.endLat, lon: trip.endLon, fallback: "Varış")
                let endIcon = iconName(lat: trip.endLat, lon: trip.endLon)
                let endSocText = trip.endSoc.map { "%\(Int($0.rounded()))" }
                let hasNext = index < events.count - 1
                rows.append(
                    .placeAnchor(
                        id: "t-end-\(trip.id)",
                        icon: endIcon,
                        name: endLabel,
                        timeText: CarFormatters.timeString(ms: trip.endTs),
                        socText: endSocText,
                        topConnector: .solid,
                        bottomConnector: hasNext ? .dashed : .none
                    )
                )
                lastAnchorCoord = trip.endCoordinate
                lastEventWasTrip = true

            case .charge(let charge):
                let label = displayName(
                    lat: charge.lat,
                    lon: charge.lon,
                    fallback: charge.isDc ? "DC Şarj İstasyonu" : "AC Şarj Noktası"
                )
                let shouldEmitAnchor: Bool = {
                    guard let coord = charge.coordinate else { return isFirst }
                    guard let prev = lastAnchorCoord else { return true }
                    return CLLocation(latitude: prev.latitude, longitude: prev.longitude)
                        .distance(from: CLLocation(latitude: coord.latitude, longitude: coord.longitude)) > 180
                }()
                if shouldEmitAnchor {
                    rows.append(
                        .placeAnchor(
                            id: "c-anchor-\(charge.id)",
                            icon: iconName(lat: charge.lat, lon: charge.lon),
                            name: label,
                            timeText: CarFormatters.timeString(ms: charge.startTs),
                            socText: charge.startSoc.map { "%\(Int($0.rounded()))" },
                            topConnector: isFirst ? .none : .dashed,
                            bottomConnector: .dashed
                        )
                    )
                }
                rows.append(.chargeCard(charge, placeTitle: label))
                lastAnchorCoord = charge.coordinate
                lastEventWasTrip = false
            }
        }
        return rows
    }

    private func iconName(lat: Double?, lon: Double?) -> String {
        guard let lat, let lon, let saved = store.matchingSavedPlace(lat: lat, lon: lon) else {
            return "mappin.circle.fill"
        }
        return saved.icon.isEmpty ? "mappin.circle.fill" : saved.icon
    }

    private func displayName(lat: Double?, lon: Double?, fallback: String) -> String {
        guard let lat, let lon, MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) else {
            return fallback
        }
        if let saved = store.matchingSavedPlace(lat: lat, lon: lon) {
            return saved.name
        }
        let key = MgtGeocodeCache.cacheKey(lat: lat, lon: lon)
        if let resolved = placeLabels[key], !resolved.isEmpty {
            return resolved
        }
        if let cached = store.resolvePlaceName(lat: lat, lon: lon), !cached.isEmpty {
            return cached
        }
        return fallback
    }

    private func resolveAllPlaces() async {
        var coords: [(Double, Double)] = []
        for trip in trips {
            if let lat = trip.startLat, let lon = trip.startLon { coords.append((lat, lon)) }
            if let lat = trip.endLat, let lon = trip.endLon { coords.append((lat, lon)) }
        }
        for charge in charges {
            if let lat = charge.lat, let lon = charge.lon { coords.append((lat, lon)) }
        }

        var seen: Set<String> = []
        var updated = placeLabels
        for (lat, lon) in coords {
            guard MgtSaicClient.isValidCoordinate(lat: lat, lon: lon) else { continue }
            let key = MgtGeocodeCache.cacheKey(lat: lat, lon: lon)
            if seen.contains(key) { continue }
            seen.insert(key)
            if Task.isCancelled { return }
            let name = await store.resolvePlaceNameAsync(lat: lat, lon: lon)
            updated[key] = name
            placeLabels = updated
        }
    }
}

private struct TimelineDashedLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return path
    }
}
