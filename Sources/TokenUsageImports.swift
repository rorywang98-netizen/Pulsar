import Foundation

/// A local, immutable-by-scan supplement. One source and one calendar date
/// address exactly one set of pre-reconciled aggregates. No credentials,
/// conversation bodies, timestamps of individual messages or speed samples.
struct TokenUsageImports: Decodable {
    struct Day: Decodable {
        let totals: TokenComponentTotals
        let modelRecords: [TokenModelDayRecord]
        let projectRecords: [TokenProjectDayRecord]

        func isConsistent(on date: String) -> Bool {
            guard !modelRecords.isEmpty, modelRecords.count <= 1024,
                  projectRecords.count <= 4096, TokenUsageImports.valid(totals) else { return false }
            var models = Set<[String]>()
            var projects = Set<[String]>()
            var sum = TokenComponentTotals.zero
            var clients: [TokenClientID: TokenComponentTotals] = [:]
            var attributed: [TokenClientID: TokenComponentTotals] = [:]
            for row in modelRecords {
                guard row.date == date, TokenUsageImports.valid(row.totals),
                      TokenUsageImports.label(row.modelId, limit: 128),
                      TokenUsageImports.label(row.providerId, limit: 96, allowEmpty: true),
                      models.insert([row.client.rawValue, row.modelId]).inserted else { return false }
                sum.add(row.totals)
                clients[row.client, default: .zero].add(row.totals)
            }
            guard TokenUsageImports.same(sum, totals) else { return false }
            // Not all providers have a known project. Never inflate the day
            // total to account for missing attribution, or add projects twice.
            for row in projectRecords {
                guard row.date == date, TokenUsageImports.valid(row.totals),
                      TokenUsageImports.label(row.projectId, limit: 4096),
                      TokenUsageImports.label(row.projectName, limit: 512),
                      TokenUsageImports.label(row.pathDisplay, limit: 4096),
                      clients[row.client] != nil,
                      projects.insert([row.client.rawValue, row.projectId]).inserted else { return false }
                attributed[row.client, default: .zero].add(row.totals)
            }
            for (client, part) in attributed {
                guard let total = clients[client],
                      part.totalTokens <= total.totalTokens,
                      part.uncachedInputTokens <= total.uncachedInputTokens,
                      part.outputTokens <= total.outputTokens,
                      part.cacheReadTokens <= total.cacheReadTokens,
                      part.cacheWriteTokens <= total.cacheWriteTokens,
                      part.reasoningTokens <= total.reasoningTokens,
                      part.messageCount <= total.messageCount,
                      part.estimatedCostUSD <= total.estimatedCostUSD + 0.00001 else { return false }
            }
            return true
        }
    }

    static let filename = "token-usage-imports.json"
    let version: Int
    let sources: [String: [String: Day]]

    private static func label(_ text: String, limit: Int, allowEmpty: Bool = false) -> Bool {
        (allowEmpty || !text.isEmpty) && text.utf8.count <= limit &&
        text.rangeOfCharacter(from: .controlCharacters) == nil
    }

    private static func valid(_ t: TokenComponentTotals) -> Bool {
        let values = [t.totalTokens, t.uncachedInputTokens, t.outputTokens,
                      t.cacheReadTokens, t.cacheWriteTokens, t.reasoningTokens]
        return values.allSatisfy { $0 >= 0 && $0 <= 100_000_000_000_000 } &&
            t.totalTokens > 0 && t.reasoningTokens <= t.outputTokens &&
            t.totalTokens == t.uncachedInputTokens + t.outputTokens + t.cacheReadTokens + t.cacheWriteTokens &&
            (0...1_000_000_000).contains(t.messageCount) &&
            t.estimatedCostUSD.isFinite && (0...1_000_000_000).contains(t.estimatedCostUSD)
    }

    private static func same(_ a: TokenComponentTotals, _ b: TokenComponentTotals) -> Bool {
        a.totalTokens == b.totalTokens && a.outputTokens == b.outputTokens &&
        a.cacheReadTokens == b.cacheReadTokens && a.cacheWriteTokens == b.cacheWriteTokens &&
        a.reasoningTokens == b.reasoningTokens && a.uncachedInputTokens == b.uncachedInputTokens &&
        a.messageCount == b.messageCount && abs(a.estimatedCostUSD - b.estimatedCostUSD) <= 0.00001
    }

    /// Read only the designated app-support file. Never discover backups,
    /// re-ingest derived snapshots, or include imported totals in the scan cache.
    static func load(in support: URL, through today: String) -> [Day] {
        let url = support.appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              let bytes = attrs[.size] as? NSNumber, bytes.intValue <= 16 * 1024 * 1024,
              let data = try? Data(contentsOf: url), data.count == bytes.intValue,
              let decoded = try? JSONDecoder().decode(Self.self, from: data),
              decoded.version == 1, decoded.sources.count <= 32 else {
            NSLog("Pulsar: invalid usage supplement, retaining native usage only")
            return []
        }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "Asia/Shanghai")
        parser.dateFormat = "yyyy-MM-dd"
        parser.isLenient = false
        var result: [Day] = []
        for source in decoded.sources.keys.sorted() {
            guard label(source, limit: 128), let rows = decoded.sources[source] else { return [] }
            for date in rows.keys.sorted() {
                guard date.count == 10, let parsed = parser.date(from: date),
                      parser.string(from: parsed) == date, let day = rows[date],
                      day.isConsistent(on: date) else {
                    NSLog("Pulsar: inconsistent usage supplement, retaining native usage only")
                    return []
                }
                if date <= today { result.append(day) }
            }
        }
        return result
    }
}
