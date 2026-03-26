import Foundation

enum TimeGranularity: String, CaseIterable, Identifiable {
    case hour
    case day
    case week

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hour: return "Hour"
        case .day: return "Day"
        case .week: return "Week"
        }
    }

    var calendarComponent: Calendar.Component {
        switch self {
        case .hour: return .hour
        case .day: return .day
        case .week: return .weekOfYear
        }
    }

    var bucketCount: Int {
        switch self {
        case .hour: return 24
        case .day: return 30
        case .week: return 12
        }
    }

    func offset(from date: Date, by value: Int, calendar: Calendar) -> Date {
        switch self {
        case .hour:
            return calendar.date(byAdding: .hour, value: value, to: date) ?? date
        case .day:
            return calendar.date(byAdding: .day, value: value, to: date) ?? date
        case .week:
            return calendar.date(byAdding: .weekOfYear, value: value, to: date) ?? date
        }
    }

    var axisFormatStyle: Date.FormatStyle {
        switch self {
        case .hour:
            return .dateTime.hour()
        case .day:
            return .dateTime.month(.abbreviated).day()
        case .week:
            return .dateTime.month(.abbreviated).day()
        }
    }
}

struct TokenTotals: Sendable, Hashable, Codable {
    var totalTokens: Int
    var inputTokens: Int
    var outputTokens: Int
    var cachedInputTokens: Int
    var reasoningOutputTokens: Int

    static let zero = TokenTotals(
        totalTokens: 0,
        inputTokens: 0,
        outputTokens: 0,
        cachedInputTokens: 0,
        reasoningOutputTokens: 0
    )

    init(
        totalTokens: Int,
        inputTokens: Int,
        outputTokens: Int,
        cachedInputTokens: Int,
        reasoningOutputTokens: Int
    ) {
        self.totalTokens = max(0, totalTokens)
        self.inputTokens = max(0, inputTokens)
        self.outputTokens = max(0, outputTokens)
        self.cachedInputTokens = max(0, cachedInputTokens)
        self.reasoningOutputTokens = max(0, reasoningOutputTokens)
    }

    init(dictionary: [String: Any]) {
        self.init(
            totalTokens: Self.coerceInt(dictionary["total_tokens"]),
            inputTokens: Self.coerceInt(dictionary["input_tokens"]),
            outputTokens: Self.coerceInt(dictionary["output_tokens"]),
            cachedInputTokens: Self.coerceInt(dictionary["cached_input_tokens"]),
            reasoningOutputTokens: Self.coerceInt(dictionary["reasoning_output_tokens"])
        )
    }

    mutating func add(_ other: TokenTotals) {
        totalTokens += other.totalTokens
        inputTokens += other.inputTokens
        outputTokens += other.outputTokens
        cachedInputTokens += other.cachedInputTokens
        reasoningOutputTokens += other.reasoningOutputTokens
    }

    func delta(from previous: TokenTotals) -> TokenTotals {
        TokenTotals(
            totalTokens: max(0, totalTokens - previous.totalTokens),
            inputTokens: max(0, inputTokens - previous.inputTokens),
            outputTokens: max(0, outputTokens - previous.outputTokens),
            cachedInputTokens: max(0, cachedInputTokens - previous.cachedInputTokens),
            reasoningOutputTokens: max(0, reasoningOutputTokens - previous.reasoningOutputTokens)
        )
    }

    private static func coerceInt(_ value: Any?) -> Int {
        switch value {
        case let v as Int:
            return v
        case let v as Double:
            return Int(v)
        case let v as NSNumber:
            return v.intValue
        default:
            return 0
        }
    }
}

struct TokenSnapshot: Sendable, Hashable, Codable {
    let timestamp: Date
    let totals: TokenTotals
}

struct SessionModelUsage: Identifiable, Sendable, Hashable, Codable {
    let model: String
    let totals: TokenTotals

    var id: String { model }
}

struct SessionRateLimitSnapshot: Sendable, Hashable, Codable {
    let planType: String?
    let hasCredits: Bool?
    let creditsUnlimited: Bool?
    let creditBalance: Double?
}

struct ToolCallData: Sendable, Hashable {
    let name: String
    let callID: String
    let arguments: String
    let output: String?
    let startedAt: Date?
    let completedAt: Date?
}

struct SessionTurnInspection: Identifiable, Sendable, Hashable {
    let turnID: String
    let model: String?
    let startedAt: Date?
    let completedAt: Date?
    let contextJSON: String
    let contextMarkdown: String
    let toolCalls: [ToolCallData]
    let userMessage: String?
    let assistantMessage: String?
    let tokenDelta: TokenTotals

    var id: String { turnID }
}

struct SessionData: Identifiable, Sendable, Hashable, Codable {
    let id: String
    let name: String?
    let fileURL: URL
    let startedAt: Date
    let lastUpdatedAt: Date
    let cwd: String?
    let modelProvider: String?
    let dominantModel: String?
    let modelUsages: [SessionModelUsage]
    let latestRateLimitSnapshot: SessionRateLimitSnapshot?
    let finalTotals: TokenTotals
    let snapshots: [TokenSnapshot]
}

struct TimeBucket: Identifiable, Sendable, Hashable {
    var id: Date { start }
    let start: Date
    let totals: TokenTotals
}

struct TokenDeltaEntry: Sendable, Hashable, Codable {
    let timestamp: Date
    let totals: TokenTotals
}

struct UsageSnapshot: Sendable {
    let sessions: [SessionData]
}

struct LoaderConfig: Sendable {
    let codexHomePath: String
    let includeArchived: Bool
}
