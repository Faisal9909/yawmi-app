import SwiftUI
import UIKit

// مزامنة «يومي» مع مستودع خاص في GitHub: التطبيق يرفع بياناته، ويستقبل تعديلات Claude للمعاينة.

enum SyncError: Error, Equatable {
    case badToken, denied, notFound, publicRepository, offline, server(Int)

    var message: String {
        switch self {
        case .badToken: return "رمز GitHub غير صحيح أو انتهت مدته. أنشئ رمزًا جديدًا."
        case .denied: return "رفض GitHub الطلب. تأكد أن الرمز يسمح بالقراءة والكتابة في Contents."
        case .notFound: return "المستودع غير موجود، أو الرمز لا يصل إليه."
        case .publicRepository: return "هذا المستودع عام. اجعله خاصًا أولًا حتى لا تُنشر بياناتك."
        case .offline: return "لا اتصال بـGitHub الآن. نعيد المحاولة تلقائيًا."
        case .server(let status): return "تعذّرت المزامنة (رمز \(status))."
        }
    }
}

/// تعديلات كتبها Claude ولم تُطبَّق بعد
struct SyncProposal: Identifiable, Equatable {
    /// بصمة الملف في GitHub: المحتوى نفسه لا يُعرض مرتين
    let id: String
    let note: String
    let block: String
}

struct GitHubStore {
    let repository: String
    let token: String
    var session: URLSession = .shared

    private func call(_ method: String = "GET", _ path: String, query: [String: String] = [:], body: [String: Any]? = nil) async throws -> (status: Int, json: Any?) {
        var parts = URLComponents(string: "https://api.github.com/repos/\(repository)\(path)")!
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        // القراءة من الذاكرة المؤقتة تخفي تعديلًا وصل للتو
        var request = URLRequest(url: parts.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        guard let (data, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else { throw SyncError.offline }
        switch http.statusCode {
        case 401: throw SyncError.badToken
        case 403, 429: throw SyncError.denied
        case 500...: throw SyncError.server(http.statusCode)
        default: return (http.statusCode, try? JSONSerialization.jsonObject(with: data))
        }
    }

    func checkIsPrivate() async throws {
        let (status, json) = try await call("GET", "")
        guard status == 200, let info = json as? [String: Any] else { throw status == 404 ? SyncError.notFound : SyncError.server(status) }
        guard info["private"] as? Bool == true else { throw SyncError.publicRepository }
    }

    /// الفرع ← آخر commit فيه
    func branches() async throws -> [String: String] {
        var all: [String: String] = [:]
        for page in 1...10 {
            let (status, json) = try await call("GET", "/branches", query: ["per_page": "100", "page": "\(page)"])
            guard status == 200, let list = json as? [[String: Any]] else { throw status == 404 ? SyncError.notFound : SyncError.server(status) }
            for branch in list {
                if let name = branch["name"] as? String, let sha = (branch["commit"] as? [String: Any])?["sha"] as? String { all[name] = sha }
            }
            if list.count < 100 { break }
        }
        return all
    }

    func file(_ path: String, branch: String? = nil) async throws -> (sha: String, text: String)? {
        let (status, json) = try await call("GET", "/contents/\(path)", query: branch.map { ["ref": $0] } ?? [:])
        if status == 404 { return nil }
        guard status == 200, let info = json as? [String: Any], let sha = info["sha"] as? String,
              let data = Data(base64Encoded: info["content"] as? String ?? "", options: .ignoreUnknownCharacters),
              let text = String(data: data, encoding: .utf8) else { throw SyncError.server(status) }
        return (sha, text)
    }

    /// يكتب الملف في الفرع الافتراضي إن اختلف محتواه
    func write(_ path: String, _ text: String, message: String) async throws {
        for attempt in 0..<3 {
            let current = try await file(path)
            if current?.text == text { return }
            var body: [String: Any] = ["message": message, "content": Data(text.utf8).base64EncodedString()]
            body["sha"] = current?.sha
            let (status, _) = try await call("PUT", "/contents/\(path)", body: body)
            switch status {
            case 200, 201: return
            case 404: throw SyncError.denied
            // سبقنا commit آخر: نقرأ النسخة الجديدة ونعيد
            case 409 where attempt < 2, 422 where attempt < 2: continue
            default: throw SyncError.server(status)
            }
        }
    }
}

@MainActor
final class DataSync: ObservableObject {
    nonisolated static let secret = KeychainItem(service: "com.alasbali.yawmi.github")
    static let defaultRepository = "Faisal9909/yawmi-data"

    @Published var proposals: [SyncProposal] = []
    @Published private(set) var error: SyncError?
    @Published private(set) var lastSync: Date?
    @Published private(set) var isRunning = false
    @Published private(set) var isConnected: Bool

    var state: (() -> AppState?)?
    /// يطبّق تذاكر WorkOS على قائمة «أعمالي» وحدها
    var applyWork: ((String) -> Void)?
    private var token: String?
    private let session: URLSession
    private let defaults: UserDefaults
    private var timer: Task<Void, Never>?
    private var again = false

    init(session: URLSession = .shared, defaults: UserDefaults = .standard, token: () -> String? = { DataSync.secret.load() }) {
        self.session = session
        self.defaults = defaults
        let saved = token()
        self.token = saved
        isConnected = saved != nil
    }

    var repository: String { defaults.string(forKey: "syncRepository") ?? Self.defaultRepository }

    /// آخر ما رُفع لكل ملف، حتى لا نسأل GitHub دون تغيير
    private var pushed: [String: String] {
        get { defaults.dictionary(forKey: "syncPushed") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "syncPushed") }
    }
    /// الفرع ← آخر commit فُحص وليس فيه تعديل معلّق
    private var settled: [String: String] {
        get { defaults.dictionary(forKey: "syncSettled") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "syncSettled") }
    }
    private var handled: [String] {
        get { defaults.stringArray(forKey: "syncHandled") ?? [] }
        set { defaults.set(Array(newValue.suffix(300)), forKey: "syncHandled") }
    }

