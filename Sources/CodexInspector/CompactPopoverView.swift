import Charts
import SwiftUI

struct CompactPopoverView: View {
    @ObservedObject var store: TokenUsageStore
    let onOpenDashboard: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Active Session")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text(TokenFormatter.compactTokens(store.activeSession?.finalTotals.totalTokens ?? 0))
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                }
                Spacer()
                Text(store.activeSessionFreshnessText)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            CompactTimelineChart(buckets: store.buckets(for: .hour))
                .frame(height: 110)

            HStack(spacing: 12) {
                LegendPill(label: "Total tokens", color: Color(red: 0.28, green: 0.72, blue: 0.97))
                LegendPill(label: "Cached input", color: Color(red: 0.98, green: 0.66, blue: 0.24))
                Spacer()
            }

            HStack(spacing: 8) {
                Button("Refresh") {
                    store.refreshNow()
                }

                Spacer()

                Button("Open Dashboard") {
                    onOpenDashboard()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .frame(width: 380, height: 230)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.06, green: 0.08, blue: 0.13),
                    Color(red: 0.05, green: 0.06, blue: 0.10)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .preferredColorScheme(.dark)
    }
}

private struct CompactTimelineChart: View {
    let buckets: [TimeBucket]

    var body: some View {
        Chart(buckets) { bucket in
            LineMark(
                x: .value("Time", bucket.start),
                y: .value("Tokens", bucket.totals.totalTokens)
            )
            .interpolationMethod(.catmullRom)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
            .foregroundStyle(Color(red: 0.28, green: 0.72, blue: 0.97))

            AreaMark(
                x: .value("Time", bucket.start),
                y: .value("Tokens", bucket.totals.totalTokens)
            )
            .interpolationMethod(.catmullRom)
            .foregroundStyle(
                LinearGradient(
                    colors: [
                        Color(red: 0.2, green: 0.63, blue: 0.92).opacity(0.34),
                        Color(red: 0.2, green: 0.63, blue: 0.92).opacity(0.04)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            LineMark(
                x: .value("Time", bucket.start),
                y: .value("Cached Input Tokens", bucket.totals.cachedInputTokens)
            )
            .interpolationMethod(.catmullRom)
            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            .foregroundStyle(Color(red: 0.98, green: 0.66, blue: 0.24))
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.hour())
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine()
                AxisTick()
                if let tokens = value.as(Int.self) {
                    AxisValueLabel(TokenFormatter.compact(tokens))
                }
            }
        }
    }
}

private struct LegendPill: View {
    let label: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
        }
    }
}
