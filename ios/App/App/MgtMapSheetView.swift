import CoreLocation
import MapKit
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
        let appleUrl = "https://maps.apple.com/?ll=\(lat),\(lon)&q=\(title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "MG")"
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
        if meters < 1000 {
            return "\(Int(meters.rounded())) m"
        }
        let km = meters / 1000.0
        let formatted = String(format: "%.1f", km).replacingOccurrences(of: ".", with: ",")
        return "\(formatted) km"
    }

    static func topViewController(from root: UIViewController?) -> UIViewController? {
        var current = root
        while let presented = current?.presentedViewController {
            current = presented
        }
        return current
    }
}

@MainActor
final class MgtSheetLocationTracker: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let carLocation: CLLocation

    @Published var userLocation: CLLocation?
    @Published var authStatus: CLAuthorizationStatus
    @Published var distanceText: String?

    init(carCoordinate: CLLocationCoordinate2D) {
        self.carLocation = CLLocation(latitude: carCoordinate.latitude, longitude: carCoordinate.longitude)
        self.authStatus = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    func startIfAuthorized() {
        let status = manager.authorizationStatus
        authStatus = status
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            manager.startUpdatingLocation()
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
        default:
            break
        }
    }

    func stop() {
        manager.stopUpdatingLocation()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authStatus = status
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                self.manager.startUpdatingLocation()
                self.manager.requestLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        Task { @MainActor in
            self.userLocation = latest
            self.distanceText = MgtMapApps.formatDistance(latest.distance(from: self.carLocation))
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Keep last valid distance if a transient fix fails.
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
    let onHorn: (() -> Void)?
    let onClose: () -> Void

    @StateObject private var tracker: MgtSheetLocationTracker
    @State private var cameraPosition: MapCameraPosition
    @State private var isSatellite = false
    @State private var addressText: String?
    @State private var showDirectionsDialog = false
    @State private var showHornConfirm = false
    @State private var toastMessage: String?

    init(
        coordinate: CLLocationCoordinate2D,
        title: String,
        subtitle: String,
        initialAddress: String?,
        updatedLabel: String,
        speedLabel: String,
        canHorn: Bool,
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
        self.onHorn = onHorn
        self.onClose = onClose
        _tracker = StateObject(wrappedValue: MgtSheetLocationTracker(carCoordinate: coordinate))
        _cameraPosition = State(
            initialValue: .region(
                MKCoordinateRegion(
                    center: coordinate,
                    latitudinalMeters: 650,
                    longitudinalMeters: 650
                )
            )
        )
        _addressText = State(initialValue: initialAddress)
    }

    private let accent = Color(red: 53 / 255.0, green: 211 / 255.0, blue: 153 / 255.0)
    private let cardBg = Color(red: 12 / 255.0, green: 18 / 255.0, blue: 26 / 255.0).opacity(0.92)

    var body: some View {
        ZStack {
            Map(position: $cameraPosition) {
                Annotation(title, coordinate: coordinate) {
                    VStack(spacing: 4) {
                        ZStack {
                            Circle()
                                .fill(accent.opacity(0.28))
                                .frame(width: 52, height: 52)
                            Circle()
                                .fill(accent)
                                .frame(width: 34, height: 34)
                                .shadow(color: accent.opacity(0.65), radius: 10, x: 0, y: 0)
                            Image(systemName: "car.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(Color(red: 7 / 255.0, green: 16 / 255.0, blue: 13 / 255.0))
                        }
                        Text(title)
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.76), in: Capsule())
                    }
                }
                UserAnnotation()
            }
            .mapStyle(isSatellite ? .hybrid(elevation: .realistic) : .standard(elevation: .realistic))
            .mapControls {
                MapCompass()
                MapScaleView()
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
                        .foregroundColor(Color(red: 7 / 255.0, green: 16 / 255.0, blue: 13 / 255.0))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(accent, in: Capsule())
                        .padding(.bottom, 10)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                bottomCard
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            tracker.startIfAuthorized()
            if (addressText ?? "").isEmpty {
                Task {
                    if let resolved = await MgtMapApps.reverseGeocode(
                        lat: coordinate.latitude,
                        lon: coordinate.longitude
                    ) {
                        addressText = resolved.full
                    }
                }
            }
        }
        .onDisappear {
            tracker.stop()
        }
        .confirmationDialog("Yol Tarifi Uygulaması Seç", isPresented: $showDirectionsDialog, titleVisibility: .visible) {
            Button("Apple Harita") {
                MgtMapApps.openDirections(lat: coordinate.latitude, lon: coordinate.longitude, label: title, app: "apple")
            }
            Button("Google Maps") {
                MgtMapApps.openDirections(lat: coordinate.latitude, lon: coordinate.longitude, label: title, app: "google")
            }
            Button("Yandex Navigasyon") {
                MgtMapApps.openDirections(lat: coordinate.latitude, lon: coordinate.longitude, label: title, app: "yandex")
            }
            Button("Vazgeç", role: .cancel) {}
        }
        .alert("Korna ve Far", isPresented: $showHornConfirm) {
            Button("İptal", role: .cancel) {}
            Button("Çalıştır") {
                onHorn?()
                withAnimation {
                    toastMessage = "Korna ve far komutu gönderildi."
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
                    withAnimation { toastMessage = nil }
                }
            }
        } message: {
            Text("Korna çalıp farlar yanacak. Emin misin?")
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(cardBg, in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
            }
            .accessibilityLabel("Haritayı kapat")

            VStack(spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text([speedLabel, updatedLabel].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.75))
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(cardBg, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))

            Button {
                isSatellite.toggle()
            } label: {
                Image(systemName: isSatellite ? "map.fill" : "globe.americas.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(isSatellite ? accent : .white)
                    .frame(width: 40, height: 40)
                    .background(cardBg, in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
            }
            .accessibilityLabel(isSatellite ? "Standart görünüm" : "Uydu görünümü")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var floatingButtons: some View {
        VStack(spacing: 10) {
            Button {
                withAnimation {
                    cameraPosition = .region(
                        MKCoordinateRegion(
                            center: coordinate,
                            latitudinalMeters: 500,
                            longitudinalMeters: 500
                        )
                    )
                }
            } label: {
                Image(systemName: "car.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(accent)
                    .frame(width: 44, height: 44)
                    .background(cardBg, in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
            }
            .accessibilityLabel("Araca odaklan")

            Button {
                if let user = tracker.userLocation {
                    fitBoth(car: coordinate, user: user.coordinate)
                } else {
                    tracker.requestAndLocate()
                }
            } label: {
                Image(systemName: "location.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(cardBg, in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
            }
            .accessibilityLabel("Benim konumum ve araç")
        }
    }

    private var bottomCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(addressText?.isEmpty == false ? addressText! : "Adres çözümleniyor…")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude))
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.white.opacity(0.65))
                }
                Spacer(minLength: 8)
                if let dist = tracker.distanceText {
                    Text(dist)
                        .font(.caption.weight(.bold))
                        .foregroundColor(accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(accent.opacity(0.16), in: Capsule())
                        .overlay(Capsule().stroke(accent.opacity(0.35), lineWidth: 1))
                }
            }

            HStack(spacing: 10) {
                Button {
                    showDirectionsDialog = true
                } label: {
                    Label("Yol Tarifi", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Color(red: 7 / 255.0, green: 16 / 255.0, blue: 13 / 255.0))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Button {
                    let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
                    let root = windowScene?.windows.first(where: \.isKeyWindow)?.rootViewController
                    if let presenter = MgtMapApps.topViewController(from: root) {
                        MgtMapApps.share(
                            from: presenter,
                            lat: coordinate.latitude,
                            lon: coordinate.longitude,
                            title: title,
                            address: addressText
                        )
                    }
                } label: {
                    Label("Paylaş", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if canHorn {
                    Button {
                        showHornConfirm = true
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .accessibilityLabel("Korna ve far")
                }
            }
        }
        .padding(16)
        .background(cardBg, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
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
        withAnimation {
            cameraPosition = .region(
                MKCoordinateRegion(
                    center: center,
                    span: MKCoordinateSpan(latitudeDelta: latDelta, longitudeDelta: lonDelta)
                )
            )
        }
    }
}
