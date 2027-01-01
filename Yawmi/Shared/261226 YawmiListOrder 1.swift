import Foundation

// ترتيب المهام داخل القوائم. ترتيب مصفوفة tasks هو الترتيب المعتمد في كل الشاشات.

/// مواضع المهام في تسلسل اليوم: الجسم، العبادة، التعلّم، العمل، الحركة، الأسرة، التواصل، النوم.
enum LogicalOrder {
    static let unknownRank = 4

    /// تُفحص بالترتيب، والأخص قبل الأعم (القراءة مع الأهل أسرة لا تعلّم)
    private static let rules: [(rank: Int, words: Set<String>)] = [
        (8, ["نوم", "النوم"]),
        (6, ["اهل", "اهلي", "اسره", "عائله", "زوجه", "زوجتي", "اولاد", "اطفال", "والدين", "والدي", "والدتي", "امي", "ابي"]),
        (7, ["اتصال", "اتصل", "صديق", "اصدقاء", "زياره", "تواصل"]),
        (1, ["قران", "اذكار", "ورد", "صلاه", "استغفار", "دعاء", "وتر", "ضحي"]),
        (2, ["داء", "موطا", "حديث", "تفسير", "فقه", "سيره", "عقيده"]),
        (0, ["وزن", "وجبه", "وجبات", "فطور", "دواء", "فيتامين", "فيتامينات", "ماء"]),
        (5, ["مشي", "رياضه", "نادي", "تمرين", "تمارين", "جري", "خطوه", "خطوات"]),
        (3, ["بودكاست", "كتاب", "قراءه", "محاضره", "درس", "دوره", "تعلم", "لغه", "استماع"])
    ]

    static func rank(of task: TaskItem) -> Int {
        if task.atDayEnd { return 9 }
        let words = tokens(task.title)
        return rules.first { !$0.words.isDisjoint(with: words) }?.rank ?? unknownRank
    }

    /// كلمات العنوان مع صيغها بلا حروف الجر والعطف و«ال» التعريف
    private static func tokens(_ title: String) -> Set<String> {
        let text = Fmt.searchKey(title)
        var out = Set<String>()
        for part in text.split(whereSeparator: { !$0.isLetter }) {
            let word = String(part)
            out.insert(word)
            for prefix in ["وال", "بال", "ال", "لل", "و", "ب", "ل"] where word.hasPrefix(prefix) && word.count - prefix.count >= 3 {
                out.insert(String(word.dropFirst(prefix.count)))
            }
        }
        return out
    }
}

extension AppState {
    /// المهام الظاهرة في القائمة بترتيبها المعتمد
    func openTasks(in listID: UUID) -> [TaskItem] {
        tasks.filter { $0.listID == listID && ($0.isRecurring || !$0.isDone) }
    }

    /// يعيد ترتيب مهام قائمة في المواضع التي تشغلها، فلا يتأثر غيرها
    mutating func reorderTasks(in listID: UUID, to ids: [UUID]) {
        let slots = tasks.indices.filter { tasks[$0].listID == listID }
        let current = slots.map { tasks[$0] }
        var position: [UUID: Int] = [:]
        for (i, id) in ids.enumerated() where position[id] == nil { position[id] = i }
        // ما لم يُذكر (مثل المنجزة) يبقى بعد المذكور بترتيبه
        let sorted = current.enumerated().sorted { a, b in
            let pa = position[a.element.id] ?? Int.max
            let pb = position[b.element.id] ?? Int.max
            return pa != pb ? pa < pb : a.offset < b.offset
        }.map(\.element)
        for (slot, task) in zip(slots, sorted) { tasks[slot] = task }
    }

    /// مهام «يوم جديد» مقسومة بقوائمك نفسها: ترتيب القوائم، ثم ترتيب المهام داخل كل قائمة.
    /// المتكررة وما بقي من الخطة السابقة تظهر في قائمتها، لا في قسم وحدها.
    func newDayGroups(on day: Date, where visible: (TaskItem) -> Bool) -> [(list: TaskList, ids: [UUID])] {
        let key = DayMath.dayKey(day)
        return sortedLists.compactMap { list in
            guard list.kind.showsInNewDay else { return nil }
            let ids = openTasks(in: list.id).filter { task in
                guard visible(task) else { return false }
                guard task.isRecurring else { return isOpen(task) }
                return task.lastDoneDay != key && (isDueRecurring(task, on: day) || personal.deferredUntil[task.id] == key)
            }.map(\.id)
            return ids.isEmpty ? nil : (list, ids)
        }
    }

    /// مهام الخطة السابقة، المجدول منها وما بقي في الدرج
    var leftoverTasks: Set<UUID> {
        guard let plan else { return [] }
        return Set(plan.blocks.filter { !$0.isTravel }.map(\.taskID) + plan.tray)
    }

    func logicalOrder(in listID: UUID) -> [UUID] {
        Self.logicallySorted(openTasks(in: listID)).map(\.id)
    }

    static func logicallySorted(_ items: [TaskItem]) -> [TaskItem] {
        items.enumerated().sorted { a, b in
            let ra = LogicalOrder.rank(of: a.element), rb = LogicalOrder.rank(of: b.element)
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    /// قبل النسخة ٧ كانت القوائم تُعرض حسب الأولوية ثم تاريخ الإضافة؛
    /// نثبّت ذلك الترتيب كما كان ظاهرًا، ثم نرتّب «كل يوم» منطقيًا مرة واحدة.
    mutating func adoptManualOrder() {
        for list in lists {
            let shown = openTasks(in: list.id).sorted { a, b in
                if a.priority != b.priority { return a.priority.rawValue > b.priority.rawValue }
                return a.createdAt < b.createdAt
            }
            reorderTasks(in: list.id, to: shown.map(\.id))
            if list.kind == .daily { reorderTasks(in: list.id, to: logicalOrder(in: list.id)) }
        }
    }
}
