import Foundation

actor TokenUsageService {
    private let maxToolOutputChars = 20_000

    private struct SessionTurnSummary {
        let turnID: String
        var startedAt: Date? = nil
        var completedAt: Date? = nil
        var model: String? = nil
    }

    private struct MutableTurnInspection {
        let turnID: String
        var startedAt: Date? = nil
        var completedAt: Date? = nil
        var contextPayload: [String: Any]? = nil
        var userMessage: String? = nil
        var assistantMessage: String? = nil
        var toolCalls: [ToolCallData] = []
        var toolCallIndexByID: [String: Int] = [:]
    }

    private struct TokenPoint {
        let timestamp: Date
        let totals: TokenTotals
    }

    private struct FileSignature: Equatable {
        let modifiedAt: TimeInterval
        let size: Int64
    }

    private struct CachedParse {
        let signature: FileSignature
        let session: SessionData?
    }

    private var cache: [URL: CachedParse] = [:]
    private let fileManager = FileManager.default

    private let isoWithFractions: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private let isoBasic: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    func load(
        config: LoaderConfig,
        onPartialUpdate: (@Sendable (UsageSnapshot, Int, Int) async -> Void)? = nil
    ) async -> UsageSnapshot {
        let files = discoverFiles(config: config)
        var sessions: [SessionData] = []
        var liveFiles = Set<URL>()
        var processedCount = 0

        for file in files {
            liveFiles.insert(file)
            processedCount += 1

            guard let signature = signature(for: file) else {
                continue
            }

            if let cached = cache[file], cached.signature == signature {
                if let session = cached.session {
                    sessions.append(session)
                }
                continue
            }

            let parsed = parseSessionFile(file)
            cache[file] = CachedParse(signature: signature, session: parsed)

            if let parsed {
                sessions.append(parsed)
            }

            if let onPartialUpdate,
               shouldEmitPartialUpdate(processedCount: processedCount, totalFileCount: files.count) {
                let partialSessions = sessions.sorted { $0.lastUpdatedAt > $1.lastUpdatedAt }
                await onPartialUpdate(UsageSnapshot(sessions: partialSessions), processedCount, files.count)
            }
        }

        for cachedFile in cache.keys where !liveFiles.contains(cachedFile) {
            cache.removeValue(forKey: cachedFile)
        }

        sessions.sort { $0.lastUpdatedAt > $1.lastUpdatedAt }
        return UsageSnapshot(sessions: sessions)
    }

    func loadTurnInspections(file: URL) -> [SessionTurnInspection] {
        var turnsByID: [String: MutableTurnInspection] = [:]
        var turnOrder: [String] = []
        var activeTurnID: String?
        var tokenPoints: [TokenPoint] = []

        for line in readJSONLines(from: file) {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let type = object["type"] as? String
            else {
                continue
            }

            let recordTimestamp = parseDate(object["timestamp"] as? String)

            if type == "event_msg",
               let payload = object["payload"] as? [String: Any],
               let payloadType = payload["type"] as? String {
                if payloadType == "token_count",
                   let info = payload["info"] as? [String: Any],
                   let totalsObject = info["total_token_usage"] as? [String: Any] {
                    let payloadTimestamp = payload["timestamp"] as? String
                    guard let tokenTimestamp = recordTimestamp ?? parseDate(payloadTimestamp) else {
                        continue
                    }
                    tokenPoints.append(TokenPoint(timestamp: tokenTimestamp, totals: TokenTotals(dictionary: totalsObject)))
                    continue
                }

                if payloadType == "task_started",
                   let turnID = payload["turn_id"] as? String {
                    activeTurnID = turnID
                    var turn = turnsByID[turnID] ?? MutableTurnInspection(turnID: turnID)
                    if turnsByID[turnID] == nil {
                        turnOrder.append(turnID)
                    }
                    if turn.startedAt == nil {
                        turn.startedAt = recordTimestamp
                    }
                    turnsByID[turnID] = turn
                    continue
                }

                if payloadType == "task_complete",
                   let turnID = payload["turn_id"] as? String {
                    var turn = turnsByID[turnID] ?? MutableTurnInspection(turnID: turnID)
                    if turnsByID[turnID] == nil {
                        turnOrder.append(turnID)
                    }
                    turn.completedAt = recordTimestamp
                    turnsByID[turnID] = turn
                    if activeTurnID == turnID {
                        activeTurnID = nil
                    }
                    continue
                }

                if payloadType == "user_message",
                   let message = payload["message"] as? String,
                   let turnID = activeTurnID {
                    var turn = turnsByID[turnID] ?? MutableTurnInspection(turnID: turnID)
                    if turnsByID[turnID] == nil {
                        turnOrder.append(turnID)
                    }
                    if turn.userMessage == nil {
                        turn.userMessage = message
                    }
                    turnsByID[turnID] = turn
                    continue
                }
            }

            if type == "turn_context",
               let payload = object["payload"] as? [String: Any],
               let turnID = payload["turn_id"] as? String {
                var turn = turnsByID[turnID] ?? MutableTurnInspection(turnID: turnID)
                if turnsByID[turnID] == nil {
                    turnOrder.append(turnID)
                }
                turn.contextPayload = payload
                let payloadTimestamp = payload["timestamp"] as? String
                if turn.startedAt == nil {
                    turn.startedAt = recordTimestamp ?? parseDate(payloadTimestamp)
                }
                turnsByID[turnID] = turn
                continue
            }

            if type == "response_item",
               let payload = object["payload"] as? [String: Any],
               let payloadType = payload["type"] as? String {
                if payloadType == "function_call",
                   let turnID = activeTurnID {
                    let name = payload["name"] as? String ?? "unknown"
                    let callID = payload["call_id"] as? String ?? UUID().uuidString
                    let args = payload["arguments"] as? String ?? ""
                    var turn = turnsByID[turnID] ?? MutableTurnInspection(turnID: turnID)
                    if turnsByID[turnID] == nil {
                        turnOrder.append(turnID)
                    }
                    let call = ToolCallData(
                        name: name,
                        callID: callID,
                        arguments: args,
                        output: nil,
                        startedAt: recordTimestamp,
                        completedAt: nil
                    )
                    turn.toolCallIndexByID[callID] = turn.toolCalls.count
                    turn.toolCalls.append(call)
                    turnsByID[turnID] = turn
                    continue
                }

                if payloadType == "function_call_output",
                   let turnID = activeTurnID,
                   let callID = payload["call_id"] as? String {
                    let output = payload["output"] as? String
                    var turn = turnsByID[turnID] ?? MutableTurnInspection(turnID: turnID)
                    if turnsByID[turnID] == nil {
                        turnOrder.append(turnID)
                    }
                    if let index = turn.toolCallIndexByID[callID], index < turn.toolCalls.count {
                        let existing = turn.toolCalls[index]
                        turn.toolCalls[index] = ToolCallData(
                            name: existing.name,
                            callID: existing.callID,
                            arguments: existing.arguments,
                            output: truncateLargeText(output),
                            startedAt: existing.startedAt,
                            completedAt: recordTimestamp
                        )
                    }
                    turnsByID[turnID] = turn
                    continue
                }

                if payloadType == "message",
                   let role = payload["role"] as? String,
                   role == "assistant",
                   let content = payload["content"] as? [[String: Any]],
                   let turnID = activeTurnID {
                    let texts = content.compactMap { item -> String? in
                        guard let text = item["text"] as? String else { return nil }
                        return text
                    }
                    let message = texts.joined(separator: "\n\n")
                    var turn = turnsByID[turnID] ?? MutableTurnInspection(turnID: turnID)
                    if turnsByID[turnID] == nil {
                        turnOrder.append(turnID)
                    }
                    if !message.isEmpty {
                        turn.assistantMessage = message
                    }
                    turnsByID[turnID] = turn
                    continue
                }
            }
        }

        let sortedTokenPoints = tokenPoints.sorted { $0.timestamp < $1.timestamp }

        let turns: [SessionTurnInspection] = turnOrder.compactMap { turnID in
            guard let turn = turnsByID[turnID] else {
                return nil
            }

            let payload = turn.contextPayload ?? ["turn_id": turn.turnID]
            let contextJSON = prettyJSONString(from: payload)
            let contextMarkdown = markdownForContext(payload: payload)
            let tokenDelta = tokenDeltaForTurn(turn, tokenPoints: sortedTokenPoints, turnsByID: turnsByID)

            return SessionTurnInspection(
                turnID: turn.turnID,
                model: payload["model"] as? String,
                startedAt: turn.startedAt,
                completedAt: turn.completedAt,
                contextJSON: contextJSON,
                contextMarkdown: contextMarkdown,
                toolCalls: turn.toolCalls,
                userMessage: turn.userMessage,
                assistantMessage: turn.assistantMessage,
                tokenDelta: tokenDelta
            )
        }

        return turns
    }

    private func discoverFiles(config: LoaderConfig) -> [URL] {
        var roots: [URL] = []
        let base = URL(fileURLWithPath: config.codexHomePath, isDirectory: true)
        roots.append(base.appendingPathComponent("sessions", isDirectory: true))

        if config.includeArchived {
            roots.append(base.appendingPathComponent("archived_sessions", isDirectory: true))
        }

        var results: [(file: URL, modifiedAt: Date)] = []
        for root in roots {
            guard fileManager.fileExists(atPath: root.path),
                  let enumerator = fileManager.enumerator(
                    at: root,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                  )
            else {
                continue
            }

            for case let file as URL in enumerator {
                guard file.pathExtension == "jsonl" else {
                    continue
                }

                if let values = try? file.resourceValues(forKeys: [.isRegularFileKey]),
                   values.isRegularFile == true {
                    let modifiedAt = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                    results.append((file: file, modifiedAt: modifiedAt))
                }
            }
        }

        return results
            .sorted { lhs, rhs in
                if lhs.modifiedAt == rhs.modifiedAt {
                    return lhs.file.path > rhs.file.path
                }
                return lhs.modifiedAt > rhs.modifiedAt
            }
            .map(\.file)
    }

    private func shouldEmitPartialUpdate(processedCount: Int, totalFileCount: Int) -> Bool {
        guard processedCount < totalFileCount else {
            return false
        }

        if processedCount <= 3 {
            return true
        }

        return processedCount % 12 == 0
    }

    private func signature(for file: URL) -> FileSignature? {
        guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let modifiedAt = values.contentModificationDate
        else {
            return nil
        }

        return FileSignature(
            modifiedAt: modifiedAt.timeIntervalSinceReferenceDate,
            size: Int64(values.fileSize ?? 0)
        )
    }

    private func parseSessionFile(_ file: URL) -> SessionData? {
        var sessionID = file.deletingPathExtension().lastPathComponent
        var sessionName: String?
        var startedAt: Date?
        var cwd: String?
        var modelProvider: String?
        var snapshots: [TokenSnapshot] = []
        var firstTokenAt: Date?
        var lastTokenAt: Date?
        var maxTotals = TokenTotals.zero
        var latestRateLimitSnapshot: SessionRateLimitSnapshot?
        var turnsByID: [String: SessionTurnSummary] = [:]
        var turnOrder: [String] = []
        var tokenPoints: [TokenPoint] = []

        for line in readJSONLines(from: file) {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let type = object["type"] as? String
            else {
                continue
            }

            let recordTimestamp = parseDate(object["timestamp"] as? String)

            if type == "session_meta" {
                guard let payload = object["payload"] as? [String: Any] else {
                    continue
                }

                if let id = payload["id"] as? String {
                    sessionID = id
                }

                if let rawCwd = payload["cwd"] as? String {
                    cwd = rawCwd
                }

                if let rawProvider = payload["model_provider"] as? String {
                    modelProvider = rawProvider
                }

                if startedAt == nil {
                    startedAt = parseDate(payload["timestamp"] as? String) ?? recordTimestamp
                }
                continue
            }

            if type == "event_msg",
               let payload = object["payload"] as? [String: Any],
               let payloadType = payload["type"] as? String {
                if payloadType == "user_message",
                   sessionName == nil,
                   let message = payload["message"] as? String {
                    sessionName = candidateSessionName(from: message)
                    continue
                }

                if payloadType == "task_started",
                   let turnID = payload["turn_id"] as? String {
                    var turn = turnsByID[turnID] ?? SessionTurnSummary(turnID: turnID)
                    if turnsByID[turnID] == nil {
                        turnOrder.append(turnID)
                    }
                    if turn.startedAt == nil {
                        turn.startedAt = recordTimestamp
                    }
                    turnsByID[turnID] = turn
                    continue
                }

                if payloadType == "task_complete",
                   let turnID = payload["turn_id"] as? String {
                    var turn = turnsByID[turnID] ?? SessionTurnSummary(turnID: turnID)
                    if turnsByID[turnID] == nil {
                        turnOrder.append(turnID)
                    }
                    turn.completedAt = recordTimestamp
                    turnsByID[turnID] = turn
                    continue
                }

                if payloadType == "token_count" {
                    latestRateLimitSnapshot = parseRateLimitSnapshot(from: payload["rate_limits"] as? [String: Any])

                    guard let info = payload["info"] as? [String: Any],
                          let totalsObject = info["total_token_usage"] as? [String: Any]
                    else {
                        continue
                    }

                    let totals = TokenTotals(dictionary: totalsObject)
                    let payloadTimestamp = payload["timestamp"] as? String
                    let snapshotTime = recordTimestamp ?? parseDate(payloadTimestamp)

                    guard let snapshotTime else {
                        continue
                    }

                    snapshots.append(TokenSnapshot(timestamp: snapshotTime, totals: totals))
                    tokenPoints.append(TokenPoint(timestamp: snapshotTime, totals: totals))

                    if let earliest = firstTokenAt {
                        firstTokenAt = min(earliest, snapshotTime)
                    } else {
                        firstTokenAt = snapshotTime
                    }

                    if let latest = lastTokenAt {
                        lastTokenAt = max(latest, snapshotTime)
                    } else {
                        lastTokenAt = snapshotTime
                    }

                    if totals.totalTokens >= maxTotals.totalTokens {
                        maxTotals = totals
                    }
                }
            }

            if type == "response_item",
               let payload = object["payload"] as? [String: Any],
               payload["type"] as? String == "message",
               payload["role"] as? String == "user",
               sessionName == nil,
               let content = payload["content"] as? [[String: Any]],
               let message = extractText(from: content) {
                sessionName = candidateSessionName(from: message)
            }

            if type == "turn_context",
               let payload = object["payload"] as? [String: Any],
               let turnID = payload["turn_id"] as? String {
                var turn = turnsByID[turnID] ?? SessionTurnSummary(turnID: turnID)
                if turnsByID[turnID] == nil {
                    turnOrder.append(turnID)
                }
                turn.model = payload["model"] as? String
                let payloadTimestamp = payload["timestamp"] as? String
                if turn.startedAt == nil {
                    turn.startedAt = recordTimestamp ?? parseDate(payloadTimestamp)
                }
                turnsByID[turnID] = turn
            }
        }

        if snapshots.isEmpty && startedAt == nil {
            return nil
        }

        let sorted = snapshots.sorted {
            if $0.timestamp == $1.timestamp {
                return $0.totals.totalTokens < $1.totals.totalTokens
            }
            return $0.timestamp < $1.timestamp
        }

        var deduped: [TokenSnapshot] = []
        deduped.reserveCapacity(sorted.count)

        for snapshot in sorted {
            if let last = deduped.last, last.timestamp == snapshot.timestamp {
                if snapshot.totals.totalTokens >= last.totals.totalTokens {
                    deduped[deduped.count - 1] = snapshot
                }
            } else {
                deduped.append(snapshot)
            }
        }

        if maxTotals.totalTokens == 0,
           let best = deduped.max(by: { $0.totals.totalTokens < $1.totals.totalTokens }) {
            maxTotals = best.totals
        }

        let fallbackDate = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
        let sessionStart = startedAt ?? firstTokenAt ?? fallbackDate
        let sessionLastUpdate = lastTokenAt ?? sessionStart
        let modelUsages = aggregateModelUsage(
            turnOrder: turnOrder,
            turnsByID: turnsByID,
            tokenPoints: tokenPoints.sorted { $0.timestamp < $1.timestamp }
        )
        let dominantModel = modelUsages.max { lhs, rhs in
            lhs.totals.totalTokens < rhs.totals.totalTokens
        }?.model

        return SessionData(
            id: sessionID,
            name: sessionName,
            fileURL: file,
            startedAt: sessionStart,
            lastUpdatedAt: sessionLastUpdate,
            cwd: cwd,
            modelProvider: modelProvider,
            dominantModel: dominantModel,
            modelUsages: modelUsages,
            latestRateLimitSnapshot: latestRateLimitSnapshot,
            finalTotals: maxTotals,
            snapshots: deduped
        )
    }

    private func readJSONLines(from file: URL) -> [Data] {
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            return []
        }

        defer {
            try? handle.close()
        }

        var buffer = Data()
        var lines: [Data] = []
        let newline = Data([0x0A])

        while true {
            let chunk: Data
            do {
                chunk = try handle.read(upToCount: 64 * 1024) ?? Data()
            } catch {
                break
            }

            if chunk.isEmpty {
                break
            }

            buffer.append(chunk)

            while let newlineRange = buffer.range(of: newline) {
                let line = buffer.subdata(in: buffer.startIndex..<newlineRange.lowerBound)
                if !line.isEmpty {
                    lines.append(line)
                }
                buffer.removeSubrange(buffer.startIndex..<newlineRange.upperBound)
            }
        }

        if !buffer.isEmpty {
            lines.append(buffer)
        }

        return lines
    }

    private func parseDate(_ raw: String?) -> Date? {
        guard let raw else {
            return nil
        }

        if let parsed = isoWithFractions.date(from: raw) {
            return parsed
        }

        return isoBasic.date(from: raw)
    }

    private func parseRateLimitSnapshot(from payload: [String: Any]?) -> SessionRateLimitSnapshot? {
        guard let payload else {
            return nil
        }

        let credits = payload["credits"] as? [String: Any]
        let balance: Double?
        switch credits?["balance"] {
        case let value as Double:
            balance = value
        case let value as NSNumber:
            balance = value.doubleValue
        default:
            balance = nil
        }

        return SessionRateLimitSnapshot(
            planType: payload["plan_type"] as? String,
            hasCredits: credits?["has_credits"] as? Bool,
            creditsUnlimited: credits?["unlimited"] as? Bool,
            creditBalance: balance
        )
    }

    private func aggregateModelUsage(
        turnOrder: [String],
        turnsByID: [String: SessionTurnSummary],
        tokenPoints: [TokenPoint]
    ) -> [SessionModelUsage] {
        guard !turnOrder.isEmpty, !tokenPoints.isEmpty else {
            return []
        }

        var grouped: [String: TokenTotals] = [:]

        for turnID in turnOrder {
            guard let turn = turnsByID[turnID] else {
                continue
            }

            let model = turn.model ?? "unknown"
            let delta = tokenDeltaForSessionTurn(turn, tokenPoints: tokenPoints, turnsByID: turnsByID)
            guard delta.totalTokens > 0 else {
                continue
            }

            var running = grouped[model] ?? .zero
            running.add(delta)
            grouped[model] = running
        }

        return grouped
            .map { SessionModelUsage(model: $0.key, totals: $0.value) }
            .sorted { lhs, rhs in
                if lhs.totals.totalTokens == rhs.totals.totalTokens {
                    return lhs.model < rhs.model
                }
                return lhs.totals.totalTokens > rhs.totals.totalTokens
            }
    }

    private func prettyJSONString(from object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }

        return text
    }

    private func markdownForContext(payload: [String: Any]) -> String {
        let turnID = payload["turn_id"] as? String ?? "unknown"
        let model = payload["model"] as? String ?? "unknown"
        let cwd = payload["cwd"] as? String ?? "unknown"
        let currentDate = payload["current_date"] as? String ?? "unknown"
        let timezone = payload["timezone"] as? String ?? "unknown"
        let effort = payload["effort"] as? String ?? "unknown"
        let personality = payload["personality"] as? String ?? "unknown"
        let summary = payload["summary"] as? String ?? "unknown"
        let approvalPolicy = payload["approval_policy"] as? String ?? "unknown"
        let collaborationMode = prettyJSONString(from: payload["collaboration_mode"] ?? [:])
        let sandboxPolicy = prettyJSONString(from: payload["sandbox_policy"] ?? [:])
        let truncationPolicy = prettyJSONString(from: payload["truncation_policy"] ?? [:])
        let developerInstructions = payload["developer_instructions"] as? String ?? ""
        let userInstructions = payload["user_instructions"] as? String ?? ""

        return """
        # Turn \(turnID)

        ## Runtime
        - Model: `\(model)`
        - CWD: `\(cwd)`
        - Date: `\(currentDate)` (`\(timezone)`)
        - Effort: `\(effort)`
        - Personality: `\(personality)`
        - Summary mode: `\(summary)`
        - Approval policy: `\(approvalPolicy)`

        ## Collaboration Mode
        ```json
        \(collaborationMode)
        ```

        ## Sandbox Policy
        ```json
        \(sandboxPolicy)
        ```

        ## Truncation Policy
        ```json
        \(truncationPolicy)
        ```

        ## Developer Instructions
        ```text
        \(developerInstructions)
        ```

        ## User Instructions
        ```text
        \(userInstructions)
        ```
        """
    }

    private func extractText(from content: [[String: Any]]) -> String? {
        let chunks = content.compactMap { item -> String? in
            guard let text = item["text"] as? String else {
                return nil
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        guard !chunks.isEmpty else {
            return nil
        }

        return chunks.joined(separator: "\n")
    }

    private func candidateSessionName(from message: String) -> String? {
        let lines = message
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let ignoredPrefixes = [
            "# AGENTS.md instructions",
            "<INSTRUCTIONS>",
            "</INSTRUCTIONS>",
            "<environment_context>",
            "</environment_context>",
            "--- project-doc ---",
            "<permissions instructions>",
            "</permissions instructions>"
        ]

        for line in lines {
            if ignoredPrefixes.contains(where: { line.hasPrefix($0) }) {
                continue
            }

            if line.hasPrefix("<") && line.hasSuffix(">") {
                continue
            }

            if line.hasPrefix("## ") || line.hasPrefix("- ") || line.hasPrefix("```") {
                continue
            }

            let sanitized = line.replacingOccurrences(of: "`", with: "")
            guard sanitized.count >= 6 else {
                continue
            }

            if sanitized.count <= 88 {
                return sanitized
            }

            let index = sanitized.index(sanitized.startIndex, offsetBy: 88)
            return String(sanitized[..<index]) + "..."
        }

        return nil
    }

    private func cleanSessionName(from message: String) -> String {
        candidateSessionName(from: message) ?? "Untitled session"
    }

    private func truncateLargeText(_ value: String?) -> String? {
        guard let value else {
            return nil
        }

        guard value.count > maxToolOutputChars else {
            return value
        }

        let index = value.index(value.startIndex, offsetBy: maxToolOutputChars)
        return String(value[..<index]) + "\n... [truncated at \(maxToolOutputChars) chars]"
    }

    private func tokenDeltaForTurn(
        _ turn: MutableTurnInspection,
        tokenPoints: [TokenPoint],
        turnsByID: [String: MutableTurnInspection]
    ) -> TokenTotals {
        guard let start = turn.startedAt else {
            return .zero
        }

        let end = turn.completedAt ?? nextTurnStart(after: start, turnsByID: turnsByID) ?? Date()
        guard end >= start else {
            return .zero
        }

        var baseline = TokenTotals.zero
        var peak = TokenTotals.zero
        var foundInWindow = false

        for point in tokenPoints {
            if point.timestamp <= start {
                baseline = point.totals
                continue
            }
            if point.timestamp > end {
                break
            }

            foundInWindow = true
            if point.totals.totalTokens >= peak.totalTokens {
                peak = point.totals
            }
        }

        guard foundInWindow else {
            return .zero
        }

        return peak.delta(from: baseline)
    }

    private func tokenDeltaForSessionTurn(
        _ turn: SessionTurnSummary,
        tokenPoints: [TokenPoint],
        turnsByID: [String: SessionTurnSummary]
    ) -> TokenTotals {
        guard let start = turn.startedAt else {
            return .zero
        }

        let end = turn.completedAt ?? nextSessionTurnStart(after: start, turnsByID: turnsByID) ?? Date()
        guard end >= start else {
            return .zero
        }

        var baseline = TokenTotals.zero
        var peak = TokenTotals.zero
        var foundInWindow = false

        for point in tokenPoints {
            if point.timestamp <= start {
                baseline = point.totals
                continue
            }
            if point.timestamp > end {
                break
            }

            foundInWindow = true
            if point.totals.totalTokens >= peak.totalTokens {
                peak = point.totals
            }
        }

        guard foundInWindow else {
            return .zero
        }

        return peak.delta(from: baseline)
    }

    private func nextTurnStart(after date: Date, turnsByID: [String: MutableTurnInspection]) -> Date? {
        let starts = turnsByID.values.compactMap(\.startedAt).filter { $0 > date }
        return starts.min()
    }

    private func nextSessionTurnStart(after date: Date, turnsByID: [String: SessionTurnSummary]) -> Date? {
        let starts = turnsByID.values.compactMap(\.startedAt).filter { $0 > date }
        return starts.min()
    }
}
