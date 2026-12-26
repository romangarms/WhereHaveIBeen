import Foundation

/// Same presets as the web app's time frame buttons, in the same order.
enum RangePreset: String, CaseIterable, Sendable, Codable {
    case all, month, week, hours48 = "48h", hours24 = "24h"

    var title: String {
        switch self {
        case .all: "All time"
        case .month: "Month"
        case .week: "Week"
        case .hours48: "48h"
        case .hours24: "24h"
        }
    }
}

enum DateRangeSelection: Sendable, Hashable, Codable {
    case preset(RangePreset)
    case custom(from: Date, to: Date)

    func resolve(now: Date, calendar: Calendar = .current) -> (from: Date?, to: Date?) {
        switch self {
        case .preset(.all): (nil, nil)
        case .preset(.month): (calendar.date(byAdding: .month, value: -1, to: now), nil)
        case .preset(.week): (calendar.date(byAdding: .day, value: -7, to: now), nil)
        case .preset(.hours48): (now.addingTimeInterval(-48 * 3600), nil)
        case .preset(.hours24): (now.addingTimeInterval(-24 * 3600), nil)
        case .custom(let from, let to): (from, to)
        }
    }

    /// Presets are relative to now, so the key names the preset rather than the
    /// resolved timestamps; otherwise every load would miss the cache.
    var cacheKey: String {
        switch self {
        case .preset(let preset): preset.rawValue
        case .custom(let from, let to):
            "custom-\(Int(from.timeIntervalSince1970))-\(Int(to.timeIntervalSince1970))"
        }
    }

    var title: String {
        switch self {
        case .preset(let preset): preset.title
        case .custom(let from, let to):
            "\(from.formatted(date: .abbreviated, time: .shortened)) – \(to.formatted(date: .abbreviated, time: .shortened))"
        }
    }
}

struct TrackRequest: Sendable, Hashable {
    var range: DateRangeSelection
    var bufferM: Int
}

struct HeatmapRequest: Sendable, Hashable {
    var range: DateRangeSelection
}

enum CacheKey {
    static let trackPrefix = "track|"
    static let heatmapPrefix = "heatmap|"
    static let everyone = "everyone"
    static let roadsShare = "roads-share"

    static func wrapped(year: Int) -> String { "wrapped|\(year)" }
    static func wrappedGroup(year: Int) -> String { "wrapped-group|\(year)" }

    static func track(_ request: TrackRequest) -> String {
        "\(trackPrefix)\(request.range.cacheKey)|\(request.bufferM)"
    }

    static func heatmap(_ request: HeatmapRequest) -> String {
        "\(heatmapPrefix)\(request.range.cacheKey)"
    }
}

enum LoadEvent<Value: Codable & Sendable>: Sendable {
    case computing(retryAfter: TimeInterval, progress: ComputeProgress?)
    case ready(CacheEntry<Value>)
}

