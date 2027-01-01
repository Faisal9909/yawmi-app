import ActivityKit
import Foundation

// الاستعداد للصلاة: منبه يعود كل دقيقتين حتى تضغط «قمت أستعد»، ثم اختيار الدعاء قبل الإقامة.

struct DuaItem: Identifiable, Codable, Hashable {
    var id = UUID()
    var text: String
    /// آخر مرة اخترته، حتى يُقترح غيره أولًا
    var usedAt: Date? = nil
}

struct PrayerFocus: Codable, Equatable {
    static let repeatMinutes = 2
    static let maxRings = 5
    /// خيارات «مشغول الآن»، وأولها ما يفعله زر إيقاف المنبه
    static let snoozeOptions = [5, 10, 15]

    var prayers: Set<PrayerName> = [.maghrib, .isha]
    var duas: [DuaItem] = PrayerFocus.starterDuas()
    /// معرّف استعداد الصلاة في يومها ← ضغطت «قمت أستعد»
    var ready: Set<String> = []
    /// معرّف استعداد الصلاة في يومها ← الأدعية التي اخترتها
    var chosen: [String: [UUID]] = [:]
    /// معرّف استعداد الصلاة في يومها ← موعد العودة بعد التأجيل
    var snoozed: [String: Date] = [:]
    /// صلوات اخترت ألا يرن لها المنبه اليوم
    var skipped: Set<String> = []

    static func starterDuas() -> [DuaItem] {
        ["ربنا آتنا في الدنيا حسنة وفي الآخرة حسنة وقنا عذاب النار",
         "رب اجعلني مقيم الصلاة ومن ذريتي ربنا وتقبل دعاء",
         "ربنا هب لنا من أزواجنا وذرياتنا قرة أعين واجعلنا للمتقين إماما",
         "رب ارحمهما كما ربياني صغيرا",
         "رب اشرح لي صدري ويسر لي أمري",
         "رب زدني علما"].enumerated().map { index, text in
            // معرّف ثابت: البيانات القديمة بلا أدعية تُقرأ بالقائمة نفسها كل مرة
            DuaItem(id: UUID(uuidString: "D0A00000-0000-4000-8000-00000000000\(index)") ?? UUID(), text: text)
        }
    }
}

extension PrayerFocus {
    enum CodingKeys: String, CodingKey { case prayers, duas, ready, chosen, snoozed, skipped }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PrayerFocus()
        self.init(prayers: c.value(.prayers, d.prayers), duas: c.value(.duas, d.duas),
                  ready: c.value(.ready, []), chosen: c.value(.chosen, [:]),
                  snoozed: c.value(.snoozed, [:]), skipped: c.value(.skipped, []))
    }

    func covers(_ slot: PrayerSlot) -> Bool {
        prayers.contains(slot.name) || slot.secondaryName.map(prayers.contains) == true
    }

    func chosenTexts(_ key: String) -> [String] {
        (chosen[key] ?? []).compactMap { id in duas.first { $0.id == id }?.text }
    }

    /// ما لم تدعُ به منذ أطول مدة أولًا، وبالترتيب نفسه عند التساوي
    func suggestions(_ count: Int = 3) -> [DuaItem] {
        duas.enumerated().sorted { a, b in
            let x = a.element.usedAt ?? .distantPast, y = b.element.usedAt ?? .distantPast
            return x != y ? x < y : a.offset < b.offset
        }.prefix(count).map(\.element)
    }

    /// يُبقي آخر أسبوع فقط. المعرّف ينتهي باليوم yyyy-MM-dd
    mutating func prune(now: Date) {
        let oldest = DayMath.dayKey(DayMath.addDays(-7, to: now))
        ready = ready.filter { $0.suffix(10) >= oldest }
        chosen = chosen.filter { $0.key.suffix(10) >= oldest }
        snoozed = snoozed.filter { $0.key.suffix(10) >= oldest }
        skipped = skipped.filter { $0.suffix(10) >= oldest }
    }
}

extension PrayerSlot {
    var focusKey: String { routineID(.preparation) }

    /// بداية الاستعداد، أو عشر دقائق قبل الصلاة إن كانت مدته صفرًا
    var focusStart: Date { start < iqama ? start : iqama.addingTimeInterval(-600) }

    /// الرنة الأولى وتكرارها كل دقيقتين، وآخرها قبل الإقامة
    var focusRings: [Date] {
        (0..<PrayerFocus.maxRings).map { focusStart.addingTimeInterval(Double($0 * PrayerFocus.repeatMinutes) * 60) }
            .filter { $0 < iqama }
    }
}

struct FocusRing: Hashable {
    let key: String
    let date: Date
    let title: String
    let isFirst: Bool
}

extension AppState {
    func focusSlots(from start: Date, to end: Date) -> [PrayerSlot] {
        PrayerCalculator.slots(from: start, to: end, settings: settings.prayer, travel: settings.travel).filter(focus.covers)
    }

    /// خروج وقت الصلاة، وبعده لا معنى للتأجيل
    func focusLimit(_ slot: PrayerSlot) -> Date {
        PrayerCalculator.windowEnd(of: slot.secondaryName ?? slot.name, after: slot.iqama, settings: settings.prayer)
    }

