import XCTest
import StardiveProtocol
@testable import ActionModels

/// inkling-2-small on Cerebras sometimes decides in its reasoning and ends with no answer. These
/// reasoning endings were recorded from it on Stardive's own screen ("Open calculator").
final class ReasoningSalvageTests: XCTestCase {
    func testTakesTheLastNamedAction() {
        let reasoning = #"I can use home to go to home screen, then open "Calculator". But open "<app name>" can open an app directly. Let me try open "Calculator". Let me just do open "Calculator"."#
        XCTAssertEqual(ChatCompletionsReply.lastAction(in: reasoning), [.open(app: "Calculator")])
    }

    func testIgnoresBareWordsFromProse() {
        let reasoning = "The screen shows Stardrive screen, likely a voice assistant. I need to open Calculator app. I should go home first."
        XCTAssertEqual(ChatCompletionsReply.lastAction(in: reasoning), [])
    }

    func testTakesAnElementTap() {
        XCTAssertEqual(ChatCompletionsReply.lastAction(in: "Calculator is element 4, so tap 4."), [.tap(element: 4)])
    }
}
