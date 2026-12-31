import Foundation

// الإعدادات نصًا: اسم الإعداد وقيمته في سطر. التطبيق يقبل القيم التي تقبلها شاشة الإعدادات فقط.
// لا يدخل هنا: مفاتيح الربط، وأذونات الآيفون، وبرنامج الرحلة.

struct ReviewSetting {
    let name: String
    /// القيم المقبولة، وتظهر بجانب الإعداد
    let hint: String
    let get: (AppState) -> String
    /// false = قيمة غير مقبولة
    let set: (inout AppState, String) -> Bool

    static func find(_ name: String) -> ReviewSetting? {
        all.first { Fmt.searchKey($0.name) == Fmt.searchKey(name) }
    }

    static let all: [ReviewSetting] = day + durations + prayerTimes + prayerMethod + alerts + travel

    private static let day: [ReviewSetting] = [
        optionalClock("بداية اليوم", \.settings.defaultStartMinute),
        clock("وقت النوم", \.settings.defaultEndMinute),
        choice("أذكار النوم", \.settings.sleepRemembranceTiming, [(.off, "بلا"), (.beforeBed, "قبل النوم"), (.afterBed, "بعد النوم")]),
        number("أقل نوم قبل الفجر", \.settings.minSleepHours, 3...9, step: 1, unit: "ساعات"),
        choice("بداية الأسبوع", \.settings.weekStartDay, [(7, "السبت"), (1, "الأحد"), (2, "الاثنين")]),
        familyTime,
        familyDays,
        flag("تقييم مستوى الإنجاز", \.settings.trackCompletionLevels),
        flag("التعلّم من الاستخدام", \.personal.learning),
    ]

    private static let familyTime = ReviewSetting(
        name: "وقت الأهل", hint: "مثل 20:00 إلى 22:00 أو بلا",
        get: { state in
            state.settings.familyTime.map { "\(ReviewText.clock($0.startMinute)) إلى \(ReviewText.clock($0.endMinute))" } ?? "بلا"
        },
        set: { state, text in
            if ReviewText.isNone(text) { state.settings.familyTime = nil; return true }
            let parts = text.components(separatedBy: "إلى").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, let start = ReviewText.parseClock(parts[0]), let end = ReviewText.parseClock(parts[1]), start != end else { return false }
            state.settings.familyTime = FamilyTime(startMinute: start, endMinute: end, weekdays: state.settings.familyTime?.weekdays ?? [])
            return true
        })

    private static let familyDays = ReviewSetting(
        name: "أيام وقت الأهل", hint: "يوميًا أو أيام مثل الخميس، الجمعة",
        get: { state in
            let days = state.settings.familyTime?.weekdays ?? []
            return ReviewText.recurrence(days.isEmpty ? Recurrence(kind: .daily) : Recurrence(kind: .weekdays, weekdays: days))
        },
        set: { state, text in
            guard let days = ReviewText.parseRecurrence(text), days.kind == .daily || days.kind == .weekdays else { return false }
            // بلا وقت مضبوط لا معنى للأيام
            guard state.settings.familyTime != nil else { return days.kind == .daily }
            state.settings.familyTime?.weekdays = days.kind == .daily || days.weekdays.count == 7 ? [] : days.weekdays
            return true
        })

    private static let durations: [ReviewSetting] = [
        flag("السؤال عن مدة كل مهمة", \.settings.askDurationAlways),
        number("الفاصل بين المهام", \.settings.gapMinutes, 0...10, step: 5),
    ]

    private static let prayerTimes: [ReviewSetting] = PrayerName.allCases.map(iqama) + [
        number("الاستعداد للصلاة", \.settings.prayer.prepMinutes, 0...30, step: 5),
        number("تحديد الأدعية", \.settings.prayer.duaMinutes, 0...30, step: 5),
        number("مدة الصلاة", \.settings.prayer.prayerMinutes, 5...60, step: 5),
        number("الوتر", \.settings.prayer.witrMinutes, 0...60, step: 5),
        number("صلاة الجمعة", \.settings.prayer.jumuahMinutes, 15...180, step: 5),
    ]

