import Foundation

// حسابات الأيام والأسابيع والتنسيق بالعربي.

enum DayMath {
    static var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    private static let keyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func dayKey(_ date: Date) -> String { keyFormatter.string(from: date) }
    static func date(forKey key: String) -> Date? { keyFormatter.date(from: key) }

    static func weekStart(_ date: Date, firstWeekday: Int) -> Date {
        var c = cal
        c.firstWeekday = firstWeekday
        return c.dateInterval(of: .weekOfYear, for: date)?.start ?? c.startOfDay(for: date)
    }

    static func weekKey(_ date: Date, firstWeekday: Int) -> String {
        dayKey(weekStart(date, firstWeekday: firstWeekday))
    }

    static func minuteOfDay(_ date: Date) -> Int {
        let c = cal.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// تاريخ بدقيقة معينة من يوم معين
    static func at(minute: Int, on day: Date) -> Date {
        let start = cal.startOfDay(for: day)
        return cal.date(byAdding: .minute, value: minute, to: start) ?? start.addingTimeInterval(Double(minute) * 60)
    }

    static func addDays(_ n: Int, to date: Date) -> Date {
        cal.date(byAdding: .day, value: n, to: date) ?? date.addingTimeInterval(Double(n) * 86_400)
    }

    static func roundUp(_ date: Date, step: Int) -> Date {
        let s = Double(max(1, step) * 60)
        let q = date.timeIntervalSinceReferenceDate / s
        let r = q.rounded()
        if abs(q - r) < 0.000_01 { return Date(timeIntervalSinceReferenceDate: r * s) }
        return Date(timeIntervalSinceReferenceDate: q.rounded(.up) * s)
    }

    static func roundNearest(_ date: Date, step: Int) -> Date {
        let s = Double(max(1, step) * 60)
        return Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / s).rounded() * s)
    }

    static func calendarMoveStep(minutes: Int, isTravel: Bool = false) -> Int {
        isTravel || minutes == 5 ? 5 : 15
    }

    static func minutes(from a: Date, to b: Date) -> Int {
        Int((b.timeIntervalSince(a) / 60).rounded())
    }

    /// هل المهمة المتكررة مستحقة في هذا اليوم؟
    static func isDue(_ task: TaskItem, on day: Date) -> Bool {
        let r = task.recurrence
        switch r.kind {
        case .never, .daily:
            return true
        case .weekdays:
            return r.weekdays.contains(cal.component(.weekday, from: day))
        case .interval:
            let from = cal.startOfDay(for: task.createdAt)
            let to = cal.startOfDay(for: day)
            let days = cal.dateComponents([.day], from: from, to: to).day ?? 0
            return days >= 0 && days % max(1, r.interval) == 0
        case .monthly:
            let d = cal.component(.day, from: day)
            let last = cal.range(of: .day, in: .month, for: day)?.count ?? 31
            return d == min(max(1, r.dayOfMonth), last)
        }
    }
}

enum Fmt {
    static let locale = Locale(identifier: "ar")

    private static func formatter(_ template: String, calendar: Calendar.Identifier = .gregorian) -> DateFormatter {
        let f = DateFormatter()
        f.locale = locale
        var c = Calendar(identifier: calendar)
        c.locale = locale
        f.calendar = c
        f.timeZone = .current
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }

    private static let timeF = formatter("hmm")
    private static let hourF = formatter("h a")
    private static let dayF = formatter("EEEEdMMMM")
    private static let hijriF = formatter("dMMMM", calendar: .islamicUmmAlQura)

    private static let numF: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .none
        return f
    }()

    private static let num2F: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .none
        f.minimumIntegerDigits = 2
        return f
    }()

    static func time(_ d: Date) -> String { timeF.string(from: d) }
    static func hour(_ d: Date) -> String { hourF.string(from: d) }
    static func day(_ d: Date) -> String { dayF.string(from: d) }
    static func hijri(_ d: Date) -> String { hijriF.string(from: d) }
    static func num(_ n: Int) -> String { numF.string(from: NSNumber(value: n)) ?? "\(n)" }
    static func num2(_ n: Int) -> String { num2F.string(from: NSNumber(value: n)) ?? "\(n)" }

    /// ٤٥ د · ٢ س · ١:٢٠
    static func duration(_ minutes: Int) -> String {
        let m = abs(minutes)
        if m < 60 { return "\(num(m)) د" }
        let h = m / 60, r = m % 60
        return r == 0 ? "\(num(h)) س" : "\(num(h)):\(num2(r))"
    }

    static func range(_ a: Date, _ b: Date) -> String { "\(time(a)) – \(time(b))" }

    /// يحوّل الأرقام العربية إلى لاتينية ويقرأ رقم صحيح
    static func parseInt(_ text: String) -> Int? {
        let map: [Character: Character] = [
            "٠": "0", "١": "1", "٢": "2", "٣": "3", "٤": "4",
            "٥": "5", "٦": "6", "٧": "7", "٨": "8", "٩": "9",
        ]
        let latin = String(text.map { map[$0] ?? $0 }).trimmingCharacters(in: .whitespaces)
        return Int(latin)
    }
}
