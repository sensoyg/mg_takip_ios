import CoreLocation
import MapKit
import Observation
import SwiftUI
import UIKit

enum MgtMapApps {
    static func availableApps() -> (apple: Bool, google: Bool, yandex: Bool) {
        let app = UIApplication.shared
        let hasGoogle = URL(string: "comgooglemaps://").map { app.canOpenURL($0) } ?? false
        let hasYandexNavi = URL(string: "yandexnavi://").map { app.canOpenURL($0) } ?? false
        let hasYandexMaps = URL(string: "yandexmaps://").map { app.canOpenURL($0) } ?? false
        return (true, hasGoogle, hasYandexNavi || hasYandexMaps)
    }

    static func openDirections(lat: Double, lon: Double, label: String, app: String) {
        let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        switch app.lowercased() {
        case "google":
            if let schemeUrl = URL(string: "comgooglemaps://?daddr=\(lat),\(lon)&directionsmode=driving"),
               UIApplication.shared.canOpenURL(schemeUrl) {
                UIApplication.shared.open(schemeUrl, options: [:], completionHandler: nil)
                return
            }
            if let webUrl = URL(string: "https://www.google.com/maps/dir/?api=1&destination=\(lat),\(lon)") {
                UIApplication.shared.open(webUrl, options: [:], completionHandler: nil)
            }
        case "yandex":
            if let naviUrl = URL(string: "yandexnavi://build_route_on_map?lat_to=\(lat)&lon_to=\(lon)"),
               UIApplication.shared.canOpenURL(naviUrl) {
                UIApplication.shared.open(naviUrl, options: [:], completionHandler: nil)
                return
            }
            if let mapsUrl = URL(string: "yandexmaps://build_route_on_map?lat_to=\(lat)&lon_to=\(lon)"),
               UIApplication.shared.canOpenURL(mapsUrl) {
                UIApplication.shared.open(mapsUrl, options: [:], completionHandler: nil)
                return
            }
            if let webUrl = URL(string: "https://yandex.com.tr/harita/?rtext=~\(lat)%2C\(lon)&rtt=auto") {
                UIApplication.shared.open(webUrl, options: [:], completionHandler: nil)
            }
        default:
            let item = MKMapItem(placemark: MKPlacemark(coordinate: coord))
            item.name = label
            item.openInMaps(launchOptions: [
                MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking
            ])
        }
    }

    static func share(
        from presenter: UIViewController,
        lat: Double,
        lon: Double,
        title: String,
        address: String?
    ) {
        let escapedTitle = title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "MG"
        let appleUrl = "https://maps.apple.com/?ll=\(lat),\(lon)&q=\(escapedTitle)"
        let googleUrl = "https://www.google.com/maps/search/?api=1&query=\(lat),\(lon)"
        var lines: [String] = [title]
        if let address, !address.isEmpty {
            lines.append(address)
        }
        lines.append(String(format: "Konum: %.5f, %.5f", lat, lon))
        lines.append("Apple Harita: \(appleUrl)")
        lines.append("Google Maps: \(googleUrl)")

        let activity = UIActivityViewController(activityItems: [lines.joined(separator: "\n")], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 0,
                height: 0
            )
            popover.permittedArrowDirections = []
        }
        presenter.present(activity, animated: true)
    }

    static func reverseGeocode(lat: Double, lon: Double) async -> (full: String, short: String, district: String, city: String)? {
        let location = CLLocation(latitude: lat, longitude: lon)
        let geocoder = CLGeocoder()
        do {
            let placemarks = try await geocoder.reverseGeocodeLocation(
                location,
                preferredLocale: Locale(identifier: "tr_TR")
            )
            guard let place = placemarks.first else { return nil }
            let streetParts = [place.thoroughfare, place.subThoroughfare].compactMap { $0 }.filter { !$0.isEmpty }
            let street = streetParts.joined(separator: " ")
            let neighborhood = place.subLocality ?? ""
            let district = place.subAdministrativeArea ?? place.locality ?? ""
            let city = place.administrativeArea ?? ""

            var fullParts: [String] = []
            if !street.isEmpty { fullParts.append(street) }
            if !neighborhood.isEmpty && !fullParts.contains(neighborhood) { fullParts.append(neighborhood) }
            if !district.isEmpty && !fullParts.contains(district) { fullParts.append(district) }
            if !city.isEmpty && !fullParts.contains(city) { fullParts.append(city) }

            let full = fullParts.isEmpty ? (place.name ?? "") : fullParts.joined(separator: ", ")
            var shortParts: [String] = []
            if !neighborhood.isEmpty {
                shortParts.append(neighborhood)
            } else if !street.isEmpty {
                shortParts.append(street)
            }
            if !district.isEmpty && !shortParts.contains(district) {
                shortParts.append(district)
            } else if !city.isEmpty && shortParts.isEmpty {
                shortParts.append(city)
            }
            let short = shortParts.isEmpty ? full : shortParts.joined(separator: ", ")
            guard !full.isEmpty else { return nil }
            return (full, short, district, city)
        } catch {
            return nil
        }
    }

    static func formatDistance(_ meters: CLLocationDistance) -> String {
        CarFormatters.distanceMeters(meters)
    }

    static func topViewController(from root: UIViewController?) -> UIViewController? {
        var current = root
        while let presented = current?.presentedViewController {
            current = presented
        }
        return current
    }
}

