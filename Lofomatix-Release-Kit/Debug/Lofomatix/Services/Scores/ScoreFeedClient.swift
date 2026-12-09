import Foundation

enum ScoreFeedError: LocalizedError, Equatable {
    /// The provider said "too many requests" (the SportMonks key is shared by every phone).
    case rateLimited
    /// A non-2xx answer or a body that isn't JSON.
    case badResponse(Int)
    /// No source could provide scores (every feed failed before sending anything).
    case unavailable

    var errorDescription: String? {
        switch self {
        case .rateLimited: "Live scores are taking a short break. They'll be back in a moment."
        case .badResponse, .unavailable: "Couldn't reach the score services. We'll keep trying automatically."
        }
    }
}

/// A small JSON client shared by the score feeds (ESPN, SportMonks).
///
/// Responses are cached in memory and on disk with a per-call TTL, identical requests share one network call, a failure
/// backs off (longer after a 429), and when the phone is offline the last good answer is returned however old.
/// Cache keys are supplied by the caller so API keys never end up in file names.
@MainActor
final class ScoreFeedClient {
    static let failureBackoff: TimeInterval = 20
    static let rateLimitBackoff: TimeInterval = 120

    private struct Cached {
        let fetchedAt: Date
        let value: Any
    }

    let name: String
    private let session: URLSession
    private let cacheDirectory: URL?
    private var memory: [String: Cached] = [:]
    private var inFlight: [String: Task<Data, Error>] = [:]
    private var failures: [String: (until: Date, error: Error)] = [:]
    /// Network requests made (tests and debugging).
    private(set) var requestCount = 0
    /// When the provider last answered 429, if recently.
    private(set) var rateLimitedUntil: Date?

    init(name: String, session: URLSession = .shared, cacheDirectory: URL? = nil, useDiskCache: Bool = true) {
        self.name = name
        self.session = session
        self.cacheDirectory = useDiskCache ? (cacheDirectory ?? Self.defaultCacheDirectory(name)) : nil
        if let directory = self.cacheDirectory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    nonisolated static func defaultCacheDirectory(_ name: String) -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("scores-\(name)", isDirectory: true)
    }

    var isRateLimited: Bool { (rateLimitedUntil ?? .distantPast) > Date() }

    /// The parsed JSON at `url`, from cache when younger than `ttl`.
    func json(_ url: URL, key: String, ttl: TimeInterval, headers: [String: String] = [:]) async throws -> Any {
        let now = Date()
        if memory[key] == nil, let disk = await readDisk(key) {
            memory[key] = memory[key] ?? disk
        }
        if let cached = memory[key], now.timeIntervalSince(cached.fetchedAt) < ttl {
            return cached.value
        }
        if let failure = failures[key], failure.until > now {
            if let stale = memory[key], Self.isOffline(failure.error) { return stale.value }
            throw failure.error
        }

        do {
            let raw = try await network(url, key: key, headers: headers)
            // Parsing a big scoreboard takes milliseconds: do it off the main thread so scrolling doesn't hitch.
            guard let value = await Self.parse(raw) else { throw ScoreFeedError.badResponse(200) }
            memory[key] = Cached(fetchedAt: Date(), value: value.value)
            failures[key] = nil
            writeDisk(key, raw)
            return value.value
        } catch {
            let mapped = Self.map(error)
            if mapped is CancellationError { throw mapped }
            let backoff = (mapped as? ScoreFeedError) == .rateLimited ? Self.rateLimitBackoff : Self.failureBackoff
            failures[key] = (Date().addingTimeInterval(backoff), mapped)
            if let stale = memory[key], Self.isOffline(mapped) { return stale.value }
            throw mapped
        }
    }

    /// When `key` was last fetched successfully.
    func fetchedAt(_ key: String) -> Date? {
        memory[key]?.fetchedAt
    }

    func clearCache() {
        memory = [:]
        failures = [:]
        rateLimitedUntil = nil
        if let cacheDirectory {
            try? FileManager.default.removeItem(at: cacheDirectory)
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        }
    }

    // MARK: - Network

    private func network(_ url: URL, key: String, headers: [String: String]) async throws -> Data {
        if let running = inFlight[key] {
            return try await running.value
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }

        requestCount += 1
        let session = session
        let task = Task<Data, Error> {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw ScoreFeedError.badResponse(0) }
            if http.statusCode == 429 { throw ScoreFeedError.rateLimited }
            guard (200..<300).contains(http.statusCode) else { throw ScoreFeedError.badResponse(http.statusCode) }
            return data
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        do {
            return try await task.value
        } catch ScoreFeedError.rateLimited {
            rateLimitedUntil = Date().addingTimeInterval(Self.rateLimitBackoff)
            throw ScoreFeedError.rateLimited
        }
    }

    private static func map(_ error: Error) -> Error {
        if error is ScoreFeedError || error is CancellationError { return error }
        if let urlError = error as? URLError {
            return urlError.code == .cancelled ? CancellationError() : AppError.network
        }
        if (error as NSError).domain == NSURLErrorDomain { return AppError.network }
        return error
    }

    private static func isOffline(_ error: Error) -> Bool {
        (error as? AppError) == .network
    }

    // MARK: - Disk cache

    private func fileURL(_ key: String) -> URL? {
        let safe = key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return cacheDirectory?.appendingPathComponent(String(safe.prefix(180)) + ".json")
    }

    /// JSON parsed on a background thread.
    nonisolated private static func parse(_ raw: Data) async -> FeedPayload? {
        await Task.detached(priority: .userInitiated) {
            (try? JSONSerialization.jsonObject(with: raw)).map(FeedPayload.init(value:))
        }.value
    }

