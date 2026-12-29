import Capacitor
import CoreLocation
import Foundation
import MapKit
import SwiftUI
import UIKit

@objc(MgtLocationPlugin)
public class MgtLocationPlugin: CAPPlugin, CAPBridgedPlugin, CLLocationManagerDelegate {
    public let identifier = "MgtLocationPlugin"
    public let jsName = "MgtLocation"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "renderMapSnapshot", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "reverseGeocode", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "getUserDistance", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "openNativeMap", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "openDirections", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "shareLocation", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "availableMapApps", returnType: CAPPluginReturnPromise),
    ]

    private var locationManager: CLLocationManager?
    private var pendingDistanceCall: CAPPluginCall?
    private var pendingDistanceTarget: CLLocation?
    private var distanceTimeoutItem: DispatchWorkItem?
    private weak var presentedMapController: UIViewController?

    @objc func renderMapSnapshot(_ call: CAPPluginCall) {
        guard let lat = call.getDouble("lat"), let lon = call.getDouble("lon") else {
            call.reject("Geçersiz koordinat.")
            return
        }
        let width = max(120, min(1000, call.getDouble("width") ?? 360))
        let height = max(120, min(800, call.getDouble("height") ?? 240))
        let mapStyle = (call.getString("mapStyle") ?? "standard").lowercased()
        let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)

        DispatchQueue.main.async {
            let options = MKMapSnapshotter.Options()
            options.region = MKCoordinateRegion(
                center: coord,
                latitudinalMeters: 650,
                longitudinalMeters: 650
            )
            options.size = CGSize(width: width, height: height)
            options.scale = 2.0
            options.traitCollection = UITraitCollection(userInterfaceStyle: .dark)
            if mapStyle == "satellite" || mapStyle == "hybrid" {
                options.preferredConfiguration = MKHybridMapConfiguration(elevationStyle: .realistic)
            } else {
                let standard = MKStandardMapConfiguration(elevationStyle: .realistic)
                standard.pointOfInterestFilter = .includingAll
                options.preferredConfiguration = standard
            }

            let snapshotter = MKMapSnapshotter(options: options)
            snapshotter.start { snapshot, error in
                if let error {
                    call.reject("Harita önizlemesi alınamadı: \(error.localizedDescription)")
                    return
                }
                guard let snapshot else {
                    call.reject("Harita önizlemesi oluşturulamadı.")
                    return
                }

                let renderer = UIGraphicsImageRenderer(size: options.size)
                let image = renderer.image { ctx in
                    snapshot.image.draw(at: .zero)
                    let point = snapshot.point(for: coord)
                    let accent = UIColor(red: 53 / 255.0, green: 211 / 255.0, blue: 153 / 255.0, alpha: 1.0)

                    // Outer soft emerald glow
                    let haloRect = CGRect(x: point.x - 24, y: point.y - 24, width: 48, height: 48)
                    ctx.cgContext.setFillColor(accent.withAlphaComponent(0.28).cgColor)
                    ctx.cgContext.fillEllipse(in: haloRect)

                    // Core circular pin
                    let pinRect = CGRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32)
                    ctx.cgContext.setFillColor(accent.cgColor)
                    ctx.cgContext.fillEllipse(in: pinRect)
                    ctx.cgContext.setStrokeColor(UIColor(red: 7 / 255.0, green: 16 / 255.0, blue: 13 / 255.0, alpha: 1.0).cgColor)
                    ctx.cgContext.setLineWidth(2.0)
                    ctx.cgContext.strokeEllipse(in: pinRect)

                    // Car SF Symbol inside marker
                    let symConfig = UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)
                    if let carIcon = UIImage(systemName: "car.fill", withConfiguration: symConfig)?
                        .withTintColor(UIColor(red: 7 / 255.0, green: 16 / 255.0, blue: 13 / 255.0, alpha: 1.0), renderingMode: .alwaysOriginal) {
                        let iconSize = carIcon.size
                        carIcon.draw(
                            in: CGRect(
                                x: point.x - iconSize.width / 2,
                                y: point.y - iconSize.height / 2,
                                width: iconSize.width,
                                height: iconSize.height
                            )
                        )
                    }
                }

                guard let png = image.pngData() else {
                    call.reject("Harita görüntüsü kodlanamadı.")
                    return
                }
                call.resolve(["dataUrl": "data:image/png;base64,\(png.base64EncodedString())"])
            }
        }
    }

    @objc func reverseGeocode(_ call: CAPPluginCall) {
        guard let lat = call.getDouble("lat"), let lon = call.getDouble("lon") else {
            call.reject("Geçersiz koordinat.")
            return
        }
        Task {
            if let result = await MgtMapApps.reverseGeocode(lat: lat, lon: lon) {
                call.resolve([
                    "address": result.full,
                    "shortAddress": result.short,
                    "district": result.district,
                    "city": result.city,
                ])
            } else {
                call.resolve([
                    "address": "",
                    "shortAddress": "",
                    "district": "",
                    "city": "",
                ])
            }
        }
    }

    @objc func getUserDistance(_ call: CAPPluginCall) {
        guard let lat = call.getDouble("lat"), let lon = call.getDouble("lon") else {
            call.reject("Geçersiz koordinat.")
            return
        }
        let requestPermission = call.getBool("requestPermission") ?? false

        DispatchQueue.main.async {
            self.finishPendingDistance(distanceMeters: nil, permission: "cancelled")

            let manager = CLLocationManager()
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            self.locationManager = manager
            self.pendingDistanceCall = call
            self.pendingDistanceTarget = CLLocation(latitude: lat, longitude: lon)

            let status = manager.authorizationStatus
            if status == .denied || status == .restricted {
                self.finishPendingDistance(distanceMeters: nil, permission: Self.permissionString(status))
                return
            }
            if status == .notDetermined {
                if requestPermission {
                    self.scheduleDistanceTimeout(seconds: 15)
                    manager.requestWhenInUseAuthorization()
                } else {
                    self.finishPendingDistance(distanceMeters: nil, permission: "notDetermined")
                }
                return
            }

            self.scheduleDistanceTimeout(seconds: 8)
            manager.requestLocation()
        }
    }

    @objc func openNativeMap(_ call: CAPPluginCall) {
        guard let lat = call.getDouble("lat"), let lon = call.getDouble("lon") else {
            call.reject("Geçersiz koordinat.")
            return
        }
        let vin = call.getString("vin") ?? ""
        let title = call.getString("title") ?? "MG"
        let subtitle = call.getString("subtitle") ?? ""
        let address = call.getString("address")
        let updatedLabel = call.getString("updatedLabel") ?? ""
        let speedLabel = call.getString("speedLabel") ?? "Park halinde"
        let canHorn = call.getBool("canHorn") ?? false

        DispatchQueue.main.async {
            guard let presenter = self.bridge?.viewController else {
                call.reject("Harita ekranı açılamadı.")
                return
            }
            if let existing = self.presentedMapController {
                existing.dismiss(animated: false)
                self.presentedMapController = nil
            }

            let view = MgtMapSheetView(
                coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                title: title,
                subtitle: subtitle,
                initialAddress: address,
                updatedLabel: updatedLabel,
                speedLabel: speedLabel,
                canHorn: canHorn,
                onHorn: { [weak self] in
                    self?.notifyListeners("mapAction", data: [
                        "action": "find_car",
                        "vin": vin,
                    ])
                },
                onClose: { [weak self] in
                    self?.presentedMapController?.dismiss(animated: true)
                    self?.presentedMapController = nil
                }
            )
            let host = UIHostingController(rootView: view)
            host.modalPresentationStyle = .fullScreen
            self.presentedMapController = host
            presenter.present(host, animated: true) {
                call.resolve()
            }
        }
    }

    @objc func openDirections(_ call: CAPPluginCall) {
        guard let lat = call.getDouble("lat"), let lon = call.getDouble("lon") else {
            call.reject("Geçersiz koordinat.")
            return
        }
        let label = call.getString("label") ?? "MG"
        let app = call.getString("app") ?? "apple"
        DispatchQueue.main.async {
            MgtMapApps.openDirections(lat: lat, lon: lon, label: label, app: app)
            call.resolve()
        }
    }

    @objc func shareLocation(_ call: CAPPluginCall) {
        guard let lat = call.getDouble("lat"), let lon = call.getDouble("lon") else {
            call.reject("Geçersiz koordinat.")
            return
        }
        let title = call.getString("title") ?? "MG"
        let address = call.getString("address")
        DispatchQueue.main.async {
            guard let presenter = MgtMapApps.topViewController(from: self.bridge?.viewController) else {
                call.reject("Paylaşım ekranı açılamadı.")
                return
            }
            MgtMapApps.share(from: presenter, lat: lat, lon: lon, title: title, address: address)
            call.resolve()
        }
    }

    @objc func availableMapApps(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            let apps = MgtMapApps.availableApps()
            call.resolve([
                "apple": apps.apple,
                "google": apps.google,
                "yandex": apps.yandex,
            ])
        }
    }

    // MARK: - CLLocationManagerDelegate

    public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard pendingDistanceCall != nil else { return }
        let status = manager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            scheduleDistanceTimeout(seconds: 8)
            manager.requestLocation()
        } else if status == .denied || status == .restricted {
            finishPendingDistance(distanceMeters: nil, permission: Self.permissionString(status))
        }
    }

    public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last, let target = pendingDistanceTarget else { return }
        let meters = latest.distance(from: target)
        finishPendingDistance(distanceMeters: meters, permission: Self.permissionString(manager.authorizationStatus))
    }

    public func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finishPendingDistance(distanceMeters: nil, permission: Self.permissionString(manager.authorizationStatus))
    }

    // MARK: - Helpers

    private func scheduleDistanceTimeout(seconds: TimeInterval) {
        distanceTimeoutItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let status = self.locationManager?.authorizationStatus ?? .notDetermined
            self.finishPendingDistance(distanceMeters: nil, permission: Self.permissionString(status))
        }
        distanceTimeoutItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func finishPendingDistance(distanceMeters: Double?, permission: String) {
        distanceTimeoutItem?.cancel()
        distanceTimeoutItem = nil
        locationManager?.stopUpdatingLocation()
        locationManager?.delegate = nil
        locationManager = nil
        pendingDistanceTarget = nil
        guard let call = pendingDistanceCall else { return }
        pendingDistanceCall = nil
        if let distanceMeters {
            call.resolve([
                "distanceMeters": distanceMeters,
                "permission": permission,
            ])
        } else {
            call.resolve([
                "distanceMeters": NSNull(),
                "permission": permission,
            ])
        }
    }

    private static func permissionString(_ status: CLAuthorizationStatus) -> String {
        switch status {
        case .authorizedAlways: return "always"
        case .authorizedWhenInUse: return "whenInUse"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "notDetermined"
        @unknown default: return "unknown"
        }
    }
}
