import Foundation

enum PrayerAlarmMoment: String, Codable, CaseIterable, Identifiable {
    case adhan, preparation, supplications, iqama, witr
    var id: Self { self }
    var title: String {
        switch self {
        case .adhan: return "الأذان"
        case .preparation: return "الاستعداد للصلاة"
        case .supplications: return "تحديد الأدعية"
        case .iqama: return "الإقامة والصلاة"
        case .witr: return "الوتر"
        }
    }
}

enum RoutineAlarmAnchor: Codable, Hashable {
    case prayer(PrayerName, PrayerAlarmMoment)
    case bedtime

    var outcomeID: String {
        switch self {
        case .prayer(let prayer, let moment): return "routine-\(prayer.rawValue)-\(moment.rawValue)"
        case .bedtime: return "routine-bedtime"
        }
    }

    func dates(after now: Date, days: Int, state: AppState) -> [Date] {
        let today = DayMath.cal.startOfDay(for: now)
        return (-1...days).compactMap { offset -> Date? in
            let day = DayMath.addDays(offset, to: today)
            switch self {
            case .prayer(let name, let moment):
                if state.settings.travel.isActive {
                    let daySlots = PrayerCalculator.daySlots(on: day, settings: state.settings.prayer, travel: state.settings.travel)
                    if moment == .witr {
                        return daySlots.compactMap { $0.start(for: .witr) }.first
                    }
                    guard let slot = daySlots.first(where: { $0.name == name }) else { return nil }
                    return slot.start(for: moment)
                }
                guard let adhan = PrayerCalculator.times(on: day, settings: state.settings.prayer)[name] else { return nil }
                let friday = DayMath.cal.component(.weekday, from: day) == 6
                let slot = PrayerCalculator.slot(name, adhan: adhan, isFriday: friday, settings: state.settings.prayer)
                return slot.start(for: moment)
            case .bedtime:
                let bedtime = state.plan.flatMap { DayMath.cal.isDate($0.end, inSameDayAs: day) ? $0.end : nil }
                    ?? DayMath.at(minute: state.settings.defaultEndMinute, on: day)
                return state.settings.sleepRemembranceTiming.time(relativeTo: bedtime)
            }
        }.filter { $0 > now }.sorted().prefix(days).map { $0 }
    }
}

struct RoutineItem: Identifiable, Hashable {
    let id: String
    let title: String
    let start: Date
    let anchor: RoutineAlarmAnchor
}

// حساب أوقات الصلاة داخل الجوال بدون إنترنت (نفس معادلات PrayTimes المعروفة).
// أم القرى: الفجر ١٨٫٥° والعشاء بعد المغرب بـ ٩٠ دقيقة (١٢٠ في رمضان).

struct PrayerSegment: Hashable {
    var title: String
    var start: Date
    var end: Date
    var isPrayer: Bool
}

/// صلاة واحدة (أو صلاتان مجموعتان في السفر) كما تظهر في اليوم
struct PrayerSlot: Identifiable, Hashable {
    var name: PrayerName
    var isJumuah: Bool
    var adhan: Date
    var iqama: Date
    var segments: [PrayerSegment]
    var secondaryName: PrayerName? = nil
    var combineMode: PrayerCombineMode? = nil
    var isQasr = false
    var isTravelMode = false
    var windowEnd: Date? = nil

    var id: String {
        let suffix = secondaryName.map { "-\($0.rawValue)" } ?? ""
        return "\(name.rawValue)\(suffix)-\(Int(adhan.timeIntervalSince1970))"
    }
    var start: Date { segments.first?.start ?? iqama }
    var end: Date { segments.last?.end ?? iqama }
    var title: String {
        if isJumuah { return "الجمعة" }
        if let second = secondaryName {
            if (name == .dhuhr && second == .asr) || (name == .asr && second == .dhuhr) { return "الظهر والعصر" }
            if (name == .maghrib && second == .isha) || (name == .isha && second == .maghrib) { return "المغرب والعشاء" }
            return "\(name.title) و\(second.title)"
        }
        return name.title
    }

