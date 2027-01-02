import SwiftUI

/// المحادثة مع Claude من الإعدادات. كل تعديل يمر بشاشة المعاينة.
struct AssistantView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var chat: AssistantChat
    @State private var hasKey = true
    @State private var review: ReviewBlock?

    private struct ReviewBlock: Identifiable {
        let id = UUID()
        let text: String
    }

    var body: some View {
        Group {
            if hasKey { conversation } else { Form { AssistantKeySection(onSaved: { hasKey = chat.hasKey }) } }
        }
        .navigationTitle("اسأل Claude")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !chat.messages.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button("محادثة جديدة", systemImage: "square.and.pencil") { chat.reset() }
                }
            }
        }
        .sheet(item: $review) { ReviewPasteView(text: $0.text).yawmiEnvironment(model) }
        .onAppear { hasKey = chat.hasKey }
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if chat.messages.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("اكتب ما تريد تغييره، وستعاين التعديلات قبل تطبيقها.")
                            ForEach(["خفف جدولي هذا الأسبوع", "رتّب «كل يوم» حسب وقت أدائها", "راجع أهدافي المتأخرة واقترح خطة"], id: \.self) { idea in
                                Button(idea) { chat.draft = idea }.buttonStyle(.bordered)
                            }
                            Text("تُرسل قوائمك وأهدافك ومحاسبتك وميزانيتك وجدول يومك وإعداداتك مع سؤالك إلى Claude، ويُحسب الاستخدام من رصيد مفتاحك.")
                                .font(.caption)
                        }
                        .foregroundStyle(.secondary)
                    }
                    ForEach(chat.messages) { bubble($0) }
                    if chat.isSending { pending }
                    if let error = chat.error { Text(error).foregroundStyle(.red).font(.callout) }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding()
            }
            .onChange(of: chat.messages.count) { _, _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: chat.live) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
        }
        .safeAreaInset(edge: .bottom) { composer }
    }

    @ViewBuilder
    private func bubble(_ message: AssistantChat.Message) -> some View {
        if message.role == .user {
            Text(message.text)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color.accentColor.opacity(0.25), in: RoundedRectangle(cornerRadius: 16))
        } else {
            let parts = ReviewText.split(message.text)
            VStack(alignment: .leading, spacing: 10) {
                if !parts.prose.isEmpty { Text(parts.prose).textSelection(.enabled) }
                if let block = parts.block {
                    Button("عاين التعديلات", systemImage: "checklist") { review = ReviewBlock(text: block) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private var pending: some View {
        let prose = ReviewText.split(chat.live).prose
        return VStack(alignment: .leading, spacing: 10) {
            if !prose.isEmpty { Text(prose) }
            HStack(spacing: 8) {
                ProgressView()
                Text(chat.live.contains(ReviewText.startMark) ? "يجهّز التعديلات…" : "يفكّر…").foregroundStyle(.secondary)
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("ماذا تريد أن تغيّر؟", text: $chat.draft, axis: .vertical)
                .lineLimit(1...5)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
            if chat.isSending {
                Button { chat.stop() } label: { Image(systemName: "stop.circle.fill").font(.title) }
                    .accessibilityLabel("إيقاف")
            } else {
                Button { chat.send(state: model.state) } label: { Image(systemName: "arrow.up.circle.fill").font(.title) }
                    .accessibilityLabel("إرسال")
                    .disabled(chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(.bar)
    }
}

/// إدخال مفتاح Claude أو حذفه
struct AssistantKeySection: View {
    /// في الإعدادات: رابط المحادثة بعد حفظ المفتاح
    var chat: AssistantChat?
    var onSaved: () -> Void = {}
    @EnvironmentObject private var model: AppModel
    @State private var text = ""
    @State private var saved = false
    @State private var checking = false
    @State private var error: String?

    var body: some View {
        Section {
            if saved {
                if let chat { NavigationLink("اسأل Claude") { AssistantView(chat: chat).yawmiEnvironment(model) } }
                Button("احذف المفتاح", role: .destructive) {
                    AssistantKey.delete()
                    saved = false
                }
            } else {
                SecureField("sk-ant-…", text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(checking ? "يتحقق…" : "احفظ المفتاح") { save() }
                    .disabled(text.isEmpty || checking)
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
                Link("أنشئ مفتاحًا من Claude Console", destination: URL(string: "https://platform.claude.com/settings/keys")!)
            }
        } header: {
            Text("مساعد Claude")
        } footer: {
            Text("يُحفظ المفتاح في سلسلة مفاتيح هذا الجهاز. عند سؤال المساعد تُرسل قوائمك وأهدافك ومحاسبتك وميزانيتك وجدول يومك وإعداداتك إلى Claude.")
        }
        .onAppear { saved = AssistantKey.load() != nil }
    }

    private func save() {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AssistantKey.looksValid(key) else { error = "هذا ليس مفتاح API من Claude Console. يبدأ المفتاح بـ sk-ant-api."; return }
        checking = true
        error = nil
        Task { @MainActor in
            defer { checking = false }
            do {
                try await AssistantClient().check(key: key)
                guard AssistantKey.save(key) else { error = "تعذّر حفظ المفتاح في سلسلة المفاتيح."; return }
                text = ""
                saved = true
                onSaved()
            } catch {
                self.error = (error as? AssistantError ?? .offline).message
            }
        }
    }
}
