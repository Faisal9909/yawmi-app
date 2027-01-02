import Foundation
import Security
import SwiftUI

struct BaynanaTodayItem: Decodable, Identifiable {
    enum Level: String, Decodable {
        case urgent, important, normal

        var title: String {
            switch self {
            case .urgent: return "عاجل"
            case .important: return "مهم"
            case .normal: return "عادي"
            }
        }
    }

    let id: UUID
    let text: String
    let level: Level

    var sourceURL: URL? { URL(string: "baynana://note/\(id.uuidString)") }

    /// بيانات Keychain تبقى بعد حذف «بيننا»، فلا تُعرض إلا وهو مثبت.
    @MainActor static var hasOpenItems: Bool {
        guard let url = URL(string: "baynana://home"), UIApplication.shared.canOpenURL(url) else { return false }
        return load()?.isEmpty == false
    }

    static func load() -> [Self]? {
        // «بيننا» يكتب ملاحظاته المفتوحة في Keychain مشترك بين تطبيقات الحساب نفسه.
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "baynana-open-notes",
            kSecAttrAccount as String: "v1",
            kSecAttrAccessGroup as String: "3YD9HVBSBL.com.alasbali.shared",
            kSecReturnData as String: true
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode([Self].self, from: data)
    }
}

extension AppModel {
    var canScheduleBaynanaItem: Bool {
        guard let plan else { return false }
        return !plan.isClosed && plan.end > Date()
    }

    func addBaynanaToToday(_ item: BaynanaTodayItem) {
        let title = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard state.task(item.id) == nil, !title.isEmpty else { return }
        let schedule = canScheduleBaynanaItem
        update { state in
            _ = state.addTask(title: title, listID: state.listID(.week), minutes: nil, toToday: schedule,
                              id: item.id, priority: item.level == .normal ? .normal : .high)
        }
        if state.plan?.tray.contains(item.id) == true { placeNow(item.id) }
    }
}

struct BaynanaTodaySection: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var phase
    @State private var items: [BaynanaTodayItem]?
    @State private var showingList = false

    var body: some View {
        Button {
            refresh()
            showingList = true
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Label("بيننا", systemImage: "person.2")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if let items {
                        Text("\(Fmt.num(items.count)) مفتوحة").font(.caption).foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                }
                if let items, !items.isEmpty {
                    ForEach(items.prefix(2)) { item in
                        Text(item.text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .padding(.vertical, 4)
        .onChange(of: phase, initial: true) { _, phase in
            if phase == .active { refresh() }
        }
        .sheet(isPresented: $showingList) {
            NavigationStack {
                List {
                    if let items {
                        if items.isEmpty {
                            Text("لا توجد بنود مفتوحة لك في بيننا.").foregroundStyle(.secondary)
                        }
                        ForEach(items) { item in
                            itemRow(item)
                        }
                    } else {
                        Text("افتح النسخة المحدّثة من بيننا مرة واحدة لتظهر قائمتك هنا.")
                            .foregroundStyle(.secondary)
                    }
                    if let url = URL(string: "baynana://home") {
                        Link("افتح بيننا", destination: url)
                    }
                }
                .refreshable { await refresh() }
                .navigationTitle("بيننا")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("إغلاق") { showingList = false } }
            }
            .yawmiEnvironment(model)
        }
    }

    private func itemRow(_ item: BaynanaTodayItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.text)
            Text(item.level.title).font(.caption).foregroundStyle(.secondary)
            HStack {
                if model.state.task(item.id) != nil {
                    Label("مضافة إلى يومي", systemImage: "checkmark").foregroundStyle(.secondary)
                } else {
                    Button(model.canScheduleBaynanaItem ? "أضف لليوم" : "احفظ في مهامي", systemImage: "plus") {
                        refresh()
                        if let currentItem = items?.first(where: { $0.id == item.id }) {
                            model.addBaynanaToToday(currentItem)
                        }
                    }
                    .buttonStyle(.borderless)
                }
                Spacer(minLength: 8)
                if let url = item.sourceURL {
                    Link("افتح الأصل", destination: url).buttonStyle(.borderless)
                }
            }
            .font(.caption.weight(.semibold))
        }
        .padding(.vertical, 4)
    }

    @MainActor
    private func refresh() { items = BaynanaTodayItem.load() }
}