    var travelDetail: String? {
        guard isTravelMode else { return nil }
        if isJumuah { return "صلاة الجمعة" }
        if let mode = combineMode, let second = secondaryName {
            let isDhuhrAsr = (name == .dhuhr && second == .asr) || (name == .asr && second == .dhuhr)
            if isDhuhrAsr {
                return "\(mode.title) · \(isQasr ? "قصر (٢ + ٢)" : "٤ + ٤")"
            }
            return "\(mode.title) · \(isQasr ? "٣ + ٢ قصرًا" : "٣ + ٤")"
        }
        switch name {
        case .fajr: return "ركعتان"
        case .maghrib: return "٣ ركعات"
        case .dhuhr, .asr, .isha: return isQasr ? "قصر · ركعتان" : "٤ ركعات"
        }
    }

    func start(for moment: PrayerAlarmMoment) -> Date? {
        switch moment {
        case .adhan: return adhan
        case .iqama: return iqama
        case .preparation, .supplications, .witr:
            return segments.first { $0.title == moment.title }?.start
        }
    }

    func routineID(_ moment: PrayerAlarmMoment) -> String {
        "\(name.rawValue)\(secondaryName.map { "-\($0.rawValue)" } ?? "")-\(moment.rawValue)-\(DayMath.dayKey(adhan))"
    }

    var routineItems: [RoutineItem] {
        PrayerAlarmMoment.allCases.filter { $0 != .adhan }.compactMap { moment in
            guard let start = start(for: moment) else { return nil }
            let label = moment == .iqama ? "صلاة \(title)" : moment == .witr ? moment.title : "\(moment.title) · \(title)"
            return RoutineItem(id: routineID(moment), title: label, start: start, anchor: .prayer(name, moment))
        }
    }
}

enum PrayerCalculator {
    private struct MethodParams {
        var fajrAngle: Double
        var ishaAngle: Double?
        var ishaMinutes: Double?
    }

    private static func params(_ m: PrayerMethod) -> MethodParams {
        switch m {
        case .ummAlQura: return MethodParams(fajrAngle: 18.5, ishaAngle: nil, ishaMinutes: 90)
        case .mwl: return MethodParams(fajrAngle: 18, ishaAngle: 17, ishaMinutes: nil)
        case .singapore: return MethodParams(fajrAngle: 20, ishaAngle: 18, ishaMinutes: nil)
        case .egypt: return MethodParams(fajrAngle: 19.5, ishaAngle: 17.5, ishaMinutes: nil)
        case .karachi: return MethodParams(fajrAngle: 18, ishaAngle: 18, ishaMinutes: nil)
        case .isna: return MethodParams(fajrAngle: 15, ishaAngle: 15, ishaMinutes: nil)
        case .dubai: return MethodParams(fajrAngle: 18.2, ishaAngle: 18.2, ishaMinutes: nil)
        case .kuwait: return MethodParams(fajrAngle: 18, ishaAngle: 17.5, ishaMinutes: nil)
        case .qatar: return MethodParams(fajrAngle: 18, ishaAngle: nil, ishaMinutes: 90)
        }
    }

    // MARK: رياضيات

    private static func dtr(_ d: Double) -> Double { d * .pi / 180 }
    private static func rtd(_ r: Double) -> Double { r * 180 / .pi }
    private static func fix(_ a: Double, _ b: Double) -> Double {
        let r = a - b * floor(a / b)
        return r < 0 ? r + b : r
    }

    private static func julian(_ year: Int, _ month: Int, _ day: Int) -> Double {
        var y = year, m = month
        if m <= 2 { y -= 1; m += 12 }
        let a = floor(Double(y) / 100)
        let b = 2 - a + floor(a / 4)
        return floor(365.25 * Double(y + 4716)) + floor(30.6001 * Double(m + 1)) + Double(day) + b - 1524.5
    }

