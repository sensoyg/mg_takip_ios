import AppIntents
import SwiftUI
import WidgetKit

@available(iOS 18.0, *)
struct MgtLockControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.mgtakip.app.control.lock") {
            ControlWidgetButton(action: MgtWidgetCommandIntent(command: "lock", slot: "lock")) {
                Label("MG Kilitle", systemImage: "lock.fill")
            }
        }
        .displayName("MG Kilitle")
        .description("Aracınızı Denetim Merkezi'nden kilitleyin.")
    }
}

@available(iOS 18.0, *)
struct MgtClimateControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.mgtakip.app.control.climate") {
            ControlWidgetButton(action: MgtWidgetCommandIntent(command: "climate_on", slot: "climate")) {
                Label("MG Klima", systemImage: "fan.fill")
            }
        }
        .displayName("MG Klima")
        .description("Kabin klimasını Denetim Merkezi'nden açın.")
    }
}

@available(iOS 18.0, *)
struct MgtChargeControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.mgtakip.app.control.charge") {
            ControlWidgetButton(action: MgtWidgetCommandIntent(command: "charge_start", slot: "charge")) {
                Label("MG Şarj", systemImage: "bolt.fill")
            }
        }
        .displayName("MG Şarj")
        .description("Şarj işlemini Denetim Merkezi'nden başlatın.")
    }
}
