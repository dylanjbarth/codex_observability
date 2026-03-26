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

private struct PricingPreset: Identifiable {
    let id: String
    let title: String
    let inputPerMillion: Double
    let cachedInputPerMillion: Double
    let outputPerMillion: Double
    let reasoningPerMillion: Double
}

struct DashboardView: View {
    @ObservedObject var store: TokenUsageStore

    @State private var chartMode: ChartMode = .timeline
    @State private var granularity: TimeGranularity = .hour
    @State private var settingsExpanded = false
    @State private var codexPathDraft = ""
    @State private var inspectedSession: SessionData?
    @State private var selectedPricingPresetID = "openai-gpt-5-3-codex"

    private let metricColumns = [
        GridItem(.flexible(minimum: 120), spacing: 10),
        GridItem(.flexible(minimum: 120), spacing: 10)
    ]
    private let rateFormat = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...4))
    private let cardFill = Color(red: 0.11, green: 0.13, blue: 0.19).opacity(0.92)
    private let cardStroke = Color.white.opacity(0.12)

    private let pricingPresets: [PricingPreset] = [
        PricingPreset(
            id: "openai-gpt-5-4",
            title: "OpenAI GPT-5.4",
            inputPerMillion: 2.0,
            cachedInputPerMillion: 0.2,
            outputPerMillion: 8.0,
            reasoningPerMillion: 0
        ),
        PricingPreset(
            id: "openai-gpt-5-4-mini",
            title: "OpenAI GPT-5.4 Mini",
            inputPerMillion: 0.4,
            cachedInputPerMillion: 0.04,
            outputPerMillion: 1.6,
            reasoningPerMillion: 0
        ),
        PricingPreset(
            id: "openai-gpt-5-3-codex",
            title: "OpenAI GPT-5.3 Codex",
            inputPerMillion: 1.5,
            cachedInputPerMillion: 0.15,
            outputPerMillion: 6.0,
            reasoningPerMillion: 0
        ),
        PricingPreset(
            id: "openai-gpt-5-1-codex",
            title: "OpenAI GPT-5.1 Codex",
            inputPerMillion: 1.75,
            cachedInputPerMillion: 0.175,
            outputPerMillion: 14.0,
            reasoningPerMillion: 0
        ),
        PricingPreset(
            id: "custom",
            title: "Custom",
            inputPerMillion: 0,
            cachedInputPerMillion: 0,
            outputPerMillion: 0,
            reasoningPerMillion: 0
        )
    ]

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
        .frame(
            minWidth: 560,
            idealWidth: 560,
            maxWidth: .infinity,
            minHeight: 720,
            idealHeight: 720,
            maxHeight: .infinity
        )
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.06, green: 0.08, blue: 0.13),
                    Color(red: 0.04, green: 0.06, blue: 0.11)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .preferredColorScheme(.dark)
        .task {
            if codexPathDraft.isEmpty {
                codexPathDraft = store.codexHomePath
            }
            store.start()
            if store.inputCostPerMillion == 0,
               store.cachedInputCostPerMillion == 0,
               store.outputCostPerMillion == 0,
               store.reasoningCostPerMillion == 0 {
                applyPricingPresetIfNeeded()
            }
        }
        .sheet(item: $inspectedSession) { session in
            SessionInspectorView(store: store, session: session)
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Active Session")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)

            Text(TokenFormatter.fullTokens(store.activeSession?.finalTotals.totalTokens ?? 0))
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            if let activeSession = store.activeSession {
                Text("Model: \(store.modelSummary(for: activeSession))")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            if store.isCostEstimationConfigured {
                Text("API-equivalent session cost: \(CostFormatter.compact(store.activeSessionEstimatedCost))")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 0.09, green: 0.47, blue: 0.37))
            } else {
                Text("API-equivalent session cost: configure fallback rates in Settings")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            Text(store.costSummaryFootnote)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)

            HStack {
                Text(store.activeSessionFreshnessText)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                Spacer()

                Text(store.lastRefreshText)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 280, alignment: .trailing)
            }
            .frame(height: 18)

            ProgressView(value: store.refreshProgressValue ?? 0, total: 1)
                .progressViewStyle(.linear)
                .tint(Color(red: 0.28, green: 0.72, blue: 0.97))
                .opacity(store.refreshProgressValue == nil ? 0 : 1)
                .frame(height: 6)

            Text("Showing cached stats while background refresh runs.")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(Color(red: 0.12, green: 0.43, blue: 0.77))
                .opacity(store.isUsingCachedData ? 1 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 16)

            Group {
                if let error = store.loadErrorMessage {
                    Text(error)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.red)
                } else {
                    Text(" ")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 16)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(cardStroke, lineWidth: 1)
                )
        )
    }

    private var metricsGrid: some View {
        LazyVGrid(columns: metricColumns, spacing: 10) {
            MetricTile(title: "Today Tokens", value: TokenFormatter.compactTokens(store.todayTotalTokens), tint: Color(red: 0.13, green: 0.53, blue: 0.87))
            MetricTile(title: "Last Hour Tokens", value: TokenFormatter.compactTokens(store.lastHourTokens), tint: Color(red: 0.11, green: 0.68, blue: 0.48))
            MetricTile(title: "Sessions", value: "\(store.sessionCount)", tint: Color(red: 0.87, green: 0.44, blue: 0.21))
            MetricTile(title: "All-Time Tokens", value: TokenFormatter.compactTokens(store.allTimeTokens), tint: Color(red: 0.62, green: 0.33, blue: 0.84))
            MetricTile(title: "Today API Cost", value: CostFormatter.compact(store.todayEstimatedCost), tint: Color(red: 0.22, green: 0.51, blue: 0.36))
            MetricTile(title: "All Time API Cost", value: CostFormatter.compact(store.allTimeEstimatedCost), tint: Color(red: 0.29, green: 0.44, blue: 0.72))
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

                ChartLegendRow(items: [
                    ChartLegendItem(label: "Total tokens", color: Color(red: 0.09, green: 0.54, blue: 0.53)),
                    ChartLegendItem(label: "Cached input tokens", color: Color(red: 0.98, green: 0.66, blue: 0.24))
                ])
            } else {
                ChartLegendRow(items: [
                    ChartLegendItem(label: "Total tokens", color: Color(red: 0.21, green: 0.6, blue: 0.96)),
                    ChartLegendItem(label: "Cached input tokens", color: Color(red: 0.98, green: 0.66, blue: 0.24))
                ])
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
                .fill(cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(cardStroke, lineWidth: 1)
                )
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
                        VStack(alignment: .leading, spacing: 3) {
                            Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 12, weight: .semibold, design: .rounded))

                            Text(session.name ?? "Untitled session")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .lineLimit(1)

                            Text((session.cwd as NSString?)?.lastPathComponent ?? session.fileURL.deletingPathExtension().lastPathComponent)
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            Text(store.modelSummary(for: session))
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color(red: 0.62, green: 0.78, blue: 0.99))
                                .lineLimit(1)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(TokenFormatter.compactTokens(session.finalTotals.totalTokens))
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                            Text(CostFormatter.compact(store.estimatedCost(forSession: session)))
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                        }

                        Button("Inspect") {
                            inspectedSession = session
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                    }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(cardStroke, lineWidth: 1)
                )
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
                    Text("Fallback API Pricing ($ per 1M tokens)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        Picker("Preset", selection: $selectedPricingPresetID) {
                            ForEach(pricingPresets) { preset in
                                Text(preset.title).tag(preset.id)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)

                        Button("Apply") {
                            applyPricingPresetIfNeeded()
                        }
                        .disabled(selectedPricingPresetID == "custom")
                    }

                    CostRateRow(label: "Input", value: $store.inputCostPerMillion, format: rateFormat)
                    CostRateRow(label: "Cached Input", value: $store.cachedInputCostPerMillion, format: rateFormat)
                    CostRateRow(label: "Output", value: $store.outputCostPerMillion, format: rateFormat)
                    CostRateRow(label: "Reasoning", value: $store.reasoningCostPerMillion, format: rateFormat)

                    Text("Known OpenAI models use built-in per-model pricing automatically. These fields are only used as fallback for unknown models.")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text("Reasoning is optional; set to 0 if already included in output pricing.")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text(store.costSummaryFootnote)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text("Pricing preset source: OpenAI API pricing docs. Rates may change.")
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
                .fill(cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(cardStroke, lineWidth: 1)
                )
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

    private func applyPricingPresetIfNeeded() {
        guard let preset = pricingPresets.first(where: { $0.id == selectedPricingPresetID }),
              preset.id != "custom"
        else {
            return
        }

        store.inputCostPerMillion = preset.inputPerMillion
        store.cachedInputCostPerMillion = preset.cachedInputPerMillion
        store.outputCostPerMillion = preset.outputPerMillion
        store.reasoningCostPerMillion = preset.reasoningPerMillion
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
                y: .value("Total Tokens", session.finalTotals.totalTokens)
            )
            .foregroundStyle(
                LinearGradient(
                    colors: [Color(red: 0.21, green: 0.6, blue: 0.96), Color(red: 0.1, green: 0.44, blue: 0.83)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .cornerRadius(4)

            BarMark(
                x: .value("Session", session.startedAt),
                y: .value("Cached Input Tokens", session.finalTotals.cachedInputTokens)
            )
            .foregroundStyle(Color(red: 0.98, green: 0.66, blue: 0.24).opacity(0.75))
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
            AxisMarks(position: .leading) { value in
                AxisGridLine()
                AxisTick()
                if let tokens = value.as(Int.self) {
                    AxisValueLabel(TokenFormatter.compact(tokens))
                }
            }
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
                y: .value("Total Tokens", bucket.totals.totalTokens)
            )
            .interpolationMethod(.catmullRom)
            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            .foregroundStyle(Color(red: 0.09, green: 0.54, blue: 0.53))

            LineMark(
                x: .value("Time", bucket.start),
                y: .value("Cached Input Tokens", bucket.totals.cachedInputTokens)
            )
            .interpolationMethod(.catmullRom)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [6, 4]))
            .foregroundStyle(Color(red: 0.98, green: 0.66, blue: 0.24))
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                AxisGridLine()
                AxisTick()
                AxisValueLabel(format: granularity.axisFormatStyle)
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
        .frame(height: 220)
    }
}

