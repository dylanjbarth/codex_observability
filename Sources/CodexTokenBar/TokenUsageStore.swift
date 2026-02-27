import AppKit
import Foundation

@MainActor
final class TokenUsageStore: ObservableObject {
    @Published private(set) var sessions: [SessionData] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastRefreshAt: Date?
    @Published private(set) var loadErrorMessage: String?
    @Published private(set) var isUsingCachedData = false

    @Published var codexHomePath: String {
        didSet {
            guard hasInitialized else { return }
            persistSettingsAndRefresh()
        }
    }

    @Published var includeArchived: Bool {
        didSet {
            guard hasInitialized else { return }
            persistSettingsAndRefresh()
        }
    }

    @Published var refreshIntervalSeconds: Double {
        didSet {
            guard hasInitialized else { return }
            let clamped = max(2, min(60, refreshIntervalSeconds))
            if clamped != refreshIntervalSeconds {
                refreshIntervalSeconds = clamped
                return
            }
            persistSettingsAndRefresh(restartTimer: true)
        }
    }

    private let defaults = UserDefaults.standard
    private let service = TokenUsageService()

    private var hasInitialized = false
    private var hasStarted = false
    private var refreshLoopTask: Task<Void, Never>?
    private var tokenDeltas: [TokenDeltaEntry] = []
    private var lastPersistedSignature = ""

    private static let cacheVersion = 1

    private enum Keys {
        static let codexHomePath = "codex_token_bar.codex_home_path"
        static let includeArchived = "codex_token_bar.include_archived"
        static let refreshIntervalSeconds = "codex_token_bar.refresh_interval_seconds"
    }

    private struct PersistedSession: Codable, Sendable {
        let id: String
        let filePath: String
        let startedAt: Date
        let lastUpdatedAt: Date
        let cwd: String?
        let finalTotals: TokenTotals

        init(from session: SessionData) {
            id = session.id
            filePath = session.fileURL.path
            startedAt = session.startedAt
            lastUpdatedAt = session.lastUpdatedAt
            cwd = session.cwd
            finalTotals = session.finalTotals
        }

        var asSessionData: SessionData {
            SessionData(
                id: id,
                fileURL: URL(filePath: filePath),
                startedAt: startedAt,
                lastUpdatedAt: lastUpdatedAt,
                cwd: cwd,
                finalTotals: finalTotals,
                snapshots: []
            )
        }
    }

    private struct PersistedUsageCache: Codable, Sendable {
        let version: Int
        let codexHomePath: String
        let includeArchived: Bool
        let savedAt: Date
        let lastRefreshAt: Date?
        let sessions: [PersistedSession]
        let tokenDeltas: [TokenDeltaEntry]
    }

    init() {
        let defaultHome = URL(filePath: NSHomeDirectory()).appending(path: ".codex").path

        codexHomePath = defaults.string(forKey: Keys.codexHomePath) ?? defaultHome
        includeArchived = defaults.object(forKey: Keys.includeArchived) as? Bool ?? false

        let interval = defaults.object(forKey: Keys.refreshIntervalSeconds) as? Double ?? 5
        refreshIntervalSeconds = max(2, min(60, interval))

        loadPersistedCacheIfAvailable()
        hasInitialized = true
    }

    deinit {
        refreshLoopTask?.cancel()
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        restartRefreshLoop()
        refreshNow()
    }

    func refreshNow() {
        Task {
            await refresh()
        }
    }

    func openSessionsDirectory() {
        let sessionsURL = URL(filePath: resolvedCodexHomePath).appending(path: "sessions", directoryHint: .isDirectory)
        NSWorkspace.shared.open(sessionsURL)
    }

    var activeSession: SessionData? {
        sessions.max { $0.lastUpdatedAt < $1.lastUpdatedAt }
    }

    var recentSessions: [SessionData] {
        Array(sessions.prefix(8))
    }

    var sessionChartData: [SessionData] {
        Array(sessions.prefix(14)).sorted { $0.startedAt < $1.startedAt }
    }