    // MARK: الربط

    /// يقبل «المالك/الاسم» أو رابط المستودع
    static func repositoryName(_ text: String) -> String? {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://github.com/", "github.com/"] where name.lowercased().hasPrefix(prefix) { name.removeFirst(prefix.count) }
        if name.hasSuffix(".git") { name.removeLast(4) }
        return name.range(of: "^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$", options: .regularExpression) == nil ? nil : name
    }

    /// الرمز المحصور في مستودع واحد فقط، لا الرمز القديم الذي يفتح الحساب كله
    static func looksValid(_ token: String) -> Bool {
        token.hasPrefix("github_pat_") && token.count > 30 && token.allSatisfy { $0.isASCII && !$0.isWhitespace }
    }

    func connect(repository: String, token: String, save: (String) -> Bool = { DataSync.secret.save($0) }) async throws -> Bool {
        try await GitHubStore(repository: repository, token: token, session: session).checkIsPrivate()
        guard save(token) else { return false }
        forget()
        defaults.set(repository, forKey: "syncRepository")
        self.token = token
        isConnected = true
        await now()
        return true
    }

    func disconnect() {
        Self.secret.delete()
        token = nil
        isConnected = false
        forget()
    }

    private func forget() {
        for key in ["syncPushed", "syncSettled", "syncHandled", "syncWork"] { defaults.removeObject(forKey: key) }
        proposals = []
        error = nil
        lastSync = nil
    }

    // MARK: التشغيل

    /// يجمع التغييرات المتقاربة في رفعة واحدة
    func changed() {
        guard token != nil, state != nil else { return }
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            // مهمة مستقلة، فلا يقطع تغييرٌ لاحق رفعًا بدأ
            Task { await now() }
        }
    }

    func flushInBackground() {
        guard token != nil else { return }
        timer?.cancel()
        let app = UIApplication.shared
        var id = UIBackgroundTaskIdentifier.invalid
        let end = {
            if id != .invalid { app.endBackgroundTask(id); id = .invalid }
        }
        id = app.beginBackgroundTask { end() }
        Task {
            await now()
            end()
        }
    }

    func now() async {
        guard token != nil, state != nil else { return }
        guard !isRunning else { again = true; return }
        isRunning = true
        defer { isRunning = false }
        repeat {
            again = false
            guard let token else { return }
            do {
                let store = GitHubStore(repository: repository, token: token, session: session)
                try await pull(store)
                try await push(store)
                guard self.token == token else { return }
                error = nil
                lastSync = Date()
            } catch {
                guard self.token == token else { return }
                self.error = error as? SyncError ?? .offline
            }
        } while again
    }

    private func push(_ store: GitHubStore) async throws {
        guard let state = state?() else { return }
        let files = [("CLAUDE.md", ReviewText.repositoryGuide), ("yawmi.md", ReviewText.export(state, withGuide: false) + "\n")]
        for (path, text) in files where pushed[path] != text {
            try await store.write(path, text, message: "تحديث \(path) من يومي")
            guard token == store.token else { return }
            pushed[path] = text
        }
    }

    private func pull(_ store: GitHubStore) async throws {
        let heads = try await store.branches()
        if let head = heads[WorkList.branch], head != defaults.string(forKey: "syncWork"), let applyWork {
            let file = try await store.file(WorkList.path, branch: WorkList.branch)
            guard token == store.token else { return }
            if let file { applyWork(file.text) }
            defaults.set(head, forKey: "syncWork")
        }
        var checked = settled.filter { heads[$0.key] != nil }
        var found: [SyncProposal] = []
        for (branch, head) in heads.sorted(by: { $0.key < $1.key }) where checked[branch] != head {
            guard let file = try await store.file("changes.md", branch: branch), !handled.contains(file.sha) else {
                checked[branch] = head
                continue
            }
            let parts = ReviewText.split(file.text)
            guard let block = parts.block else {
                checked[branch] = head
                continue
            }
            if !found.contains(where: { $0.id == file.sha }) { found.append(SyncProposal(id: file.sha, note: parts.prose, block: block)) }
        }
        guard token == store.token else { return }
        settled = checked
        // ما طُبّق أثناء الجلب لا يعود
        found.removeAll { handled.contains($0.id) }
        if found != proposals { proposals = found }
    }

    /// طُبّقت أو تُجوهلت، فلا تُعرض مرة أخرى
    func settle(_ proposal: SyncProposal) {
        handled.append(proposal.id)
        proposals.removeAll { $0.id == proposal.id }
    }
}