    /// الرنات: كل دقيقتين قبل الإقامة، وبعد التأجيل تعود في موعدها ثم كل خمس دقائق مرتين
    func focusTimes(_ slot: PrayerSlot) -> [Date] {
        guard let back = focus.snoozed[slot.focusKey] else { return slot.focusRings }
        return [0, 300, 600].map { back.addingTimeInterval($0) }.filter { $0 < focusLimit(slot) }
    }

    func isFocusReady(_ slot: PrayerSlot) -> Bool {
        let done = plan?.completedRoutines ?? []
        return focus.skipped.contains(slot.focusKey) || focus.ready.contains(slot.focusKey) || done.contains(slot.focusKey) || done.contains(slot.routineID(.iqama))
    }

    /// الصلاة التي حان الاستعداد لها، وتبقى ربع ساعة بعد الإقامة
    func currentFocus(at now: Date) -> PrayerSlot? {
        focusSlots(from: now.addingTimeInterval(-3 * 3600), to: now.addingTimeInterval(7200)).first {
            let last = max($0.iqama, focus.snoozed[$0.focusKey] ?? .distantPast).addingTimeInterval(15 * 60)
            return !focus.skipped.contains($0.focusKey) && $0.focusStart <= now && now < last
        }
    }

    func focusSlot(key: String, now: Date) -> PrayerSlot? {
        PrayerCalculator.slots(from: now.addingTimeInterval(-86_400), to: now.addingTimeInterval(86_400),
                               settings: settings.prayer, travel: settings.travel).first { $0.focusKey == key }
    }

    /// رنات الأيام القادمة. التكرار يُجهَّز ليومين فقط حتى لا يمتلئ حد النظام
    func focusRings(after now: Date, days: Int = 7) -> [FocusRing] {
        guard settings.prayerAlerts, settings.prayer.enabled else { return [] }
        // المؤجلة قد تعود بعد الإقامة
        return focusSlots(from: now.addingTimeInterval(-3 * 3600), to: DayMath.addDays(days, to: now)).filter { !isFocusReady($0) }.flatMap { slot in
            focusTimes(slot).enumerated().compactMap { index, date in
                guard date > now, index == 0 || date < DayMath.addDays(2, to: now) else { return nil }
                let left = DayMath.minutes(from: date, to: slot.iqama)
                return FocusRing(key: slot.focusKey, date: date, title: "صلاة \(slot.title) · " + (left > 0 ? "بقي \(Fmt.num(left)) دقائق" : "حان وقتها"), isFirst: index == 0)
            }
        }
    }

    mutating func markFocusReady(_ key: String, now: Date = Date()) {
        focus.prune(now: now)
        focus.ready.insert(key)
        focus.snoozed[key] = nil
        if let plan { setRoutineDone(key, planID: plan.id, done: true) }
    }

    /// «مشغول الآن»: يعود بعد دقائق. إن كان وقت الصلاة سيخرج قبلها لا يعود
    mutating func snoozeFocus(_ key: String, minutes: Int, now: Date = Date()) {
        guard let slot = focusSlot(key: key, now: now), !isFocusReady(slot) else { return }
        focus.prune(now: now)
        let back = now.addingTimeInterval(Double(minutes) * 60)
        if back < focusLimit(slot) { focus.snoozed[key] = back } else { focus.skipped.insert(key) }
    }

    /// زر «إيقاف» في المنبه: هدنة خمس دقائق قبل الإقامة، وبعدها يتوقف
    mutating func pauseFocus(_ key: String, now: Date = Date()) {
        guard let slot = focusSlot(key: key, now: now) else { return }
        if now < slot.iqama {
            snoozeFocus(key, minutes: PrayerFocus.snoozeOptions[0], now: now)
        } else {
            skipFocus(key, now: now)
        }
    }

    mutating func skipFocus(_ key: String, now: Date = Date()) {
        focus.prune(now: now)
        focus.skipped.insert(key)
        focus.snoozed[key] = nil
    }

    /// يختار الدعاء أو يلغي اختياره. الاختيار يعني أنك قمت
    mutating func toggleDua(_ id: UUID, for key: String, now: Date = Date()) {
        guard let index = focus.duas.firstIndex(where: { $0.id == id }) else { return }
        markFocusReady(key, now: now)
        var ids = focus.chosen[key] ?? []
        if let at = ids.firstIndex(of: id) {
            ids.remove(at: at)
        } else {
            ids.append(id)
            focus.duas[index].usedAt = now
        }
        focus.chosen[key] = ids.isEmpty ? nil : ids
        if let plan {
            let duaID = key.replacingOccurrences(of: "-\(PrayerAlarmMoment.preparation.rawValue)-", with: "-\(PrayerAlarmMoment.supplications.rawValue)-")
            setRoutineDone(duaID, planID: plan.id, done: !ids.isEmpty)
        }
    }
}

/// بطاقة الدعاء على شاشة القفل
struct PrayerDuaAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var duas: [String]
    }
    var prayer: String
    var iqama: Date
}
