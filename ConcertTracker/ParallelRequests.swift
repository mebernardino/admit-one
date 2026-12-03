import Foundation

/// Runs `work` on every item, up to `maxAtOnce` at the same time, and returns the
/// results in the items' order. Network requests spend most of their time waiting,
/// so running several together finishes much sooner than one after another.
func concurrentMap<Item: Sendable, Output: Sendable>(
    _ items: [Item],
    maxAtOnce: Int,
    _ work: @escaping @MainActor (Item) async throws -> Output
) async throws -> [Output] {
    try await withThrowingTaskGroup(of: (Int, Output).self) { group in
        var outputs = [Output?](repeating: nil, count: items.count)
        var nextIndex = 0
        func startNext() {
            guard nextIndex < items.count else { return }
            let index = nextIndex
            let item = items[index]
            group.addTask { (index, try await work(item)) }
            nextIndex += 1
        }
        for _ in 0..<maxAtOnce { startNext() }
        while let (index, output) = try await group.next() {
            outputs[index] = output
            startNext()
        }
        return outputs.compactMap { $0 }
    }
}

/// Spaces out the start of requests to a service with a rate limit, even when many
/// are made at once: each caller waits for the next free slot.
final class RequestPacer {
    private let interval: Duration
    private var nextSlot = ContinuousClock.now

    init(interval: Duration) {
        self.interval = interval
    }

    func waitForTurn() async throws {
        let slot = max(ContinuousClock.now, nextSlot)
        nextSlot = slot + interval
        try await Task.sleep(until: slot, clock: .continuous)
    }
}