actor TrackStore {
    private let api: any APIClientProtocol
    private let credentials: any CredentialStore
    private let cache: DiskCache
    let pollTimeout: Duration
    /// A first Wrapped reads a whole year, and the group reads one per person.
    private static let wrappedPollTimeout: Duration = .seconds(900)

    init(api: any APIClientProtocol, credentials: any CredentialStore, cache: DiskCache, pollTimeout: Duration = .seconds(300)) {
        self.api = api
        self.credentials = credentials
        self.cache = cache
        self.pollTimeout = pollTimeout
    }

    func cachedTrack(_ request: TrackRequest) async -> CacheEntry<TrackResponse>? {
        await cache.read(CacheEntry<TrackResponse>.self, key: CacheKey.track(request))
    }

    func cachedHeatmap(_ request: HeatmapRequest) async -> CacheEntry<HeatmapResponse>? {
        await cache.read(CacheEntry<HeatmapResponse>.self, key: CacheKey.heatmap(request))
    }

    func cachedEveryone() async -> CacheEntry<AggregateFeature>? {
        await cache.read(CacheEntry<AggregateFeature>.self, key: CacheKey.everyone)
    }

    func loadTrack(_ request: TrackRequest, refresh: Bool) -> AsyncThrowingStream<LoadEvent<TrackResponse>, any Error> {
        let (from, to) = request.range.resolve(now: Date())
        let api = api
        return load(key: CacheKey.track(request)) { credentials, isPoll in
            let query = TrackQuery(from: from, to: to, bufferM: request.bufferM, refresh: refresh && !isPoll)
            return try await api.track(query, credentials: credentials)
        }
    }

    func loadHeatmap(_ request: HeatmapRequest, refresh: Bool) -> AsyncThrowingStream<LoadEvent<HeatmapResponse>, any Error> {
        let (from, to) = request.range.resolve(now: Date())
        let api = api
        return load(key: CacheKey.heatmap(request)) { credentials, isPoll in
            let query = HeatmapQuery(from: from, to: to, refresh: refresh && !isPoll)
            return try await api.heatmap(query, credentials: credentials)
        }
    }

    func loadEveryone(refresh: Bool) -> AsyncThrowingStream<LoadEvent<AggregateFeature>, any Error> {
        let api = api
        return load(key: CacheKey.everyone) { credentials, isPoll in
            try await api.aggregateRoads(refresh: refresh && !isPoll, credentials: credentials)
        }
    }

    func cachedRoadsShare() async -> CacheEntry<RoadsShare>? {
        await cache.read(CacheEntry<RoadsShare>.self, key: CacheKey.roadsShare)
    }

    func loadRoadsShare() -> AsyncThrowingStream<LoadEvent<RoadsShare>, any Error> {
        let api = api
        return load(key: CacheKey.roadsShare) { credentials, _ in
            try await api.roadsShare(credentials: credentials)
        }
    }

    func cachedWrapped(year: Int) async -> CacheEntry<WrappedYear>? {
        await cache.read(CacheEntry<WrappedYear>.self, key: CacheKey.wrapped(year: year))
    }

    func cachedWrappedGroup(year: Int) async -> CacheEntry<WrappedGroup>? {
        await cache.read(CacheEntry<WrappedGroup>.self, key: CacheKey.wrappedGroup(year: year))
    }

    func loadWrapped(year: Int) -> AsyncThrowingStream<LoadEvent<WrappedYear>, any Error> {
        let api = api
        return load(key: CacheKey.wrapped(year: year), timeout: Self.wrappedPollTimeout) { credentials, _ in
            try await api.wrapped(year: year, credentials: credentials)
        }
    }

    func loadWrappedGroup(year: Int) -> AsyncThrowingStream<LoadEvent<WrappedGroup>, any Error> {
        let api = api
        return load(key: CacheKey.wrappedGroup(year: year), timeout: Self.wrappedPollTimeout) { credentials, _ in
            try await api.wrappedGroup(year: year, credentials: credentials)
        }
    }

    func invalidateTracks() async {
        await cache.removeAll(prefix: CacheKey.trackPrefix)
    }

    func clearAll() async {
        await cache.clear()
    }

    func cacheSize() async -> Int64 {
        await cache.totalSize()
    }

    /// Polls while the server answers `computing`. Only the first request carries
    /// `refresh=1`; repeating it on every poll would restart the compute each time.
    private func load<Value: Codable & Sendable>(
        key: String,
        timeout: Duration? = nil,
        fetch: @escaping @Sendable (Credentials, _ isPoll: Bool) async throws -> FetchOutcome<Value>
    ) -> AsyncThrowingStream<LoadEvent<Value>, any Error> {
        let timeout = timeout ?? pollTimeout
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let credentials = try await credentials.load() else { throw APIError.noCredentials }
                    let clock = ContinuousClock()
                    let start = clock.now
                    var isPoll = false
                    while true {
                        switch try await fetch(credentials, isPoll) {
                        case .ready(let value):
                            let entry = CacheEntry(value: value, storedAt: Date())
                            try? await cache.write(entry, key: key)
                            continuation.yield(.ready(entry))
                            continuation.finish()
                            return
                        case .computing(let retryAfter, let progress):
                            continuation.yield(.computing(retryAfter: retryAfter, progress: progress))
                            if clock.now - start > timeout { throw APIError.timedOut }
                            try await Task.sleep(for: .seconds(min(max(retryAfter, 1), 60)))
                            isPoll = true
                        }
                    }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
