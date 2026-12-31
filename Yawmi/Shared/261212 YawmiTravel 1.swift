import Foundation

// وضع السفر، القصر والجمع، ومفهوم «أقل القليل» والاستمرارية (قليل مستمر خير من كثير منقطع).
// هذا الملف مشترك بين التطبيق والودجت (App Group).

enum PrayerCombineMode: String, Codable, Hashable, CaseIterable, Identifiable {
    case separate
    case taqdeem
    case takheer

    var id: Self { self }

    var title: String {
        switch self {
        case .separate: return "بلا جمع"
        case .taqdeem: return "جمع تقديم"
        case .takheer: return "جمع تأخير"
        }
    }

    var shortTitle: String {
        switch self {
        case .separate: return "منفردة"
        case .taqdeem: return "تقديم"
        case .takheer: return "تأخير"
        }
    }
}

struct DayCombineOverride: Codable, Hashable {
    var dhuhrAsr: PrayerCombineMode
    var maghribIsha: PrayerCombineMode
}

extension DayCombineOverride {
    enum CodingKeys: String, CodingKey { case dhuhrAsr, maghribIsha }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            dhuhrAsr: c.value(.dhuhrAsr, PrayerCombineMode.taqdeem),
            maghribIsha: c.value(.maghribIsha, PrayerCombineMode.takheer)
        )
    }
}

struct TravelPrayerConfig: Codable, Hashable {
    /// قصر الصلاة الرباعية إلى ركعتين (الظهر والعصر والعشاء)
    var qasrEnabled = true
    /// الجمع الافتراضي للظهر والعصر أثناء السفر
    var dhuhrAsr: PrayerCombineMode = .taqdeem
    /// الجمع الافتراضي للمغرب والعشاء أثناء السفر
    var maghribIsha: PrayerCombineMode = .takheer
    /// تخصيص الجمع ليوم معين (yyyy-MM-dd) حسب برنامج اليوم
    var dayOverrides: [String: DayCombineOverride] = [:]
    /// في السفر لا تجب الجمعة فتُصلى ظهرًا قصرًا ويجوز جمعها، ويمكن تفعيلها عند النية لحضورها
    var jumuahInTravel = false
    /// مدة الصلاة في السفر (بلا انتظار إقامة مسجد)
    var travelPrayerMinutes = 10
    /// الاستعداد قبل دخول الوقت في السفر (يمكن تصفيره لتقليل التنبيهات)
    var travelPrepMinutes = 5
    /// تحديد الأدعية قبل الصلاة في السفر
    var travelDuaMinutes = 0
    /// تذكير خفيف عند دخول وقت الصلاة الأولى المؤخرة في جمع التأخير
    var remindDeferredEntry = false

    func dhuhrAsrMode(on dayKey: String) -> PrayerCombineMode {
        dayOverrides[dayKey]?.dhuhrAsr ?? dhuhrAsr
    }

    func maghribIshaMode(on dayKey: String) -> PrayerCombineMode {
        dayOverrides[dayKey]?.maghribIsha ?? maghribIsha
    }

    mutating func setDayOverride(dayKey: String, dhuhrAsr: PrayerCombineMode, maghribIsha: PrayerCombineMode) {
        if dhuhrAsr == self.dhuhrAsr && maghribIsha == self.maghribIsha {
            dayOverrides.removeValue(forKey: dayKey)
        } else {
            dayOverrides[dayKey] = DayCombineOverride(dhuhrAsr: dhuhrAsr, maghribIsha: maghribIsha)
        }
    }
}

extension TravelPrayerConfig {
    enum CodingKeys: String, CodingKey {
        case qasrEnabled, dhuhrAsr, maghribIsha, dayOverrides, jumuahInTravel
        case travelPrayerMinutes, travelPrepMinutes, travelDuaMinutes, remindDeferredEntry
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TravelPrayerConfig()
        self.init(
            qasrEnabled: c.value(.qasrEnabled, d.qasrEnabled),
            dhuhrAsr: c.value(.dhuhrAsr, d.dhuhrAsr),
            maghribIsha: c.value(.maghribIsha, d.maghribIsha),
            dayOverrides: c.value(.dayOverrides, d.dayOverrides),
            jumuahInTravel: c.value(.jumuahInTravel, d.jumuahInTravel),
            travelPrayerMinutes: c.value(.travelPrayerMinutes, d.travelPrayerMinutes),
            travelPrepMinutes: c.value(.travelPrepMinutes, d.travelPrepMinutes),
            travelDuaMinutes: c.value(.travelDuaMinutes, d.travelDuaMinutes),
            remindDeferredEntry: c.value(.remindDeferredEntry, d.remindDeferredEntry)
        )
    }
}

