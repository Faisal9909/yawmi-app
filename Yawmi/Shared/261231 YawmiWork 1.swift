import Foundation

// قائمة «أعمالي» نسخة من تذاكر WorkOS. تصل في ملف work.md وتُطبَّق وحدها دون معاينة،
// فلا تلمس إلا هذه القائمة، ولا تحذف منها ما أضافه المستخدم بنفسه.

enum WorkList {
    static let name = "أعمالي"
    static let branch = "workos"
    static let path = "work.md"
    static let startMark = "# أعمالي"
    static let endMark = "# نهاية أعمالي"
    static let limit = 20

    enum Mark: String { case open = " ", done = "x", withdrawn = "-" }
    struct Item: Equatable { var mark: Mark; var title: String }

    /// nil إذا كان الملف ناقصًا أو فيه سطر غير مفهوم، فلا يُطبَّق نصفه
    static func parse(_ text: String) -> [Item]? {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let start = lines.firstIndex(of: startMark), let end = lines.lastIndex(of: endMark), start < end else { return nil }
        var items: [Item] = []
        for line in lines[(start + 1)..<end] where !line.isEmpty {
            guard line.hasPrefix("- ["), line.count > 6 else { return nil }
            let body = Array(line)
            guard let mark = Mark(rawValue: String(body[3])), body[4] == "]", body[5] == " " else { return nil }
            let title = ReviewText.clean(String(body[6...]))
            guard !title.isEmpty, title.count <= 200 else { return nil }
            items.append(Item(mark: mark, title: title))
        }
        return items.count <= limit ? items : nil
    }

    /// nil إذا لم يتغير شيء
    static func apply(_ text: String, to old: AppState) -> AppState? {
        guard let items = parse(text) else { return nil }
        var state = old
        var changed = false
        func key(_ text: String) -> String { Fmt.searchKey(ReviewText.clean(text)) }
        let listID: UUID
        if let list = state.lists.first(where: { $0.kind == .custom && key($0.name) == key(name) }) {
            listID = list.id
        } else {
            guard items.contains(where: { $0.mark == .open }) else { return nil }
            let list = TaskList(name: name, kind: .custom, colorIndex: Palette.task, sortIndex: (state.lists.map(\.sortIndex).max() ?? 0) + 1)
            state.lists.append(list)
            listID = list.id
            changed = true
        }
        for item in items {
            let same = state.tasks.filter { $0.listID == listID && !$0.isRecurring && key($0.title) == key(item.title) }
            let open = same.first { !$0.isDone }
            switch item.mark {
            case .open:
                // المنجز هنا لا يعود، فقد لا يكون WorkOS قرأ الإنجاز بعد
                guard same.isEmpty else { continue }
                _ = state.addTask(title: item.title, listID: listID, minutes: nil, toToday: false)
            case .done:
                guard let open else { continue }
                state.complete(taskID: open.id)
            case .withdrawn:
                guard let open else { continue }
                state.tasks.removeAll { $0.id == open.id }
                state.removeFromPlan(open.id)
            }
            changed = true
        }
        return changed ? state : nil
    }
}

extension ReviewText {
    /// ما أُنجز في آخر 14 يومًا من غير المتكرر، ليعرف Claude أن المهمة أُنجزت ولم تُحذف
    static func doneLines(_ state: AppState, now: Date) -> [String] {
        let since = DayMath.addDays(-14, to: now)
        let done = state.tasks.filter { !$0.isRecurring && $0.isDone && ($0.doneAt ?? .distantPast) >= since }
            .sorted { ($0.doneAt ?? now) > ($1.doneAt ?? now) }
        guard !done.isEmpty else { return [] }
        return ["", "# المنجز"] + done.map { task in
            "- (\(DayMath.dayKey(task.doneAt ?? now)) | \(clean(state.list(task.listID)?.name ?? "")) | \(clean(task.title)))"
        }
    }
}
