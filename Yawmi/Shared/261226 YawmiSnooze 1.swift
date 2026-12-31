import Foundation

// التأجيل: رنة إضافية واحدة بعد عشر دقائق. لا تنجز المهمة ولا تغيّر موعدها ولا أيامها التالية.

struct Snooze: Codable, Equatable, Identifiable {
    static let minutes = 10

    /// التنبيه الأصلي؛ إعادة تأجيله تستبدل السابق
    var id: String
    var title: String
    /// موعد التنبيه الأصلي، ثم موعد العودة بعد التأجيل
    var date: Date
    /// يوم المهمة أو المحاسبة. الفارغ يُملأ لحظة التأجيل (للمنبه المتكرر)
    var day = ""
    var taskID: UUID? = nil
    var blockID: UUID? = nil
    /// يُلغى التأجيل إذا شُيّكت أي عبادة منها
    var routineIDs: [String] = []
    /// خروج وقت الصلاة
    var until: Date? = nil
    var isAccount = false
    var isReview = false
    /// معرّف منبه النظام؛ الفارغ إشعار عادي
    var alarmID: UUID? = nil

    var canComplete: Bool { id.hasPrefix("task-") }
    /// تبقى محاسبة اليوم مسجّلة بعد عودتها حتى لا يرن تكرارها التلقائي ملاصقًا لها
    var keepUntil: Date { isAccount ? date.addingTimeInterval(Double(Self.minutes) * 60) : date }

    var body: String {
        until.map { "تنبيه مؤجَّل · ينتهي وقتها \(Fmt.time($0))" } ?? "تنبيه مؤجَّل"
    }

    /// العودة بعد المدة، أو لا شيء إن كان وقت الصلاة سيخرج قبلها
    func again(from now: Date) -> Snooze? {
        var next = self
        next.date = now.addingTimeInterval(Double(Self.minutes) * 60)
        next.alarmID = nil
        if next.day.isEmpty { next.day = Accountability.key(0, now: now) }
        if let until, next.date >= until { return nil }
        return next
    }

    /// هل ما زال له داعٍ؟ يسقط بإنجاز صاحبه أو حذفه أو إعادة جدولته
    func isWanted(in state: AppState) -> Bool {
        if isAccount {
            return state.accountability.reminderEnabled && !state.accountability.active.isEmpty
                && !state.accountability.isComplete(on: day)
        }
        if isReview { return state.settings.reviewedWeekKey != state.weekKey }
        if let blockID, state.plan?.blocks.contains(where: { $0.id == blockID }) != true { return false }
        if let taskID {
            guard let task = state.task(taskID) else { return false }
            if task.isRecurring ? (task.lastDoneDay ?? "") >= day : task.isDone { return false }
        }
        return !routineIDs.contains { state.plan?.completedRoutines.contains($0) == true }
    }

    static func active(_ all: [Snooze], state: AppState, now: Date) -> [Snooze] {
        all.filter { $0.keepUntil > now && $0.isWanted(in: state) }
    }

    static func accountDate(in all: [Snooze]) -> Date? { all.filter(\.isAccount).map(\.date).max() }

    // MARK: قوالب التنبيهات

    static func block(_ block: PlannedBlock, day: String) -> Snooze {
        // التنقل بعد الموعد لا يرتبط بإنجاز المهمة، وقبله يسقط بإنجازها
        Snooze(id: "\(block.isTravel ? "travel" : "task")-\(block.id)", title: block.title, date: block.start, day: day,
               taskID: block.isTravel && !block.isBefore ? nil : block.taskID, blockID: block.id)
    }

    static func account(at date: Date) -> Snooze {
        Snooze(id: "account", title: "محاسبة اليوم", date: date, day: Accountability.key(0, now: date), isAccount: true)
    }

    static func prayer(_ slot: PrayerSlot, moment: PrayerAlarmMoment, id: String, title: String, at date: Date, settings: PrayerSettings) -> Snooze {
        Snooze(id: id, title: title, date: date,
               routineIDs: [slot.routineID(moment), slot.routineID(moment == .witr ? .witr : .iqama)],
               until: PrayerCalculator.windowEnd(of: slot.name, witr: moment == .witr, after: date, settings: settings))
    }

    static func anchor(_ anchor: RoutineAlarmAnchor, title: String, at date: Date, state: AppState) -> Snooze {
        let id = "\(anchor.outcomeID)-\(Int(date.timeIntervalSince1970))"
        switch anchor {
        case .bedtime:
            return Snooze(id: id, title: title, date: date, routineIDs: ["bedtime-\(Accountability.key(0, now: date))"])
        case .prayer(let name, let moment):
            let slots = PrayerCalculator.daySlots(on: date, settings: state.settings.prayer, travel: state.settings.travel)
            if let slot = slots.first(where: { $0.name == name && $0.start(for: moment) == date })
                ?? slots.first(where: { $0.start(for: moment) == date }) {
                return prayer(slot, moment: moment, id: id, title: title, at: date, settings: state.settings.prayer)
            }
            return Snooze(id: id, title: title, date: date,
                          until: PrayerCalculator.windowEnd(of: name, witr: moment == .witr, after: date, settings: state.settings.prayer))
        }
    }
}

// MARK: - النقل داخل التنبيه

extension Snooze {
    var payload: String { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "" }

    init?(payload: String?) {
        guard let payload, let value = try? JSONDecoder().decode(Snooze.self, from: Data(payload.utf8)) else { return nil }
        self = value
    }
}
