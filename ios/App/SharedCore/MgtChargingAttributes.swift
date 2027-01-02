import ActivityKit
import Foundation

public struct MgtChargingAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var soc: Double
        public var targetSoc: Double?
        public var rangeKm: Double?
        public var chargingPowerKw: Double?
        public var chargeRemainingMin: Double?
        public var etaLabel: String?
        public var charging: Bool
        public var isDc: Bool
        public var updatedAt: Date
        public var vehicleTitle: String?

        public init(
            soc: Double,
            targetSoc: Double? = nil,
            rangeKm: Double? = nil,
            chargingPowerKw: Double? = nil,
            chargeRemainingMin: Double? = nil,
            etaLabel: String? = nil,
            charging: Bool,
            isDc: Bool = false,
            updatedAt: Date = Date(),
            vehicleTitle: String? = nil
        ) {
            self.soc = soc
            self.targetSoc = targetSoc
            self.rangeKm = rangeKm
            self.chargingPowerKw = chargingPowerKw
            self.chargeRemainingMin = chargeRemainingMin
            self.etaLabel = etaLabel
            self.charging = charging
            self.isDc = isDc
            self.updatedAt = updatedAt
            self.vehicleTitle = vehicleTitle
        }
    }

    public var vin: String
    public var vehicleTitle: String
    public var colourHex: String

    public init(vin: String, vehicleTitle: String, colourHex: String) {
        self.vin = vin
        self.vehicleTitle = vehicleTitle
        self.colourHex = colourHex
    }
}

public enum MgtLiveActivityManager {
    public static func sync(with snapshot: WidgetSnapshot) {
        Task {
            await syncAsync(with: snapshot)
        }
    }

    public static func syncAsync(with snapshot: WidgetSnapshot) async {
        let nowMs = Date().timeIntervalSince1970 * 1000.0
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let isCharging = snapshot.charging == true && !snapshot.empty
        let existing = Activity<MgtChargingAttributes>.activities

        if !isCharging {
            for activity in existing {
                let finalState = activity.content.state
                await activity.end(
                    ActivityContent(state: finalState, staleDate: nil),
                    dismissalPolicy: .immediate
                )
            }
            if !existing.isEmpty {
                MgtSharedStore.shared.updateDiagnostics {
                    $0.lastLiveActivityUpdateAt = nowMs
                    $0.lastLiveActivityError = nil
                }
            }
            return
        }

        let measurementDate: Date = {
            if let ts = snapshot.updatedAt, ts.isFinite, ts > 0 {
                let sec = ts > 1e12 ? ts / 1000.0 : ts
                return Date(timeIntervalSince1970: sec)
            }
            return Date()
        }()
        let resolvedTitle = snapshot.resolvedTitle
        let state = MgtChargingAttributes.ContentState(
            soc: snapshot.soc ?? 0,
            targetSoc: snapshot.targetSoc,
            rangeKm: snapshot.rangeKm,
            chargingPowerKw: snapshot.chargingPowerKw,
            chargeRemainingMin: snapshot.chargeRemainingMin,
            etaLabel: snapshot.etaLabel,
            charging: true,
            isDc: snapshot.isDc ?? false,
            updatedAt: measurementDate,
            vehicleTitle: resolvedTitle
        )
        let content = ActivityContent(
            state: state,
            staleDate: measurementDate.addingTimeInterval(30 * 60)
        )

        if !existing.isEmpty {
            for activity in existing {
                await activity.update(content)
            }
            MgtSharedStore.shared.updateDiagnostics {
                $0.lastLiveActivityUpdateAt = nowMs
                $0.lastLiveActivityError = nil
            }
            return
        }

        let attributes = MgtChargingAttributes(
            vin: snapshot.vin ?? "vehicle",
            vehicleTitle: resolvedTitle,
            colourHex: snapshot.colourHex ?? "#000000"
        )
        do {
            _ = try Activity<MgtChargingAttributes>.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            MgtSharedStore.shared.updateDiagnostics {
                $0.lastLiveActivityUpdateAt = nowMs
                $0.lastLiveActivityError = nil
            }
        } catch {
            MgtSharedStore.shared.updateDiagnostics {
                $0.lastLiveActivityUpdateAt = nowMs
                $0.lastLiveActivityError = String(error.localizedDescription.prefix(120))
            }
        }
    }
}