/// نسخة محفوظة من إعدادات الإقامة لاستعادتها بضغطة زر عند العودة من السفر
struct HomeSettingsSnapshot: Codable, Hashable {
    var placeName: String
    var latitude: Double
    var longitude: Double
    var method: PrayerMethod
    var defaultStartMinute: Int?
    var defaultEndMinute: Int
}

extension HomeSettingsSnapshot {
    enum CodingKeys: String, CodingKey {
        case placeName, latitude, longitude, method, defaultStartMinute, defaultEndMinute
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let p = PrayerSettings()
        self.init(
            placeName: c.value(.placeName, p.placeName),
            latitude: c.value(.latitude, p.latitude),
            longitude: c.value(.longitude, p.longitude),
            method: c.value(.method, p.method),
            defaultStartMinute: c.value(.defaultStartMinute, Int?.none),
            defaultEndMinute: c.value(.defaultEndMinute, 1 * 60)
        )
    }
}

/// محطة من برنامج السفر (يمكن إضافتها إلى خطة اليوم كموعد ثابت أو عرضها كسياق)
struct TripStop: Codable, Hashable, Identifiable {
    var id: String
    var dayKey: String
    var title: String
    var detail: String = ""
    var minute: Int
    var duration: Int = 90
    var area: String = ""
    var hotel: String = ""
    var isAnchor: Bool = false
}

extension TripStop {
    enum CodingKeys: String, CodingKey {
        case id, dayKey, title, detail, minute, duration, area, hotel, isAnchor
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: c.value(.id, UUID().uuidString),
            dayKey: c.value(.dayKey, ""),
            title: c.value(.title, ""),
            detail: c.value(.detail, ""),
            minute: c.value(.minute, 9 * 60),
            duration: c.value(.duration, 90),
            area: c.value(.area, ""),
            hotel: c.value(.hotel, ""),
            isAnchor: c.value(.isAnchor, false)
        )
    }
}

struct TravelSettings: Codable, Hashable {
    var isActive = false
    var tripName = ""
    var destination = ""
    var startDayKey: String? = nil
    var endDayKey: String? = nil
    var returnFlightNote = ""
    /// نافذة يوم السفر (منفصلة عن نافذة الدوام في الإقامة)
    var travelStartMinute: Int? = 9 * 60
    var travelEndMinute: Int = 23 * 60
    /// تفعيل «أقل القليل» تلقائيًا في السفر تطبيقًا لـ «قليل مستمر خير من كثير منقطع»
    var preferMinimumHabits = true
    var prayer = TravelPrayerConfig()
    var homeSnapshot: HomeSettingsSnapshot? = nil
    var stops: [TripStop] = []

    func isPastReturnDate(on now: Date = Date()) -> Bool {
        guard isActive, let endDayKey, !endDayKey.isEmpty else { return false }
        return DayMath.dayKey(now) > endDayKey
    }

    func stopsForDay(_ dayKey: String) -> [TripStop] {
        stops.filter { $0.dayKey == dayKey }.sorted { $0.minute < $1.minute }
    }

    func hotel(on dayKey: String) -> String? {
        let match = stops.first { $0.dayKey == dayKey && !$0.hotel.isEmpty }?.hotel
        return match
    }

    func daysRemaining(from now: Date = Date()) -> Int? {
        guard let endDayKey, let end = DayMath.date(forKey: endDayKey) else { return nil }
        let today = DayMath.cal.startOfDay(for: now)
        let target = DayMath.cal.startOfDay(for: end)
        return DayMath.cal.dateComponents([.day], from: today, to: target).day
    }
}

