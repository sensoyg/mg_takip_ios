import SwiftUI
import WidgetKit

@main
struct MgtWidgetBundle: WidgetBundle {
    var body: some Widget {
        MgtVehicleWidget()
        MgtChargingLiveActivity()
        if #available(iOS 18.0, *) {
            MgtLockControlWidget()
            MgtClimateControlWidget()
            MgtChargeControlWidget()
        }
    }
}
