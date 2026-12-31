import XCTest
@testable import Yawmi

/// مستودع GitHub مصغّر في الذاكرة، فلا يخرج شيء إلى الشبكة
private final class FakeGitHub: URLProtocol {
    struct File { var sha: String; var text: String }
    nonisolated(unsafe) static var files: [String: [String: File]] = [:] // الفرع ← المسار ← الملف
    nonisolated(unsafe) static var heads: [String: String] = [:]
    nonisolated(unsafe) static var isPrivate = true
    nonisolated(unsafe) static var forced: Int?
    nonisolated(unsafe) static var conflicts = 0
    nonisolated(unsafe) static var log: [String] = []
    nonisolated(unsafe) static var counter = 0

    static func reset() { files = [:]; heads = [:]; isPrivate = true; forced = nil; conflicts = 0; log = []; counter = 0 }

    static func put(_ path: String, _ text: String, branch: String) {
        counter += 1
        files[branch, default: [:]][path] = File(sha: "blob\(counter)", text: text)
        heads[branch] = "head\(counter)"
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (status, json) = respond()
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: json))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func respond() -> (Int, Any) {
        let url = request.url!
        let path = url.path.replacingOccurrences(of: "/repos/me/data", with: "")
        let method = request.httpMethod ?? "GET"
        Self.log.append("\(method) \(path)")
        if let forced = Self.forced { return (forced, [String: String]()) }
        if path.isEmpty { return (200, ["private": Self.isPrivate]) }
        if path == "/branches" { return (200, Self.heads.map { ["name": $0.key, "commit": ["sha": $0.value]] as [String: Any] }) }
        let name = path.replacingOccurrences(of: "/contents/", with: "")
        let ref = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "ref" }?.value ?? "main"
        let current = Self.files[ref]?[name]
        if method == "GET" {
            guard let current else { return (404, [String: String]()) }
            return (200, ["sha": current.sha, "content": Data(current.text.utf8).base64EncodedString(options: .lineLength76Characters)])
        }
        if Self.conflicts > 0 { Self.conflicts -= 1; return (409, [String: String]()) }
        let body = try! JSONSerialization.jsonObject(with: Self.read(request)) as! [String: String]
        guard body["sha"] == current?.sha else { return (409, [String: String]()) }
        Self.put(name, String(data: Data(base64Encoded: body["content"]!)!, encoding: .utf8)!, branch: "main")
        return (201, [String: String]())
    }

    private static func read(_ request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

@MainActor
final class YawmiSyncTests: XCTestCase {
    private var state = AppState.initial()
    private var defaults: UserDefaults!

    override func setUp() async throws {
        FakeGitHub.reset()
        state = AppState.initial()
        defaults = UserDefaults(suiteName: "sync-tests")
        defaults.removePersistentDomain(forName: "sync-tests")
        defaults.set("me/data", forKey: "syncRepository")
    }

    private func makeSync() -> DataSync {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeGitHub.self]
        let sync = DataSync(session: URLSession(configuration: config), defaults: defaults, token: { "github_pat_test" })
        sync.state = { self.state }
        sync.applyWork = { if let next = WorkList.apply($0, to: self.state) { self.state = next } }
        return sync
    }

    private func change(_ body: String) -> String { "2026-12-28 10:00\nقصّرت الوزن.\n\n# يومي\n# القوائم\n## كل يوم\n\(body)\n# نهاية يومي\n" }

    func testAppChangesReachAnEmptyRepositoryAndUnchangedStateIsNotSentAgain() async {
        let sync = makeSync()
        await sync.now()
        XCTAssertNil(sync.error)
        XCTAssertNotNil(sync.lastSync)
        XCTAssertEqual(FakeGitHub.files["main"]?["CLAUDE.md"]?.text, ReviewText.repositoryGuide)
        FakeGitHub.log = []
        await sync.now()
        XCTAssertFalse(FakeGitHub.log.contains { $0.hasSuffix("yawmi.md") })
        _ = state.addTask(title: "مهمة من التطبيق", listID: state.listID(.week), minutes: 20, toToday: false)
        await sync.now()
        XCTAssertTrue(FakeGitHub.files["main"]?["yawmi.md"]?.text.contains("مهمة من التطبيق") == true)
        XCTAssertFalse(FakeGitHub.log.contains("PUT /contents/CLAUDE.md"))
    }

    func testClaudeProposalFromItsBranchIsShownOnceThenReplaced() async throws {
        let task = state.addTask(title: "الوزن", listID: state.listID(.daily), minutes: 30, toToday: false)
        let sync = makeSync()
        await sync.now()
        let line = "- \(ReviewText.Codes(state)[task.id]) الوزن | المدة 10"
        FakeGitHub.put("changes.md", change(line), branch: "claude/a")
        FakeGitHub.heads["claude/b"] = "same"
        FakeGitHub.files["claude/b"] = FakeGitHub.files["claude/a"]
        await sync.now()
        let proposal = try XCTUnwrap(sync.proposals.first)
        XCTAssertEqual(sync.proposals.count, 1)
        XCTAssertTrue(proposal.note.contains("قصّرت الوزن"))
        let result = ReviewText.apply(proposal.block, to: state)
        XCTAssertEqual(result.state.task(task.id)?.duration, 10)
        // يبقى معلّقًا بعد إعادة فتح التطبيق
        let reopened = makeSync()
        await reopened.now()
        XCTAssertEqual(reopened.proposals, [proposal])
        reopened.settle(proposal)
        await reopened.now()
        XCTAssertTrue(reopened.proposals.isEmpty)
        // الفرع المفحوص لا يُقرأ ثانية حتى يتغير
        FakeGitHub.log = []
        await reopened.now()
        XCTAssertFalse(FakeGitHub.log.contains { $0.hasSuffix("changes.md") })
        FakeGitHub.put("changes.md", change("- مهمة ثانية"), branch: "claude/a")
        await reopened.now()
        XCTAssertEqual(reopened.proposals.count, 1)
        XCTAssertTrue(reopened.proposals[0].block.contains("مهمة ثانية"))
    }

    private func work(_ lines: String) -> String { "2026-12-31 18:30\n\n# أعمالي\n\(lines)\n# نهاية أعمالي\n" }
    private var workTasks: [TaskItem] {
        guard let list = state.lists.first(where: { $0.name == WorkList.name }) else { return [] }
        return state.tasks.filter { $0.listID == list.id }
    }

    func testWorkListArrivesAloneAndCompletionReturnsToWorkOS() async throws {
        let mine = state.addTask(title: "مهمتي", listID: state.listID(.week), minutes: nil, toToday: false)
        FakeGitHub.put("work.md", work("- [ ] مراجعة الاستراتيجية\n- [ ] سماع العينة"), branch: "workos")
        let sync = makeSync()
        await sync.now()
        XCTAssertTrue(sync.proposals.isEmpty)
        XCTAssertEqual(workTasks.map(\.title), ["مراجعة الاستراتيجية", "سماع العينة"])
        XCTAssertTrue(FakeGitHub.files["main"]?["yawmi.md"]?.text.contains("سماع العينة") == true)
        // الإنجاز في التطبيق يصل في «المنجز»، والحذف لا يصل
        state.complete(taskID: workTasks[0].id)
        await sync.now()
        let sent = try XCTUnwrap(FakeGitHub.files["main"]?["yawmi.md"]?.text)
        XCTAssertTrue(sent.contains("| أعمالي | مراجعة الاستراتيجية)"))
        XCTAssertTrue(ReviewText.apply(sent, to: state).problems.isEmpty)
        // ملف قديم ما زال يعدّها مفتوحة لا يعيدها
        FakeGitHub.put("work.md", work("- [ ] مراجعة الاستراتيجية\n- [x] سماع العينة\n- [ ] تجربة التطبيق"), branch: "workos")
        await sync.now()
        XCTAssertEqual(workTasks.filter { !$0.isDone }.map(\.title), ["تجربة التطبيق"])
        XCTAssertEqual(workTasks.count, 3)
        XCTAssertNotNil(state.task(mine.id))
    }

    func testWorkListTouchesOnlyItsOwnTasksAndRejectsBrokenFiles() {
        _ = state.addTask(title: "تجربة", listID: state.listID(.week), minutes: nil, toToday: false)
        state = WorkList.apply(work("- [ ] تجربة"), to: state)!
        let list = state.lists.first { $0.name == WorkList.name }!.id
        _ = state.addTask(title: "أضفتها بنفسي", listID: list, minutes: nil, toToday: false)
        state = WorkList.apply(work("- [-] تجربة"), to: state)!
        XCTAssertEqual(workTasks.map(\.title), ["أضفتها بنفسي"])
        XCTAssertTrue(state.tasks.contains { $0.title == "تجربة" })
        XCTAssertNil(WorkList.apply(work("- [-] تجربة"), to: state))
        XCTAssertNil(WorkList.parse("# أعمالي\n- [ ] ناقص"))
        XCTAssertNil(WorkList.parse(work("- حذف كل شيء")))
    }

    func testUnfinishedProposalIsNotShown() async {
        FakeGitHub.put("changes.md", "# يومي\n- حذف", branch: "claude/a")
        let sync = makeSync()
        await sync.now()
        XCTAssertTrue(sync.proposals.isEmpty)
        XCTAssertNil(sync.error)
    }

    func testConflictIsRetriedAndErrorsAreReported() async {
        let sync = makeSync()
        FakeGitHub.conflicts = 2
        await sync.now()
        XCTAssertNil(sync.error)
        XCTAssertNotNil(FakeGitHub.files["main"]?["yawmi.md"])
        // التعارض المستمر يظهر خطأً، ولا يُحسب رفعًا ناجحًا
        _ = state.addTask(title: "مهمة أخرى", listID: state.listID(.week), minutes: nil, toToday: false)
        FakeGitHub.conflicts = 3
        await sync.now()
        XCTAssertEqual(sync.error, .server(409))
        for (status, expected) in [(401, SyncError.badToken), (403, .denied), (404, .notFound), (502, .server(502))] {
            FakeGitHub.forced = status
            await sync.now()
            XCTAssertEqual(sync.error, expected)
        }
        FakeGitHub.forced = nil
        await sync.now()
        XCTAssertNil(sync.error)
    }

    func testPublicRepositoryIsRefusedBeforeAnythingIsSent() async {
        FakeGitHub.isPrivate = false
        let sync = makeSync()
        var saved = false
        do {
            _ = try await sync.connect(repository: "me/data", token: "github_pat_new", save: { _ in saved = true; return true })
            XCTFail("قُبل مستودع عام")
        } catch { XCTAssertEqual(error as? SyncError, .publicRepository) }
        XCTAssertFalse(saved)
        XCTAssertFalse(FakeGitHub.log.contains { $0.hasPrefix("PUT") })
    }

    func testRepositoryNameAndTokenShape() {
        XCTAssertEqual(DataSync.repositoryName(" https://github.com/me/yawmi-data.git "), "me/yawmi-data")
        XCTAssertNil(DataSync.repositoryName("yawmi-data"))
        XCTAssertNil(DataSync.repositoryName("me/data/../x"))
        XCTAssertTrue(DataSync.looksValid("github_pat_" + String(repeating: "a", count: 40)))
        XCTAssertFalse(DataSync.looksValid("ghp_" + String(repeating: "a", count: 40)))
    }

    func testGuideExampleIsReadable() {
        XCTAssertNotNil(ReviewText.split(ReviewText.repositoryGuide).block)
    }
}
