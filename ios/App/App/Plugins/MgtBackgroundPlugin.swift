import ActivityKit
import Foundation
import UIKit
import UserNotifications
import Capacitor

@objc(MgtBackgroundPlugin)
public class MgtBackgroundPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "MgtBackgroundPlugin"
    public let jsName = "MgtBackground"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "start", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "stop", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "status", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "requestNotifications", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "openAppSettings", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "openNotificationSettings", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "triggerRefreshNow", returnType: CAPPluginReturnPromise),
    ]

    private var scheduled = false

    @objc func start(_ call: CAPPluginCall) {
        let intervalMs = call.getDouble("intervalMs") ?? 900_000
        let seconds = max(15 * 60, intervalMs / 1000.0)
        AppDelegate.scheduleNextRefresh(intervalSeconds: seconds)
        scheduled = true
        call.resolve()
    }

    @objc func stop(_ call: CAPPluginCall) {
        AppDelegate.cancelRefresh()
        scheduled = false
        call.resolve()
    }

    @objc func status(_ call: CAPPluginCall) {
        buildStatusObject { obj in
            call.resolve(obj)
        }
    }

    @objc func requestNotifications(_ call: CAPPluginCall) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in
            self.buildStatusObject { obj in
                call.resolve(obj)
            }
        }
    }

    @objc func openAppSettings(_ call: CAPPluginCall) {
        openSettings(call)
    }

    @objc func openNotificationSettings(_ call: CAPPluginCall) {
        openSettings(call)
    }

    @objc func triggerRefreshNow(_ call: CAPPluginCall) {
        Task {
            let result = await MgtBackgroundCommandRunner.refreshTelemetry()
            call.resolve(["ok": result.ok, "summary": result.summary])
        }
    }

    private func openSettings(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            guard let url = URL(string: UIApplication.openSettingsURLString) else {
                call.reject("iOS ayarları açılamadı.")
                return
            }
            UIApplication.shared.open(url, options: [:]) { _ in
                call.resolve()
            }
        }
    }

    private func buildStatusObject(completion: @escaping ([String: Any]) -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let granted = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            DispatchQueue.main.async {
                let bgRaw: String
                switch UIApplication.shared.backgroundRefreshStatus {
                case .available: bgRaw = "available"
                case .restricted: bgRaw = "restricted"
                default: bgRaw = "denied"
                }
                var out: [String: Any] = [
                    "notificationsGranted": granted,
                    "notificationsPermission": granted ? "granted" : "denied",
                    "backgroundRefreshStatus": bgRaw,
                    "liveActivitiesEnabled": ActivityAuthorizationInfo().areActivitiesEnabled,
                    "serviceRunning": self.scheduled,
                ]
                if let last = MgtSharedStore.shared.lastBackgroundRefreshAt() {
                    out["lastBackgroundRefreshAt"] = last
                } else {
                    out["lastBackgroundRefreshAt"] = NSNull()
                }
                completion(out)
            }
        }
    }
}
