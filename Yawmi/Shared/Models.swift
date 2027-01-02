import Foundation
import SwiftUI

// كل أنواع البيانات هنا مشتركة بين التطبيق والودجت (App Group).
// فك الترميز متسامح: أي حقل ناقص يأخذ قيمته الافتراضية، فلا تضيع البيانات مع التحديثات.

enum YawmiShared {
    static let appGroup = "group.com.alasbali.yawmi"
    static let quickAddKey = "quickAddRequested"
    static let quickAddNotification = Notification.Name("YawmiQuickAdd")
    static let stateChangedNotification = Notification.Name("YawmiStateChanged")
    static var defaults: UserDefaults { UserDefaults(suiteName: appGroup) ?? .standard }
}

/// ألوان القوائم، والتنقل رمادي
enum Palette {
    static let task = 0, sport = 1, meal = 2, learn = 3, family = 4, worship = 5, travel = 9
    static let colors: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .indigo, .brown, .red, .gray]
    static let names = ["أزرق", "أخضر", "برتقالي", "بنفسجي", "وردي", "فيروزي", "نيلي", "بني", "أحمر", "رمادي"]
    static func color(_ index: Int) -> Color {
        let n = colors.count
        return colors[((index % n) + n) % n]
    }
}

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
}

// MARK: - تعدادات

enum Priority: Int, Codable, CaseIterable, Identifiable {
    case low = 0, normal = 1, high = 2
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .low: return "منخفضة"
        case .normal: return "عادية"
        case .high: return "عالية"
        }
    }
}

enum RecurrenceKind: String, Codable, CaseIterable, Identifiable {
    case never, daily, weekdays, interval, monthly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .never: return "بلا تكرار"
        case .daily: return "يوميًا"
        case .weekdays: return "أيام محددة"
        case .interval: return "كل عدة أيام"
        case .monthly: return "شهريًا"
        }
    }
}

enum Weekdays {
    /// ترقيم Calendar: ١ الأحد … ٧ السبت
    static let names = ["الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت"]
    static func name(_ weekday: Int) -> String { names[max(1, min(7, weekday)) - 1] }
    /// أيام الأسبوع مرتبة من بداية الأسبوع
    static func ordered(from first: Int) -> [Int] { (0..<7).map { ((first - 1 + $0) % 7) + 1 } }
}

struct Recurrence: Codable, Hashable {
    var kind: RecurrenceKind = .never
    var weekdays: [Int] = []
    var interval: Int = 2
    var dayOfMonth: Int = 1

    init(kind: RecurrenceKind = .never, weekdays: [Int] = [], interval: Int = 2, dayOfMonth: Int = 1) {
        self.kind = kind
        self.weekdays = weekdays
        self.interval = interval
        self.dayOfMonth = dayOfMonth
    }

    var summary: String {
        switch kind {
        case .never: return ""
        case .daily: return "يوميًا"
        case .weekdays:
            if weekdays.isEmpty { return "أيام محددة" }
            return weekdays.sorted().map { Weekdays.name($0) }.joined(separator: "، ")
        case .interval: return "كل \(Fmt.num(interval)) أيام"
        case .monthly: return "شهريًا في اليوم \(Fmt.num(dayOfMonth))"
        }
    }
}

extension Recurrence {
    enum CodingKeys: String, CodingKey { case kind, weekdays, interval, dayOfMonth }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            kind: c.value(.kind, RecurrenceKind.never),
            weekdays: c.value(.weekdays, [Int]()),
            interval: c.value(.interval, 2),
            dayOfMonth: c.value(.dayOfMonth, 1)
        )
    }
}

// MARK: - القوائم والمهام

/// كل يوم: أشياء يُفترض أن تفعلها يوميًا وتختار منها حسب وقتك.
/// هذا الأسبوع: مهام لمرة واحدة تنوي العمل عليها هذا الأسبوع.
/// لاحقًا: مهام لمرة واحدة ليس وقتها الآن، لا تظهر إلا في مراجعة الأسبوع.
enum ListKind: String, Codable, CaseIterable, Identifiable {
    case daily, week, later, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .daily: return "كل يوم"
        case .week: return "هذا الأسبوع"
        case .later: return "لاحقًا"
        case .custom: return "قائمة أخرى"
        }
    }
    /// هل تظهر مهامها خيارات في «يوم جديد»؟
    var showsInNewDay: Bool { self != .later }
    /// «هذا الأسبوع» و«لاحقًا» أساسيتان، ومهام القائمة المحذوفة تنتقل إلى الأولى
    var canDelete: Bool { self == .custom || self == .daily }
}

