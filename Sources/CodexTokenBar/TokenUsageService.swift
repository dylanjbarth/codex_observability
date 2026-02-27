import Foundation

actor TokenUsageService {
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

    func load(config: LoaderConfig) -> UsageSnapshot {
        let files = discoverFiles(config: config)
        var sessions: [SessionData] = []
        var liveFiles = Set<URL>()

        for file in files {
            liveFiles.insert(file)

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
        }

        for cachedFile in cache.keys where !liveFiles.contains(cachedFile) {
            cache.removeValue(forKey: cachedFile)
        }

        sessions.sort { $0.startedAt > $1.startedAt }
        return UsageSnapshot(sessions: sessions)
    }

    private func discoverFiles(config: LoaderConfig) -> [URL] {
        var roots: [URL] = []
        let base = URL(fileURLWithPath: config.codexHomePath, isDirectory: true)
        roots.append(base.appendingPathComponent("sessions", isDirectory: true))

        if config.includeArchived {
            roots.append(base.appendingPathComponent("archived_sessions", isDirectory: true))
        }

        var results: [URL] = []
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
                    results.append(file)
                }
            }
        }

        return results.sorted { $0.path < $1.path }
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
        var startedAt: Date?
        var cwd: String?
        var snapshots: [TokenSnapshot] = []
        var firstTokenAt: Date?
        var lastTokenAt: Date?
        var maxTotals = TokenTotals.zero

        readJSONLines(from: file) { line in
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let type = object["type"] as? String
            else {
                return
            }

            let recordTimestamp = parseDate(object["timestamp"] as? String)

            if type == "session_meta" {
                guard let payload = object["payload"] as? [String: Any] else {
                    return
                }

                if let id = payload["id"] as? String {
                    sessionID = id
                }

                if let rawCwd = payload["cwd"] as? String {
                    cwd = rawCwd
                }

                if startedAt == nil {
                    startedAt = parseDate(payload["timestamp"] as? String) ?? recordTimestamp
                }
                return
            }

            guard type == "event_msg",
                  let payload = object["payload"] as? [String: Any],
                  payload["type"] as? String == "token_count",
                  let info = payload["info"] as? [String: Any],
                  let totalsObject = info["total_token_usage"] as? [String: Any]
            else {
                return
            }

            let totals = TokenTotals(dictionary: totalsObject)
            let snapshotTime = recordTimestamp ?? parseDate(payload["timestamp"] as? String)

            guard let snapshotTime else {
                return
            }

            snapshots.append(TokenSnapshot(timestamp: snapshotTime, totals: totals))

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

        return SessionData(
            id: sessionID,
            fileURL: file,
            startedAt: sessionStart,
            lastUpdatedAt: sessionLastUpdate,
            cwd: cwd,
            finalTotals: maxTotals,
            snapshots: deduped
        )
    }

    private func readJSONLines(from file: URL, handler: (Data) -> Void) {
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            return
        }

        defer {
            try? handle.close()
        }

        var buffer = Data()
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
                    handler(line)
                }
                buffer.removeSubrange(buffer.startIndex..<newlineRange.upperBound)
            }
        }

        if !buffer.isEmpty {
            handler(buffer)
        }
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
}
