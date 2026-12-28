import Foundation
import UserNotifications
import Capacitor

@objc(MgtNotificationsPlugin)
public class MgtNotificationsPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "MgtNotificationsPlugin"
    public let jsName = "MgtNotifications"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "status", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "requestPermission", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "scheduleLocal", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "cancelAll", returnType: CAPPluginReturnPromise),
    ]

    @objc func status(_ call: CAPPluginCall) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let granted = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            call.resolve([
                "granted": granted,
                "permission": granted ? "granted" : "denied",
            ])
        }
    }

    @objc func requestPermission(_ call: CAPPluginCall) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, error in
            if let error {
                call.reject(error.localizedDescription)
                return
            }
            call.resolve([
                "granted": granted,
                "permission": granted ? "granted" : "denied",
            ])
        }
    }

    @objc func scheduleLocal(_ call: CAPPluginCall) {
        let title = call.getString("title") ?? "MG Takip"
        let body = call.getString("body") ?? ""
        let id = call.getString("id") ?? "mgt-\(UUID().uuidString)"
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let category = call.getString("category"), !category.isEmpty {
            content.categoryIdentifier = category
        }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.4, repeats: false)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                call.reject(error.localizedDescription)
            } else {
                call.resolve()
            }
        }
    }

    @objc func cancelAll(_ call: CAPPluginCall) {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        call.resolve()
    }
}
