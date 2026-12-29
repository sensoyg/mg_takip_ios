import Charts
import SwiftUI

struct ChartsView: View {
    @Environment(MgtAppStore.self) private var store

    private enum MetricOption: String, CaseIterable, Identifiable {
        case soc = "Batarya (%)"
        case range = "Menzil (km)"
        case extTemp = "Dış Sıcaklık (°C)"
        case intTemp = "İç Sıcaklık (°C)"
        case auxV = "12V Akü (V)"
        case power = "Şarj Gücü (kW)"
        case tyre = "Sol Ön Lastik (bar)"
        var id: String { rawValue }

        var unit: String {
            switch self {
            case .soc: return "%"
            case .range: return "km"
            case .extTemp, .intTemp: return "°C"
            case .auxV: return "V"
            case .power: return "kW"
            case .tyre: return "bar"
            }
        }

        var lineColor: Color {
            switch self {
            case .power: return CarTheme.charging
            case .extTemp, .intTemp: return CarTheme.heating
            default: return CarTheme.textPrimary
            }
        }

        func value(in sample: MgtSample) -> Double? {
            switch self {
            case .soc: return sample.soc
            case .range: return sample.rangeKm
            case .extTemp: return sample.extTempC
            case .intTemp: return sample.intTempC
            case .auxV: return sample.auxV
            case .power: return sample.chargingPowerKw
            case .tyre: return sample.tyreFlBar
            }
        }
    }

    private struct ChartPoint: Identifiable {
        let id: Double
        let date: Date
        let value: Double
    }

    @State private var selectedMetric: MetricOption = .soc
    @State private var selectedDays = 7

    private var points: [ChartPoint] {
        let cutoff = Date().timeIntervalSince1970 * 1000.0 - Double(selectedDays) * 86_400_000.0
        return store.currentSamples
            .filter { $0.ts >= cutoff }
            .compactMap { s in
                selectedMetric.value(in: s).map { v in
                    ChartPoint(id: s.ts, date: Date(timeIntervalSince1970: s.ts / 1000.0), value: v)
                }
            }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack(spacing: 10) {
                    Menu {
                        ForEach(MetricOption.allCases) { opt in
                            Button(opt.rawValue) { selectedMetric = opt }
                        }
                    } label: {
                        HStack {
                            Text(selectedMetric.rawValue)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(CarTheme.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.caption)
                                .foregroundStyle(CarTheme.textSecondary)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .carSurface(cornerRadius: 12)
                    }

                    Menu {
                        Button("1 gün") { selectedDays = 1 }
                        Button("7 gün") { selectedDays = 7 }
                        Button("30 gün") { selectedDays = 30 }
                        Button("90 gün") { selectedDays = 90 }
                    } label: {
                        HStack(spacing: 4) {
                            Text("\(selectedDays)g")
                                .font(.subheadline.weight(.medium))
                                .monospacedDigit()
                            Image(systemName: "chevron.down")
                                .font(.caption)
                        }
                        .foregroundStyle(CarTheme.textPrimary)
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .carSurface(cornerRadius: 12)
                    }
                }

                VStack(alignment: .leading, spacing: 14) {
                    if points.isEmpty {
                        Text("Seçili ölçüm için yeterli veri yok.")
                            .font(.subheadline)
                            .foregroundStyle(CarTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 220)
                    } else {
                        Chart(points) { pt in
                            LineMark(
                                x: .value("Zaman", pt.date),
                                y: .value(selectedMetric.unit, pt.value)
                            )
                            .foregroundStyle(selectedMetric.lineColor)
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                        }
                        .chartXAxis {
                            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                                AxisValueLabel()
                                    .foregroundStyle(CarTheme.textTertiary)
                            }
                        }
                        .chartYAxis {
                            AxisMarks(position: .leading) { _ in
                                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                                    .foregroundStyle(CarTheme.hairline)
                                AxisValueLabel()
                                    .foregroundStyle(CarTheme.textTertiary)
                            }
                        }
                        .frame(height: 240)
                    }
                }
                .padding(16)
                .carSurface(cornerRadius: 16)

                if !points.isEmpty {
                    let vals = points.map(\.value)
                    let minVal = vals.min() ?? 0
                    let maxVal = vals.max() ?? 0
                    let avgVal = vals.reduce(0, +) / Double(vals.count)
                    let lastVal = vals.last ?? 0

                    HStack(spacing: 8) {
                        metricStat("Son", lastVal)
                        metricStat("Min", minVal)
                        metricStat("Ort", avgVal)
                        metricStat("Maks", maxVal)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        .background(CarTheme.background)
        .navigationTitle("Grafikler")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func metricStat(_ title: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(CarTheme.textSecondary)
            Text(CarFormatters.decimal(value, digits: selectedMetric == .tyre ? 2 : 1))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(CarTheme.textPrimary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .carSurface(cornerRadius: 12)
    }
}
