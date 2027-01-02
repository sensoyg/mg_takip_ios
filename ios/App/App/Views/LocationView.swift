import CoreLocation
import MapKit
import SwiftUI
import UIKit

struct LocationView: View {
    @Environment(MgtAppStore.self) private var store

    @State private var mapStyleSatellite = true
    @State private var showFullMap = false
    @State private var showHornConfirm = false
    @State private var addressText: String?
    @State private var tracker = MgtSheetLocationTracker()
    @State private var autoFetchedVin: String?
    @State private var previewCamera: MapCameraPosition = .automatic
    @State private var mapLiveFeed: MgtMapLiveFeed?
    @State private var geocodeThrottle = MgtGeocodeThrottle()
    @State private var displayedCompassBearing: Double?
    @State private var lastGeocodedVin: String?

    private var location: MgtVehicleLocation? { store.currentLocation }
    private var coordinate: CLLocationCoordinate2D? {
        location.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
    }
    private var isMoving: Bool { (location?.speedKmh ?? 0) > 1.0 }
    private var isLive1Hz: Bool { store.isMg4ControlLive && store.liveWsConnected }
    private var liveUpdateKey: String {
        guard let location else { return "" }
        return "\(store.currentVehicle?.vin ?? "")|\(location.ts)|\(location.lat)|\(location.lon)"
    }
    private var speedLabel: String {
        guard let loc = location else { return "Park halinde" }
        return (loc.speedKmh ?? 0) > 1.0 ? "\(Int((loc.speedKmh ?? 0).rounded())) km/s" : "Park halinde"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let location, let coordinate {
                    // Clean Apple Maps preview card
                    ZStack {
                        Map(position: $previewCamera, interactionModes: []) {
                            Annotation(store.currentVehicle?.displayTitle ?? "MG", coordinate: coordinate) {
                                ZStack {
                                    Circle()
                                        .fill(CarTheme.textPrimary)
                                        .frame(width: 28, height: 28)
                                    Image(systemName: "car.fill")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(.black)
                                }
                            }
                        }
                        .mapStyle(mapStyleSatellite ? .hybrid(elevation: .realistic) : .standard(elevation: .realistic))
                        .frame(height: 240)
                        .clipShape(.rect(cornerRadius: 18))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(CarTheme.hairline, lineWidth: 0.75)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            syncMapLiveFeed()
                            showFullMap = true
                        }

                        VStack {
                            HStack {
                                HStack(spacing: 2) {
                                    stylePill("Harita", active: !mapStyleSatellite) {
                                        mapStyleSatellite = false
                                    }
                                    stylePill("Uydu", active: mapStyleSatellite) {
                                        mapStyleSatellite = true
                                    }
                                }
                                .padding(3)
                                .background(CarTheme.background.opacity(0.84), in: Capsule())
                                .overlay(Capsule().strokeBorder(CarTheme.hairlineStrong, lineWidth: 0.75))
                                Spacer()
                                if isLive1Hz {
                                    MgtLive1HzBadge()
                                }
                            }
                            Spacer()
                            HStack {
                                Label("Tam ekran", systemImage: "arrow.up.left.and.arrow.down.right")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(CarTheme.textPrimary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(CarTheme.background.opacity(0.84), in: Capsule())
                                    .overlay(Capsule().strokeBorder(CarTheme.hairlineStrong, lineWidth: 0.75))
                                Spacer()
                            }
                        }
                        .padding(12)
                    }

                    // Address & status card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(isMoving ? CarTheme.cooling : CarTheme.textPrimary)
                                    .frame(width: 7, height: 7)
                                Text(speedLabel)
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(CarTheme.textPrimary)
                            }
                            Spacer()
                            Text("Güncelleme \(CarFormatters.timeString(ms: location.ts))")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(CarTheme.textSecondary)
                        }