struct TaskList: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var kind: ListKind = .custom
    var colorIndex: Int = 0
    var defaultDuration: Int? = nil
    var sortIndex: Int = 0
}

extension TaskList {
    enum CodingKeys: String, CodingKey { case id, name, kind, colorIndex, defaultDuration, sortIndex }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: c.value(.id, UUID()),
            name: c.value(.name, "قائمة"),
            kind: c.value(.kind, ListKind.custom),
            colorIndex: c.value(.colorIndex, 0),
            defaultDuration: c.value(.defaultDuration, Int?.none),
            sortIndex: c.value(.sortIndex, 0)
        )
    }
}

struct TaskItem: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var listID: UUID
    var emoji: String = ""
    /// لون المهمة؛ إذا كان فارغًا تأخذ لون قائمتها
    var colorIndex: Int? = nil
    var duration: Int? = nil
    /// الوقت المفضّل بالدقائق من منتصف الليل (٢١:٠٠ = ١٢٦٠)
    var preferredMinute: Int? = nil
    /// موعد ثابت: يوضع في وقته تمامًا ولا يتأخر
    var isFixed = false
    var travelBefore = 0
    var travelAfter = 0
    /// يمكن أداؤها أثناء التنقل أو المشي (استماع أو اتصال)
    var duringTravel = false
    /// يمكن أداء مهام أخرى أثناءها (مثل المشي)، فتُعامل مثل التنقل
    var hostsOthers = false
    /// آخر شيء قبل النوم (مثل أذكار النوم)
    var atDayEnd = false
    var alertAtStart = true
    var priority: Priority = .normal
    var notes: String = ""
    var recurrence = Recurrence()
    var createdAt = Date()
    var isDone = false
    var doneAt: Date? = nil
    /// للمتكررة: آخر يوم أُنجزت فيه (yyyy-MM-dd)
    var lastDoneDay: String? = nil
    /// نسخة «أقل القليل» للحفاظ على الاستمرارية وقت السفر أو ضيق الوقت
    var minimumTitle: String = ""
    var minimumDuration: Int? = nil
    /// إخفاء مؤقت للمهمة أثناء وضع السفر (للمهام المرتبطة بالبيت أو الدوام)
    var pauseInTravel = false

    var isRecurring: Bool { recurrence.kind != .never }
    var displayTitle: String { emoji.isEmpty ? title : "\(emoji) \(title)" }
    var hasCustomMinimum: Bool { !minimumTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || minimumDuration != nil }
}

extension TaskItem {
    enum CodingKeys: String, CodingKey {
        case id, title, listID, emoji, colorIndex, duration, preferredMinute, isFixed, travelBefore, travelAfter
        case duringTravel, hostsOthers, atDayEnd, alertAtStart, priority, notes, recurrence, createdAt, isDone, doneAt, lastDoneDay
        case minimumTitle, minimumDuration, pauseInTravel
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: c.value(.id, UUID()),
            title: c.value(.title, ""),
            listID: c.value(.listID, UUID()),
            emoji: c.value(.emoji, ""),
            colorIndex: c.value(.colorIndex, Int?.none),
            duration: c.value(.duration, Int?.none),
            preferredMinute: c.value(.preferredMinute, Int?.none),
            isFixed: c.value(.isFixed, false),
            travelBefore: c.value(.travelBefore, 0),
            travelAfter: c.value(.travelAfter, 0),
            duringTravel: c.value(.duringTravel, false),
            hostsOthers: c.value(.hostsOthers, false),
            atDayEnd: c.value(.atDayEnd, false),
            alertAtStart: c.value(.alertAtStart, true),
            priority: c.value(.priority, Priority.normal),
            notes: c.value(.notes, ""),
            recurrence: c.value(.recurrence, Recurrence()),
            createdAt: c.value(.createdAt, Date()),
            isDone: c.value(.isDone, false),
            doneAt: c.value(.doneAt, Date?.none),
            lastDoneDay: c.value(.lastDoneDay, String?.none),
            minimumTitle: c.value(.minimumTitle, ""),
            minimumDuration: c.value(.minimumDuration, Int?.none),
            pauseInTravel: c.value(.pauseInTravel, false)
        )
    }
}

// MARK: - خطة اليوم

enum BlockKind: String, Codable {
    case task, travel
}