    var menuBarLabel: String {
        guard let activeSession else {
            return "-- tok"
        }

        return "\(TokenFormatter.compact(activeSession.finalTotals.totalTokens)) tok"
    }

    var sessionCount: Int {
        sessions.count
    }

    var todayTotalTokens: Int {
        let startOfDay = Calendar.autoupdatingCurrent.startOfDay(for: Date())
        return totals(since: startOfDay).totalTokens
    }

    var lastHourTokens: Int {
        totals(since: Date().addingTimeInterval(-3600)).totalTokens
    }

    var allTimeTokens: Int {
        sessions.reduce(into: 0) { partial, session in
            partial += session.finalTotals.totalTokens
        }
    }

    var activeSessionFreshnessText: String {
        guard let lastUpdate = activeSession?.lastUpdatedAt else {
            return "No active session"
        }

        let elapsed = Int(Date().timeIntervalSince(lastUpdate))
        if elapsed < 60 {
            return "Updated \(max(0, elapsed))s ago"
        }

        if elapsed < 3600 {
            return "Updated \(elapsed / 60)m ago"
        }

        return "Updated \(elapsed / 3600)h ago"
    }

    var lastRefreshText: String {
        guard let lastRefreshAt else {
            return "Waiting for first refresh"
        }

        let base = "Refreshed \(lastRefreshAt.formatted(date: .omitted, time: .shortened))"
        return isUsingCachedData ? "\(base) (cached)" : base
    }

    func buckets(for granularity: TimeGranularity) -> [TimeBucket] {
        let calendar = Calendar.autoupdatingCurrent
        var grouped: [Date: TokenTotals] = [:]

        for entry in tokenDeltas {
            guard let start = calendar.dateInterval(of: granularity.calendarComponent, for: entry.timestamp)?.start else {
                continue
            }

            var running = grouped[start] ?? .zero
            running.add(entry.totals)
            grouped[start] = running
        }

        guard let nowBucketStart = calendar.dateInterval(of: granularity.calendarComponent, for: Date())?.start else {
            return []
        }

        var result: [TimeBucket] = []
        for offset in stride(from: granularity.bucketCount - 1, through: 0, by: -1) {
            let bucketStart = granularity.offset(from: nowBucketStart, by: -offset, calendar: calendar)
            let totals = grouped[bucketStart] ?? .zero
            result.append(TimeBucket(start: bucketStart, totals: totals))
        }

        return result
    }

    private var resolvedCodexHomePath: String {
        let trimmed = codexHomePath.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? URL(filePath: NSHomeDirectory()).appending(path: ".codex").path : trimmed
    }

    private var cacheURL: URL {
        let appSupportRoot = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(filePath: NSHomeDirectory()).appending(path: "Library/Application Support")

        return appSupportRoot
            .appending(path: "CodexTokenBar", directoryHint: .isDirectory)
            .appending(path: "usage-cache-v1.json")
    }

    private func refresh() async {
        isLoading = true
        defer { isLoading = false }

        let codexPath = resolvedCodexHomePath
        let sessionsPath = URL(filePath: codexPath).appending(path: "sessions", directoryHint: .isDirectory).path

        guard FileManager.default.fileExists(atPath: sessionsPath) else {
            sessions = []
            tokenDeltas = []
            loadErrorMessage = "Could not find sessions folder at \(sessionsPath)"
            lastRefreshAt = Date()
            isUsingCachedData = false
            return
        }

        let snapshot = await service.load(
            config: LoaderConfig(
                codexHomePath: codexPath,
                includeArchived: includeArchived
            )
        )

        let freshSessions = snapshot.sessions.sorted { $0.startedAt > $1.startedAt }
        let freshDeltas = buildDeltas(from: freshSessions)

        sessions = freshSessions
        tokenDeltas = freshDeltas
        loadErrorMessage = nil
        lastRefreshAt = Date()
        isUsingCachedData = false

        persistUsageCacheIfNeeded()
    }