@Observable
@MainActor
final class MgtSheetLocationTracker: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var carLocation: CLLocation?

    var userLocation: CLLocation?
    var phoneHeading: Double?
    var authStatus: CLAuthorizationStatus = .notDetermined
    var distanceMeters: CLLocationDistance?
    var distanceText: String?

    var relativeBearingToCar: Double? {
        guard let userLocation,
              let carLocation,
              let phoneHeading,
              phoneHeading.isFinite,
              phoneHeading >= 0 else {
            return nil
        }
        let dist = userLocation.distance(from: carLocation)
        guard dist.isFinite, dist >= 5.0 else {
            return nil
        }
        let bearing = Self.bearingDegrees(from: userLocation.coordinate, to: carLocation.coordinate)
        return ((bearing - phoneHeading).truncatingRemainder(dividingBy: 360.0) + 360.0).truncatingRemainder(dividingBy: 360.0)
    }

    init(carCoordinate: CLLocationCoordinate2D? = nil) {
        if let carCoordinate {
            self.carLocation = CLLocation(latitude: carCoordinate.latitude, longitude: carCoordinate.longitude)
        }
        self.authStatus = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
        manager.headingFilter = 3
    }

    func updateTarget(_ coordinate: CLLocationCoordinate2D) {
        carLocation = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        recalculateDistance()
    }

    func startIfAuthorized() {
        let status = manager.authorizationStatus
        authStatus = status
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            manager.startUpdatingLocation()
            if CLLocationManager.headingAvailable() {
                manager.startUpdatingHeading()
            }
        }
    }

    func requestAndLocate() {
        let status = manager.authorizationStatus
        authStatus = status
        switch status {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.startUpdatingLocation()
            manager.requestLocation()
            if CLLocationManager.headingAvailable() {
                manager.startUpdatingHeading()
            }
        default:
            break
        }
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.stopUpdatingHeading()
    }

    private func recalculateDistance() {
        guard let userLocation, let carLocation else {
            distanceMeters = nil
            distanceText = nil
            return
        }
        let d = userLocation.distance(from: carLocation)
        distanceMeters = d
        distanceText = CarFormatters.distanceMeters(d)
    }

    private static func bearingDegrees(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D) -> Double {
        let lat1 = start.latitude * .pi / 180.0
        let lat2 = end.latitude * .pi / 180.0
        let dLon = (end.longitude - start.longitude) * .pi / 180.0
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let deg = atan2(y, x) * 180.0 / .pi
        return (deg + 360.0).truncatingRemainder(dividingBy: 360.0)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authStatus = status
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                self.manager.startUpdatingLocation()
                self.manager.requestLocation()
                if CLLocationManager.headingAvailable() {
                    self.manager.startUpdatingHeading()
                }
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        Task { @MainActor in
            self.userLocation = latest
            self.recalculateDistance()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        guard newHeading.headingAccuracy >= 0 else { return }
        let value = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        guard value.isFinite, value >= 0 else { return }
        Task { @MainActor in
            self.phoneHeading = value
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

@Observable
@MainActor
final class MgtMapLiveFeed {
    var coordinate: CLLocationCoordinate2D
    var heading: Double?
    var speedKmh: Double?
    var ts: Double
    var updatedLabel: String
    var speedLabel: String
    var isMg4Control1Hz: Bool

    init(
        coordinate: CLLocationCoordinate2D,
        heading: Double? = nil,
        speedKmh: Double? = nil,
        ts: Double = 0,
        updatedLabel: String = "",
        speedLabel: String = "Park halinde",
        isMg4Control1Hz: Bool = false
    ) {
        self.coordinate = coordinate
        self.heading = heading
        self.speedKmh = speedKmh
        self.ts = ts
        self.updatedLabel = updatedLabel
        self.speedLabel = speedLabel
        self.isMg4Control1Hz = isMg4Control1Hz
    }
}

struct MgtGeocodeThrottle {
    var lastLocation: CLLocation?
    var lastAt: Date = .distantPast

    func shouldGeocode(
        lat: Double,
        lon: Double,
        now: Date = Date(),
        minDistanceMeters: CLLocationDistance = 100,
        minIntervalSeconds: TimeInterval = 15
    ) -> Bool {
        guard let lastLocation else { return true }
        let dist = CLLocation(latitude: lat, longitude: lon).distance(from: lastLocation)
        return dist >= minDistanceMeters && now.timeIntervalSince(lastAt) >= minIntervalSeconds
    }

    mutating func record(lat: Double, lon: Double, now: Date = Date()) {
        lastLocation = CLLocation(latitude: lat, longitude: lon)
        lastAt = now
    }
}

func mgtAccumulatedHeading(current: Double, target: Double) -> Double {
    let normCurrent = ((current.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
    let normTarget = ((target.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
    var delta = normTarget - normCurrent
    if delta > 180.0 { delta -= 360.0 }
    if delta < -180.0 { delta += 360.0 }
    return current + delta
}

struct MgtMapCircleSurface: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .glassEffect(.regular.interactive(), in: .circle)
        } else {
            content
                .background(CarTheme.surface.opacity(0.94), in: Circle())
                .overlay(Circle().strokeBorder(CarTheme.hairlineStrong, lineWidth: 0.75))
        }
    }
}

struct MgtMapCapsuleSurface: ViewModifier {
    var interactive: Bool = false

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .glassEffect(interactive ? .regular.interactive() : .regular, in: .capsule)
        } else {
            content
                .background(CarTheme.surface.opacity(0.94), in: Capsule())
                .overlay(Capsule().strokeBorder(CarTheme.hairlineStrong, lineWidth: 0.75))
        }
    }
}

struct MgtLive1HzBadge: View {
    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(CarTheme.textPrimary)
                .frame(width: 5, height: 5)
            Text("MG4Control 1 Hz")
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(CarTheme.textPrimary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .modifier(MgtMapCapsuleSurface())
        .accessibilityLabel("MG4Control saniyede bir canlı akış aktif")
    }
}

struct MgtMapSheetView: View {
    let coordinate: CLLocationCoordinate2D
    let title: String
    let subtitle: String
    let initialAddress: String?
    let updatedLabel: String
    let speedLabel: String
    let canHorn: Bool
    let heading: Double?
    let liveFeed: MgtMapLiveFeed?
    let onHorn: (() -> Void)?
    let onClose: () -> Void

    @State private var tracker: MgtSheetLocationTracker
    @State private var cameraPosition: MapCameraPosition
    @State private var isSatellite = false
    @State private var addressText: String?
    @State private var showDirectionsDialog = false
    @State private var showHornConfirm = false
    @State private var toastMessage: String?
    @State private var autoFollow = true
    @State private var cameraDistance: Double = 650
    @State private var displayedCompassBearing: Double?
    @State private var geocodeThrottle = MgtGeocodeThrottle()

    private var effectiveCoordinate: CLLocationCoordinate2D {
        liveFeed?.coordinate ?? coordinate
    }
    private var effectiveSpeedLabel: String {
        liveFeed?.speedLabel ?? speedLabel
    }
    private var effectiveUpdatedLabel: String {
        liveFeed?.updatedLabel ?? updatedLabel
    }
    private var isLive1Hz: Bool {
        liveFeed?.isMg4Control1Hz == true
    }
    private var liveCoordinateKey: String {
        guard let liveFeed else {
            return "static|\(coordinate.latitude)|\(coordinate.longitude)"
        }
        return "\(liveFeed.ts)|\(liveFeed.coordinate.latitude)|\(liveFeed.coordinate.longitude)"
    }

    init(
        coordinate: CLLocationCoordinate2D,
        title: String,
        subtitle: String,
        initialAddress: String?,
        updatedLabel: String,
        speedLabel: String,
        canHorn: Bool,
        heading: Double? = nil,
        liveFeed: MgtMapLiveFeed? = nil,
        onHorn: (() -> Void)?,
        onClose: @escaping () -> Void
    ) {
        self.coordinate = coordinate
        self.title = title
        self.subtitle = subtitle
        self.initialAddress = initialAddress
        self.updatedLabel = updatedLabel
        self.speedLabel = speedLabel
        self.canHorn = canHorn
        self.heading = heading
        self.liveFeed = liveFeed
        self.onHorn = onHorn
        self.onClose = onClose
        let initialCoord = liveFeed?.coordinate ?? coordinate
        _tracker = State(initialValue: MgtSheetLocationTracker(carCoordinate: initialCoord))
        _cameraPosition = State(
            initialValue: .camera(
                MapCamera(
                    centerCoordinate: initialCoord,
                    distance: 650,
                    heading: 0,
                    pitch: 0
                )
            )
        )
        _addressText = State(initialValue: initialAddress)
    }

    var body: some View {
        let activeCoord = effectiveCoordinate
        ZStack {
            Map(position: $cameraPosition) {
                Annotation(title, coordinate: activeCoord) {
                    VStack(spacing: 4) {
                        ZStack {
                            Circle()
                                .fill(CarTheme.textPrimary)
                                .frame(width: 34, height: 34)
                            Image(systemName: "car.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.black)
                        }
                        Text(title)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(CarTheme.textPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(CarTheme.background.opacity(0.86), in: Capsule())
                            .overlay(Capsule().strokeBorder(CarTheme.hairlineStrong, lineWidth: 0.5))
                    }
                }
                UserAnnotation()
            }
            .mapStyle(isSatellite ? .hybrid(elevation: .realistic) : .standard(elevation: .realistic))
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                if context.camera.distance.isFinite && context.camera.distance > 0 {
                    cameraDistance = context.camera.distance
                }
                if cameraPosition.positionedByUser {
                    autoFollow = false
                }
            }
            .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                Spacer()
                HStack {
                    Spacer()
                    floatingButtons
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)

                if let toastMessage {
                    Text(toastMessage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(CarTheme.textPrimary, in: Capsule())
                        .padding(.bottom, 10)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                bottomCard
            }
        }
        .preferredColorScheme(.dark)
        .task {
            let startCoord = effectiveCoordinate
            tracker.startIfAuthorized()
            if (addressText ?? "").isEmpty {
                geocodeThrottle.record(lat: startCoord.latitude, lon: startCoord.longitude)
                if let resolved = await MgtMapApps.reverseGeocode(lat: startCoord.latitude, lon: startCoord.longitude) {
                    addressText = resolved.full
                }
            } else {
                geocodeThrottle.record(lat: startCoord.latitude, lon: startCoord.longitude)
            }
        }
        .onChange(of: liveCoordinateKey) { _, _ in
            let nextCoord = effectiveCoordinate
            tracker.updateTarget(nextCoord)
            if cameraPosition.positionedByUser {
                autoFollow = false
            } else if autoFollow {
                withAnimation(.linear(duration: 0.85)) {
                    cameraPosition = .camera(
                        MapCamera(
                            centerCoordinate: nextCoord,
                            distance: max(120, cameraDistance),
                            heading: 0,
                            pitch: 0
                        )
                    )
                }
            }
            if geocodeThrottle.shouldGeocode(lat: nextCoord.latitude, lon: nextCoord.longitude) {
                geocodeThrottle.record(lat: nextCoord.latitude, lon: nextCoord.longitude)
                Task {
                    if let resolved = await MgtMapApps.reverseGeocode(lat: nextCoord.latitude, lon: nextCoord.longitude) {
                        addressText = resolved.full
                    }
                }
            }
        }
        .onChange(of: tracker.relativeBearingToCar) { _, newBearing in
            guard let newBearing else {
                displayedCompassBearing = nil
                return
            }
            withAnimation(.linear(duration: 0.18)) {
                if let current = displayedCompassBearing {
                    displayedCompassBearing = mgtAccumulatedHeading(current: current, target: newBearing)
                } else {
                    displayedCompassBearing = newBearing
                }
            }
        }
        .onDisappear {
            tracker.stop()
        }
        .confirmationDialog("Yol Tarifi Uygulaması Seç", isPresented: $showDirectionsDialog, titleVisibility: .visible) {
            Button("Apple Harita") {
                let c = effectiveCoordinate
                MgtMapApps.openDirections(lat: c.latitude, lon: c.longitude, label: title, app: "apple")
            }
            Button("Google Maps") {
                let c = effectiveCoordinate
                MgtMapApps.openDirections(lat: c.latitude, lon: c.longitude, label: title, app: "google")
            }
            Button("Yandex Navigasyon") {
                let c = effectiveCoordinate
                MgtMapApps.openDirections(lat: c.latitude, lon: c.longitude, label: title, app: "yandex")
            }
            Button("Vazgeç", role: .cancel) {}
        }
        .alert("Korna ve Far", isPresented: $showHornConfirm) {
            Button("İptal", role: .cancel) {}
            Button("Çalıştır") {
                onHorn?()
                withAnimation(CarTheme.spring) {
                    toastMessage = "Korna ve far komutu gönderildi."
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
                    withAnimation(CarTheme.spring) { toastMessage = nil }
                }
            }
        } message: {
            Text("Korna çalıp farlar yanacak. Emin misin?")
        }
    }

    private var topBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(CarTheme.textPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .modifier(MgtMapCircleSurface())
                .accessibilityLabel("Haritayı kapat")

                VStack(spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CarTheme.textPrimary)
                        .lineLimit(1)
                    Text([effectiveSpeedLabel, effectiveUpdatedLabel].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textSecondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .modifier(MgtMapCapsuleSurface())

                Button {
                    isSatellite.toggle()
                } label: {
                    Image(systemName: isSatellite ? "map.fill" : "globe.americas.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(CarTheme.textPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .modifier(MgtMapCircleSurface())
                .accessibilityLabel(isSatellite ? "Standart görünüm" : "Uydu görünümü")
            }

            if isLive1Hz {
                MgtLive1HzBadge()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var floatingButtons: some View {
        MapControlsStack(spacing: 10) {
            Button {
                CarHaptics.selection()
                autoFollow = true
                let target = effectiveCoordinate
                withAnimation(CarTheme.spring) {
                    cameraPosition = .camera(
                        MapCamera(
                            centerCoordinate: target,
                            distance: max(150, cameraDistance),
                            heading: 0,
                            pitch: 0
                        )
                    )
                }
            } label: {
                Image(systemName: "car.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(autoFollow ? .black : CarTheme.textPrimary)
                    .frame(width: 44, height: 44)
                    .background(autoFollow ? CarTheme.textPrimary : Color.clear, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .modifier(MgtMapCircleSurface())
            .accessibilityLabel(autoFollow ? "Araç takip ediliyor" : "Araca odaklan ve takip et")

            Button {
                if let user = tracker.userLocation {
                    autoFollow = false
                    fitBoth(car: effectiveCoordinate, user: user.coordinate)
                } else {
                    tracker.requestAndLocate()
                }
            } label: {
                Image(systemName: "location.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(CarTheme.textPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .modifier(MgtMapCircleSurface())
            .accessibilityLabel("Benim konumum ve araç")
        }
    }

    private var bottomCard: some View {
        let activeCoord = effectiveCoordinate
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(addressText?.isEmpty == false ? addressText! : "Adres çözümleniyor…")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CarTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(String(format: "%.5f, %.5f", activeCoord.latitude, activeCoord.longitude))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textSecondary)
                }
                Spacer(minLength: 8)
                if let dist = tracker.distanceText {
                    HStack(spacing: 5) {
                        if let bearing = displayedCompassBearing {
                            Image(systemName: "location.north.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(CarTheme.textPrimary)
                                .rotationEffect(.degrees(bearing))
                                .animation(.linear(duration: 0.18), value: bearing)
                        }
                        Text(dist)
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.textPrimary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(CarTheme.surfacePressed, in: Capsule())
                    .overlay(Capsule().strokeBorder(CarTheme.hairlineStrong, lineWidth: 0.75))
                }
            }

            HStack(spacing: 10) {
                Button {
                    showDirectionsDialog = true
                } label: {
                    Label("Yol Tarifi", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(CarTheme.textPrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Button {
                    let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
                    let root = windowScene?.windows.first(where: \.isKeyWindow)?.rootViewController
                    if let presenter = MgtMapApps.topViewController(from: root) {
                        MgtMapApps.share(
                            from: presenter,
                            lat: activeCoord.latitude,
                            lon: activeCoord.longitude,
                            title: title,
                            address: addressText
                        )
                    }
                } label: {
                    Label("Paylaş", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(CarTheme.textPrimary)
                        .padding(.horizontal, 14)
                        .frame(height: 46)
                        .background(CarTheme.surfacePressed, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if canHorn {
                    Button {
                        showHornConfirm = true
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(CarTheme.textPrimary)
                            .frame(width: 46, height: 46)
                            .background(CarTheme.surfacePressed, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .accessibilityLabel("Korna ve far")
                }
            }
        }
        .padding(16)
        .background(CarTheme.surface.opacity(0.96), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(CarTheme.hairline, lineWidth: 0.75)
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private func fitBoth(car: CLLocationCoordinate2D, user: CLLocationCoordinate2D) {
        let minLat = min(car.latitude, user.latitude)
        let maxLat = max(car.latitude, user.latitude)
        let minLon = min(car.longitude, user.longitude)
        let maxLon = max(car.longitude, user.longitude)
        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2,
            longitude: (minLon + maxLon) / 2
        )
        let latDelta = max(0.005, (maxLat - minLat) * 1.45)
        let lonDelta = max(0.005, (maxLon - minLon) * 1.45)
        withAnimation(CarTheme.spring) {
            cameraPosition = .region(
                MKCoordinateRegion(
                    center: center,
                    span: MKCoordinateSpan(latitudeDelta: latDelta, longitudeDelta: lonDelta)
                )
            )
        }
    }
}