                        Text(addressText?.isEmpty == false ? addressText! : "Adres çözümleniyor…")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(CarTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack {
                            Text(String(format: "%.5f, %.5f", location.lat, location.lon))
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(CarTheme.textTertiary)
                            Spacer()
                            Button {
                                tracker.updateTarget(coordinate)
                                tracker.requestAndLocate()
                            } label: {
                                HStack(spacing: 5) {
                                    if let bearing = displayedCompassBearing {
                                        Image(systemName: "location.north.fill")
                                            .font(.caption2.weight(.bold))
                                            .rotationEffect(.degrees(bearing))
                                            .animation(.linear(duration: 0.18), value: bearing)
                                    } else {
                                        Image(systemName: "location")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    Text(tracker.distanceText ?? "Mesafeyi ölç")
                                }
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(CarTheme.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .carSurface(cornerRadius: 12, strokeColor: CarTheme.hairlineStrong)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                    .carSurface(cornerRadius: 16)

                    // Primary CTA
                    Button {
                        syncMapLiveFeed()
                        showFullMap = true
                    } label: {
                        Label("Tam Ekran Haritada İncele", systemImage: "map")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(CarTheme.textPrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    // Navigation grid
                    VStack(alignment: .leading, spacing: 8) {
                        Text("YOL TARİFİ")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(CarTheme.textTertiary)
                            .padding(.leading, 4)

                        HStack(spacing: 8) {
                            dirButton("Apple Harita", icon: "location.north.fill") {
                                MgtMapApps.openDirections(lat: location.lat, lon: location.lon, label: store.currentVehicle?.displayTitle ?? "MG", app: "apple")
                            }
                            dirButton("Google Maps", icon: "mappin.and.ellipse") {
                                MgtMapApps.openDirections(lat: location.lat, lon: location.lon, label: store.currentVehicle?.displayTitle ?? "MG", app: "google")
                            }
                            dirButton("Yandex", icon: "arrow.triangle.turn.up.right.diamond") {
                                MgtMapApps.openDirections(lat: location.lat, lon: location.lon, label: store.currentVehicle?.displayTitle ?? "MG", app: "yandex")
                            }
                        }
                    }

                    // Utility actions
                    HStack(spacing: 8) {
                        utilButton("Korna + Far", icon: "speaker.wave.2", disabled: !store.settings.allowWrite || !store.settings.allowSensitive) {
                            showHornConfirm = true
                        }
                        utilButton("Paylaş", icon: "square.and.arrow.up") {
                            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
                            let root = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
                            if let presenter = MgtMapApps.topViewController(from: root) {
                                MgtMapApps.share(
                                    from: presenter,
                                    lat: location.lat,
                                    lon: location.lon,
                                    title: store.currentVehicle?.displayTitle ?? "MG",
                                    address: addressText
                                )
                            }
                        }
                        utilButton("Kopyala", icon: "doc.on.doc") {
                            let text = String(format: "%.6f, %.6f", location.lat, location.lon)
                            UIPasteboard.general.string = text
                            CarHaptics.light()
                            store.showToast("Koordinat kopyalandı.")
                        }
                    }
                } else {
                    emptyState
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        .background(CarTheme.background)
        .navigationTitle("Konum")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await store.refreshLocation() }
                } label: {
                    if store.isLocationRefreshing {
                        ProgressView().controlSize(.small).tint(CarTheme.textPrimary)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(CarTheme.textPrimary)
                    }
                }
                .disabled(store.isLocationRefreshing)
                .accessibilityLabel("Konumu yenile")
            }
        }
        .onAppear {
            if let coordinate {
                previewCamera = .camera(MapCamera(centerCoordinate: coordinate, distance: 650, heading: 0, pitch: 0))
            }
            syncMapLiveFeed()
        }
        .onChange(of: liveUpdateKey) { _, _ in
            guard let coordinate else { return }
            withAnimation(.linear(duration: 0.85)) {
                previewCamera = .camera(MapCamera(centerCoordinate: coordinate, distance: 650, heading: 0, pitch: 0))
            }
            syncMapLiveFeed()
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
        .onChange(of: store.isMg4ControlLive) { _, _ in
            syncMapLiveFeed()
        }
        .onChange(of: store.liveWsConnected) { _, _ in
            syncMapLiveFeed()
        }
        .task(id: store.currentVehicle?.vin) {
            guard let vin = store.currentVehicle?.vin, autoFetchedVin != vin,
                  !store.settings.dataPaused,
                  Date().timeIntervalSince1970 * 1000 - (location?.ts ?? 0) > 300_000 else { return }
            autoFetchedVin = vin
            await store.refreshLocation()
        }
        .task(id: liveUpdateKey) {
            guard let location else { return }
            let currentVin = store.currentVehicle?.vin
            tracker.updateTarget(CLLocationCoordinate2D(latitude: location.lat, longitude: location.lon))
            tracker.startIfAuthorized()
            let vinChanged = currentVin != lastGeocodedVin
            if vinChanged || addressText == nil || geocodeThrottle.shouldGeocode(lat: location.lat, lon: location.lon) {
                let key = liveUpdateKey
                addressText = nil
                if let resolved = await MgtMapApps.reverseGeocode(lat: location.lat, lon: location.lon) {
                    guard !Task.isCancelled, key == liveUpdateKey else { return }
                    lastGeocodedVin = currentVin
                    geocodeThrottle.record(lat: location.lat, lon: location.lon)
                    addressText = resolved.full
                }
            }
        }
        .onDisappear {
            tracker.stop()
        }
        .fullScreenCover(isPresented: $showFullMap) {
            if let location, let coordinate {
                MgtMapSheetView(
                    coordinate: coordinate,
                    title: store.currentVehicle?.displayTitle ?? "MG",
                    subtitle: addressText ?? speedLabel,
                    initialAddress: addressText,
                    updatedLabel: CarFormatters.timeString(ms: location.ts),
                    speedLabel: speedLabel,
                    canHorn: store.settings.allowWrite && store.settings.allowSensitive,
                    heading: store.currentHeading,
                    liveFeed: mapLiveFeed,
                    onHorn: {
                        Task { await store.sendCommand("find_car", slot: "find_car") }
                    },
                    onClose: {
                        showFullMap = false
                    }
                )
            }
        }
        .confirmationDialog("Korna çalıp farlar yanacak. Emin misin?", isPresented: $showHornConfirm, titleVisibility: .visible) {
            Button("Çalıştır") {
                Task { await store.sendCommand("find_car", slot: "find_car") }
            }
            Button("Vazgeç", role: .cancel) {}
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "location.slash")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(CarTheme.textSecondary)

            Text(store.isLocationRefreshing ? "Konum sorgulanıyor…" : "Henüz konum bilgisi yok")
                .font(.headline)
                .foregroundStyle(CarTheme.textPrimary)

            Text(store.profile.mode == "server" && !store.settings.saveLocations
                 ? "Sunucu modunda konum görebilmek için Ayarlar'dan konum kaydını açabilirsiniz."
                 : "Aracınızdan güncel GPS koordinatını şimdi sorgulayabilirsiniz.")
                .font(.subheadline)
                .foregroundStyle(CarTheme.textSecondary)
                .multilineTextAlignment(.center)

            Button {
                Task {
                    if store.profile.mode == "server" && !store.settings.saveLocations {
                        store.updateSettings { $0.saveLocations = true }
                    }
                    await store.refreshLocation()
                }
            } label: {
                Text(store.isLocationRefreshing ? "Sorgulanıyor…" : "Konumu Şimdi Sorgula")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(CarTheme.textPrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(store.isLocationRefreshing)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .carSurface(cornerRadius: 18)
        .padding(.top, 20)
    }

    private func stylePill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(active ? .black : CarTheme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? CarTheme.textPrimary : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func dirButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(CarTheme.textPrimary)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(CarTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 60)
            .carSurface(cornerRadius: 14)
        }
        .buttonStyle(.plain)
    }

    private func utilButton(_ title: String, icon: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                Text(title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(CarTheme.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .carSurface(cornerRadius: 12)
            .opacity(disabled ? 0.35 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func syncMapLiveFeed() {
        guard let location, let coordinate else { return }
        let updated = CarFormatters.timeString(ms: location.ts)
        let live1Hz = isLive1Hz
        if let feed = mapLiveFeed {
            feed.coordinate = coordinate
            feed.heading = store.currentHeading
            feed.speedKmh = location.speedKmh
            feed.ts = location.ts
            feed.updatedLabel = updated
            feed.speedLabel = speedLabel
            feed.isMg4Control1Hz = live1Hz
        } else {
            mapLiveFeed = MgtMapLiveFeed(
                coordinate: coordinate,
                heading: store.currentHeading,
                speedKmh: location.speedKmh,
                ts: location.ts,
                updatedLabel: updated,
                speedLabel: speedLabel,
                isMg4Control1Hz: live1Hz
            )
        }
    }
}
