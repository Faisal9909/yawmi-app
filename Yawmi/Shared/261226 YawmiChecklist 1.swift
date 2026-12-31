import Foundation

// قائمة التشييك في الودجت: ما لم يُنجز يبقى حتى لو فات موعده، والتنقل بين الصفحات يوصل إلى كل عنصر.

struct ChecklistItem: Identifiable, Hashable {
    /// العبادات بلا مدة في الجدول، فتُعد فائتة بعد ربع ساعة من موعدها
    static let routineGrace: TimeInterval = 15 * 60
    static let accountID = "account"

    var id: String
    var title: String
    var start: Date? = nil
    var end: Date? = nil
    var taskID: UUID? = nil
    var routineID: String? = nil
    var colorIndex = 0
    var done = false

    /// محاسبة اليوم: تكتمل بالإجابة عن بنودها، فلا تُنجز بلمسة واحدة
    var isAccount: Bool { id == Self.accountID }

    func isOverdue(at date: Date) -> Bool {
        guard !done, let limit = end ?? start?.addingTimeInterval(Self.routineGrace) else { return false }
        return limit <= date
    }
}

extension DayPlan {
    /// آخر يوم الخطة: الرابعة فجرًا التالية (بداية يوم المحاسبة نفسها)، أو نهاية النافذة إن تجاوزتها
    var dayEnd: Date {
        let next = DayMath.addDays(1, to: Accountability.day(of: start))
        return max(end, DayMath.at(minute: Accountability.dayStartMinute, on: next))
    }
}

extension AppState {
    /// محاسبة اليوم مهمةً لها موعد، تبقى حتى يُجاب عن بنودها كلها
    func accountTask(at date: Date) -> ChecklistItem? {
        let items = accountability.active
        guard !items.isEmpty else { return nil }
        let key = Accountability.key(0, now: date)
        let answered = items.count - accountability.unanswered(on: key)
        return ChecklistItem(id: ChecklistItem.accountID, title: "محاسبة اليوم (\(Fmt.num(answered)) من \(Fmt.num(items.count)))",
                             start: accountability.dueDate(at: date), done: answered == items.count)
    }

    /// غير المنجز: الفائت أولًا، ثم القادم بترتيب وقته، ثم ما لا وقت له.
    /// بعد نهاية اليوم تخرج المتكررات والعبادات لأن لها يومًا جديدًا، وتبقى مهام المرة الواحدة حتى تُنجز أو يبدأ يوم جديد.
    func pendingChecklist(at date: Date, includeRoutines: Bool) -> [ChecklistItem] {
        guard let plan else { return [] }
        let dayEnded = date >= plan.dayEnd
        func open(_ id: UUID) -> TaskItem? {
            guard let task = task(id), !(task.isDone && !task.isRecurring), !(dayEnded && task.isRecurring) else { return nil }
            return task
        }
        var items: [ChecklistItem] = []
        var seen = Set<UUID>()
        let blocks = plan.blocks.filter { !$0.isTravel }.sorted { $0.start < $1.start }
        for block in blocks where !seen.contains(block.taskID) {
            seen.insert(block.taskID)
            guard open(block.taskID) != nil else { continue }
            // المهمة المقسّمة تظهر مرة واحدة بجزئها الذي لم يفت بعد
            let shown = blocks.first { $0.taskID == block.taskID && $0.end > date } ?? block
            items.append(ChecklistItem(id: block.taskID.uuidString, title: shown.title, start: shown.start, end: shown.end,
                                       taskID: block.taskID, colorIndex: shown.colorIndex))
        }
        for id in plan.tray where seen.insert(id).inserted {
            guard let task = open(id) else { continue }
            items.append(ChecklistItem(id: id.uuidString, title: task.title, taskID: id, colorIndex: colorIndex(of: task)))
        }
        if includeRoutines && !dayEnded {
            items += dailyRoutines.filter { !plan.completedRoutines.contains($0.id) }
                .map { ChecklistItem(id: $0.id, title: $0.title, start: $0.start, routineID: $0.id) }
        }
        if !dayEnded, let account = accountTask(at: date), !account.done { items.append(account) }
        func rank(_ item: ChecklistItem) -> Int { item.isOverdue(at: date) ? 0 : item.start != nil ? 1 : 2 }
        return items.enumerated().sorted { a, b in
            let ra = rank(a.element), rb = rank(b.element)
            if ra != rb { return ra < rb }
            let sa = a.element.start ?? .distantFuture, sb = b.element.start ?? .distantFuture
            return sa != sb ? sa < sb : a.offset < b.offset
        }.map(\.element)
    }

    /// ما أُنجز في يوم الخطة، ليملأ الفراغ بعد غير المنجز في الودجت الكبير
    func finishedChecklist(at date: Date) -> [ChecklistItem] {
        guard let plan, date < plan.dayEnd else { return [] }
        let active = Set(plan.blocks.filter { !$0.isTravel }.map(\.taskID) + plan.tray)
        let routines = dailyRoutines.filter { plan.completedRoutines.contains($0.id) }
            .map { ChecklistItem(id: $0.id, title: $0.title, start: $0.start, routineID: $0.id, done: true) }
        let tasks = plan.done.filter { !active.contains($0) }.compactMap { id in
            task(id).map { ChecklistItem(id: id.uuidString, title: $0.title, taskID: id, done: true) }
        }
        return routines + tasks + [accountTask(at: date)].compactMap { $0 }.filter(\.done)
    }

    /// اليوم الذي يُسجَّل فيه التشييك من الودجت: يوم الخطة حتى نهايته، ثم اليوم الحالي
    func checklistDay(at date: Date) -> String? {
        plan.flatMap { date < $0.dayEnd ? $0.dayKey : nil }
    }
}

struct ChecklistPage: Hashable {
    var items: [ChecklistItem]
    /// تبدأ من صفر، ومضبوطة دائمًا داخل المدى
    var index: Int
    var count: Int
    var remaining: Int
    var overdue: Int

    init(_ all: [ChecklistItem], requested: Int, size: Int, at date: Date) {
        let size = max(1, size)
        count = max(1, (all.count + size - 1) / size)
        index = min(max(0, requested), count - 1)
        items = Array(all.dropFirst(index * size).prefix(size))
        remaining = all.count
        overdue = all.filter { $0.isOverdue(at: date) }.count
    }

    /// الصفحات تدور: بعد الأخيرة ترجع الأولى
    var next: Int { (index + 1) % count }
    var previous: Int { (index + count - 1) % count }
}

/// الصفحة المعروضة لكل مقاس ودجت، وتعود إلى الأولى مع كل خطة جديدة
enum WidgetPager {
    static func page(_ widget: String, plan: UUID?, defaults: UserDefaults = YawmiShared.defaults) -> Int {
        guard let plan, let parts = defaults.string(forKey: "widgetPage-\(widget)")?.split(separator: "|"),
              parts.count == 2, parts[0] == plan.uuidString else { return 0 }
        return Int(parts[1]) ?? 0
    }

    static func setPage(_ page: Int, _ widget: String, plan: String, defaults: UserDefaults = YawmiShared.defaults) {
        defaults.set("\(plan)|\(page)", forKey: "widgetPage-\(widget)")
    }
}
