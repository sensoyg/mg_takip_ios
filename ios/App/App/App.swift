import SwiftUI
import Capacitor

@main
struct MgtTakipApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = MgtAppStore()

    var body: some Scene {
        WindowGroup {
            MgtRootView()
                .environment(store)
                .task {
                    await store.boot()
                }
                .onOpenURL { url in
                    if url.scheme?.lowercased() == "mgtakip" {
                        if store.activeSheet == .legacyWeb {
                            MgtBridgeRouter.shared.handle(url: url)
                        } else {
                            store.handleDeepLink(url)
                        }
                    } else {
                        SceneDelegateProxy.shared.handle(openURL: url)
                    }
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    SceneDelegateProxy.shared.handle(userActivity: activity)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .background {
                        store.onAppEnteredBackground()
                        if store.isSignedIn && !store.settings.dataPaused {
                            AppDelegate.scheduleNextRefresh(isCharging: store.currentSample?.isCharging == true)
                        }
                    } else if newPhase == .active {
                        Task { await store.onAppBecameActive() }
                    }
                }
        }
    }
}
