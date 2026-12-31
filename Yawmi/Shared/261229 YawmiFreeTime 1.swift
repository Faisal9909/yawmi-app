import Foundation

// لمن الفراغ: كل فراغ لك، إلا ما وقع في وقت الأهل المضبوط في الإعدادات.
// ويمكن تغيير أي فراغ من التقويم لهذا اليوم وحده.

enum TimeOwner: String, Codable, Hashable, CaseIterable, Identifiable {
    case mine, family
    var id: Self { self }
    var title: String { self == .mine ? "وقتي" : "وقت أهلي" }
}

/// وقت الأهل المعتاد. قد يتجاوز منتصف الليل، ويُحسب على اليوم الذي بدأ فيه.
struct FamilyTime: Codable, Hashable {
    var startMinute: Int
    var endMinute: Int
    /// ترقيم Calendar، وفارغة = كل الأيام
    var weekdays: [Int] = []

    func intervals(in window: Interval) -> [Interval] {
        guard startMinute != endMinute, window.end > window.start else { return [] }
        var out: [Interval] = []
        var day = DayMath.addDays(-1, to: DayMath.cal.startOfDay(for: window.start))
        while day < window.end {
            if weekdays.isEmpty || weekdays.contains(DayMath.cal.component(.weekday, from: day)) {
                let start = DayMath.at(minute: startMinute, on: day)
                let end = DayMath.at(minute: endMinute, on: endMinute > startMinute ? day : DayMath.addDays(1, to: day))
                if start < window.end && end > window.start { out.append(Interval(start: start, end: end)) }
            }
            day = DayMath.addDays(1, to: day)
        }
        return out
    }
}

/// تغيير صاحب فراغ في خطة اليوم
struct OwnedTime: Codable, Hashable {
    var start: Date
    var end: Date
    var owner: TimeOwner
}

struct FreeSegment: Identifiable, Hashable {
    var span: Interval
    var owner: TimeOwner
    var id: Date { span.start }
}

enum FreeTime {
    /// يقسم الفراغات عند حدود وقت الأهل والتغييرات، ويجمع المتصل لصاحب واحد
    static func segments(_ gaps: [Interval], family: [Interval], changes: [OwnedTime]) -> [FreeSegment] {
        let cuts = family.flatMap { [$0.start, $0.end] } + changes.flatMap { [$0.start, $0.end] }
        var out: [FreeSegment] = []
        for gap in gaps where gap.end > gap.start {
            let points = Set(cuts.filter { $0 > gap.start && $0 < gap.end } + [gap.start, gap.end]).sorted()
            for (start, end) in zip(points, points.dropFirst()) {
                let owner = changes.last { $0.start <= start && $0.end >= end }?.owner
                    ?? (family.contains { $0.start <= start && $0.end >= end } ? .family : .mine)
                if let last = out.last, last.owner == owner, last.span.end == start {
                    out[out.count - 1].span.end = end
                } else {
                    out.append(FreeSegment(span: Interval(start: start, end: end), owner: owner))
                }
            }
        }
        return out
    }

    static func minutes(_ segments: [FreeSegment], _ owner: TimeOwner) -> Int {
        segments.filter { $0.owner == owner }.reduce(0) { $0 + $1.span.minutes }
    }
}

extension DayPlan {
    /// آخر تغيير يغلب ما قبله، وتُحذف التغييرات التي غطاها بالكامل
    mutating func setOwner(_ owner: TimeOwner, of span: Interval) {
        ownedTimes.removeAll { $0.start >= span.start && $0.end <= span.end }
        ownedTimes.append(OwnedTime(start: span.start, end: span.end, owner: owner))
    }
}
