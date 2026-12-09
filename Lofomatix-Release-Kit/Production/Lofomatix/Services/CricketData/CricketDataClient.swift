import Foundation

enum CricketDataError: LocalizedError, Equatable {
    /// No API key in this build (Config/Secrets.xcconfig).
    case notConfigured
    /// The key's daily hit allowance is used up.
    case limitReached
    case api(String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .notConfigured: "Live scores aren't set up in this build yet."
        case .limitReached: "Live scores are taking a short break (today's data allowance is used up). They'll be back soon."
        case .api: "The score service is having a moment. We'll keep trying automatically."
        case .badResponse: "The score service sent something unexpected. We'll keep trying automatically."
        }
    }
}

/// A small client for CricketData.org (`api.cricapi.com/v1`).
///
/// Every endpoint costs hits from one shared daily allowance per API key, so responses are cached in memory and on
/// disk with per-endpoint TTLs, identical requests share one network call, and failures back off for 30 s.
/// When the network is down the last good response is returned, however old.
@MainActor
final class CricketDataClient {
    struct Usage: Equatable, Sendable {
        var hitsToday: Int
        var hitsLimit: Int
    }

    static let baseURL = URL(string: "https://api.cricapi.com/v1")!
    static let failureBackoff: TimeInterval = 30

    private struct Cached {
        let fetchedAt: Date
        let data: Any
    }

    private let apiKey: String
    private let session: URLSession
    private let cacheDirectory: URL?
    private var memory: [String: Cached] = [:]
    private var inFlight: [String: Task<Data, Error>] = [:]
    private var failures: [String: (at: Date, error: Error)] = [:]
    private(set) var usage: Usage?
    /// Network requests made by this client (tests and debugging).
    private(set) var requestCount = 0

    init(apiKey: String, session: URLSession = .shared, cacheDirectory: URL? = CricketDataClient.defaultCacheDirectory) {
        self.apiKey = apiKey
        self.session = session
        self.cacheDirectory = cacheDirectory
        if let cacheDirectory {
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        }
    }

    nonisolated static var defaultCacheDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("cricketdata", isDirectory: true)
    }

    /// The `data` payload of `endpoint`, from cache when it is younger than `ttl`.
    func fetch(_ endpoint: String, _ params: [String: String] = [:], ttl: TimeInterval) async throws -> Any {
        let key = Self.cacheKey(endpoint, params)
        let now = Date()

        if memory[key] == nil, let disk = readDisk(key) {
            memory[key] = disk
        }
        if let cached = memory[key], now.timeIntervalSince(cached.fetchedAt) < ttl {
            return cached.data
        }
        if let failure = failures[key], now.timeIntervalSince(failure.at) < Self.failureBackoff {
            if let stale = memory[key], Self.isOffline(failure.error) { return stale.data }
            throw failure.error
        }

        do {
            let raw = try await network(endpoint, params, key: key)
            let payload = try decode(raw)
            memory[key] = Cached(fetchedAt: Date(), data: payload)
            failures[key] = nil
            writeDisk(key, raw)
            return payload
        } catch {
            let mapped = Self.map(error)
            failures[key] = (Date(), mapped)
            // Offline: the last good answer beats an error screen.
            if let stale = memory[key], Self.isOffline(mapped) { return stale.data }
            throw mapped
        }
    }

    /// Drops every cached response (debug / tests).
    func clearCache() {
        memory = [:]
        failures = [:]
        if let cacheDirectory {
            try? FileManager.default.removeItem(at: cacheDirectory)
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        }
    }

    // MARK: - Network

    private func network(_ endpoint: String, _ params: [String: String], key: String) async throws -> Data {
        if let running = inFlight[key] {
            return try await running.value
        }
        var components = URLComponents(url: Self.baseURL.appendingPathComponent(endpoint), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "apikey", value: apiKey)]
            + params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components?.url else { throw CricketDataError.badResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        requestCount += 1
        let session = session
        let task = Task<Data, Error> {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw CricketDataError.badResponse
            }
            return data
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        return try await task.value
    }

    private func decode(_ raw: Data) throws -> Any {
        guard let root = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
            throw CricketDataError.badResponse
        }
        if let info = root["info"] as? [String: Any],
           let today = CricketDataMapper.int(info["hitsToday"]),
           let limit = CricketDataMapper.int(info["hitsLimit"]) {
            usage = Usage(hitsToday: today, hitsLimit: limit)
        }
        let status = (root["status"] as? String)?.lowercased()
        guard status == "success" else {
            let reason = (root["reason"] as? String) ?? (root["status"] as? String) ?? "failure"
            let lower = reason.lowercased()
            if lower.contains("limit") || lower.contains("hits") || lower.contains("blocked") {
                throw CricketDataError.limitReached
            }
            throw CricketDataError.api(reason)
        }
        return root["data"] ?? NSNull()
    }

    private static func map(_ error: Error) -> Error {
        if error is CricketDataError { return error }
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

    nonisolated static func cacheKey(_ endpoint: String, _ params: [String: String]) -> String {
        let query = params.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        return query.isEmpty ? endpoint : "\(endpoint)?\(query)"
    }

    private func fileURL(_ key: String) -> URL? {
        let safe = key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return cacheDirectory?.appendingPathComponent(String(safe) + ".json")
    }

    private func readDisk(_ key: String) -> Cached? {
        guard let url = fileURL(key),
              let raw = try? Data(contentsOf: url),
              let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
              let root = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              (root["status"] as? String)?.lowercased() == "success" else { return nil }
        return Cached(fetchedAt: modified, data: root["data"] ?? NSNull())
    }

    private func writeDisk(_ key: String, _ raw: Data) {
        guard let url = fileURL(key) else { return }
        try? raw.write(to: url, options: .atomic)
    }
}
