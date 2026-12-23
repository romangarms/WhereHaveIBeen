import Foundation
import Observation

@MainActor
@Observable
final class WrappedModel {
    enum Phase: Equatable {
        case loading
        case ready([WrappedCard])
        case empty
        case failed(String)
    }

    let year: Int
    private let store: TrackStore

    private(set) var phase: Phase = .loading
    /// Never moves backwards, even when the server starts a new stage.
    private(set) var fraction = 0.0
    private(set) var note = "Waiting for the server…"

    private var mine = 0.0
    private var mineDone = false
    private var mineStage: String?
    private var group = 0.0
    private var groupDone = false
    private var groupProgress: ComputeProgress?

    init(year: Int, store: TrackStore) {
        self.year = year
        self.store = store
    }

    /// Through January the story is still about the year that just ended.
    nonisolated static func currentYear(now: Date = Date(), calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.year, .month], from: now)
        return parts.month == 1 ? parts.year! - 1 : parts.year!
    }

    func load() async {
        phase = .loading
        fraction = 0
        mine = 0
        mineDone = false
        mineStage = nil
        group = 0
        groupDone = false
        groupProgress = nil
        updateProgress()

        async let groupResult = loadGroup()
        do {
            let me = try await loadMine()
            guard me.hasData else {
                phase = .empty
                return
            }
            let everyone = await groupResult
            guard !Task.isCancelled else { return }
            phase = .ready(WrappedStory.cards(me: me, group: everyone))
        } catch {
            guard !Task.isCancelled else { return }
            phase = .failed(error.localizedDescription)
        }
    }

    private func loadMine() async throws -> WrappedYear {
        do {
            for try await event in await store.loadWrapped(year: year) {
                switch event {
                case .computing(_, let progress):
                    mine = progress?.overall ?? mine
                    mineStage = progress?.stage ?? mineStage
                    updateProgress()
                case .ready(let entry):
                    mineDone = true
                    updateProgress()
                    return entry.value
                }
            }
            throw CancellationError()
        } catch {
            if case APIError.network = error, let saved = await store.cachedWrapped(year: year) {
                return saved.value
            }
            throw error
        }
    }

    /// The story works without the group, so a failure only leaves its cards out.
    private func loadGroup() async -> WrappedGroup? {
        defer {
            groupDone = true
            updateProgress()
        }
        do {
            for try await event in await store.loadWrappedGroup(year: year) {
                switch event {
                case .computing(_, let progress):
                    group = progress?.overall ?? group
                    groupProgress = progress ?? groupProgress
                    updateProgress()
                case .ready(let entry):
                    return entry.value
                }
            }
            return nil
        } catch {
            return await store.cachedWrappedGroup(year: year)?.value
        }
    }

    private func updateProgress() {
        // When the group was ready from the start, your year is the whole bar.
        let mineWeight = groupDone && group == 0 ? 1 : 0.7
        let total = mineWeight * (mineDone ? 1 : mine) + (1 - mineWeight) * (groupDone ? 1 : group)
        fraction = max(fraction, min(0.99, total))
        note = noteText
    }

    private var noteText: String {
        guard mineDone else {
            return switch mineStage {
            case "fetching": "Reading every point you recorded this year…"
            case "summarizing": "Counting miles, towns and Highway 9 runs…"
            case "new roads": "Comparing this year's roads with every year before…"
            case "finishing": "Almost there…"
            default: "Waiting for the server…"
            }
        }
        guard !groupDone else { return "Ready" }
        guard let progress = groupProgress, progress.total > 0 else { return "Adding up everyone's year…" }
        return "Adding up everyone's year: \(min(progress.total, progress.done + 1)) of \(progress.total) people…"
    }
}