    private static func sunPosition(_ jd: Double) -> (decl: Double, eqt: Double) {
        let d = jd - 2_451_545.0
        let g = fix(357.529 + 0.985_600_28 * d, 360)
        let q = fix(280.459 + 0.985_647_36 * d, 360)
        let l = fix(q + 1.915 * sin(dtr(g)) + 0.020 * sin(dtr(2 * g)), 360)
        let e = 23.439 - 0.000_000_36 * d
        let ra = rtd(atan2(cos(dtr(e)) * sin(dtr(l)), cos(dtr(l)))) / 15
        let eqt = q / 15 - fix(ra, 24)
        let decl = rtd(asin(sin(dtr(e)) * sin(dtr(l))))
        return (decl, eqt)
    }

    private static func midDay(_ jd: Double, _ t: Double) -> Double {
        fix(12 - sunPosition(jd + t).eqt, 24)
    }

    private static func sunAngleTime(_ jd: Double, _ angle: Double, _ t: Double, lat: Double, ccw: Bool) -> Double? {
        let decl = sunPosition(jd + t).decl
        let noon = midDay(jd, t)
        let v = (-sin(dtr(angle)) - sin(dtr(decl)) * sin(dtr(lat))) / (cos(dtr(decl)) * cos(dtr(lat)))
        guard v >= -1, v <= 1 else { return nil }
        let h = rtd(acos(v)) / 15
        return noon + (ccw ? -h : h)
    }

    private static func asrTime(_ jd: Double, factor: Double, _ t: Double, lat: Double) -> Double? {
        let decl = sunPosition(jd + t).decl
        let angle = -rtd(atan(1 / (factor + tan(dtr(abs(lat - decl))))))
        return sunAngleTime(jd, angle, t, lat: lat, ccw: false)
    }

    // MARK: الأوقات

    /// أوقات الأذان لتاريخ معين (حسب المنطقة الزمنية للجوال)
    static func times(on date: Date, settings: PrayerSettings) -> [PrayerName: Date] {
        let local = DayMath.cal
        let comps = local.dateComponents([.year, .month, .day], from: date)
        guard let y = comps.year, let m = comps.month, let d = comps.day else { return [:] }

        let lat = settings.latitude, lng = settings.longitude
        let p = params(settings.method)
        let jd = julian(y, m, d) - lng / (15 * 24)

        var hours: [PrayerName: Double] = [:]
        hours[.fajr] = sunAngleTime(jd, p.fajrAngle, 5.0 / 24, lat: lat, ccw: true)
        hours[.dhuhr] = midDay(jd, 12.0 / 24)
        hours[.asr] = asrTime(jd, factor: settings.hanafiAsr ? 2 : 1, 13.0 / 24, lat: lat)
        let sunset = sunAngleTime(jd, 0.833, 18.0 / 24, lat: lat, ccw: false)
        hours[.maghrib] = sunset
        if var ishaMin = p.ishaMinutes {
            if settings.method == .ummAlQura {
                let hijri = Calendar(identifier: .islamicUmmAlQura)
                if hijri.component(.month, from: date) == 9 { ishaMin = 120 }
            }
            if let s = sunset { hours[.isha] = s + ishaMin / 60 }
        } else if let angle = p.ishaAngle {
            hours[.isha] = sunAngleTime(jd, angle, 18.0 / 24, lat: lat, ccw: false)
        }

        return hours.compactMapValues { instant($0, DateComponents(year: y, month: m, day: d), lng: lng) }
    }

    /// ساعة شمسية محلية إلى لحظة، بتقريب لأقرب دقيقة
    private static func instant(_ hours: Double, _ day: DateComponents, lng: Double) -> Date? {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let midnightUTC = utc.date(from: day) else { return nil }
        let exact = midnightUTC.addingTimeInterval((hours - lng / 15) * 3600)
        return Date(timeIntervalSinceReferenceDate: (exact.timeIntervalSinceReferenceDate / 60).rounded() * 60)
    }

    static func sunrise(on date: Date, settings: PrayerSettings) -> Date? {
        let comps = DayMath.cal.dateComponents([.year, .month, .day], from: date)
        guard let y = comps.year, let m = comps.month, let d = comps.day else { return nil }
        let jd = julian(y, m, d) - settings.longitude / (15 * 24)
        return sunAngleTime(jd, 0.833, 6.0 / 24, lat: settings.latitude, ccw: true)
            .flatMap { instant($0, DateComponents(year: y, month: m, day: d), lng: settings.longitude) }
    }