struct PlannedBlock: Identifiable, Codable, Hashable {
    var id = UUID()
    var taskID: UUID
    var title: String
    var start: Date
    var minutes: Int
    var colorIndex: Int = 0
    var kind: BlockKind = .task
    /// التنقل المرتبط بموعد يتحرك معه، إلى أن تفصله
    var linkedTo: UUID? = nil
    /// قبل الموعد أو بعده (للتنقل فقط)
    var isBefore = false
    var isPinned = false
    var part: Int? = nil
    var isMinimum = false

    var end: Date { start.addingTimeInterval(Double(minutes) * 60) }
    var isTravel: Bool { kind == .travel }
}

extension PlannedBlock {
    enum CodingKeys: String, CodingKey { case id, taskID, title, start, minutes, colorIndex, kind, linkedTo, isBefore, isPinned, part, isMinimum }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: c.value(.id, UUID()),
            taskID: c.value(.taskID, UUID()),
            title: c.value(.title, ""),
            start: c.value(.start, Date()),
            minutes: c.value(.minutes, 30),
            colorIndex: c.value(.colorIndex, 0),
            kind: c.value(.kind, BlockKind.task),
            linkedTo: c.value(.linkedTo, UUID?.none),
            isBefore: c.value(.isBefore, false),
            isPinned: c.value(.isPinned, false),
            part: c.value(.part, Int?.none),
            isMinimum: c.value(.isMinimum, false)
        )
    }
}

struct DayDeferral: Codable, Hashable {
    var label: String
    var minutes: Int
    var previousList: UUID? = nil
    var movedToList: UUID? = nil
    var previousDeferredUntil: String? = nil
    var blockID: UUID? = nil
    var previousStart: Date? = nil
    var postponedStart: Date? = nil
}

struct DayPlan: Identifiable, Codable, Hashable {
    var id = UUID()
    var dayKey: String
    var start: Date
    var end: Date
    var blocks: [PlannedBlock] = []
    /// مهام اخترتها لليوم ولم تجد مكانًا (الدرج)
    var tray: [UUID] = []
    var trayMinutes: [String: Int] = [:]
    var done: [UUID] = []
    var deferred: [UUID: DayDeferral] = [:]
    var completedRoutines: Set<String> = []
    var trayReasons: [String: String] = [:]
    var minimumTasks: Set<UUID> = []
    var isClosed = false
    /// فراغات غيّرت صاحبها في هذا اليوم وحده
    var ownedTimes: [OwnedTime] = []

    var window: Interval { Interval(start: start, end: end) }
}

extension DayPlan {
    enum CodingKeys: String, CodingKey { case id, dayKey, start, end, blocks, tray, trayMinutes, done, deferred, completedRoutines, trayReasons, minimumTasks, isClosed, ownedTimes }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let start = c.value(.start, Date())
        self.init(
            id: c.value(.id, UUID()),
            dayKey: c.value(.dayKey, DayMath.dayKey(start)),
            start: start,
            end: c.value(.end, start.addingTimeInterval(8 * 3600)),
            blocks: c.value(.blocks, [PlannedBlock]()),
            tray: c.value(.tray, [UUID]()),
            trayMinutes: c.value(.trayMinutes, [String: Int]()),
            done: c.value(.done, [UUID]()),
            deferred: c.value(.deferred, [:]),
            completedRoutines: c.value(.completedRoutines, []),
            trayReasons: c.value(.trayReasons, [String: String]()),
            minimumTasks: c.value(.minimumTasks, Set<UUID>()),
            isClosed: c.value(.isClosed, false),
            ownedTimes: c.value(.ownedTimes, [OwnedTime]())
        )
    }
}

// MARK: - الإعدادات

enum PrayerMethod: String, Codable, CaseIterable, Identifiable {
    case ummAlQura, mwl, singapore, egypt, karachi, isna, dubai, kuwait, qatar
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ummAlQura: return "أم القرى"
        case .mwl: return "رابطة العالم الإسلامي"
        case .singapore: return "سنغافورة وتايلاند"
        case .egypt: return "الهيئة المصرية"
        case .karachi: return "جامعة كراتشي"
        case .isna: return "أمريكا الشمالية"
        case .dubai: return "دبي"
        case .kuwait: return "الكويت"
        case .qatar: return "قطر"
        }
    }
}

enum PrayerName: String, Codable, CaseIterable, Identifiable {
    case fajr, dhuhr, asr, maghrib, isha
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fajr: return "الفجر"
        case .dhuhr: return "الظهر"
        case .asr: return "العصر"
        case .maghrib: return "المغرب"
        case .isha: return "العشاء"
        }
    }
}