// MARK: - الواجهة

/// أعلى «اليوم»: تعديلات تنتظر المعاينة، أو توقف المزامنة لسبب يحتاج تدخلك
struct SyncCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var sync: DataSync

    var body: some View {
        if let proposal = sync.proposals.first {
            card("تعديلات من Claude", detail: proposal.note, action: "عاين", tint: .accentColor) { model.openProposal = proposal }
        } else if let error = sync.error, error != .offline {
            card("توقفت المزامنة مع Claude", detail: error.message, action: "الإعدادات", tint: .orange) { model.showSettings = true }
        }
    }

    private func card(_ title: String, detail: String, action: String, tint: Color, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    if !detail.isEmpty { Text(detail).font(.caption).lineLimit(2).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 8)
                Text(action).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(tint)
            .padding(12)
            .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .padding(.vertical, 6)
    }
}

struct SyncSection: View {
    @ObservedObject var sync: DataSync
    @State private var repository = DataSync.defaultRepository
    @State private var token = ""
    @State private var checking = false
    @State private var error: String?
    @State private var confirmDisconnect = false

    var body: some View {
        Section {
            if sync.isConnected {
                LabeledContent("المستودع", value: sync.repository)
                LabeledContent("آخر مزامنة", value: sync.lastSync.map { Fmt.time($0) } ?? "—")
                if let error = sync.error { Text(error.message).font(.caption).foregroundStyle(.red) }
                Button(sync.isRunning ? "يزامن…" : "زامن الآن") { Task { await sync.now() } }.disabled(sync.isRunning)
                Button("أوقف المزامنة", role: .destructive) { confirmDisconnect = true }
                    .confirmationDialog("إيقاف المزامنة؟", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                        Button("أوقفها", role: .destructive) { sync.disconnect() }
                    } message: {
                        Text("يُحذف الرمز من الجوال، ويبقى ما رُفع في GitHub حتى تحذفه منه.")
                    }
            } else {
                TextField("المالك/المستودع", text: $repository)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("github_pat_…", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(checking ? "يتحقق…" : "اربط المستودع") { connect() }.disabled(token.isEmpty || checking)
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
                Link("أنشئ رمزًا من GitHub", destination: URL(string: "https://github.com/settings/personal-access-tokens/new?name=Yawmi&contents=write")!)
            }
        } header: {
            Text("المزامنة مع Claude عبر GitHub")
        } footer: {
            Text("تُرفع قوائمك وأهدافك ومحاسبتك وميزانيتك وجدول يومك وإعداداتك (ومنها اسم مدينتك) إلى مستودعك الخاص عند كل تغيير، ويحتفظ GitHub بنسخها السابقة. تعديلات Claude تظهر في «اليوم» لتعاينها قبل تطبيقها.")
        }
    }

    private func connect() {
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name = DataSync.repositoryName(repository) else { error = "اكتب المستودع هكذا: المالك/الاسم."; return }
        guard DataSync.looksValid(value) else { error = "استعمل رمزًا من نوع Fine-grained، ويبدأ بـ github_pat_."; return }
        checking = true
        error = nil
        Task { @MainActor in
            defer { checking = false }
            do {
                if try await sync.connect(repository: name, token: value) { token = "" } else { error = "تعذّر حفظ الرمز في سلسلة المفاتيح." }
            } catch {
                self.error = (error as? SyncError ?? .offline).message
            }
        }
    }
}