    /// أول خروج لوقت الصلاة بعد لحظة تنبيهها: الفجر بالشروق، والعشاء بمنتصف الليل، والوتر بالفجر، وغيرها بدخول التالية
    static func windowEnd(of name: PrayerName, witr: Bool = false, after date: Date, settings: PrayerSettings) -> Date {
        let today = DayMath.cal.startOfDay(for: date)
        for offset in -1...1 {
            let day = DayMath.addDays(offset, to: today)
            let adhan = times(on: day, settings: settings)
            let end: Date?
            switch name {
            case .fajr: end = sunrise(on: day, settings: settings)
            case .dhuhr: end = adhan[.asr]
            case .asr: end = adhan[.maghrib]
            case .maghrib: end = adhan[.isha]
            case .isha:
                let fajr = times(on: DayMath.addDays(1, to: day), settings: settings)[.fajr]
                if witr {
                    end = fajr
                } else if let fajr, let sunset = adhan[.maghrib] {
                    end = sunset.addingTimeInterval(fajr.timeIntervalSince(sunset) / 2)
                } else {
                    end = nil
                }
            }
            if let end, end > date { return end }
        }
        // لا يُحسب في خطوط العرض العالية، فنكتفي بنصف ساعة
        return date.addingTimeInterval(30 * 60)
    }

    /// يبني الصلاة كاملة من وقت الأذان
    static func slot(_ name: PrayerName, adhan: Date, isFriday: Bool, settings: PrayerSettings) -> PrayerSlot {
        let jumuah = isFriday && name == .dhuhr
        let iqama = jumuah
            ? DayMath.roundUp(adhan, step: 5)
            : DayMath.roundUp(adhan.addingTimeInterval(Double(settings.iqamaOffset(name)) * 60), step: 5)
        func at(_ base: Date, _ minutes: Int) -> Date { base.addingTimeInterval(Double(minutes) * 60) }
        var segs: [PrayerSegment] = []
        let prep = max(0, settings.prepMinutes), dua = max(0, settings.duaMinutes)
        let prepStart = at(iqama, -(prep + dua))
        if prep > 0 { segs.append(PrayerSegment(title: "الاستعداد للصلاة", start: prepStart, end: at(prepStart, prep), isPrayer: false)) }
        if dua > 0 { segs.append(PrayerSegment(title: "تحديد الأدعية", start: at(iqama, -dua), end: iqama, isPrayer: false)) }
        let prayerLen = jumuah ? max(5, settings.jumuahMinutes) : max(5, settings.prayerMinutes)
        segs.append(PrayerSegment(title: jumuah ? "صلاة الجمعة" : "صلاة \(name.title)", start: iqama, end: at(iqama, prayerLen), isPrayer: true))
        if name == .isha && settings.witrMinutes > 0 {
            let w = at(iqama, prayerLen)
            segs.append(PrayerSegment(title: "الوتر", start: w, end: at(w, settings.witrMinutes), isPrayer: true))
        }
        return PrayerSlot(name: name, isJumuah: jumuah, adhan: adhan, iqama: iqama, segments: segs)
    }