struct PrayerSettings: Codable, Hashable {
    var enabled = true
    var method: PrayerMethod = .ummAlQura
    var hanafiAsr = false
    var latitude = 21.4858
    var longitude = 39.1925
    var placeName = "جدة"
    /// الدقائق بين الأذان والإقامة لكل صلاة (مضاعفات ٥)
    var iqama: [String: Int] = ["fajr": 25, "dhuhr": 20, "asr": 20, "maghrib": 10, "isha": 20]
    /// الاستعداد للصلاة ثم تحديد الأدعية، كلاهما قبل الإقامة
    var prepMinutes = 5
    var duaMinutes = 5
    /// مدة الصلاة من الإقامة
    var prayerMinutes = 10
    var witrMinutes = 5
    var jumuahMinutes = 60

    func iqamaOffset(_ name: PrayerName) -> Int { iqama[name.rawValue] ?? 20 }
}

extension PrayerSettings {
    enum CodingKeys: String, CodingKey {
        case enabled, method, hanafiAsr, latitude, longitude, placeName, iqama
        case prepMinutes, duaMinutes, prayerMinutes, witrMinutes, jumuahMinutes
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PrayerSettings()
        self.init(
            enabled: c.value(.enabled, d.enabled),
            method: c.value(.method, d.method),
            hanafiAsr: c.value(.hanafiAsr, d.hanafiAsr),
            latitude: c.value(.latitude, d.latitude),
            longitude: c.value(.longitude, d.longitude),
            placeName: c.value(.placeName, d.placeName),
            iqama: c.value(.iqama, d.iqama),
            prepMinutes: c.value(.prepMinutes, d.prepMinutes),
            duaMinutes: c.value(.duaMinutes, d.duaMinutes),
            prayerMinutes: c.value(.prayerMinutes, d.prayerMinutes),
            witrMinutes: c.value(.witrMinutes, d.witrMinutes),
            jumuahMinutes: c.value(.jumuahMinutes, d.jumuahMinutes)
        )
    }
}

enum SleepRemembranceTiming: String, Codable, Hashable, CaseIterable, Identifiable {
    case off, beforeBed, afterBed

    var id: Self { self }
    var title: String {
        switch self {
        case .off: return "بدون تذكير"
        case .beforeBed: return "قبل موعد النوم بخمس دقائق"
        case .afterBed: return "بعد موعد النوم بخمس دقائق"
        }
    }

    func time(relativeTo bedtime: Date) -> Date? {
        switch self {
        case .off: return nil
        case .beforeBed: return bedtime.addingTimeInterval(-300)
        case .afterBed: return bedtime.addingTimeInterval(300)
        }
    }
}

struct AppSettings: Codable, Hashable {
    /// nil = يبدأ اليوم من الآن
    var defaultStartMinute: Int? = 17 * 60 + 30
    var defaultEndMinute: Int = 1 * 60
    var askDurationAlways = false
    var gapMinutes = 0
    var prayer = PrayerSettings()
    /// ترقيم Calendar: ٧ = السبت
    var weekStartDay = 7
    var reviewMinute = 10 * 60
    var reviewedWeekKey: String? = nil
    var prayerAlerts = true
    var taskAlerts = true
    /// ينبّهك إذا كان بين نومك وإقامة الفجر أقل من هذا
    var minSleepHours = 5
    var sleepRemembranceTiming: SleepRemembranceTiming = .beforeBed
    var trackCompletionLevels = false
    var seededVersion = 0
    var travel = TravelSettings()
    /// وقت الأهل المعتاد، وفارغ = كل الفراغ لك
    var familyTime: FamilyTime? = nil
}