    private func buildDeltas(from sessions: [SessionData]) -> [TokenDeltaEntry] {
        var deltas: [TokenDeltaEntry] = []
        deltas.reserveCapacity(sessions.reduce(0) { $0 + $1.snapshots.count })

        for session in sessions {
            let sortedSnapshots = session.snapshots.sorted { $0.timestamp < $1.timestamp }
            var previous = TokenTotals.zero

            for snapshot in sortedSnapshots {
                let delta = snapshot.totals.delta(from: previous)
                previous = snapshot.totals

                guard delta.totalTokens > 0 else {
                    continue
                }

                deltas.append(TokenDeltaEntry(timestamp: snapshot.timestamp, totals: delta))
            }
        }

        return deltas.sorted { $0.timestamp < $1.timestamp }
    }

    private func totals(since start: Date) -> TokenTotals {
        var totals = TokenTotals.zero
        for entry in tokenDeltas where entry.timestamp >= start {
            totals.add(entry.totals)
        }
        return totals
    }

    private func persistSettingsAndRefresh(restartTimer: Bool = false) {
        defaults.set(codexHomePath, forKey: Keys.codexHomePath)
        defaults.set(includeArchived, forKey: Keys.includeArchived)
        defaults.set(refreshIntervalSeconds, forKey: Keys.refreshIntervalSeconds)

        loadPersistedCacheIfAvailable()

        if restartTimer {
            restartRefreshLoop()
        }

        refreshNow()
    }

    private func loadPersistedCacheIfAvailable() {
        let url = cacheURL
        guard let data = try? Data(contentsOf: url) else {
            return
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        guard let cached = try? decoder.decode(PersistedUsageCache.self, from: data) else {
            return
        }

        guard cached.version == Self.cacheVersion,
              cached.codexHomePath == resolvedCodexHomePath,
              cached.includeArchived == includeArchived
        else {
            return
        }

        sessions = cached.sessions.map(\.asSessionData).sorted { $0.startedAt > $1.startedAt }
        tokenDeltas = cached.tokenDeltas.sorted { $0.timestamp < $1.timestamp }
        lastRefreshAt = cached.lastRefreshAt
        isUsingCachedData = !(sessions.isEmpty && tokenDeltas.isEmpty)

        lastPersistedSignature = signatureForCurrentState()
    }

    private func persistUsageCacheIfNeeded() {
        let signature = signatureForCurrentState()
        guard signature != lastPersistedSignature else {
            return
        }

        lastPersistedSignature = signature

        let payload = PersistedUsageCache(
            version: Self.cacheVersion,
            codexHomePath: resolvedCodexHomePath,
            includeArchived: includeArchived,
            savedAt: Date(),
            lastRefreshAt: lastRefreshAt,
            sessions: sessions.map(PersistedSession.init(from:)),
            tokenDeltas: tokenDeltas
        )

        let outputURL = cacheURL

        Task.detached(priority: .utility) {
            do {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                let data = try encoder.encode(payload)
                try FileManager.default.createDirectory(
                    at: outputURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: outputURL, options: .atomic)
            } catch {
                // Ignore cache write failures; live calculations still work.
            }
        }
    }

    private func signatureForCurrentState() -> String {
        let latestSession = sessions.first?.lastUpdatedAt.timeIntervalSince1970 ?? 0
        let totalTokens = sessions.reduce(0) { $0 + $1.finalTotals.totalTokens }
        let refreshStamp = Int((lastRefreshAt ?? .distantPast).timeIntervalSince1970)
        return "\(sessions.count)|\(tokenDeltas.count)|\(totalTokens)|\(Int(latestSession))|\(refreshStamp)|\(resolvedCodexHomePath)|\(includeArchived)"
    }

    private func restartRefreshLoop() {
        refreshLoopTask?.cancel()

        guard hasStarted else {
            return
        }

        refreshLoopTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let waitSeconds = max(2, self.refreshIntervalSeconds)
                let nanoseconds = UInt64(waitSeconds * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanoseconds)
                await self.refresh()
            }
        }
    }
}
