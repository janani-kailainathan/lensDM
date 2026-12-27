import XCTest
@testable import LensDM

/// The live connection of a real account.
@MainActor
final class ChatConnectionTests: XCTestCase {
    /// Nothing answers here, so it keeps trying until told to stop.
    private func chat() -> ChatModel {
        ChatModel(service: LiveChatService(api: APIClient(baseURL: URL(string: "http://localhost:9")!)))
    }

    func testSigningOutEndsIt() async throws {
        let chat = chat(), ended = expectation(description: "ended")
        let run = Task { await chat.run(myID: "me"); ended.fulfill() }
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(chat.isActive)
        chat.reset()
        await fulfillment(of: [ended], timeout: 10)
        XCTAssertFalse(run.isCancelled, "it ended by itself")
        XCTAssertFalse(chat.isActive)
    }

    func testTheNextAccountKeepsItsOwn() async throws {
        let chat = chat(), ended = expectation(description: "ended")
        Task { await chat.run(myID: "me"); ended.fulfill() }
        try await Task.sleep(for: .seconds(1))
        chat.reset()
        let next = Task { await chat.run(myID: "next") }
        await fulfillment(of: [ended], timeout: 10)
        XCTAssertTrue(chat.isActive, "the old connection ended the new one")
        next.cancel()
    }
}
