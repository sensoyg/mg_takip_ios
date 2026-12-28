import Foundation
import WidgetKit
import Capacitor

@objc(MgtWidgetPlugin)
public class MgtWidgetPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "MgtWidgetPlugin"
    public let jsName = "MgtWidget"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "update", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setVehicleImage", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "clearSending", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "syncSession", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "clearSession", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "drainNativeUpdates", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "syncLiveActivity", returnType: CAPPluginReturnPromise),
    ]

    @objc func update(_ call: CAPPluginCall) {
        let json = call.getString("snapshot") ?? "{}"
        MgtSharedStore.shared.saveRawSnapshotJSON(json)
        WidgetCenter.shared.reloadAllTimelines()
        call.resolve()
    }

    @objc func setVehicleImage(_ call: CAPPluginCall) {
        guard let vin = call.getString("vin"), !vin.trimmingCharacters(in: .whitespaces).isEmpty else {
            call.reject("vin gerekli")
            return
        }
        let dataUrl = call.getString("dataUrl") ?? ""
        do {
            try MgtSharedStore.shared.saveVehicleImage(vin: vin, dataUrl: dataUrl)
            WidgetCenter.shared.reloadAllTimelines()
            call.resolve()
        } catch {
            call.reject("Araç görseli kaydedilemedi: \(error.localizedDescription)")
        }
    }

    @objc func clearSending(_ call: CAPPluginCall) {
        MgtSharedStore.shared.clearSending()
        WidgetCenter.shared.reloadAllTimelines()
        call.resolve()
    }

    @objc func syncSession(_ call: CAPPluginCall) {
        guard let payload = call.getString("payload") else {
            call.reject("payload gerekli")
            return
        }
        do {
            try MgtSharedStore.shared.saveSessionJSON(payload)
            call.resolve()
        } catch {
            call.reject("Oturum senkronize edilemedi: \(error.localizedDescription)")
        }
    }

    @objc func clearSession(_ call: CAPPluginCall) {
        MgtSharedStore.shared.clearSession()
        call.resolve()
    }

    @objc func drainNativeUpdates(_ call: CAPPluginCall) {
        let updates = MgtSharedStore.shared.drainUpdates()
        guard let data = try? JSONEncoder().encode(updates),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            call.resolve(["updates": []])
            return
        }
        call.resolve(["updates": arr])
    }

    @objc func syncLiveActivity(_ call: CAPPluginCall) {
        let json = call.getString("snapshot") ?? "{}"
        guard let data = json.data(using: .utf8),
              let snap = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else {
            call.resolve()
            return
        }
        MgtLiveActivityManager.sync(with: snap)
        call.resolve()
    }
}