    /// يبني صلاة في وضع السفر (على دخول الوقت بلا انتظار إقامة مسجد، مع دعم القصر والجمع)
    static func travelSlot(
        _ name: PrayerName,
        secondary: PrayerName? = nil,
        combineMode: PrayerCombineMode? = nil,
        adhan: Date,
        isFriday: Bool,
        hasWitr: Bool,
        windowEnd: Date? = nil,
        settings: PrayerSettings,
        travel: TravelSettings
    ) -> PrayerSlot {
        let jumuah = isFriday && name == .dhuhr && travel.prayer.jumuahInTravel && secondary == nil
        let entry = adhan
        func at(_ base: Date, _ minutes: Int) -> Date { base.addingTimeInterval(Double(minutes) * 60) }
        var segs: [PrayerSegment] = []
        let prep = max(0, travel.prayer.travelPrepMinutes)
        let dua = max(0, travel.prayer.travelDuaMinutes)
        let prepStart = at(entry, -(prep + dua))
        if prep > 0 { segs.append(PrayerSegment(title: "الاستعداد للصلاة", start: prepStart, end: at(prepStart, prep), isPrayer: false)) }
        if dua > 0 { segs.append(PrayerSegment(title: "تحديد الأدعية", start: at(entry, -dua), end: entry, isPrayer: false)) }
        let prayerLen = jumuah ? max(5, settings.jumuahMinutes) : max(5, travel.prayer.travelPrayerMinutes)
        let label: String
        if jumuah {
            label = "صلاة الجمعة"
        } else if let second = secondary {
            let isDhuhrAsr = (name == .dhuhr && second == .asr) || (name == .asr && second == .dhuhr)
            label = isDhuhrAsr ? "صلاة الظهر والعصر" : "صلاة المغرب والعشاء"
        } else {
            label = "صلاة \(name.title)"
        }
        segs.append(PrayerSegment(title: label, start: entry, end: at(entry, prayerLen), isPrayer: true))
        if hasWitr && settings.witrMinutes > 0 {
            let w = at(entry, prayerLen)
            segs.append(PrayerSegment(title: "الوتر", start: w, end: at(w, settings.witrMinutes), isPrayer: true))
        }
        let involvesFourRakah = name == .dhuhr || name == .asr || name == .isha
            || secondary == .dhuhr || secondary == .asr || secondary == .isha
        return PrayerSlot(
            name: name,
            isJumuah: jumuah,
            adhan: adhan,
            iqama: entry,
            segments: segs,
            secondaryName: secondary,
            combineMode: combineMode,
            isQasr: travel.prayer.qasrEnabled && !jumuah && involvesFourRakah,
            isTravelMode: true,
            windowEnd: windowEnd
        )
    }

    /// صلوات يوم واحد مع تطبيق القصر والجمع إذا كان وضع السفر مفعّلًا
    static func daySlots(on day: Date, settings: PrayerSettings, travel: TravelSettings? = nil) -> [PrayerSlot] {
        let isFriday = DayMath.cal.component(.weekday, from: day) == 6
        let adhan = times(on: day, settings: settings)
        guard let travel, travel.isActive else {
            return PrayerName.allCases.compactMap { name in
                guard let t = adhan[name] else { return nil }
                return slot(name, adhan: t, isFriday: isFriday, settings: settings)
            }
        }

        let dayKey = DayMath.dayKey(day)
        let daMode = travel.prayer.dhuhrAsrMode(on: dayKey)
        let miMode = travel.prayer.maghribIshaMode(on: dayKey)
        let doJumuah = isFriday && travel.prayer.jumuahInTravel
        var out: [PrayerSlot] = []

        if let fajr = adhan[.fajr] {
            out.append(travelSlot(.fajr, adhan: fajr, isFriday: isFriday, hasWitr: false, settings: settings, travel: travel))
        }

        if doJumuah {
            if let dhuhr = adhan[.dhuhr] {
                out.append(travelSlot(.dhuhr, adhan: dhuhr, isFriday: true, hasWitr: false, settings: settings, travel: travel))
            }
            if let asr = adhan[.asr] {
                out.append(travelSlot(.asr, adhan: asr, isFriday: true, hasWitr: false, windowEnd: adhan[.maghrib], settings: settings, travel: travel))
            }
        } else {
            switch daMode {
            case .separate:
                if let dhuhr = adhan[.dhuhr] {
                    out.append(travelSlot(.dhuhr, adhan: dhuhr, isFriday: isFriday, hasWitr: false, windowEnd: adhan[.asr], settings: settings, travel: travel))
                }
                if let asr = adhan[.asr] {
                    out.append(travelSlot(.asr, adhan: asr, isFriday: isFriday, hasWitr: false, windowEnd: adhan[.maghrib], settings: settings, travel: travel))
                }
            case .taqdeem:
                if let dhuhr = adhan[.dhuhr] {
                    out.append(travelSlot(.dhuhr, secondary: .asr, combineMode: .taqdeem, adhan: dhuhr, isFriday: isFriday, hasWitr: false, windowEnd: adhan[.asr], settings: settings, travel: travel))
                }
            case .takheer:
                if let asr = adhan[.asr] {
                    out.append(travelSlot(.asr, secondary: .dhuhr, combineMode: .takheer, adhan: asr, isFriday: isFriday, hasWitr: false, windowEnd: adhan[.maghrib], settings: settings, travel: travel))
                }
            }
        }

        switch miMode {
        case .separate:
            if let maghrib = adhan[.maghrib] {
                out.append(travelSlot(.maghrib, adhan: maghrib, isFriday: isFriday, hasWitr: false, windowEnd: adhan[.isha], settings: settings, travel: travel))
            }
            if let isha = adhan[.isha] {
                out.append(travelSlot(.isha, adhan: isha, isFriday: isFriday, hasWitr: true, settings: settings, travel: travel))
            }
        case .taqdeem:
            if let maghrib = adhan[.maghrib] {
                out.append(travelSlot(.maghrib, secondary: .isha, combineMode: .taqdeem, adhan: maghrib, isFriday: isFriday, hasWitr: true, windowEnd: adhan[.isha], settings: settings, travel: travel))
            }
        case .takheer:
            if let isha = adhan[.isha] {
                out.append(travelSlot(.isha, secondary: .maghrib, combineMode: .takheer, adhan: isha, isFriday: isFriday, hasWitr: true, settings: settings, travel: travel))
            }
        }

        return out.sorted { $0.adhan < $1.adhan }
    }

