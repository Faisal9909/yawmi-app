import AppIntents
import Foundation

// أوامر مشتركة: Siri والاختصارات وأزرار الودجت وزر مركز التحكم.

struct TaskListEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "قائمة"
    static var defaultQuery = TaskListQuery()

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct TaskListQuery: EntityQuery {
    init() {}

    func entities(for identifiers: [String]) async throws -> [TaskListEntity] {
        Store.load().sortedLists
            .filter { identifiers.contains($0.id.uuidString) }
            .map { TaskListEntity(id: $0.id.uuidString, name: $0.name) }
    }

    func suggestedEntities() async throws -> [TaskListEntity] {
        Store.load().sortedLists.map { TaskListEntity(id: $0.id.uuidString, name: $0.name) }
    }
}

struct AddTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "أضف مهمة في يومي"
    static var description = IntentDescription("يضيف مهمة إلى قائمة في يومي، ويمكن إضافتها إلى درج اليوم.")

    @Parameter(title: "المهمة")
    var taskTitle: String

    @Parameter(title: "القائمة")
    var list: TaskListEntity?

    @Parameter(title: "المدة بالدقائق")
    var minutes: Int?

    @Parameter(title: "أضفها إلى اليوم", default: false)
    var addToToday: Bool

    init() {}

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let clean = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            return .result(dialog: "لم يصلني اسم المهمة")
        }
        let listID = list.flatMap { UUID(uuidString: $0.id) }
        let mins = minutes.map { max(5, min(600, $0)) }
        let today = addToToday
        var listName = ""
        Store.mutate { s in
            let t = s.addTask(title: clean, listID: listID, minutes: mins, toToday: today)
            listName = s.list(t.listID)?.name ?? ""
        }
        return .result(dialog: "أُضيفت «\(clean)» إلى \(listName)")
    }
}

/// يضبطه التطبيق عند تشغيله، فيلغي التشييكُ من الودجت التأجيلَ المعلّق فورًا
enum YawmiAppHooks {
    static var stateChanged: (() async -> Void)?
}

/// أزرار التشييك من نوع LiveActivityIntent لأن النظام ينفّذ هذا النوع داخل التطبيق دون فتحه،
/// وإشعارات التطبيق ومنبهاته لا تُلغى بثقة إلا من داخله.
struct CompleteTaskIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "أنجز مهمة"
    static var isDiscoverable: Bool = false

    @Parameter(title: "رقم المهمة")
    var taskID: String

    @Parameter(title: "اليوم")
    var dayKey: String?

    init() {}

    init(taskID: UUID, dayKey: String? = nil) {
        self.taskID = taskID.uuidString
        self.dayKey = dayKey
    }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: taskID) {
            let day = dayKey
            Store.mutate { $0.complete(taskID: id, dayKey: day) }
            await YawmiAppHooks.stateChanged?()
        }
        return .result()
    }
}

struct SetRoutineCompletionIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "حدّث إنجاز عبادة"
    static var isDiscoverable: Bool = false

    @Parameter(title: "معرّف العبادة") var routineID: String
    @Parameter(title: "معرّف الخطة") var planID: String
    @Parameter(title: "منجزة") var done: Bool

    init() {}
    init(routineID: String, planID: UUID, done: Bool) {
        self.routineID = routineID
        self.planID = planID.uuidString
        self.done = done
    }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: planID) {
            Store.mutate { $0.setRoutineDone(routineID, planID: id, done: done) }
            await YawmiAppHooks.stateChanged?()
        }
        return .result()
    }
}

/// سهما الودجت: ينقلان بين صفحات القائمة (الودجت لا يدعم السحب بالإصبع)
struct TurnChecklistPageIntent: AppIntent {
    static var title: LocalizedStringResource = "صفحة أخرى من قائمة يومي"
    static var isDiscoverable: Bool = false

    @Parameter(title: "الودجت") var widget: String
    @Parameter(title: "معرّف الخطة") var planID: String
    @Parameter(title: "الصفحة") var page: Int

    init() {}
    init(widget: String, planID: UUID, page: Int) {
        self.widget = widget
        self.planID = planID.uuidString
        self.page = page
    }

    func perform() async throws -> some IntentResult {
        WidgetPager.setPage(page, widget, plan: planID)
        return .result()
    }
}

struct OpenQuickAddIntent: AppIntent {
    static var title: LocalizedStringResource = "إضافة سريعة في يومي"
    static var description = IntentDescription("يفتح نافذة الإضافة السريعة.")
    static var openAppWhenRun: Bool = true

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        Store.requestQuickAdd()
        return .result()
    }
}

struct AddToTodayIntent: AppIntent {
    static var title: LocalizedStringResource = "أضف مهمة لليوم"
    static var description = IntentDescription("يفتح الإضافة، والمهمة توضع في اليوم مباشرة.")
    static var openAppWhenRun: Bool = true

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        Store.requestQuickAdd(target: "today")
        return .result()
    }
}

struct AddToWeekIntent: AppIntent {
    static var title: LocalizedStringResource = "أضف مهمة لهذا الأسبوع"
    static var description = IntentDescription("يفتح الإضافة، والمهمة تُضاف إلى «هذا الأسبوع».")
    static var openAppWhenRun: Bool = true

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        Store.requestQuickAdd(target: "week")
        return .result()
    }
}

struct NextTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "ما مهمتي التالية"
    static var description = IntentDescription("يخبرك بالمهمة الحالية أو التالية في خطة اليوم.")

    init() {}

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let now = Date()
        guard let b = Store.load().upcomingBlocks(after: now).first else {
            return .result(dialog: "لا توجد مهام قادمة في خطة اليوم")
        }
        if b.start <= now {
            return .result(dialog: "الآن: \(b.title)، وتنتهي \(Fmt.time(b.end))")
        }
        return .result(dialog: "التالية: \(b.title) الساعة \(Fmt.time(b.start))")
    }
}
