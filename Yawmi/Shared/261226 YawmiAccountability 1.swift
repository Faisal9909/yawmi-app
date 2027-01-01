import Foundation

// محاسبة اليوم: التزامات تُشيَّك آخر اليوم، بسجل مستقل عن المهام والخطة.

struct AccountItem: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    /// متى أستحق العلامة
    var note = ""
    /// المحذوف يُخفى ويبقى سجله
    var isDeleted = false
}

extension AccountItem {
    enum CodingKeys: String, CodingKey { case id, title, note, isDeleted }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: c.value(.id, UUID()), title: c.value(.title, ""), note: c.value(.note, ""), isDeleted: c.value(.isDeleted, false))
    }
}

enum AccountAnswer { case done, missed }

struct Accountability: Codable, Equatable {
    /// يبدأ اليوم الجديد الرابعة فجرًا، فما يُشيَّك بعد منتصف الليل يُحسب لليوم السابق
    static let dayStartMinute = 4 * 60
    static let repeatAfterMinutes = 15

    var items: [AccountItem] = []
    /// yyyy-MM-dd ← معرّفات العناصر الناجحة
    var marks: [String: Set<String>] = [:]
    /// yyyy-MM-dd ← ما أجبت عنه بأنه لم يتم. الغائب عن السجلين بلا إجابة
    var missed: [String: Set<String>] = [:]
    var reminderEnabled = true
    var reminderMinute = 22 * 60
    /// yyyy-MM-dd ← دقيقة الموعد لمن نُقلت محاسبته من الجدول في يوم بعينه
    var moves: [String: Int] = [:]

    var active: [AccountItem] { items.filter { !$0.isDeleted } }

    static func standardItems() -> [AccountItem] {
        ["الصلوات الخمس في وقتها", "غداء صحي", "عشاء صحي", "سناك صحي", "الخشوع في صلاتي المغرب والعشاء"]
            .map { AccountItem(title: $0) }
    }
}

