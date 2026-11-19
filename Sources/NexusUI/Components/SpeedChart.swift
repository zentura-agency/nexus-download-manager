import SwiftUI
import Charts
import NexusCore

/// Download/upload throughput over time (Swift Charts). Colors are semantic tones so the chart
/// adapts to light and dark appearance.
struct SpeedChart: View {
    var samples: [SpeedSample]
    var showsUpload: Bool = true
    var height: CGFloat = 160

    var body: some View {
        Group {
            if samples.count < 2 {
                Text("Collecting network activity…")
                    .font(Typography.secondary)
                    .foregroundStyle(Palette.secondaryLabel)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                chart
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Network activity chart")
        .accessibilityValue(summary)
    }

    private var chart: some View {
        Chart {
            ForEach(samples) { s in
                AreaMark(x: .value("Time", s.time), y: .value("Speed", s.download),
                         series: .value("Direction", "Download"))
                    .foregroundStyle(StatusTone.info.color.opacity(0.18))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Time", s.time), y: .value("Speed", s.download),
                         series: .value("Direction", "Download"))
                    .foregroundStyle(by: .value("Direction", "Download"))
                    .interpolationMethod(.monotone)
                if showsUpload {
                    LineMark(x: .value("Time", s.time), y: .value("Speed", s.upload),
                             series: .value("Direction", "Upload"))
                        .foregroundStyle(by: .value("Direction", "Upload"))
                        .interpolationMethod(.monotone)
                }
            }
        }
        .chartForegroundStyleScale(["Download": StatusTone.info.color, "Upload": StatusTone.seeding.color])
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine().foregroundStyle(Palette.separator)
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(Formatting.speed(v)).font(Typography.caption)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Palette.separator)
                AxisValueLabel(format: .dateTime.hour().minute().second())
            }
        }
        .chartLegend(position: .top, alignment: .trailing)
    }

    private var summary: String {
        guard let last = samples.last else { return "No data" }
        let peak = samples.reduce(0) { max($0, $1.download) }
        return "Current download \(Formatting.speed(last.download)), upload \(Formatting.speed(last.upload)), peak \(Formatting.speed(peak))"
    }
}
