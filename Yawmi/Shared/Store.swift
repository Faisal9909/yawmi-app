import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

// ملف واحد في App Group هو مصدر الحقيقة: التطبيق والودجت وسيري يقرؤون ويكتبون فيه.

enum Store {
    static var folder: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: YawmiShared.appGroup)
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var fileURL: URL { folder.appendingPathComponent("yawmi-state.json") }

    static func load() -> AppState {
        var state: AppState
        if let data = try? Data(contentsOf: fileURL) {
            do {
                state = try JSONDecoder().decode(AppState.self, from: data)
            } catch {
                // لا نحذف شيئًا: نحفظ نسخة من الملف التالف قبل البدء من جديد
                let backup = folder.appendingPathComponent("yawmi-state-broken-\(Int(Date().timeIntervalSince1970)).json")
                try? data.write(to: backup)
                state = .initial()
            }
        } else {
            state = .initial()
        }
        if state.migrate() { save(state) }
        return state
    }

    static func save(_ state: AppState) {
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: fileURL, options: .atomic)
        }
        reloadWidgets()
    }

    @discardableResult
    static func mutate(_ body: (inout AppState) -> Void) -> AppState {
        var s = load()
        body(&s)
        save(s)
        return s
    }

    static func reloadWidgets() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    /// target: normal أو today (توضع في اليوم مباشرة) أو week (قائمة «هذا الأسبوع»)
    static func requestQuickAdd(target: String = "normal") {
        YawmiShared.defaults.set(target, forKey: "quickAddTarget")
        YawmiShared.defaults.set(true, forKey: YawmiShared.quickAddKey)
        NotificationCenter.default.post(name: YawmiShared.quickAddNotification, object: nil)
    }

    static func consumeQuickAddRequest() -> String? {
        let d = YawmiShared.defaults
        guard d.bool(forKey: YawmiShared.quickAddKey) else { return nil }
        d.set(false, forKey: YawmiShared.quickAddKey)
        return d.string(forKey: "quickAddTarget") ?? "normal"
    }
}

// MARK: - الترقية وتحميل المهام

extension AppState {
    /// يرجع true إذا تغيّر شيء ويحتاج حفظًا
    mutating func migrate() -> Bool {
        var changed = false
        if version < 2 {
            // النسخة الأولى كانت قوائمها: متكررة، غير متكررة، أعمال
            let standard = AppState.standardLists()
            let daily = standard[0], week = standard[1]
            let oldIDs = Set(lists.map { $0.id })
            for i in tasks.indices where oldIDs.contains(tasks[i].listID) {
                tasks[i].listID = tasks[i].isRecurring ? daily.id : week.id
            }
            lists = standard
            version = 2
            changed = true
        }
        if version < 3 {
            // النسخة ١٫١ أخذت الرموز والألوان من مهارة جروك؛ نرجع للون القائمة وبلا رموز
            for i in tasks.indices {
                tasks[i].emoji = ""
                tasks[i].colorIndex = nil
            }
            if var p = plan {
                for i in p.blocks.indices where !p.blocks[i].isTravel {
                    if let t = task(p.blocks[i].taskID) {
                        p.blocks[i].title = t.title
                        p.blocks[i].colorIndex = colorIndex(of: t)
                    }
                }
                plan = p
            }
            version = 3
            changed = true
        }
        if version < 4 {
            // ألوان النسخة الأولى: كل يوم أخضر، هذا الأسبوع أزرق، لاحقًا برتقالي
            let old: [ListKind: Int] = [.daily: Palette.worship, .week: Palette.task, .later: Palette.brown]
            let new: [ListKind: Int] = [.daily: 1, .week: 0, .later: 2]
            for i in lists.indices {
                if let o = old[lists[i].kind], lists[i].colorIndex == o, let n = new[lists[i].kind] {
                    lists[i].colorIndex = n
                }
            }
            if var p = plan {
                for i in p.blocks.indices where !p.blocks[i].isTravel {
                    if let t = task(p.blocks[i].taskID) { p.blocks[i].colorIndex = colorIndex(of: t) }
                }
                plan = p
            }
            version = 4
            changed = true
        }
        if version < 5 {
            // ملاحظات الاستخدام الأول: المشي يُؤدّى معه غيره، واليوم الافتراضي من ٥:٣٠ م إلى ١:٠٠ ص
            for i in tasks.indices where tasks[i].title.contains("مشي") {
                tasks[i].hostsOthers = true
            }
            settings.defaultStartMinute = 17 * 60 + 30
            settings.defaultEndMinute = 1 * 60
            let colors: [ListKind: Int] = [.daily: 0, .week: 2, .later: 7]
            for i in lists.indices {
                if let c = colors[lists[i].kind] { lists[i].colorIndex = c }
            }
            if var p = plan {
                for i in p.blocks.indices where !p.blocks[i].isTravel {
                    if let t = task(p.blocks[i].taskID) { p.blocks[i].colorIndex = colorIndex(of: t) }
                }
                plan = p
            }
            version = 5
            changed = true
        }
        if version < 6 { version = 6; changed = true }
        if version < 7 {
            adoptManualOrder()
            version = 7
            changed = true
        }
        if version < 8 {
            if accountability.items.isEmpty { accountability.items = Accountability.standardItems() }
            version = 8
            changed = true
        }
        // «كل يوم» يمكن حذفها، فلا تعود وحدها
        for k in [ListKind.week, .later] where !lists.contains(where: { $0.kind == k }) {
            if let l = AppState.standardLists().first(where: { $0.kind == k }) {
                lists.append(l)
                changed = true
            }
        }
        return changed
    }