extension TravelSettings {
    enum CodingKeys: String, CodingKey {
        case isActive, tripName, destination, startDayKey, endDayKey, returnFlightNote
        case travelStartMinute, travelEndMinute, preferMinimumHabits, prayer, homeSnapshot, stops
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TravelSettings()
        self.init(
            isActive: c.value(.isActive, d.isActive),
            tripName: c.value(.tripName, d.tripName),
            destination: c.value(.destination, d.destination),
            startDayKey: c.value(.startDayKey, d.startDayKey),
            endDayKey: c.value(.endDayKey, d.endDayKey),
            returnFlightNote: c.value(.returnFlightNote, d.returnFlightNote),
            travelStartMinute: c.value(.travelStartMinute, d.travelStartMinute),
            travelEndMinute: c.value(.travelEndMinute, d.travelEndMinute),
            preferMinimumHabits: c.value(.preferMinimumHabits, d.preferMinimumHabits),
            prayer: c.value(.prayer, d.prayer),
            homeSnapshot: c.value(.homeSnapshot, d.homeSnapshot),
            stops: c.value(.stops, d.stops)
        )
    }
}

// MARK: - مدن السفر وبيانات رحلة تجريبية

enum TravelCities {
    struct City: Identifiable, Hashable {
        var name: String
        var lat: Double
        var lng: Double
        var recommendedMethod: PrayerMethod
        var id: String { name }
    }

    static let all: [City] = [
        City(name: "بوكيت", lat: 7.8930, lng: 98.3010, recommendedMethod: .mwl),
        City(name: "سنغافورة", lat: 1.3521, lng: 103.8198, recommendedMethod: .singapore),
        City(name: "بانكوك", lat: 13.7563, lng: 100.5018, recommendedMethod: .mwl),
        City(name: "كوالالمبور", lat: 3.1390, lng: 101.6869, recommendedMethod: .singapore),
        City(name: "دبي", lat: 25.2048, lng: 55.2708, recommendedMethod: .dubai),
        City(name: "أبوظبي", lat: 24.4539, lng: 54.3773, recommendedMethod: .dubai),
        City(name: "الدوحة", lat: 25.2854, lng: 51.5310, recommendedMethod: .qatar),
        City(name: "إسطنبول", lat: 41.0082, lng: 28.9784, recommendedMethod: .mwl),
        City(name: "لندن", lat: 51.5072, lng: -0.1276, recommendedMethod: .mwl),
        City(name: "القاهرة", lat: 30.0444, lng: 31.2357, recommendedMethod: .egypt),
    ]
}

enum TravelPreset {
    /// رحلة تجريبية تستعملها الاختبارات
    static func applyPhuket2026(to settings: inout AppSettings) {
        if settings.travel.homeSnapshot == nil {
            settings.travel.homeSnapshot = HomeSettingsSnapshot(
                placeName: settings.prayer.placeName,
                latitude: settings.prayer.latitude,
                longitude: settings.prayer.longitude,
                method: settings.prayer.method,
                defaultStartMinute: settings.defaultStartMinute,
                defaultEndMinute: settings.defaultEndMinute
            )
        }
        settings.travel.isActive = true
        settings.travel.tripName = "رحلة تجريبية"
        settings.travel.destination = "بوكيت، تايلاند"
        settings.travel.startDayKey = "2026-12-09"
        settings.travel.endDayKey = "2026-12-18"
        settings.travel.returnFlightNote = ""
        settings.travel.travelStartMinute = 9 * 60
        settings.travel.travelEndMinute = 23 * 60
        settings.travel.preferMinimumHabits = true
        settings.travel.prayer.qasrEnabled = true
        settings.travel.prayer.dhuhrAsr = .taqdeem
        settings.travel.prayer.maghribIsha = .takheer
        settings.travel.prayer.jumuahInTravel = false
        settings.travel.stops = phuketStops

        settings.prayer.placeName = "بوكيت"
        settings.prayer.latitude = 7.8930
        settings.prayer.longitude = 98.3010
        settings.prayer.method = .mwl
    }

    static func deactivateAndRestoreHome(in settings: inout AppSettings) {
        settings.travel.isActive = false
        if let home = settings.travel.homeSnapshot {
            settings.prayer.placeName = home.placeName
            settings.prayer.latitude = home.latitude
            settings.prayer.longitude = home.longitude
            settings.prayer.method = home.method
            settings.defaultStartMinute = home.defaultStartMinute
            settings.defaultEndMinute = home.defaultEndMinute
            settings.travel.homeSnapshot = nil
        }
    }

