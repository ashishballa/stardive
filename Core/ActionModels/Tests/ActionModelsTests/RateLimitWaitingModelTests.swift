import XCTest
import StardiveProtocol
@testable import ActionModels

final class RateLimitWaitingModelTests: XCTestCase {
    private let request = ModelRequest(instruction: "x", observation: Observation(jpeg: nil, width: 440, height: 956, elements: []))
    private let reply: [ModelEvent] = [.action(.tap(element: 1)), .finished(ModelTiming(firstTokenMs: 1, firstActionMs: 2, totalMs: 3))]
    private let limited = ActionModelError.rateLimited(retryAfter: 0.01, message: "slow down")

    func testARateLimitIsWaitedOutAndAskedAgain() async throws {
        let model = FakeModel(.fail([], limited), .events(reply))
        var events: [ModelEvent] = []
        for try await event in RateLimitWaitingModel(model).actions(for: request) { events.append(event) }
        XCTAssertEqual(events, reply)
        XCTAssertEqual(model.calls, 2)
    }

    func testRateLimitsBeyondTheRetriesFail() async {
        let model = FakeModel(.fail([], limited))
        do {
            for try await _ in RateLimitWaitingModel(model, retries: 1).actions(for: request) {}
            XCTFail("expected a rate limit")
        } catch {
            XCTAssertEqual(model.calls, 2)
        }
    }
}
