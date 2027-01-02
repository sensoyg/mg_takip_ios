import BackgroundTasks
import UIKit
import UserNotifications
import Capacitor

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    private static let fallbackRefreshTaskId = "com.mgtakip.app.refresh"

    static var resolvedRefreshTaskId: String {
        let bundleId = (Bundle.main.bundleIdentifier ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let permitted = (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !bundleId.isEmpty,
           let matched = permitted.first(where: { $0.hasPrefix(bundleId + ".") }) {
            return matched
        }
        if let first = permitted.first {
            return first
        }
        return fallbackRefreshTaskId
    }

    static var refreshTaskId: String { resolvedRefreshTaskId }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        let taskId = Self.resolvedRefreshTaskId
        let bundleId = (Bundle.main.bundleIdentifier ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixMatches = !bundleId.isEmpty && taskId.hasPrefix(bundleId + ".")
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: taskId, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self.handleAppRefresh(task: refreshTask)
        }
        MgtSharedStore.shared.updateDiagnostics {
            $0.appGroupIdApp = MgtSharedStore.shared.appGroupId
            $0.bgResolvedTaskId = taskId
            $0.bgBundleId = bundleId
            $0.bgBundlePrefixMatches = prefixMatches
            $0.bgRegisterOk = registered
        }
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        ApplicationDelegateProxy.shared.application(application, supportedInterfaceOrientationsFor: window)
    }

    static func scheduleNextRefresh(isCharging: Bool = false, intervalSeconds: TimeInterval? = nil) {
        let taskId = resolvedRefreshTaskId
        let request = BGAppRefreshTaskRequest(identifier: taskId)
        let desired = intervalSeconds ?? (isCharging ? 5 * 60 : 15 * 60)
        request.earliestBeginDate = Date(timeIntervalSinceNow: max(60, desired))
        do {
            try BGTaskScheduler.shared.submit(request)
            MgtSharedStore.shared.updateDiagnostics {
                $0.bgResolvedTaskId = taskId
                $0.bgSubmitError = nil
            }
        } catch {
            let shortErr = String(error.localizedDescription.prefix(120))
            MgtSharedStore.shared.updateDiagnostics {
                $0.bgResolvedTaskId = taskId
                $0.bgSubmitError = shortErr
            }
        }
    }

    static func cancelRefresh() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: resolvedRefreshTaskId)
    }

    private final class TaskCompletionGate: @unchecked Sendable {
        private let lock = NSLock()
        private var finished = false
        func finish(_ task: BGAppRefreshTask, success: Bool) {
            lock.lock()
            let shouldComplete = !finished
            finished = true
            lock.unlock()
            if shouldComplete {
                task.setTaskCompleted(success: success)
            }
        }
    }

    private func handleAppRefresh(task: BGAppRefreshTask) {
        let gate = TaskCompletionGate()
        let chargingNow = MgtSharedStore.shared.loadSnapshot().charging == true
        Self.scheduleNextRefresh(isCharging: chargingNow)
        let work = Task {
            let result = await MgtBackgroundCommandRunner.refreshTelemetry()
            let chargingAfter = MgtSharedStore.shared.loadSnapshot().charging == true
            if chargingAfter != chargingNow {
                Self.scheduleNextRefresh(isCharging: chargingAfter)
            }
            gate.finish(task, success: result.ok)
        }
        task.expirationHandler = {
            work.cancel()
            gate.finish(task, success: false)
        }
    }

    // Show local notification banners/sound even when the app is in foreground.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }
}