    private static let prayerMethod: [ReviewSetting] = [
        flag("إظهار الصلوات في اليوم", \.settings.prayer.enabled),
        ReviewSetting(name: "المدينة", hint: "اسم مدينة من قائمة التطبيق",
                      get: { ReviewText.clean($0.settings.prayer.placeName) }, set: setCity),
        choice("طريقة الحساب", \.settings.prayer.method, PrayerMethod.allCases.map { ($0, $0.title) }),
        flag("العصر على المذهب الحنفي", \.settings.prayer.hanafiAsr),
    ]

    private static let alerts: [ReviewSetting] = [
        flag("تنبيهات الصلاة", \.settings.prayerAlerts),
        flag("تنبيهات المهام", \.settings.taskAlerts),
        flag("تنبيه المحاسبة", \.accountability.reminderEnabled),
        clock("موعد المحاسبة", \.accountability.dailyMinute),
        clock("تنبيه مراجعة القوائم", \.settings.reviewMinute),
    ]

    private static let combine: [(PrayerCombineMode, String)] = PrayerCombineMode.allCases.map { ($0, $0.title) }

    private static let travel: [ReviewSetting] = [
        ReviewSetting(name: "وضع السفر", hint: "نعم أو لا، وإيقافه يعيد إعدادات الإقامة",
                      get: { $0.settings.travel.isActive ? "نعم" : "لا" },
                      set: { state, text in
                          guard let on = yesNo(text) else { return false }
                          state.settings.setTravelActive(on)
                          return true
                      }),
        ReviewSetting(name: "وجهة السفر", hint: "",
                      get: { none($0.settings.travel.destination) },
                      set: { $0.settings.travel.destination = ReviewText.isNone($1) ? "" : $1; return true }),
        ReviewSetting(name: "تاريخ العودة من السفر", hint: "مثل 2027-01-25 أو بلا",
                      get: { none($0.settings.travel.endDayKey ?? "") },
                      set: { state, text in
                          if ReviewText.isNone(text) { state.settings.travel.endDayKey = nil; return true }
                          let key = Fmt.latinDigits(text)
                          guard let date = DayMath.date(forKey: key), DayMath.dayKey(date) == key else { return false }
                          state.settings.travel.endDayKey = key
                          return true
                      }),
        optionalClock("بداية اليوم في السفر", \.settings.travel.travelStartMinute),
        clock("وقت النوم في السفر", \.settings.travel.travelEndMinute),
        flag("أقل القليل في السفر", \.settings.travel.preferMinimumHabits),
        flag("القصر في السفر", \.settings.travel.prayer.qasrEnabled),
        choice("الظهر والعصر في السفر", \.settings.travel.prayer.dhuhrAsr, combine),
        choice("المغرب والعشاء في السفر", \.settings.travel.prayer.maghribIsha, combine),
        flag("صلاة الجمعة في السفر", \.settings.travel.prayer.jumuahInTravel),
    ]

    // MARK: أنواع القيم

    private static func yesNo(_ text: String) -> Bool? {
        switch Fmt.searchKey(text) {
        case "نعم": return true
        case "لا": return false
        default: return nil
        }
    }

    private static func none(_ text: String) -> String {
        let value = ReviewText.clean(text)
        return value.isEmpty ? "بلا" : value
    }

    private static func flag(_ name: String, _ path: WritableKeyPath<AppState, Bool>) -> ReviewSetting {
        ReviewSetting(name: name, hint: "نعم أو لا", get: { $0[keyPath: path] ? "نعم" : "لا" }, set: { state, text in
            guard let value = yesNo(text) else { return false }
            state[keyPath: path] = value
            return true
        })
    }

