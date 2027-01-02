import Foundation

// قائمة «بيننا»: ملاحظاتك المفتوحة في تطبيق «بيننا» تظهر مهامًا عادية مثل بقية القوائم.

struct BaynanaNote: Codable, Equatable {
    enum Level: String, Codable { case urgent, important, normal }
    let id: UUID
    let text: String
    let level: Level
}

enum BaynanaList {
    static let name = "بيننا"

    /// رمز المهمة هو رمز الملاحظة. nil إذا لم يتغير شيء.
    /// ما أنجزته أو حذفته هنا لا يعود، وما أُغلق في «بيننا» يخرج من القائمة ومن اليوم.
    static func apply(_ notes: [BaynanaNote], to old: AppState) -> AppState? {
        var state = old
        var seen: [UUID: String] = [:]
        for note in notes {
            let title = ReviewText.clean(note.text)
            guard !title.isEmpty, seen[note.id] == nil else { continue }
            seen[note.id] = title
            if let i = state.tasks.firstIndex(where: { $0.id == note.id }) {
                // عُدّل النص في «بيننا» بعد آخر قراءة
                if let before = old.baynanaNotes[note.id], before != title { state.tasks[i].title = title }
            } else if old.baynanaNotes[note.id] == nil {
                _ = state.addTask(title: title, listID: listID(in: &state), minutes: nil, toToday: false,
                                  id: note.id, priority: note.level == .normal ? .normal : .high)
            }
        }
        for id in old.baynanaNotes.keys where seen[id] == nil {
            guard let task = state.task(id), state.isOpen(task) else { continue }
            state.tasks.removeAll { $0.id == id }
            state.removeFromPlan(id)
        }
        state.baynanaNotes = seen
        return state == old ? nil : state
    }

    private static func listID(in state: inout AppState) -> UUID {
        if let list = state.lists.first(where: { $0.kind == .custom && Fmt.searchKey($0.name) == Fmt.searchKey(name) }) { return list.id }
        let list = TaskList(name: name, kind: .custom, colorIndex: Palette.names.firstIndex(of: "بنفسجي") ?? Palette.task,
                            sortIndex: (state.lists.map(\.sortIndex).max() ?? 0) + 1)
        state.lists.append(list)
        return list.id
    }
}
