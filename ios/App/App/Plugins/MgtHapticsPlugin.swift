import Foundation
import UIKit
import Capacitor

@objc(MgtHapticsPlugin)
public class MgtHapticsPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "MgtHapticsPlugin"
    public let jsName = "MgtHaptics"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "impact", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "notification", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "selection", returnType: CAPPluginReturnPromise),
    ]

    @objc func impact(_ call: CAPPluginCall) {
        let styleRaw = call.getString("style") ?? "light"
        DispatchQueue.main.async {
            let style: UIImpactFeedbackGenerator.FeedbackStyle
            switch styleRaw {
            case "heavy": style = .heavy
            case "medium": style = .medium
            default: style = .light
            }
            let generator = UIImpactFeedbackGenerator(style: style)
            generator.prepare()
            generator.impactOccurred()
        }
        call.resolve()
    }

    @objc func notification(_ call: CAPPluginCall) {
        let typeRaw = call.getString("type") ?? "success"
        DispatchQueue.main.async {
            let type: UINotificationFeedbackGenerator.FeedbackType
            switch typeRaw {
            case "error": type = .error
            case "warning": type = .warning
            default: type = .success
            }
            let generator = UINotificationFeedbackGenerator()
            generator.prepare()
            generator.notificationOccurred(type)
        }
        call.resolve()
    }

    @objc func selection(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            let generator = UISelectionFeedbackGenerator()
            generator.prepare()
            generator.selectionChanged()
        }
        call.resolve()
    }
}
