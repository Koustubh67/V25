import Foundation

/// One list of matches from several score sources, in order of precedence (first wins on duplicates):
/// the owner's scorer feed (Firebase `/live`), SportMonks, ESPN, CricketData.
///
/// - A duplicate is the same two teams on the same UTC day. The preferred source's copy is kept unless another copy is
///   further into the match (e.g. SportMonks polled less often than ESPN), so the screen never shows the older score.
/// - A source that fails is dropped; the list only errors when every source has failed without sending anything.
/// - The match centre uses the source that owns the id, and switches to a duplicate's source if that one fails.
@MainActor
final class MultiSourceLiveScoreRepository: LiveScoreRepositoryProtocol {
    struct Source {
        let name: String
        let repository: LiveScoreRepositoryProtocol
        /// Does this source own a match id? (By prefix: "sm-", "es-", "cd-"; the scorer feed owns the rest.)
        let owns: (String) -> Bool
    }

    private let sources: [Source]
    /// Every id in a duplicate group → the other ids in it (for match-centre fallback).
    private(set) var aliases: [String: [String]] = [:]

    init(sources: [Source]) {
        self.sources = sources
    }

    func refresh() {
        sources.forEach { $0.repository.refresh() }
    }

    // MARK: - List

    func matches() -> AsyncThrowingStream<[LiveMatch], Error> {
        let sources = sources
        return AsyncThrowingStream { continuation in
            let box = Box(count: sources.count)
            let task = Task { @MainActor [weak self] in
                await withTaskGroup(of: Void.self) { group in
                    for (index, source) in sources.enumerated() {
                        group.addTask { @MainActor in
                            do {
                                for try await list in source.repository.matches() {
                                    box.lists[index] = list
                                    self?.emit(box, continuation)
                                }
                            } catch {
                                if error is CancellationError { return }
                                box.lists[index] = box.lists[index] ?? []
                                box.failed.insert(index)
                                box.errors.append(error)
                                if box.failed.count == sources.count, !box.delivered {
                                    continuation.finish(throwing: Self.reportable(box.errors))
                                    return
                                }
                                self?.emit(box, continuation)
                            }
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func emit(_ box: Box, _ continuation: AsyncThrowingStream<[LiveMatch], Error>.Continuation) {
        let reported = box.lists.compactMap { $0 }
        let merged = Self.merge(box.lists.map { $0 ?? [] })
        // Don't flash "no matches" while a source is still loading.
        guard !merged.matches.isEmpty || reported.count == box.lists.count else { return }
        aliases = merged.aliases
        box.delivered = true
        continuation.yield(merged.matches)
    }

    /// The most useful error when every source failed: offline beats anything else.
    nonisolated static func reportable(_ errors: [Error]) -> Error {
        errors.first { ($0 as? AppError) == .network } ?? errors.first { $0 is ScoreFeedError } ?? errors.first ?? ScoreFeedError.unavailable
    }

    @MainActor
    private final class Box {
        var lists: [[LiveMatch]?]
        var failed = Set<Int>()
        var errors: [Error] = []
        var delivered = false

        init(count: Int) {
            lists = Array(repeating: nil, count: count)
        }
    }

    // MARK: - Merge

    /// "bangladesh|south africa|2026-12-10": both teams (order-free, "Women"/"A" kept) + UTC start day.
    nonisolated static func duplicateKey(_ match: LiveMatch) -> String {
        func clean(_ name: String) -> String {
            SeriesClassifier.normalized(name).trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "united arab emirates", with: "uae")
                .replacingOccurrences(of: "united states of america", with: "usa")
                .replacingOccurrences(of: "united states", with: "usa")
        }
        let teams = [clean(match.home.name), clean(match.away.name)].sorted().joined(separator: "|")
        let day = match.startTime.map(FeedJSON.isoDay) ?? "?"
        return "\(teams)|\(day)"
    }

    /// How far into the match a copy is: (finished, innings, balls, runs + wickets).
    nonisolated static func progress(_ match: LiveMatch) -> (Int, Int, Int, Int) {
        let balls = match.innings.reduce(0) { $0 + $1.balls }
        let runs = match.innings.reduce(0) { $0 + $1.runs + $1.wickets }
        return (match.status == .completed ? 1 : 0, match.innings.count, balls, runs)
    }

    /// Lists in precedence order → one list, plus the duplicate groups.
    nonisolated static func merge(_ lists: [[LiveMatch]]) -> (matches: [LiveMatch], aliases: [String: [String]]) {
        var order: [String] = []
        var groups: [String: [LiveMatch]] = [:]
        for list in lists {
            var seenInThisList = Set<String>()
            for match in list {
                var key = duplicateKey(match)
                // Two different matches between the same sides on one day (double-headers) within one source.
                if seenInThisList.contains(key) { key += "#\(match.id)" }
                seenInThisList.insert(key)
                if groups[key] == nil { order.append(key) }
                groups[key, default: []].append(match)
            }
        }

        var result: [LiveMatch] = []
        var aliases: [String: [String]] = [:]
        for key in order {
            guard let copies = groups[key], var winner = copies.first else { continue }
            for copy in copies.dropFirst() where progress(copy) > progress(winner) {
                winner = copy
            }
            for copy in copies where copy.id != winner.id {
                winner = enrich(winner, from: copy)
            }
            if copies.count > 1 {
                let ids = copies.map(\.id)
                for id in ids { aliases[id] = ids.filter { $0 != id } }
            }
            result.append(winner)
        }
        return (result.sorted(by: LiveDecoding.listOrder), aliases)
    }

    /// Fills what the kept copy lacks from another copy (ESPN knows the tour name, venue country and series).
    nonisolated static func enrich(_ match: LiveMatch, from other: LiveMatch) -> LiveMatch {
        var m = match
        if m.seriesID == nil { m.seriesID = other.seriesID }
        if m.hostCountry == nil { m.hostCountry = other.hostCountry }
        if m.venue == nil { m.venue = other.venue }
        if m.toss == nil { m.toss = other.toss }
        if m.home.code == nil, other.home.name == m.home.name { m.home.code = other.home.code }
        if m.away.code == nil, other.away.name == m.away.name { m.away.code = other.away.code }
        // ESPN's series line names the tour ("Bangladesh tour of South Africa · 1st T20I"); SportMonks' names the format.
        if m.id.hasPrefix(SportMonksMapper.idPrefix), other.id.hasPrefix(ESPNMapper.idPrefix), let series = other.series {
            m.series = series
        }
        m.priority = max(m.priority, other.priority)
        return m
    }

    // MARK: - Match centre

    private func source(for id: String) -> LiveScoreRepositoryProtocol? {
        sources.first { $0.owns(id) }?.repository
    }

    func match(id: String) -> AsyncThrowingStream<LiveMatch?, Error> {
        withFallback(id) { repository, id in repository.match(id: id) }
    }

    func commentary(matchID: String, limit: Int) -> AsyncThrowingStream<[CommentaryEntry], Error> {
        withFallback(matchID) { repository, id in repository.commentary(matchID: id, limit: limit) }
    }

    func scorecard(matchID: String) -> AsyncThrowingStream<[InningsScorecard], Error> {
        withFallback(matchID) { repository, id in repository.scorecard(matchID: id) }
    }

    /// The owning source's stream; if it fails, the same match from the next source that has it.
    private func withFallback<T>(
        _ id: String,
        _ make: @escaping @MainActor (LiveScoreRepositoryProtocol, String) -> AsyncThrowingStream<T, Error>
    ) -> AsyncThrowingStream<T, Error> {
        let candidates = ([id] + (aliases[id] ?? [])).compactMap { candidate in
            source(for: candidate).map { ($0, candidate) }
        }
        return AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                var lastError: Error = ScoreFeedError.unavailable
                for (repository, candidate) in candidates {
                    do {
                        for try await value in make(repository, candidate) {
                            continuation.yield(value)
                        }
                        continuation.finish()
                        return
                    } catch {
                        if error is CancellationError { break }
                        lastError = error
                    }
                }
                continuation.finish(throwing: lastError)
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

// MARK: - Series

/// Series and leagues from ESPN's competitions, plus CricketData's series list when the build has that key.
@MainActor
final class FeedSeriesRepository: SeriesRepositoryProtocol {
    private let espn: ESPNLiveScoreRepository
    private let cricketData: SeriesRepositoryProtocol?

    init(espn: ESPNLiveScoreRepository, cricketData: SeriesRepositoryProtocol? = nil) {
        self.espn = espn
        self.cricketData = cricketData
    }

    func allSeries() async throws -> [CricketSeries] {
        var all: [CricketSeries] = []
        var firstError: Error?
        do { all += try await espn.allSeries() } catch { firstError = error }
        if let cricketData {
            do {
                let known = Set(all.map { SeriesClassifier.normalized($0.name) })
                all += try await cricketData.allSeries().filter { !known.contains(SeriesClassifier.normalized($0.name)) }
            } catch {
                firstError = firstError ?? error
            }
        }
        if all.isEmpty, let firstError { throw firstError }
        return CricketDataSeriesRepository.ordered(all)
    }

    func series(id: String) async throws -> SeriesDetail {
        if ESPNMapper.parseSeriesID(id) != nil {
            return try await espn.series(id: id)
        }
        guard let cricketData else { return SeriesDetail(series: nil, matches: []) }
        return try await cricketData.series(id: id)
    }
}
