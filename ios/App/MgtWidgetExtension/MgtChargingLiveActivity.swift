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

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                            .foregroundStyle(Color(red: 53/255, green: 211/255, blue: 153/255))
                        Text(context.attributes.vehicleTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(state.isDc ? "DC" : "AC")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.14), in: Capsule())
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    Spacer()
                    Text("%\(socInt)")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                }

                ProgressView(value: progress)
                    .tint(Color(red: 53/255, green: 211/255, blue: 153/255))

                HStack {
                    HStack(spacing: 10) {
                        if let kw = state.chargingPowerKw, kw > 0 {
                            Text(String(format: "%.1f kW", kw))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                        if let range = state.rangeKm, range.isFinite {
                            Text("\(Int(range.rounded())) km")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.7))
                        }
                        if let eta = state.etaLabel {
                            Text("Bitiş \(eta)")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                    Spacer()
                    Button(intent: MgtStopChargeLiveActivityIntent(vin: context.attributes.vin)) {
                        Text("Durdur")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Color.red.opacity(0.25), in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .activityBackgroundTint(Color(red: 10/255, green: 14/255, blue: 20/255))
            .activitySystemActionForegroundColor(.white)
            .widgetURL(URL(string: "mgtakip://open?path=/"))
        } dynamicIsland: { context in
            let state = context.state
            let socInt = Int(state.soc.rounded())
            let accent = Color(red: 53/255, green: 211/255, blue: 153/255)
            let progress = min(1.0, max(0.0, state.soc / max(1.0, state.targetSoc ?? 100.0)))

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 5) {
                        Image(systemName: "bolt.fill")
                            .foregroundStyle(accent)
                        Text(state.isDc ? "DC Şarj" : "AC Şarj")
                            .font(.caption.weight(.semibold))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("%\(socInt)")
                        .font(.headline.weight(.bold))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        ProgressView(value: progress)
                            .tint(accent)
                        HStack {
                            if let kw = state.chargingPowerKw, kw > 0 {
                                Text(String(format: "%.1f kW", kw))
                                    .font(.caption.weight(.semibold))
                            }
                            if let eta = state.etaLabel {
                                Text("· Bitiş \(eta)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(intent: MgtStopChargeLiveActivityIntent(vin: context.attributes.vin)) {
                                Text("Durdur")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Color.red.opacity(0.3), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: "bolt.fill")
                    .foregroundStyle(accent)
            } compactTrailing: {
                Text("%\(socInt)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(accent)
            } minimal: {
                Image(systemName: "bolt.fill")
                    .foregroundStyle(accent)
            }
            .widgetURL(URL(string: "mgtakip://open?path=/"))
            .keylineTint(accent)
        }
    }
}