    func listID(_ kind: ListKind) -> UUID? { lists.first { $0.kind == kind }?.id }
}

// MARK: - منطق مشترك على الحالة

extension AppState {
    var weekKey: String { DayMath.weekKey(Date(), firstWeekday: settings.weekStartDay) }
    var sleepRemembranceTime: Date? {
        plan.flatMap { settings.sleepRemembranceTiming.time(relativeTo: $0.end) }
    }
    var dailyRoutines: [RoutineItem] {
        guard let plan else { return [] }
        var items = PrayerCalculator.slots(from: plan.start, to: plan.end, settings: settings.prayer, travel: settings.travel)
            .flatMap(\.routineItems).filter { $0.start >= plan.start && $0.start < plan.end }
        if let time = sleepRemembranceTime {
            items.append(RoutineItem(id: "bedtime-\(plan.dayKey)", title: "أذكار النوم", start: time, anchor: .bedtime))
        }
        return items.sorted { $0.start < $1.start }
    }

    mutating func setRoutineDone(_ id: String, planID: UUID, done: Bool, level: CompletionLevel? = nil) {
        guard let plan, plan.id == planID, let item = dailyRoutines.first(where: { $0.id == id }) else { return }
        let key = item.anchor.outcomeID
        if done {
            self.plan?.completedRoutines.insert(id)
            outcomes[plan.dayKey, default: [:]][key] = TaskOutcome(id: key, title: item.title, level: level)
        } else {
            self.plan?.completedRoutines.remove(id)
            if level == .notDone {
                outcomes[plan.dayKey, default: [:]][key] = TaskOutcome(id: key, title: item.title, level: level)
            } else {
                outcomes[plan.dayKey]?.removeValue(forKey: key)
            }
        }
    }

    /// مفتاح اليوم الحالي: يوم الخطة إذا لم تنته بعد، وإلا تاريخ اليوم
    var activeDayKey: String {
        if let p = plan, p.end > Date() { return p.dayKey }
        return DayMath.dayKey(Date())
    }

    func list(_ id: UUID) -> TaskList? { lists.first { $0.id == id } }
    func task(_ id: UUID) -> TaskItem? { tasks.first { $0.id == id } }

    func kind(of t: TaskItem) -> ListKind { list(t.listID)?.kind ?? .custom }

    /// مفتوحة = غير المتكررة التي لم تُنجز
    func isOpen(_ t: TaskItem) -> Bool { !t.isRecurring && !t.isDone }

    /// المتكررة المستحقة في يوم ولم تُنجز فيه
    func isDueRecurring(_ t: TaskItem, on day: Date) -> Bool {
        t.isRecurring && DayMath.isDue(t, on: day) && t.lastDoneDay != DayMath.dayKey(day)
    }

