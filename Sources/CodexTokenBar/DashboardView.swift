import Charts
import SwiftUI

private enum ChartMode: String, CaseIterable, Identifiable {
    case session
    case timeline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .session: return "By Session"
        case .timeline: return "Over Time"
        }
    }
}

struct DashboardView: View {
    @ObservedObject var store: TokenUsageStore

    @State private var chartMode: ChartMode = .timeline
    @State private var granularity: TimeGranularity = .hour
    @State private var settingsExpanded = false
    @State private var codexPathDraft = ""

    private let metricColumns = [
        GridItem(.flexible(minimum: 120), spacing: 10),
        GridItem(.flexible(minimum: 120), spacing: 10)
    ]
    private let rateFormat = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...4))

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 14) {
                    headerCard
                    metricsGrid
                    chartCard
                    sessionListCard
                    settingsCard
                }
                .padding(14)
            }

            footer
        }
        .frame(width: 560, height: 720)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.95, green: 0.98, blue: 1.0),
                    Color(red: 0.88, green: 0.93, blue: 0.98)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .task {
            if codexPathDraft.isEmpty {
                codexPathDraft = store.codexHomePath
            }
            store.start()
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Active Session")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)

            Text(TokenFormatter.full(store.activeSession?.finalTotals.totalTokens ?? 0))
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            if store.isCostEstimationConfigured {
                Text("Estimated session cost: \(CostFormatter.compact(store.activeSessionEstimatedCost))")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 0.09, green: 0.47, blue: 0.37))
            } else {
                Text("Estimated session cost: configure rates in Settings")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text(store.activeSessionFreshnessText)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)

                Spacer()

                Text(store.lastRefreshText)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            if store.isUsingCachedData {
                Text("Showing cached stats while background refresh runs.")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 0.12, green: 0.43, blue: 0.77))
            }

            if let error = store.loadErrorMessage {
                Text(error)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.red)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(.thinMaterial)
        )
    }

    private var metricsGrid: some View {
        LazyVGrid(columns: metricColumns, spacing: 10) {
            MetricTile(title: "Today", value: TokenFormatter.compact(store.todayTotalTokens), tint: Color(red: 0.13, green: 0.53, blue: 0.87))
            MetricTile(title: "Last Hour", value: TokenFormatter.compact(store.lastHourTokens), tint: Color(red: 0.11, green: 0.68, blue: 0.48))
            MetricTile(title: "Sessions", value: "\(store.sessionCount)", tint: Color(red: 0.87, green: 0.44, blue: 0.21))
            MetricTile(title: "All Time", value: TokenFormatter.compact(store.allTimeTokens), tint: Color(red: 0.62, green: 0.33, blue: 0.84))
            MetricTile(title: "Today Cost", value: CostFormatter.compact(store.todayEstimatedCost), tint: Color(red: 0.22, green: 0.51, blue: 0.36))
            MetricTile(title: "All Time Cost", value: CostFormatter.compact(store.allTimeEstimatedCost), tint: Color(red: 0.29, green: 0.44, blue: 0.72))
        }
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Chart mode", selection: $chartMode) {
                ForEach(ChartMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if chartMode == .timeline {
                HStack {
                    Text("Granularity")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                    Spacer()
                }

                Picker("Granularity", selection: $granularity) {
                    ForEach(TimeGranularity.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if chartMode == .session {
                SessionChart(sessions: store.sessionChartData)
            } else {
                TimelineChart(buckets: store.buckets(for: granularity), granularity: granularity)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(.thinMaterial)
        )
    }

    private var sessionListCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent Sessions")
                .font(.system(size: 13, weight: .semibold, design: .rounded))

            if store.recentSessions.isEmpty {
                Text("No session data found.")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(store.recentSessions) { session in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 12, weight: .semibold, design: .rounded))

                            Text((session.cwd as NSString?)?.lastPathComponent ?? session.fileURL.deletingPathExtension().lastPathComponent)
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Text(TokenFormatter.compact(session.finalTotals.totalTokens))
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                    }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(.thinMaterial)
        )
    }

    private var settingsCard: some View {
        DisclosureGroup("Settings", isExpanded: $settingsExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Codex home path")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)

                HStack {
                    TextField("~/.codex", text: $codexPathDraft)
                        .textFieldStyle(.roundedBorder)

                    Button("Apply") {
                        store.codexHomePath = codexPathDraft
                    }
                }

                Toggle("Include archived sessions", isOn: $store.includeArchived)
                    .font(.system(size: 12, weight: .medium, design: .rounded))

                HStack {
                    Text("Refresh: \(Int(store.refreshIntervalSeconds))s")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                    Slider(value: $store.refreshIntervalSeconds, in: 2...30, step: 1)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Cost Estimation ($ per 1M tokens)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)

                    CostRateRow(label: "Input", value: $store.inputCostPerMillion, format: rateFormat)
                    CostRateRow(label: "Cached Input", value: $store.cachedInputCostPerMillion, format: rateFormat)
                    CostRateRow(label: "Output", value: $store.outputCostPerMillion, format: rateFormat)
                    CostRateRow(label: "Reasoning", value: $store.reasoningCostPerMillion, format: rateFormat)

                    Text("Reasoning is optional; set to 0 if already included in output pricing.")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }
            .padding(.top, 8)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(.thinMaterial)
        )
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if store.isLoading {
                ProgressView()
                    .controlSize(.small)
            }

            Button("Refresh") {
                store.refreshNow()
            }

            Button("Open Sessions") {
                store.openSessionsDirectory()
            }

            Spacer()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }
}

private struct MetricTile: View {
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)

            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(tint.opacity(0.15))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(tint.opacity(0.5), lineWidth: 1)
        )
    }
}

private struct CostRateRow: View {
    let label: String
    @Binding var value: Double
    let format: FloatingPointFormatStyle<Double>

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 12, weight: .medium, design: .rounded))
            Spacer()
            TextField("0", value: $value, format: format)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 130)
        }
    }
}

private struct SessionChart: View {
    let sessions: [SessionData]

    var body: some View {
        Chart(sessions) { session in
            BarMark(
                x: .value("Session", session.startedAt),
                y: .value("Tokens", session.finalTotals.totalTokens)
            )
            .foregroundStyle(
                LinearGradient(
                    colors: [Color(red: 0.21, green: 0.6, blue: 0.96), Color(red: 0.1, green: 0.44, blue: 0.83)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .cornerRadius(4)
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine()
                AxisTick()
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading)
        }
        .frame(height: 220)
    }
}

private struct TimelineChart: View {
    let buckets: [TimeBucket]
    let granularity: TimeGranularity

    var body: some View {
        Chart(buckets) { bucket in
            AreaMark(
                x: .value("Time", bucket.start),
                y: .value("Tokens", bucket.totals.totalTokens)
            )
            .interpolationMethod(.catmullRom)
            .foregroundStyle(
                LinearGradient(
                    colors: [Color(red: 0.12, green: 0.64, blue: 0.62).opacity(0.35), Color(red: 0.12, green: 0.64, blue: 0.62).opacity(0.05)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            LineMark(
                x: .value("Time", bucket.start),
                y: .value("Tokens", bucket.totals.totalTokens)
            )
            .interpolationMethod(.catmullRom)
            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            .foregroundStyle(Color(red: 0.09, green: 0.54, blue: 0.53))
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                AxisGridLine()
                AxisTick()
                AxisValueLabel(format: granularity.axisFormatStyle)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading)
        }
        .frame(height: 220)
    }
}