    /// كل الصلوات التي تقع داخل نافذة اليوم (اليوم قد يتجاوز منتصف الليل)
    static func slots(from start: Date, to end: Date, settings: PrayerSettings, travel: TravelSettings? = nil) -> [PrayerSlot] {
        guard settings.enabled, end > start else { return [] }
        var out: [PrayerSlot] = []
        var day = DayMath.addDays(-1, to: DayMath.cal.startOfDay(for: start))
        let last = DayMath.cal.startOfDay(for: end)
        var guardCount = 0
        while day <= last && guardCount < 10 {
            for s in daySlots(on: day, settings: settings, travel: travel) {
                if s.end > start && s.start < end { out.append(s) }
            }
            day = DayMath.addDays(1, to: day)
            guardCount += 1
        }
        return out.sorted { $0.adhan < $1.adhan }
    }

    /// تذكيرات خفيفة اختيارية عند دخول وقت الصلاة المؤخرة في جمع التأخير
    static func deferredEntryReminders(from start: Date, to end: Date, settings: PrayerSettings, travel: TravelSettings) -> [(id: String, title: String, body: String, at: Date)] {
        guard settings.enabled, travel.isActive, travel.prayer.remindDeferredEntry, end > start else { return [] }
        var out: [(id: String, title: String, body: String, at: Date)] = []
        var day = DayMath.addDays(-1, to: DayMath.cal.startOfDay(for: start))
        let last = DayMath.cal.startOfDay(for: end)
        var guardCount = 0
        while day <= last && guardCount < 10 {
            let dayKey = DayMath.dayKey(day)
            let isFriday = DayMath.cal.component(.weekday, from: day) == 6
            let adhan = times(on: day, settings: settings)
            if !(isFriday && travel.prayer.jumuahInTravel),
               travel.prayer.dhuhrAsrMode(on: dayKey) == .takheer,
               let dhuhr = adhan[.dhuhr], let asr = adhan[.asr], dhuhr > start && dhuhr < end {
                out.append((
                    id: "defer-dhuhr-\(dayKey)",
                    title: "دخل وقت الظهر (جمع تأخير)",
                    body: "مؤخرة لتُجمع قصرًا مع العصر الساعة \(Fmt.time(asr))",
                    at: dhuhr
                ))
            }
            if travel.prayer.maghribIshaMode(on: dayKey) == .takheer,
               let maghrib = adhan[.maghrib], let isha = adhan[.isha], maghrib > start && maghrib < end {
                out.append((
                    id: "defer-maghrib-\(dayKey)",
                    title: "دخل وقت المغرب (جمع تأخير)",
                    body: "مؤخرة لتُجمع مع العشاء الساعة \(Fmt.time(isha))",
                    at: maghrib
                ))
            }
            day = DayMath.addDays(1, to: day)
            guardCount += 1
        }
        return out.sorted { $0.at < $1.at }
    }

