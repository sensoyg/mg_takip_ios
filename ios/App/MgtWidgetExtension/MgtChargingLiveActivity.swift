import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct MgtChargingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MgtChargingAttributes.self) { context in
            let state = context.state
            let socInt = Int(state.soc.rounded())
            let progress = min(1.0, max(0.0, state.soc / max(1.0, state.targetSoc ?? 100.0)))
            let isStale = context.isStale || Date().timeIntervalSince(state.updatedAt) > 30 * 60
            let measuredLabel = CarFormatters.timeHHmm.string(from: state.updatedAt)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CarTheme.charging)
                    Text(state.vehicleTitle ?? context.attributes.vehicleTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CarTheme.textPrimary)
                        .lineLimit(1)
                    Text(state.isDc ? "DC" : "AC")
                        .font(.caption2.weight(.semibold))
                        .tracking(0.5)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(CarTheme.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(CarTheme.hairlineStrong, lineWidth: 0.75))
                        .foregroundStyle(CarTheme.textSecondary)
                    Spacer()
                    Text("%\(socInt)")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textPrimary)
                }

                ProgressView(value: progress)
                    .tint(CarTheme.charging)

                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        if let kw = state.chargingPowerKw, kw > 0 {
                            Text("\(CarFormatters.decimal(kw, digits: 1)) kW")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(CarTheme.textPrimary)
                        }
                        if let range = state.rangeKm, range.isFinite {
                            Text("\(Int(range.rounded())) km")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(CarTheme.textSecondary)
                        }
                        if let eta = state.etaLabel {
                            Text("Bitiş \(eta)")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(CarTheme.textSecondary)
                        }
                        Text(measuredLabel)
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(isStale ? CarTheme.heating : CarTheme.textTertiary)
                    }
                    Spacer(minLength: 4)
                    Button(intent: MgtStopChargeLiveActivityIntent(vin: context.attributes.vin)) {
                        Text("Durdur")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(CarTheme.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(CarTheme.warning.opacity(0.45), lineWidth: 1))
                            .foregroundStyle(CarTheme.warning)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .activityBackgroundTint(CarTheme.background)
            .activitySystemActionForegroundColor(CarTheme.textPrimary)
            .widgetURL(URL(string: "mgtakip://open?path=/"))
        } dynamicIsland: { context in
            let state = context.state
            let socInt = Int(state.soc.rounded())
            let progress = min(1.0, max(0.0, state.soc / max(1.0, state.targetSoc ?? 100.0)))
            let isStale = context.isStale || Date().timeIntervalSince(state.updatedAt) > 30 * 60
            let measuredLabel = CarFormatters.timeHHmm.string(from: state.updatedAt)

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 5) {
                        Image(systemName: "bolt.fill")
                            .foregroundStyle(CarTheme.charging)
                        Text(state.isDc ? "DC Şarj" : "AC Şarj")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CarTheme.textPrimary)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("%\(socInt)")
                        .font(.headline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(CarTheme.textPrimary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        ProgressView(value: progress)
                            .tint(CarTheme.charging)
                        HStack(spacing: 6) {
                            if let kw = state.chargingPowerKw, kw > 0 {
                                Text("\(CarFormatters.decimal(kw, digits: 1)) kW")
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(CarTheme.textPrimary)
                            }
                            if let eta = state.etaLabel {
                                Text("· Bitiş \(eta)")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(CarTheme.textSecondary)
                            }
                            Text("· \(measuredLabel)")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(isStale ? CarTheme.heating : CarTheme.textTertiary)
                            Spacer(minLength: 4)
                            Button(intent: MgtStopChargeLiveActivityIntent(vin: context.attributes.vin)) {
                                Text("Durdur")
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(CarTheme.surface, in: Capsule())
                                    .overlay(Capsule().strokeBorder(CarTheme.warning.opacity(0.45), lineWidth: 1))
                                    .foregroundStyle(CarTheme.warning)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: "bolt.fill")
                    .foregroundStyle(CarTheme.charging)
            } compactTrailing: {
                Text("%\(socInt)")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(CarTheme.charging)
            } minimal: {
                Image(systemName: "bolt.fill")
                    .foregroundStyle(CarTheme.charging)
            }
            .widgetURL(URL(string: "mgtakip://open?path=/"))
            .keylineTint(CarTheme.charging)
        }
    }
}