private struct ChartLegendItem: Identifiable {
    let label: String
    let color: Color

    var id: String { label }
}

private struct ChartLegendRow: View {
    let items: [ChartLegendItem]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(items) { item in
                HStack(spacing: 6) {
                    Capsule()
                        .fill(item.color)
                        .frame(width: 16, height: 6)
                    Text(item.label)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }
}

private enum InspectorPane: String, CaseIterable, Identifiable {
    case timeline
    case markdown
    case rawContext
    case toolCalls

    var id: String { rawValue }

    var title: String {
        switch self {
        case .timeline: return "Timeline"
        case .markdown: return "Markdown"
        case .rawContext: return "Raw JSON"
        case .toolCalls: return "Tool Calls"
        }
    }
}

private struct SessionInspectorView: View {
    @ObservedObject var store: TokenUsageStore
    let session: SessionData
    @Environment(\.dismiss) private var dismiss

    @State private var turns: [SessionTurnInspection] = []
    @State private var selectedTurnID: String?
    @State private var isLoading = true
    @State private var pane: InspectorPane = .timeline
    @State private var textPageIndex = 0
    @State private var toolCallPageIndex = 0
    @State private var selectedToolCallID: String?
    @State private var liveModeEnabled = true
    @State private var liveRefreshSeconds: Double = 2