    private static func clock(_ name: String, _ path: WritableKeyPath<AppState, Int>) -> ReviewSetting {
        ReviewSetting(name: name, hint: "مثل 22:00", get: { ReviewText.clock($0[keyPath: path]) }, set: { state, text in
            guard let value = ReviewText.parseClock(text) else { return false }
            state[keyPath: path] = value
            return true
        })
    }

    private static func optionalClock(_ name: String, _ path: WritableKeyPath<AppState, Int?>) -> ReviewSetting {
        ReviewSetting(name: name, hint: "مثل 17:30 أو «من الآن»",
                      get: { $0[keyPath: path].map(ReviewText.clock) ?? "من الآن" },
                      set: { state, text in
                          if Fmt.searchKey(text) == Fmt.searchKey("من الآن") { state[keyPath: path] = nil; return true }
                          guard let value = ReviewText.parseClock(text) else { return false }
                          state[keyPath: path] = value
                          return true
                      })
    }

    private static func parse(_ text: String, _ range: ClosedRange<Int>, step: Int) -> Int? {
        let first = Fmt.latinDigits(text).split(separator: " ").first.map(String.init) ?? ""
        guard let value = ReviewText.isNone(text) ? 0 : Int(first), range.contains(value), value % step == 0 else { return nil }
        return value
    }

    private static func hint(_ range: ClosedRange<Int>, step: Int, unit: String) -> String {
        "من \(range.lowerBound) إلى \(range.upperBound) \(unit)" + (step == 1 ? "" : "، بمضاعفات \(step)")
    }

    private static func number(_ name: String, _ path: WritableKeyPath<AppState, Int>, _ range: ClosedRange<Int>,
                               step: Int, unit: String = "دقيقة") -> ReviewSetting {
        ReviewSetting(name: name, hint: hint(range, step: step, unit: unit), get: { "\($0[keyPath: path])" }, set: { state, text in
            guard let value = parse(text, range, step: step) else { return false }
            state[keyPath: path] = value
            return true
        })
    }

    private static func choice<T: Equatable>(_ name: String, _ path: WritableKeyPath<AppState, T>, _ options: [(T, String)]) -> ReviewSetting {
        ReviewSetting(name: name, hint: options.map { $0.1 }.joined(separator: " أو "),
                      get: { state in options.first { $0.0 == state[keyPath: path] }?.1 ?? "" },
                      set: { state, text in
                          guard let option = options.first(where: { Fmt.searchKey($0.1) == Fmt.searchKey(text) }) else { return false }
                          state[keyPath: path] = option.0
                          return true
                      })
    }

    private static func iqama(_ prayer: PrayerName) -> ReviewSetting {
        ReviewSetting(name: "إقامة \(prayer.title) بعد الأذان", hint: hint(0...60, step: 5, unit: "دقيقة"),
                      get: { "\($0.settings.prayer.iqamaOffset(prayer))" },
                      set: { state, text in
                          guard let value = parse(text, 0...60, step: 5) else { return false }
                          state.settings.prayer.iqama[prayer.rawValue] = value
                          return true
                      })
    }

    private static func setCity(_ state: inout AppState, _ text: String) -> Bool {
        let key = Fmt.searchKey(text)
        if let city = SaudiCities.all.first(where: { Fmt.searchKey($0.name) == key }) {
            state.settings.prayer.latitude = city.lat
            state.settings.prayer.longitude = city.lng
            state.settings.prayer.placeName = city.name
            return true
        }
        guard let city = TravelCities.all.first(where: { Fmt.searchKey($0.name) == key }) else { return false }
        state.settings.applyTravelCity(city)
        return true
    }
}

extension AppSettings {
    mutating func setTravelActive(_ active: Bool) {
        guard active else { return TravelPreset.deactivateAndRestoreHome(in: &self) }
        if travel.homeSnapshot == nil {
            travel.homeSnapshot = HomeSettingsSnapshot(
                placeName: prayer.placeName, latitude: prayer.latitude, longitude: prayer.longitude, method: prayer.method,
                defaultStartMinute: defaultStartMinute, defaultEndMinute: defaultEndMinute
            )
        }
        travel.isActive = true
    }