    /// The cached file and its age, read and parsed on a background thread.
    private func readDisk(_ key: String) async -> Cached? {
        guard let url = fileURL(key) else { return nil }
        let found = await Task.detached(priority: .userInitiated) { () -> (Date, FeedPayload)? in
            guard let raw = try? Data(contentsOf: url),
                  let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
                  let value = try? JSONSerialization.jsonObject(with: raw) else { return nil }
            return (modified, FeedPayload(value: value))
        }.value
        return found.map { Cached(fetchedAt: $0.0, value: $0.1.value) }
    }

    private func writeDisk(_ key: String, _ raw: Data) {
        guard let url = fileURL(key) else { return }
        Task.detached(priority: .utility) {
            try? raw.write(to: url, options: .atomic)
        }
    }
}

/// Parsed JSON passed between tasks. JSONSerialization output is immutable Foundation containers.
struct FeedPayload: @unchecked Sendable {
    let value: Any
}

extension ScoreFeedClient {
    /// `json(…)` as a result that can cross task boundaries (task groups).
    func payload(_ url: URL, key: String, ttl: TimeInterval) async -> Result<FeedPayload, Error> {
        do {
            return .success(FeedPayload(value: try await json(url, key: key, ttl: ttl)))
        } catch {
            return .failure(error)
        }
    }
}

/// Shared JSON helpers for the feed mappers.
enum FeedJSON {
    static func dict(_ value: Any?) -> [String: Any] { value as? [String: Any] ?? [:] }
    static func list(_ value: Any?) -> [[String: Any]] { (value as? [Any])?.compactMap { $0 as? [String: Any] } ?? [] }

    static func string(_ value: Any?) -> String? { CricketDataMapper.string(value) }
    static func int(_ value: Any?) -> Int? { CricketDataMapper.int(value) }

    static func double(_ value: Any?) -> Double? {
        switch value {
        case let n as NSNumber: n.doubleValue
        case let s as String: Double(s.trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }

    static func bool(_ value: Any?) -> Bool {
        switch value {
        case let b as Bool: b
        case let n as NSNumber: n.boolValue
        case let s as String: ["true", "1", "yes"].contains(s.lowercased())
        default: false
        }
    }

    // Formatters are costly to create, so they're made once. Each keeps one format: they are only read after setup,
    // which is thread-safe.
    private static let isoPlain: ISO8601DateFormatter = {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        return iso
    }()
    private static let isoFractional: ISO8601DateFormatter = {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return iso
    }()
    private static func utcFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = format
        return formatter
    }
    private static let fallbackFormatters = ["yyyy-MM-dd'T'HH:mm'Z'", "yyyy-MM-dd'T'HH:mm:ss.SSSSSS'Z'", "yyyy-MM-dd HH:mm:ss",
                                             "yyyy-MM-dd"].map(utcFormatter)
    private static let espnDayFormatter = utcFormatter("yyyyMMdd")
    private static let isoDayFormatter = utcFormatter("yyyy-MM-dd")

    /// Parsed dates by their text. ESPN repeats every league's whole calendar in each poll, so most are repeats.
    private static let dateCache = MemoCache<String, Date?>(limit: 5_000)

    /// "2026-12-07T11:30Z", "2026-12-07T11:30:00Z", "2026-12-10T16:00:00.000000Z".
    static func date(_ value: Any?) -> Date? {
        guard let text = string(value) else { return nil }
        return dateCache.value(for: text) { parseDate(text) }
    }

    private static func parseDate(_ text: String) -> Date? {
        if let d = isoPlain.date(from: text) { return d }
        if let d = isoFractional.date(from: text) { return d }
        for formatter in fallbackFormatters {
            if let d = formatter.date(from: text) { return d }
        }
        return nil
    }

    /// "20261208" in UTC, the format ESPN's `dates=` takes.
    static func espnDay(_ date: Date) -> String {
        espnDayFormatter.string(from: date)
    }

    /// "2026-12-08" in UTC (SportMonks filters).
    static func isoDay(_ date: Date) -> String {
        isoDayFormatter.string(from: date)
    }

    /// Live, break, upcoming, result priority plus a bump for India / Pakistan and for internationals.
    static func priority(status: LiveMatchStatus, home: String, away: String, international: Bool) -> Int {
        let base: Int
        switch status {
        case .live: base = 100
        case .inningsBreak: base = 90
        case .upcoming: base = 50
        default: base = 10
        }
        let marquee = [home, away].contains { ["IN", "PK"].contains(CricketNation.code(forTeamName: $0) ?? "") }
        return base + (international ? 20 : 0) + (marquee ? 5 : 0)
    }

    /// "Bangladesh , elected to bat first" / "Bangladesh won the toss and elected to field" → our toss line.
    static func toss(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.contains("won the toss") { return text }
        let team = text.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? text
        let choice = lower.contains("field") || lower.contains("bowl") ? "bowl" : (lower.contains("bat") ? "bat" : nil)
        return CricketDataMapper.tossText(winner: team, choice: choice)
    }

    /// A team as the app shows it: ISO code (flag) from the nation table, else the feed's country code.
    static func team(name: String, short: String?, countryCode: String?) -> LiveTeam {
        let nation = CricketNation.code(forTeamName: name)
        let shortName = short.map { String($0.uppercased().prefix(5)) }
            ?? CricketNation.catalog.first { $0.code == nation }?.short
            ?? String(name.filter(\.isLetter).prefix(3)).uppercased()
        var iso: String?
        if let nation {
            iso = ["EN", "SC", "WI"].contains(nation) ? nil : nation
        } else if let countryCode, countryCode.count == 2, countryCode.allSatisfy(\.isLetter), countryCode.uppercased() != "GB" {
            iso = countryCode.uppercased()
        }
        return LiveTeam(name: name, short: shortName.isEmpty ? "TBC" : shortName, code: iso)
    }
}
