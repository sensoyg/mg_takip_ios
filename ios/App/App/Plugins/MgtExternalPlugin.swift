import Foundation
import UIKit
import Capacitor

@objc(MgtExternalPlugin)
public class MgtExternalPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "MgtExternalPlugin"
    public let jsName = "MgtExternal"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "openUrl", returnType: CAPPluginReturnPromise),
    ]

    @objc func openUrl(_ call: CAPPluginCall) {
        let raw = call.getString("url") ?? ""
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            call.reject("Geçersiz adres.")
            return
        }
        DispatchQueue.main.async {
            UIApplication.shared.open(url, options: [:]) { success in
                if success {
                    call.resolve()
                } else {
                    call.reject("Tarayıcı açılamadı.")
                }
            }
        }
    }
}