extension AppSettings {
    enum CodingKeys: String, CodingKey {
        case defaultStartMinute, defaultEndMinute, askDurationAlways, gapMinutes, prayer, weekStartDay
        case reviewMinute, reviewedWeekKey, prayerAlerts, taskAlerts, minSleepHours, sleepRemembranceTiming, trackCompletionLevels, seededVersion, travel, familyTime
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        self.init(
            defaultStartMinute: c.value(.defaultStartMinute, d.defaultStartMinute),
            defaultEndMinute: c.value(.defaultEndMinute, d.defaultEndMinute),
            askDurationAlways: c.value(.askDurationAlways, d.askDurationAlways),
            gapMinutes: c.value(.gapMinutes, d.gapMinutes),
            prayer: c.value(.prayer, d.prayer),
            weekStartDay: c.value(.weekStartDay, d.weekStartDay),
            reviewMinute: c.value(.reviewMinute, d.reviewMinute),
            reviewedWeekKey: c.value(.reviewedWeekKey, d.reviewedWeekKey),
            prayerAlerts: c.value(.prayerAlerts, d.prayerAlerts),
            taskAlerts: c.value(.taskAlerts, d.taskAlerts),
            minSleepHours: c.value(.minSleepHours, d.minSleepHours),
            sleepRemembranceTiming: c.value(.sleepRemembranceTiming, d.sleepRemembranceTiming),
            trackCompletionLevels: c.value(.trackCompletionLevels, d.trackCompletionLevels),
            seededVersion: c.value(.seededVersion, d.seededVersion),
            travel: c.value(.travel, d.travel),
            familyTime: c.value(.familyTime, d.familyTime)
        )
    }
}

// MARK: - الحالة الكاملة

enum CompletionLevel: String, Codable, CaseIterable, Identifiable {
    case notDone, low, medium, high
    var id: Self { self }
    var title: String {
        switch self {
        case .notDone: return "ما صار إنجاز"
        case .low: return "منخفض"
        case .medium: return "متوسط"
        case .high: return "مرتفع"
        }
    }
}

struct TaskOutcome: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let level: CompletionLevel?
    var usedMinimum: Bool = false

    var completed: Bool { level != .notDone }
    var statusLabel: String {
        if level == .notDone { return CompletionLevel.notDone.title }
        if usedMinimum {
            if let level { return "أقل القليل · \(level.title)" }
            return "أقل القليل"
        }
        return level?.title ?? "منجز"
    }

    init(id: String, title: String, level: CompletionLevel?, usedMinimum: Bool = false) {
        self.id = id
        self.title = title
        self.level = level
        self.usedMinimum = usedMinimum
    }
}

extension TaskOutcome {
    enum CodingKeys: String, CodingKey { case id, title, level, usedMinimum }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: c.value(.id, ""),
            title: c.value(.title, ""),
            level: c.value(.level, CompletionLevel?.none),
            usedMinimum: c.value(.usedMinimum, false)
        )
    }
}

struct AppState: Codable, Equatable {
    var version = 8
    var lists: [TaskList] = []
    var tasks: [TaskItem] = []
    var settings = AppSettings()
    var plan: DayPlan? = nil
    var previousPlan: DayPlan? = nil
    var personal = PersonalPlanning()
    var outcomes: [String: [String: TaskOutcome]] = [:]
    var goals: [Goal] = []
    var accountability = Accountability()
    var focus = PrayerFocus()
    var budget = Budget()
    /// ملاحظات «بيننا» التي وصلت ونصها، حتى لا يعود ما أُنجز أو حُذف
    var baynanaNotes: [UUID: String] = [:]

    static func initial() -> AppState {
        var s = AppState()
        s.lists = AppState.standardLists()
        s.accountability.items = Accountability.standardItems()
        return s
    }

    static func standardLists() -> [TaskList] {
        [
            TaskList(name: ListKind.daily.title, kind: .daily, colorIndex: 0, sortIndex: 0),
            TaskList(name: ListKind.week.title, kind: .week, colorIndex: 2, sortIndex: 1),
            TaskList(name: ListKind.later.title, kind: .later, colorIndex: 7, sortIndex: 2),
        ]
    }
}

extension Palette {
    static let brown = 7
}

extension AppState {
    enum CodingKeys: String, CodingKey { case version, lists, tasks, settings, plan, previousPlan, personal, outcomes, goals, accountability, focus, budget, baynanaNotes }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            version: c.value(.version, 1),
            lists: try c.decode([TaskList].self, forKey: .lists),
            tasks: try c.decode([TaskItem].self, forKey: .tasks),
            settings: c.value(.settings, AppSettings()),
            plan: c.value(.plan, DayPlan?.none),
            previousPlan: c.value(.previousPlan, DayPlan?.none),
            personal: c.value(.personal, PersonalPlanning()),
            outcomes: c.value(.outcomes, [:]),
            goals: c.value(.goals, []),
            accountability: c.value(.accountability, Accountability()),
            focus: c.value(.focus, PrayerFocus()),
            budget: c.value(.budget, Budget()),
            baynanaNotes: c.value(.baynanaNotes, [:])
        )
    }
}
