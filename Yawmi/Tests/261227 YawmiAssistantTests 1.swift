import XCTest
@testable import Yawmi

/// يرد على الطلبات محليًا، فلا يخرج شيء إلى الشبكة
private final class FakeServer: URLProtocol {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = ""
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class YawmiAssistantTests: XCTestCase {
    private var client: AssistantClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeServer.self]
        return AssistantClient(session: URLSession(configuration: config))
    }

    private func stream(_ pieces: [String], stop: String = "end_turn") -> String {
        func event(_ object: [String: Any]) -> String {
            "event: x\ndata: " + String(data: try! JSONSerialization.data(withJSONObject: object), encoding: .utf8)! + "\n\n"
        }
        return event(["type": "message_start"])
            + event(["type": "content_block_delta", "delta": ["type": "thinking_delta", "thinking": "سر"]])
            + pieces.map { event(["type": "content_block_delta", "delta": ["type": "text_delta", "text": $0]]) }.joined()
            + event(["type": "message_delta", "delta": ["stop_reason": stop]]) + event(["type": "message_stop"])
    }

    @MainActor private func finish(_ chat: AssistantChat) async throws {
        for _ in 0..<200 where chat.isSending { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertFalse(chat.isSending)
    }

    func testRequestShape() throws {
        let request = try AssistantClient.request(key: "sk-ant-x", turns: [("user", "مرحبا")])
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "sk-ant-x")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual((body["messages"] as? [[String: String]])?.first, ["role": "user", "content": "مرحبا"])
        XCTAssertTrue((body["system"] as? String)?.contains(ReviewText.endMark) == true)
        XCTAssertFalse(String(data: request.httpBody!, encoding: .utf8)!.contains("sk-ant-x"))
    }

    @MainActor func testReplyBecomesReviewableEditAndDataIsResentOnlyWhenChanged() async throws {
        var state = AppState.initial()
        let task = state.addTask(title: "الوزن", listID: state.listID(.daily), minutes: 30, toToday: false)
        FakeServer.status = 200
        FakeServer.body = stream(["سأقصّرها.\n```\n# يومي\n# القوائم\n## كل يوم\n- [#\(ReviewText.hex(task.id))] الوزن", " | المدة 10\n# نهاية يومي\n```"])
        let chat = AssistantChat(client: client, key: { "sk-ant-x" })
        chat.draft = "قصّر الوزن"
        chat.send(state: state)
        try await finish(chat)
        XCTAssertNil(chat.error)
        let parts = ReviewText.split(try XCTUnwrap(chat.messages.last).text)
        XCTAssertEqual(parts.prose, "سأقصّرها.")
        let result = ReviewText.apply(try XCTUnwrap(parts.block), to: state)
        XCTAssertEqual(result.state.task(task.id)?.duration, 10)
        XCTAssertEqual(result.problems, [])

        chat.draft = "شكرًا"
        chat.send(state: state)
        try await finish(chat)
        XCTAssertEqual(chat.messages[2].payload, "شكرًا")
        chat.draft = "والآن"
        chat.send(state: result.state)
        try await finish(chat)
        XCTAssertTrue(chat.messages[4].payload.contains("المدة 10"))
        XCTAssertEqual(chat.messages.map(\.role), [.user, .assistant, .user, .assistant, .user, .assistant])
    }

    @MainActor func testFailuresKeepTheQuestionAndLeaveNoHalfReply() async throws {
        let chat = AssistantChat(client: client, key: { "sk-ant-x" })
        let error = #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#
        let cases: [(Int, String, AssistantError)] = [
            (401, error, .badKey),
            (529, "", .busy),
            (200, stream(["نصف"], stop: "max_tokens"), .tooLong),
            (200, stream([], stop: "refusal"), .refused),
            (200, "data: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"نصف\"}}\n\n", .offline),
            (200, "data: {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"x\"}}\n\n", .busy),
        ]
        for (status, body, expected) in cases {
            FakeServer.status = status
            FakeServer.body = body
            chat.draft = "سؤال"
            chat.send(state: .initial())
            try await finish(chat)
            XCTAssertEqual(chat.error, expected.message)
            XCTAssertTrue(chat.messages.isEmpty)
            XCTAssertEqual(chat.draft, "سؤال")
        }
    }

    func testUnfinishedBlockIsNeverOffered() {
        XCTAssertNil(ReviewText.split("كلام\n# يومي\n- حذف").block)
        XCTAssertEqual(ReviewText.split("كلام\n# يومي\n- حذف").prose, "كلام")
    }

    func testKeyShape() {
        XCTAssertTrue(AssistantKey.looksValid("sk-ant-api03-" + String(repeating: "a", count: 40)))
        for bad in ["", "sk-proj-abcdefghijklmnopqrstuvwxyz", "sk-ant-admin01-abcdefghijklmnop", "sk-ant-oat01-abcdefghijklmnopqr"] {
            XCTAssertFalse(AssistantKey.looksValid(bad))
        }
    }
}