    mutating func applyTravelCity(_ city: TravelCities.City) {
        prayer.placeName = city.name
        prayer.latitude = city.lat
        prayer.longitude = city.lng
        prayer.method = city.recommendedMethod
        if travel.destination.isEmpty || TravelCities.all.contains(where: { $0.name == travel.destination }) {
            travel.destination = city.name
        }
    }
}

// MARK: - وضع المهام في الجدول (مشترك بين السحب اليدوي وتعديلات Claude)

enum PlacementIssue {
    case outside, prayer, task

    var message: String {
        switch self {
        case .outside: return "المهمة أو تنقلها خارج نافذة اليوم. عدّل الوقت أو المدة أو نافذة اليوم."
        case .prayer: return "هذا الوقت يتعارض مع الصلاة. اختر وقتًا آخر."
        case .task: return "هذا الوقت يتعارض مع مهمة أخرى. يسمح بالتداخل فقط لمهمة تؤدى أثناء المشي أو التنقل وتناسب مدته."
        }
    }
}

extension AppState {
    /// الخطة التي لم تنتهِ بعد
    func activePlan(_ now: Date = Date()) -> DayPlan? {
        guard let plan, plan.end > now, !plan.isClosed else { return nil }
        return plan
    }

    /// Validates only the changed blocks. A guest may overlap a containing host,
    /// but not another guest; prayer and day boundaries always remain protected.
    func placementIssue(_ p: DayPlan, changed: Set<UUID>) -> PlacementIssue? {
        let prayerBusy = PrayerCalculator.slots(from: p.start, to: p.end, settings: settings.prayer, travel: settings.travel)
            .map { Interval(start: $0.start, end: $0.end) }
        func isGuest(_ b: PlannedBlock) -> Bool {
            !b.isTravel && (task(b.taskID)?.duringTravel ?? false) && !(task(b.taskID)?.hostsOthers ?? false)
        }
        func isHost(_ b: PlannedBlock) -> Bool { b.isTravel || (task(b.taskID)?.hostsOthers ?? false) }
        func allowed(_ a: PlannedBlock, _ b: PlannedBlock) -> Bool {
            (isGuest(a) && isHost(b) && a.start >= b.start && a.end <= b.end)
                || (isGuest(b) && isHost(a) && b.start >= a.start && b.end <= a.end)
        }
        for b in p.blocks where changed.contains(b.id) {
            if b.start < p.start || b.end > p.end { return .outside }
            let span = Interval(start: b.start, end: b.end)
            if prayerBusy.contains(where: { $0.overlaps(span) }) { return .prayer }
            if p.blocks.contains(where: { $0.id != b.id && span.overlaps(Interval(start: $0.start, end: $0.end)) && !allowed(b, $0) }) { return .task }
        }
        return nil
    }

    func candidate(_ t: TaskItem, minutes: Int, order: Int, isMinimum: Bool = false) -> Candidate {
        Candidate(
            taskID: t.id,
            title: t.title,
            minutes: max(5, minutes),
            preferredMinute: t.preferredMinute,
            isFixed: t.isFixed && t.preferredMinute != nil,
            travelBefore: t.isFixed ? t.travelBefore : 0,
            travelAfter: t.isFixed ? t.travelAfter : 0,
            duringTravel: t.duringTravel,
            hostsOthers: t.hostsOthers,
            atDayEnd: t.atDayEnd,
            priority: t.priority,
            colorIndex: colorIndex(of: t),
            order: order,
            isMinimum: isMinimum
        )
    }

    /// مدة المهمة غير المجدولة إن عُرفت
    func trayDuration(_ id: UUID) -> Int? {
        plan?.trayMinutes[id.uuidString] ?? task(id).flatMap { duration(of: $0) }
    }
}