    /// صلوات يوم كامل (للعرض في الإعدادات)
    static func today(settings: PrayerSettings, travel: TravelSettings? = nil) -> [PrayerSlot] {
        let start = DayMath.cal.startOfDay(for: Date())
        var s = settings
        s.enabled = true
        return slots(from: start, to: DayMath.addDays(1, to: start), settings: s, travel: travel)
    }

    /// Next calculated occurrence, independent of whether prayer blocks are shown.
    static func nextAlarmTime(for prayer: PrayerName, atIqama: Bool, after date: Date, settings: PrayerSettings) -> Date? {
        let today = DayMath.cal.startOfDay(for: date)
        for offset in -1...2 {
            let day = DayMath.addDays(offset, to: today)
            guard let adhan = times(on: day, settings: settings)[prayer] else { continue }
            let friday = DayMath.cal.component(.weekday, from: day) == 6
            let time = atIqama ? slot(prayer, adhan: adhan, isFriday: friday, settings: settings).iqama : adhan
            if time > date { return time }
        }
        return nil
    }

    /// وقت الفجر التالي (الإقامة في الإقامة، ودخول الوقت في السفر) لفحص النوم
    static func nextFajrIqama(after date: Date, settings: PrayerSettings, travel: TravelSettings? = nil) -> Date? {
        var s = settings
        s.enabled = true
        for offset in 0...1 {
            let day = DayMath.addDays(offset, to: DayMath.cal.startOfDay(for: date))
            if let adhan = times(on: day, settings: s)[.fajr] {
                if travel?.isActive == true {
                    if adhan > date { return adhan }
                } else {
                    let fs = slot(.fajr, adhan: adhan, isFriday: false, settings: s)
                    if fs.iqama > date { return fs.iqama }
                }
            }
        }
        return nil
    }
}

enum SaudiCities {
    struct City: Identifiable, Hashable {
        var name: String
        var lat: Double
        var lng: Double
        var id: String { name }
    }

    static let all: [City] = [
        City(name: "مكة المكرمة", lat: 21.4225, lng: 39.8262),
        City(name: "المدينة المنورة", lat: 24.4672, lng: 39.6112),
        City(name: "جدة", lat: 21.4858, lng: 39.1925),
        City(name: "الرياض", lat: 24.7136, lng: 46.6753),
        City(name: "الدمام", lat: 26.4207, lng: 50.0888),
        City(name: "الخبر", lat: 26.2172, lng: 50.1971),
        City(name: "الأحساء", lat: 25.3833, lng: 49.5833),
        City(name: "الطائف", lat: 21.2703, lng: 40.4158),
        City(name: "ينبع", lat: 24.0895, lng: 38.0618),
        City(name: "تبوك", lat: 28.3835, lng: 36.5662),
        City(name: "حائل", lat: 27.5114, lng: 41.7208),
        City(name: "بريدة", lat: 26.3592, lng: 43.9818),
        City(name: "أبها", lat: 18.2164, lng: 42.5053),
        City(name: "خميس مشيط", lat: 18.3000, lng: 42.7333),
        City(name: "جازان", lat: 16.8892, lng: 42.5511),
        City(name: "نجران", lat: 17.4924, lng: 44.1277),
        City(name: "الباحة", lat: 20.0129, lng: 41.4677),
        City(name: "عرعر", lat: 30.9753, lng: 41.0381),
        City(name: "سكاكا", lat: 29.9697, lng: 40.2064),
    ]
}