    private let textCharsPerPage = 12_000
    private let toolCallsPerPage = 80

    private var selectedTurn: SessionTurnInspection? {
        guard let selectedTurnID else {
            return turns.first
        }
        return turns.first { $0.turnID == selectedTurnID }
    }

    private var pagedToolCalls: [ToolCallData] {
        guard let turn = selectedTurn else { return [] }
        let start = toolCallPageIndex * toolCallsPerPage
        guard start < turn.toolCalls.count else { return [] }
        let end = min(start + toolCallsPerPage, turn.toolCalls.count)
        return Array(turn.toolCalls[start..<end])
    }

    private var selectedToolCall: ToolCallData? {
        guard let id = selectedToolCallID else {
            return pagedToolCalls.first
        }
        if let inPage = pagedToolCalls.first(where: { $0.callID == id }) {
            return inPage
        }
        return selectedTurn?.toolCalls.first(where: { $0.callID == id })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Session Inspector")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                    Text(session.name ?? "Untitled session")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    Text(session.id)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("\(turns.count) turns")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 8) {
                    Toggle("Live", isOn: $liveModeEnabled)
                        .toggleStyle(.switch)
                    Text("\(Int(liveRefreshSeconds))s")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    Slider(value: $liveRefreshSeconds, in: 1...5, step: 1)
                        .frame(width: 90)
                    Button {
                        dismiss()
                    }
                    label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                    }
                    .buttonStyle(.plain)
                    .help("Close Inspector")
                    .keyboardShortcut(.cancelAction)
                }
                .frame(width: 236)
            }

            if isLoading {
                ProgressView("Loading turn-by-turn context...")
                    .controlSize(.small)
                Spacer()
            } else if turns.isEmpty {
                Text("No turn data found for this session.")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                HStack(spacing: 12) {
                    List(selection: $selectedTurnID) {
                        ForEach(turns) { turn in
                            TurnInspectionRow(turn: turn)
                                .tag(turn.turnID)
                        }
                    }
                    .frame(width: 360)

                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Inspector pane", selection: $pane) {
                            ForEach(InspectorPane.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()

                        if let turn = selectedTurn {
                            HStack(spacing: 10) {
                                if let model = turn.model {
                                    TokenPill(label: "Model", value: model)
                                }
                                TokenPill(label: "Total", value: TokenFormatter.compactTokens(turn.tokenDelta.totalTokens))
                                TokenPill(label: "Input", value: TokenFormatter.compactTokens(turn.tokenDelta.inputTokens))
                                TokenPill(label: "Cached", value: TokenFormatter.compactTokens(turn.tokenDelta.cachedInputTokens))
                                TokenPill(label: "Output", value: TokenFormatter.compactTokens(turn.tokenDelta.outputTokens))
                                TokenPill(label: "Tools", value: "\(turn.toolCalls.count)")
                                Spacer()
                            }
                        }

                        if pane == .toolCalls {
                            toolCallsPane
                        } else {
                            pagedTextPane(text: inspectorText(for: selectedTurn))
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(minWidth: 1100, minHeight: 720)
        .task(id: session.id) {
            await loadTurns(showLoading: true)
        }
        .task(id: liveModeEnabled) {
            guard liveModeEnabled else { return }
            while liveModeEnabled && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(liveRefreshSeconds * 1_000_000_000))
                await loadTurns(showLoading: false)
            }
        }
        .onChange(of: selectedTurnID) { _, _ in
            textPageIndex = 0
            toolCallPageIndex = 0
            selectedToolCallID = selectedTurn?.toolCalls.first?.callID
        }
        .onChange(of: pane) { _, _ in
            textPageIndex = 0
        }
    }

    private var toolCallsPane: some View {
        HStack(spacing: 10) {
            VStack(spacing: 8) {
                HStack {
                    Text("Calls")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                    Spacer()
                    Text(toolCallsPagingLabel(for: selectedTurn))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }

                List(selection: $selectedToolCallID) {
                    ForEach(pagedToolCalls, id: \.callID) { call in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(call.name)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                            Text(call.callID)
                                .font(.system(size: 10, weight: .regular, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .tag(call.callID)
                    }
                }

                HStack(spacing: 8) {
                    Button("Prev") {
                        if toolCallPageIndex > 0 {
                            toolCallPageIndex -= 1
                            selectedToolCallID = pagedToolCalls.first?.callID
                        }
                    }
                    .disabled(toolCallPageIndex == 0)

                    Button("Next") {
                        guard let turn = selectedTurn else { return }
                        let maxPage = max(0, (turn.toolCalls.count - 1) / toolCallsPerPage)
                        if toolCallPageIndex < maxPage {
                            toolCallPageIndex += 1
                            selectedToolCallID = pagedToolCalls.first?.callID
                        }
                    }
                    .disabled(!hasNextToolCallPage)
                }
            }
            .frame(width: 320)

            pagedTextPane(text: toolCallDetailText(selectedToolCall))
        }
    }

    private func loadTurns(showLoading: Bool) async {
        let previousTurnID = selectedTurnID
        let previousToolCallID = selectedToolCallID

        if showLoading {
            isLoading = true
        }
        let loaded = await store.loadTurnInspection(for: session)
        turns = loaded.sorted { lhs, rhs in
            switch (lhs.startedAt, rhs.startedAt) {
            case let (l?, r?): return l > r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.turnID > rhs.turnID
            }
        }
        selectedTurnID = turns.first(where: { $0.turnID == previousTurnID })?.turnID ?? turns.first?.turnID
        let selectedTurnToolCalls = turns.first(where: { $0.turnID == selectedTurnID })?.toolCalls ?? []
        selectedToolCallID = selectedTurnToolCalls.first(where: { $0.callID == previousToolCallID })?.callID
            ?? selectedTurnToolCalls.first?.callID
        if showLoading {
            isLoading = false
        }
    }

    private func inspectorText(for turn: SessionTurnInspection?) -> String {
        guard let turn else { return "" }

        switch pane {
        case .timeline:
            return timelineText(for: turn)
        case .markdown:
            return turn.contextMarkdown
        case .rawContext:
            return turn.contextJSON
        case .toolCalls:
            return ""
        }
    }

    private var hasNextToolCallPage: Bool {
        guard let turn = selectedTurn else { return false }
        return (toolCallPageIndex + 1) * toolCallsPerPage < turn.toolCalls.count
    }

    private func toolCallsPagingLabel(for turn: SessionTurnInspection?) -> String {
        guard let turn else { return "0 / 0" }
        let maxPage = max(0, (turn.toolCalls.count - 1) / toolCallsPerPage)
        return "Page \(toolCallPageIndex + 1) / \(maxPage + 1)"
    }

    @ViewBuilder
    private func pagedTextPane(text: String) -> some View {
        let pages = paginate(text: text, charsPerPage: textCharsPerPage)
        let safePage = min(max(0, textPageIndex), max(0, pages.count - 1))

        VStack(spacing: 8) {
            HStack {
                Spacer()
                Text("Page \(safePage + 1) / \(max(1, pages.count))")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Button("Prev") {
                    if textPageIndex > 0 { textPageIndex -= 1 }
                }
                .disabled(textPageIndex == 0)

                Button("Next") {
                    if textPageIndex + 1 < pages.count { textPageIndex += 1 }
                }
                .disabled(textPageIndex + 1 >= pages.count)
            }

            ScrollView {
                Text(pages.isEmpty ? "" : pages[safePage])
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .textSelection(.enabled)
                    .padding(10)
            }
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.black.opacity(0.04))
            )
        }
    }

    private func toolCallDetailText(_ call: ToolCallData?) -> String {
        guard let call else {
            return "No tool call selected."
        }

        let output = call.output ?? "_No output captured_"
        return """
        # `\(call.name)`

        - Call ID: `\(call.callID)`
        - Started: `\(formatted(call.startedAt))`
        - Completed: `\(formatted(call.completedAt))`

        ## Arguments
        ```json
        \(call.arguments)
        ```

        ## Output
        ```text
        \(output)
        ```
        """
    }

    private func timelineText(for turn: SessionTurnInspection) -> String {
        struct Event {
            let timestamp: Date?
            let text: String
        }

        var events: [Event] = []
        events.append(Event(timestamp: turn.startedAt, text: "Turn started"))

        for call in turn.toolCalls {
            events.append(Event(
                timestamp: call.startedAt,
                text: "Tool call started: `\(call.name)` (`\(call.callID)`)"
            ))
            if call.completedAt != nil {
                events.append(Event(
                    timestamp: call.completedAt,
                    text: "Tool call output received: `\(call.name)` (`\(call.callID)`)"
                ))
            }
        }

        if turn.completedAt != nil {
            events.append(Event(timestamp: turn.completedAt, text: "Turn completed"))
        }

        let sorted = events.sorted { lhs, rhs in
            switch (lhs.timestamp, rhs.timestamp) {
            case let (l?, r?): return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.text < rhs.text
            }
        }

        var lines: [String] = []
        lines.append("# Turn \(turn.turnID)")
        lines.append("")
        lines.append("## Context Sent To Agent")
        lines.append("```markdown")
        lines.append(turn.contextMarkdown)
        lines.append("```")
        lines.append("")
        lines.append("## Chronological Events")

        for event in sorted {
            lines.append("- \(formatted(event.timestamp)) \(event.text)")
        }

        if let userMessage = turn.userMessage, !userMessage.isEmpty {
            lines.append("")
            lines.append("## User Message")
            lines.append("```text")
            lines.append(userMessage)
            lines.append("```")
        }

        if let assistantMessage = turn.assistantMessage, !assistantMessage.isEmpty {
            lines.append("")
            lines.append("## Assistant Message")
            lines.append("```text")
            lines.append(assistantMessage)
            lines.append("```")
        }

        return lines.joined(separator: "\n")
    }

    private func formatted(_ date: Date?) -> String {
        guard let date else { return "--:--:--" }
        return date.formatted(date: .omitted, time: .standard)
    }

    private func paginate(text: String, charsPerPage: Int) -> [String] {
        guard !text.isEmpty, charsPerPage > 0 else {
            return [""]
        }

        var pages: [String] = []
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: charsPerPage, limitedBy: text.endIndex) ?? text.endIndex
            pages.append(String(text[index..<next]))
            index = next
        }
        return pages
    }

}

private struct TokenPill: View {
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11, weight: .bold, design: .rounded))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(Color.white.opacity(0.08))
        )
    }
}

private struct TurnInspectionRow: View {
    let turn: SessionTurnInspection

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(turn.startedAt?.formatted(date: .abbreviated, time: .standard) ?? "Unknown time")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                Spacer()
                Text(turn.completedAt == nil ? "In progress" : "Done")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(turn.completedAt == nil ? Color.orange : .secondary)
            }
            Text(turn.userMessage ?? "No user message captured")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .lineLimit(2)
            HStack(spacing: 8) {
                if let model = turn.model {
                    Text(model)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(red: 0.62, green: 0.78, blue: 0.99))
                        .lineLimit(1)
                }
                Text("tools: \(turn.toolCalls.count)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Text("tokens: \(TokenFormatter.compact(turn.tokenDelta.totalTokens))")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Text(turn.turnID)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}
