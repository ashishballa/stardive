import XCTest
import StardiveProtocol
@testable import ActionModels

final class StepCacheTests: XCTestCase {
    private func screen(_ labels: [String], app: String = "com.apple.springboard") -> Observation {
        let elements = labels.enumerated().map { index, label in
            ScreenElement(index: index + 1, kind: "Icon", label: label, identifier: "", x: 20, y: Double(index) * 90 + 100, width: 60, height: 60)
        }
        return Observation(jpeg: nil, width: 440, height: 956, elements: elements, appBundleID: app, keyboardVisible: false, capturedAt: Date())
    }

    private let home = ["Phone", "Calculator", "Safari"]
    private let finish: [ModelEvent] = [.finished(ModelTiming(firstTokenMs: 1, firstActionMs: 1, totalMs: 1))]

    private func run(_ model: any ActionModel, _ request: ModelRequest) async throws -> [Action] {
        var actions: [Action] = []
        for try await event in model.actions(for: request) {
            if case .action(let action) = event { actions.append(action) }
        }
        return actions
    }

    func testAFinishedTaskIsAnsweredAgainWithoutTheModel() async throws {
        let fake = FakeModel(.events([.action(.tap(element: 2)), .action(.done(summary: "opened"))] + finish))
        let model = CachingActionModel(fake, cache: StepCache(fileURL: nil))
        let request = ModelRequest(instruction: "Open the calculator.", observation: screen(home))
        _ = try await run(model, request)
        let again = ModelRequest(instruction: "open the  calculator", observation: screen(home))
        let actions = try await run(model, again)
        XCTAssertEqual(actions, [.tap(element: 2), .done(summary: "opened")])
        XCTAssertEqual(fake.calls, 1)
    }

    func testATaskThatDidNotFinishIsNotKept() async throws {
        let fake = FakeModel(.events([.action(.tap(element: 2))] + finish))
        let model = CachingActionModel(fake, cache: StepCache(fileURL: nil))
        let request = ModelRequest(instruction: "Open the calculator", observation: screen(home))
        _ = try await run(model, request)
        _ = try await run(model, request)
        XCTAssertEqual(fake.calls, 2)
    }

    func testADifferentScreenAsksTheModel() async throws {
        let fake = FakeModel(.events([.action(.done(summary: "ok"))] + finish))
        let model = CachingActionModel(fake, cache: StepCache(fileURL: nil))
        _ = try await run(model, ModelRequest(instruction: "Open the calculator", observation: screen(home)))
        _ = try await run(model, ModelRequest(instruction: "Open the calculator", observation: screen(["Phone", "Notes", "Safari"])))
        XCTAssertEqual(fake.calls, 2)
    }

    func testAnUnfinishedSentenceIsNeitherAnsweredNorKept() async throws {
        let fake = FakeModel(.events([.action(.done(summary: "ok"))] + finish))
        let model = CachingActionModel(fake, cache: StepCache(fileURL: nil))
        let partial = ModelRequest(instruction: "Open the calculator", observation: screen(home), sentenceUnfinished: true)
        _ = try await run(model, partial)
        _ = try await run(model, partial)
        XCTAssertEqual(fake.calls, 2)
    }

    func testStepsSurviveARestartThroughTheFile() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("stepcache-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let fake = FakeModel(.events([.action(.open(app: "Calculator")), .action(.done(summary: "ok"))] + finish))
        let request = ModelRequest(instruction: "Open the calculator", observation: screen(home))
        _ = try await run(CachingActionModel(fake, cache: StepCache(fileURL: file)), request)
        let reloaded = StepCache(fileURL: file)
        XCTAssertEqual(reloaded.count, 1)
        let actions = try await run(CachingActionModel(fake, cache: reloaded), request)
        XCTAssertEqual(actions, [.open(app: "Calculator"), .done(summary: "ok")])
        XCTAssertEqual(fake.calls, 1)
    }
}