extension Accountability {
    enum CodingKeys: String, CodingKey { case items, marks, missed, reminderEnabled, reminderMinute, moves }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(items: c.value(.items, []), marks: c.value(.marks, [:]), missed: c.value(.missed, [:]),
                  reminderEnabled: c.value(.reminderEnabled, true), reminderMinute: c.value(.reminderMinute, 22 * 60),
                  moves: c.value(.moves, [:]))
    }

    // MARK: الأيام

    /// بداية يوم المحاسبة الذي تقع فيه اللحظة
    static func day(of now: Date) -> Date {
        let start = DayMath.cal.startOfDay(for: now)
        return DayMath.minuteOfDay(now) < dayStartMinute ? DayMath.addDays(-1, to: start) : start
    }

    /// 0 = اليوم، ‎-1 = أمس
    static func key(_ offset: Int, now: Date) -> String {
        DayMath.dayKey(DayMath.addDays(offset, to: day(of: now)))
    }

    /// موعد المحاسبة في يومها. ما قبل الرابعة فجرًا يقع في ليلة اليوم نفسه
    func dueDate(at now: Date) -> Date {
        Self.date(minute: moves[Self.key(0, now: now)] ?? reminderMinute, dayOf: now)
    }

    /// الساعة المختارة داخل يوم المحاسبة الذي تقع فيه اللحظة
    static func date(minute: Int, dayOf reference: Date) -> Date {
        let day = day(of: reference)
        return DayMath.at(minute: minute, on: minute < dayStartMinute ? DayMath.addDays(1, to: day) : day)
    }

    /// الموعد اليومي. تغييره يلغي نقل الأيام المفردة حتى يسري فورًا
    var dailyMinute: Int {
        get { reminderMinute }
        set { reminderMinute = newValue; moves = [:] }
    }

    /// ينقل محاسبة يوم واحد، ويبقى الموعد اليومي كما هو
    @discardableResult
    mutating func move(to date: Date, dayOf reference: Date) -> Bool {
        guard Self.day(of: date) == Self.day(of: reference) else { return false }
        let oldest = Self.key(-1, now: reference), key = Self.key(0, now: reference), minute = DayMath.minuteOfDay(date)
        moves = moves.filter { $0.key >= oldest }
        moves[key] = minute == reminderMinute ? nil : minute
        return true
    }

    func isMarked(_ id: UUID, on key: String) -> Bool { marks[key]?.contains(id.uuidString) == true }

    func answer(_ id: UUID, on key: String) -> AccountAnswer? {
        if isMarked(id, on: key) { return .done }
        return missed[key]?.contains(id.uuidString) == true ? .missed : nil
    }

    func unanswered(on key: String) -> Int { active.filter { answer($0.id, on: key) == nil }.count }

    /// تكتمل المحاسبة بالإجابة عن كل بند، سواء تم أو لم يتم
    func isComplete(on key: String) -> Bool { !active.isEmpty && unanswered(on: key) == 0 }

    /// يُسمح بتعديل اليوم وأمس فقط
    @discardableResult
    mutating func toggle(_ id: UUID, _ choice: AccountAnswer = .done, on key: String, now: Date = Date()) -> Bool {
        guard key == Self.key(0, now: now) || key == Self.key(-1, now: now),
              active.contains(where: { $0.id == id }) else { return false }
        let clears = answer(id, on: key) == choice
        marks[key]?.remove(id.uuidString)
        missed[key]?.remove(id.uuidString)
        if !clears {
            if choice == .done { marks[key, default: []].insert(id.uuidString) } else { missed[key, default: []].insert(id.uuidString) }
        }
        return true
    }

    // MARK: الستريك

    /// أمس بلا إجابة يعلّق الستريك ولا يقطعه حتى ينتهي اليوم. أما «لم يتم» فيقطعه فورًا
    func streak(_ id: UUID, now: Date = Date()) -> Int {
        let base = Self.day(of: now)
        func marked(_ offset: Int) -> Bool { isMarked(id, on: DayMath.dayKey(DayMath.addDays(offset, to: base))) }
        if answer(id, on: Self.key(0, now: now)) == .missed { return 0 }
        var before = 0
        while marked(-2 - before) { before += 1 }
        let today = marked(0) ? 1 : 0
        if answer(id, on: Self.key(-1, now: now)) == .missed { return today }
        return marked(-1) ? before + 1 + today : max(before, today)
    }

    func bestStreak(_ id: UUID) -> Int {
        let days = marks.filter { $0.value.contains(id.uuidString) }.keys.compactMap(DayMath.date(forKey:)).sorted()
        var best = 0, run = 0
        var previous: Date?
        for day in days {
            run = previous.map { DayMath.dayKey(DayMath.addDays(1, to: $0)) == DayMath.dayKey(day) } == true ? run + 1 : 1
            best = max(best, run)
            previous = day
        }
        return best
    }

    func successes(_ id: UUID, last days: Int = 30, now: Date = Date()) -> Int {
        (0..<days).filter { isMarked(id, on: Self.key(-$0, now: now)) }.count
    }

    func misses(_ id: UUID, last days: Int = 30, now: Date = Date()) -> Int {
        (0..<days).filter { answer(id, on: Self.key(-$0, now: now)) == .missed }.count
    }

    // MARK: التحرير

    /// يحفظ العناصر المعروضة بترتيبها، وما غاب عنها يُعد محذوفًا ويبقى سجله
    mutating func setActive(_ edited: [AccountItem]) {
        let kept = Set(edited.map(\.id))
        items = edited + items.filter { !kept.contains($0.id) }.map { var old = $0; old.isDeleted = true; return old }
    }

    // MARK: التنبيه

    /// الموعد وتكراره بعد ١٥ دقيقة لكل يوم لم يكتمل.
    /// التأجيل يحل محل التكرار التلقائي الملاصق له حتى لا يرن المنبهان معًا.
    func reminderDates(after now: Date, days: Int = 7, snoozedTo snooze: Date? = nil) -> [Date] {
        let quietUntil = snooze.map { max(now, $0.addingTimeInterval(Double(Snooze.minutes) * 60)) } ?? now
        guard reminderEnabled, !active.isEmpty else { return [] }
        let today = Self.day(of: now)
        return (-1..<days).flatMap { offset -> [Date] in
            // ظهر اليوم يقع في يوم المحاسبة نفسه
            let day = DayMath.addDays(offset, to: today)
            let first = dueDate(at: DayMath.at(minute: 12 * 60, on: day))
            guard !isComplete(on: DayMath.dayKey(day)) else { return [] }
            return [first, first.addingTimeInterval(Double(Self.repeatAfterMinutes) * 60)].filter { $0 > quietUntil }
        }
    }
}
