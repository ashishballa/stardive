import Foundation
import StardiveProtocol

/// Waits out a rate limit and asks `model` again, instead of failing the task.
///
/// For a free tier with a small tokens-per-minute budget (Cerebras' Free Trial: 30K uncached
/// tokens a minute), where a task of several steps runs into the limit part way. Only
/// `rateLimited` failures before the first action are retried, after the server's Retry-After
/// (or `defaultWait`), capped at `maxWait`. `onWait` reports each wait, for the status line.
public struct RateLimitWaitingModel: ActionModel {
    public let model: any ActionModel
    public let retries: Int
    public let defaultWait: TimeInterval
    public let maxWait: TimeInterval
    public let onWait: @Sendable (TimeInterval) -> Void

    public var name: String { model.name }

    public init(_ model: any ActionModel, retries: Int = 2, defaultWait: TimeInterval = 20,
                maxWait: TimeInterval = 65, onWait: @escaping @Sendable (TimeInterval) -> Void = { _ in }) {
        self.model = model
        self.retries = max(0, retries)
        self.defaultWait = defaultWait
        self.maxWait = maxWait
        self.onWait = onWait
    }

    public func actions(for request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await run(request) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(_ request: ModelRequest, emit: (ModelEvent) -> Void) async throws {
        var attempt = 0
        while true {
            var emittedAction = false
            do {
                for try await event in model.actions(for: request) {
                    if case .action = event { emittedAction = true }
                    emit(event)
                }
                try Task.checkCancellation()
                return
            } catch ActionModelError.rateLimited(let retryAfter, let message) {
                guard !emittedAction, attempt < retries, !Task.isCancelled else {
                    throw ActionModelError.rateLimited(retryAfter: retryAfter, message: message)
                }
                let wait = min(max(retryAfter ?? defaultWait, 1), maxWait)
                onWait(wait)
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                attempt += 1
            }
        }
    }
}