    static let phuketStops: [TripStop] = [
        TripStop(id: "sample", dayKey: "2026-12-18", title: "محطة تجريبية",
                 detail: "مثال", minute: 10 * 60, duration: 60,
                 area: "المدينة", hotel: "الفندق", isAnchor: true),
    ]
}

// MARK: - الاستمرارية وأقل القليل (قليل مستمر خير من كثير منقطع)

struct HabitContinuity: Hashable {
    let currentStreak: Int
    let activeInLast7Days: Int
    let minimumDaysInLast7: Int
    let doneToday: Bool
}

extension AppState {
    /// مدة «أقل القليل» للمهمة: إما المدة المحددة يدويًا أو نسخة مخففة تلقائيًا لا تنقطع معها العادة
    func resolvedMinimumDuration(of task: TaskItem) -> Int {
        if let explicit = task.minimumDuration, explicit >= 5 { return explicit }
        guard let normal = duration(of: task), normal > 10 else { return 5 }
        let third = (normal / 3 / 5) * 5
        return min(15, max(5, third))
    }

    /// وصف «أقل القليل» المعروض للمستخدم
    func minimumSummary(of task: TaskItem) -> String {
        let trimmed = task.minimumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let mins = resolvedMinimumDuration(of: task)
        if trimmed.isEmpty { return "أقل القليل · \(Fmt.duration(mins))" }
        return "\(trimmed) · \(Fmt.duration(mins))"
    }

    /// هل أُنجزت المهمة في يوم معين (سواء كاملة أو بأقل القليل)؟
    func wasCompleted(_ taskID: UUID, on dayKey: String) -> (completed: Bool, usedMinimum: Bool) {
        if let outcome = outcomes[dayKey]?[taskID.uuidString] {
            return (outcome.completed, outcome.usedMinimum)
        }
        if personal.signals.contains(where: { $0.kind == .completed && $0.task == taskID && $0.day == dayKey }) {
            return (true, false)
        }
        if let task = task(taskID) {
            if task.lastDoneDay == dayKey { return (true, false) }
            if let doneAt = task.doneAt, DayMath.dayKey(doneAt) == dayKey { return (true, false) }
        }
        return (false, false)
    }

    /// يحسب استمرارية المهمة: كلا الإنجاز الكامل و«أقل القليل» يحفظان السلسلة
    func continuity(for taskID: UUID, asOf date: Date = Date()) -> HabitContinuity {
        let today = DayMath.cal.startOfDay(for: date)
        let todayKey = DayMath.dayKey(today)
        let doneToday = wasCompleted(taskID, on: todayKey).completed

        // آخر ٧ أيام
        var active7 = 0
        var min7 = 0
        for offset in 0..<7 {
            let key = DayMath.dayKey(DayMath.addDays(-offset, to: today))
            let status = wasCompleted(taskID, on: key)
            if status.completed {
                active7 += 1
                if status.usedMinimum { min7 += 1 }
            }
        }

        // السلسلة المتصلة: تبدأ من اليوم إن أُنجزت اليوم، وإلا من أمس حتى لا تنكسر خلال اليوم
        var streak = 0
        var offset = doneToday ? 0 : 1
        while offset < 365 {
            let key = DayMath.dayKey(DayMath.addDays(-offset, to: today))
            if wasCompleted(taskID, on: key).completed {
                streak += 1
                offset += 1
            } else {
                break
            }
        }
        return HabitContinuity(
            currentStreak: streak,
            activeInLast7Days: active7,
            minimumDaysInLast7: min7,
            doneToday: doneToday
        )
    }

    /// العادات اليومية النشطة التي يُحافظ عليها بأقل القليل أثناء السفر
    func travelContinuityTasks(on day: Date = Date()) -> [TaskItem] {
        let dayKey = DayMath.dayKey(day)
        return tasks.filter { task in
            task.isRecurring
                && kind(of: task).showsInNewDay
                && !(settings.travel.isActive && task.pauseInTravel)
                && (DayMath.isDue(task, on: day) || task.lastDoneDay == dayKey || wasCompleted(task.id, on: dayKey).completed)
        }.sorted { a, b in
            if a.priority != b.priority { return a.priority.rawValue > b.priority.rawValue }
            return a.createdAt < b.createdAt
        }
    }
}