    func duration(of t: TaskItem) -> Int? {
        t.duration ?? list(t.listID)?.defaultDuration
    }

    func colorIndex(of t: TaskItem) -> Int { t.colorIndex ?? list(t.listID)?.colorIndex ?? 0 }

    var sortedLists: [TaskList] { lists.sorted { $0.sortIndex < $1.sortIndex } }

    // MARK: كتابة

    /// إنجاز مهمة: تختفي من اليوم ومن القائمة، والمتكررة تعود في يومها التالي. التنقل المرتبط بها يبقى.
    mutating func recordOutcome(_ taskID: UUID, day: String, level: CompletionLevel?, usedMinimum: Bool = false) {
        guard let task = task(taskID) else { return }
        let id = taskID.uuidString
        outcomes[day, default: [:]][id] = TaskOutcome(id: id, title: task.title, level: level, usedMinimum: usedMinimum)
    }

    mutating func recordHistoricalOutcome(title: String, day: String, level: CompletionLevel?, usedMinimum: Bool = false) {
        if let task = tasks.first(where: { $0.title.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
            recordOutcome(task.id, day: day, level: level, usedMinimum: usedMinimum)
        } else {
            let id = "manual-" + title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ar"))
            outcomes[day, default: [:]][id] = TaskOutcome(id: id, title: title, level: level, usedMinimum: usedMinimum)
        }
    }

    mutating func complete(taskID: UUID, dayKey: String? = nil, level: CompletionLevel? = nil, usedMinimum: Bool? = nil) {
        guard let i = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        let key = dayKey ?? activeDayKey
        let prior = outcomes[key]?[taskID.uuidString]
        let inferredMinimum = (plan?.dayKey == key) && (
            (plan?.minimumTasks.contains(taskID) ?? false)
            || (plan?.blocks.contains(where: { $0.taskID == taskID && $0.isMinimum }) ?? false)
        )
        let isMinimum = usedMinimum ?? inferredMinimum
        recordOutcome(taskID, day: key, level: level ?? (prior?.completed == true ? prior?.level : nil), usedMinimum: isMinimum)
        let blocks = plan?.dayKey == key ? (plan?.blocks.filter { $0.taskID == taskID && !$0.isTravel } ?? []) : []
        let total = blocks.reduce(0) { $0 + $1.minutes }
        personal.record(PlanningSignal(kind: .completed, task: taskID, day: key,
                                       minute: DayMath.minuteOfDay(Date()), minutes: total > 0 ? total : nil))
        if personal.available(taskID, on: key) { personal.deferredUntil.removeValue(forKey: taskID) }
        if tasks[i].isRecurring {
            tasks[i].lastDoneDay = key
        } else {
            tasks[i].isDone = true
            tasks[i].doneAt = Date()
        }
        if var p = plan {
            p.blocks.removeAll { $0.taskID == taskID && $0.kind == .task }
            p.tray.removeAll { $0 == taskID }
            if !p.done.contains(taskID) { p.done.append(taskID) }
            plan = p
        }
    }

    @discardableResult
    mutating func addTask(title: String, listID: UUID?, minutes: Int?, toToday: Bool,
                          id: UUID = UUID(), priority: Priority = .normal) -> TaskItem {
        if lists.isEmpty { lists = AppState.standardLists() }
        let known = listID.flatMap { id in lists.contains { $0.id == id } ? id : nil }
        let lid = known ?? self.listID(.week) ?? lists.first?.id ?? UUID()
        var t = TaskItem(id: id, title: title, listID: lid, priority: priority)
        t.duration = minutes
        if list(lid)?.kind == .daily { t.recurrence = Recurrence(kind: .daily) }
        tasks.append(t)
        if toToday, var p = plan, p.end > Date(), !p.isClosed {
            p.tray.append(t.id)
            if let m = minutes ?? duration(of: t) { p.trayMinutes[t.id.uuidString] = m }
            plan = p
        }
        return t
    }

    /// المهام القادمة في الخطة (للودجت وسيري) — المهام فقط بدون التنقل
    func upcomingBlocks(after now: Date = Date()) -> [PlannedBlock] {
        guard let p = plan else { return [] }
        return p.blocks.filter { $0.end > now && $0.kind == .task }.sorted { $0.start < $1.start }
    }
}
