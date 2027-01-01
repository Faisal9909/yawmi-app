import Foundation

// التوزيع: يحسب الفراغات ويضع المهام فيها.

struct Interval: Hashable {
    var start: Date
    var end: Date
    var minutes: Int { max(0, DayMath.minutes(from: start, to: end)) }
    func overlaps(_ o: Interval) -> Bool { start < o.end && o.start < end }
}

struct Candidate {
    var taskID: UUID
    var title: String
    var minutes: Int
    var preferredMinute: Int?
    var isFixed: Bool
    var travelBefore: Int
    var travelAfter: Int
    var duringTravel: Bool
    var hostsOthers: Bool
    var atDayEnd: Bool
    var priority: Priority
    var colorIndex: Int
    var order: Int
    var isMinimum: Bool = false
}

struct ScheduleResult {
    var placed: [PlannedBlock] = []
    var unplaced: [Candidate] = []
    var reasons: [UUID: String] = [:]
}

enum Scheduler {
    /// التوزيع التلقائي يبدأ المهام على ربع ساعة أو مضاعفاته: 8:00 أو 8:15 أو 8:30 أو 8:45
    static let startStep = 15

    static func merge(_ items: [Interval]) -> [Interval] {
        let sorted = items.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        var out: [Interval] = []
        for i in sorted {
            if var last = out.last, i.start <= last.end {
                last.end = max(last.end, i.end)
                out[out.count - 1] = last
            } else {
                out.append(i)
            }
        }
        return out
    }

    /// الفراغات داخل النافذة بعد طرح المشغول
    static func free(in window: Interval, busy: [Interval]) -> [Interval] {
        guard window.end > window.start else { return [] }
        var out: [Interval] = []
        var cursor = window.start
        for b in merge(busy) {
            if b.end <= window.start { continue }
            if b.start >= window.end { break }
            if b.start > cursor { out.append(Interval(start: cursor, end: min(b.start, window.end))) }
            cursor = max(cursor, b.end)
            if cursor >= window.end { break }
        }
        if cursor < window.end { out.append(Interval(start: cursor, end: window.end)) }
        return out
    }

    static func freeMinutes(in window: Interval, busy: [Interval]) -> Int {
        free(in: window, busy: busy).reduce(0) { $0 + $1.minutes }
    }

    /// الوقت الذي يستطيع التوزيع التلقائي استعماله: كل فراغ يُحسب من أول ربع ساعة فيه
    static func usableMinutes(in window: Interval, busy: [Interval]) -> Int {
        free(in: window, busy: busy).reduce(0) { total, slot in
            let start = DayMath.roundUp(slot.start, step: startStep)
            return total + (start < slot.end ? DayMath.minutes(from: start, to: slot.end) : 0)
        }
    }

    /// أول تاريخ داخل النافذة يطابق الوقت المفضّل (النافذة قد تتجاوز منتصف الليل)
    static func preferredDate(minute: Int, window: Interval) -> Date? {
        let base = DayMath.cal.startOfDay(for: window.start)
        for offset in 0...2 {
            let d = DayMath.at(minute: minute, on: DayMath.addDays(offset, to: base))
            if d >= window.start && d < window.end { return d }
        }
        return nil
    }

    /// أول مكان يتسع للمهمة بعد وقت معين
    static func findSlot(after t: Date, minutes: Int, window: Interval, occupied: [Interval], snap: Int) -> Date? {
        for slot in free(in: window, busy: occupied) where slot.end > t {
            let s = DayMath.roundUp(max(slot.start, t), step: snap)
            if s.addingTimeInterval(Double(minutes) * 60) <= slot.end { return s }
        }
        return nil
    }

    /// آخر مكان يتسع للمهمة قبل نهاية اليوم
    static func findSlotFromEnd(minutes: Int, window: Interval, occupied: [Interval], snap: Int) -> Date? {
        for slot in free(in: window, busy: occupied).reversed() {
            let latest = slot.end.addingTimeInterval(-Double(minutes) * 60)
            let s = Date(timeIntervalSinceReferenceDate: floor(latest.timeIntervalSinceReferenceDate / Double(snap * 60)) * Double(snap * 60))
            if s >= slot.start { return s }
        }
        return nil
    }

    static func travelBlocks(for c: Candidate, start: Date, parentID: UUID) -> [PlannedBlock] {
        var out: [PlannedBlock] = []
        if c.travelBefore > 0 {
            out.append(PlannedBlock(
                taskID: c.taskID, title: "تنقل إلى \(c.title)",
                start: start.addingTimeInterval(-Double(c.travelBefore) * 60), minutes: c.travelBefore,
                colorIndex: Palette.travel, kind: .travel, linkedTo: parentID, isBefore: true
            ))
        }
        if c.travelAfter > 0 {
            out.append(PlannedBlock(
                taskID: c.taskID, title: "تنقل بعد \(c.title)",
                start: start.addingTimeInterval(Double(c.minutes) * 60), minutes: c.travelAfter,
                colorIndex: Palette.travel, kind: .travel, linkedTo: parentID, isBefore: false
            ))
        }
        return out
    }

    /// الترتيب:
    /// ١ المواعيد الثابتة في وقتها تمامًا ومعها التنقل.
    /// ٢ آخر شيء قبل النوم (أذكار النوم) في آخر اليوم.
    /// ٣ المهام ذات الوقت المفضّل في وقتها، وإذا وقع على صلاة تتأخر حتى تنتهي.
    /// ٤ الباقي على الفراغات حسب الأولوية ثم ترتيبك.
    /// ٥ ما يُؤدّى أثناء التنقل أو المشي يوضع بجانبهما إن وُجدا، وإلا في فراغ.
    static func distribute(
        _ candidates: [Candidate],
        window: Interval,
        busy: [Interval],
        existingTravel: [Interval] = [],
        gap: Int,
        snap: Int = startStep,
        notBefore: Date? = nil
    ) -> ScheduleResult {
        var occupied = busy
        var placed: [PlannedBlock] = []
        /// أوقات يمكن أداء غيرها معها: التنقل، والمهام مثل المشي
        var hostFree: [Interval] = existingTravel
        var rest: [Candidate] = []
        let earliest = max(window.start, notBefore ?? window.start)
        var handled = Set<UUID>()
        var rejected: [Candidate] = []
        var reasons: [UUID: String] = [:]

        func reject(_ c: Candidate, _ reason: String) {
            rejected.append(c)
            reasons[c.taskID] = reason
            handled.insert(c.taskID)
        }

        func place(_ c: Candidate, at s: Date) {
            let block = PlannedBlock(taskID: c.taskID, title: c.title, start: s, minutes: c.minutes, colorIndex: c.colorIndex, isMinimum: c.isMinimum)
            placed.append(block)
            occupied.append(Interval(start: s, end: s.addingTimeInterval(Double(c.minutes + gap) * 60)))
            if c.hostsOthers {
                hostFree.append(Interval(start: s, end: s.addingTimeInterval(Double(c.minutes) * 60)))
            }
            for t in travelBlocks(for: c, start: s, parentID: block.id) {
                placed.append(t)
                occupied.append(Interval(start: t.start, end: t.end))
                hostFree.append(Interval(start: t.start, end: t.end))
            }
            handled.insert(c.taskID)
        }

        // ١ المواعيد الثابتة
        for c in candidates where c.isFixed {
            guard let m = c.preferredMinute, let d = preferredDate(minute: m, window: window) else {
                reject(c, "وقت الموعد خارج نافذة اليوم. عدّل الموعد أو نافذة اليوم.")
                continue
            }
            let span = Interval(start: d.addingTimeInterval(-Double(c.travelBefore) * 60),
                                end: d.addingTimeInterval(Double(c.minutes + c.travelAfter) * 60))
            if span.start < earliest {
                reject(c, "بداية الموعد أو التنقل تسبق الوقت المتاح. عدّل الموعد أو بداية اليوم.")
            } else if span.end > window.end {
                reject(c, "الموعد أو التنقل ينتهي بعد وقت النوم. عدّل المدة أو نهاية اليوم.")
            } else if occupied.contains(where: { $0.overlaps(span) }) {
                reject(c, "الموعد أو التنقل يتعارض مع صلاة أو مهمة أخرى. عدّل وقته.")
            } else {
                place(c, at: d)
            }
        }

        // ٢ آخر اليوم
        for c in candidates where c.atDayEnd && !handled.contains(c.taskID) {
            if let s = findSlotFromEnd(minutes: c.minutes, window: Interval(start: earliest, end: window.end), occupied: occupied, snap: snap) {
                place(c, at: s)
            } else {
                reject(c, "لا يوجد فراغ متصل قبل النوم. قلّل المدة أو مدّد اليوم.")
            }
        }

        // ٣ الوقت المفضّل
        let timed = candidates
            .filter { !handled.contains($0.taskID) && !$0.isFixed && !$0.duringTravel }
            .compactMap { c -> (Candidate, Date)? in
                guard let m = c.preferredMinute, let d = preferredDate(minute: m, window: window) else { return nil }
                return (c, d)
            }
            .sorted { $0.1 < $1.1 }
        for (c, pref) in timed {
            if let s = findSlot(after: max(pref, earliest), minutes: c.minutes, window: window, occupied: occupied, snap: snap) {
                place(c, at: s)
            } else {
                rest.append(c)
            }
        }

        rest += candidates.filter { c in
            !handled.contains(c.taskID) && !rest.contains(where: { $0.taskID == c.taskID })
        }
        rest.sort { a, b in
            if a.priority != b.priority { return a.priority.rawValue > b.priority.rawValue }
            return a.order < b.order
        }

        // ٤ الباقي (غير ما يُؤدّى مع غيره)
        var unplaced: [Candidate] = rejected
        let guests = rest.filter { $0.duringTravel && !$0.hostsOthers }
        for c in rest where !(c.duringTravel && !c.hostsOthers) {
            if let s = findSlot(after: earliest, minutes: c.minutes, window: window, occupied: occupied, snap: snap) {
                place(c, at: s)
            } else {
                unplaced.append(c)
                reasons[c.taskID] = "لا يوجد فراغ متصل يتسع للمهمة. قلّل المدة أو مدّد اليوم أو أجّلها."
            }
        }

        // ٥ أثناء التنقل أو المشي
        let hostStarts = Set(hostFree.map(\.start))
        for c in guests {
            hostFree = hostFree.map { Interval(start: max($0.start, earliest), end: $0.end) }
                .filter { $0.end > $0.start }
            let length = Double(c.minutes) * 60
            // يبدأ على ربع ساعة إن اتسع له المضيف، وإلا مع بداية التنقل أو المشي نفسه
            var start = hostFree.map { DayMath.roundUp($0.start, step: snap) }
            var index = hostFree.indices.first { start[$0].addingTimeInterval(length) <= hostFree[$0].end }
            if index == nil {
                start = hostFree.map(\.start)
                index = hostFree.indices.first { hostFree[$0].minutes >= c.minutes && hostStarts.contains(start[$0]) }
            }
            if let i = index {
                let begins = start[i]
                let h = hostFree.remove(at: i)
                placed.append(PlannedBlock(taskID: c.taskID, title: c.title, start: begins, minutes: c.minutes, colorIndex: c.colorIndex, isMinimum: c.isMinimum))
                handled.insert(c.taskID)
                let leftover = Interval(start: begins.addingTimeInterval(length), end: h.end)
                if leftover.minutes >= 5 { hostFree.append(leftover) }
            } else if let s = findSlot(after: earliest, minutes: c.minutes, window: window, occupied: occupied, snap: snap) {
                place(c, at: s)
            } else {
                unplaced.append(c)
                reasons[c.taskID] = "لا يتسع وقت المشي أو التنقل ولا يوجد فراغ مناسب. قلّل المدة أو أجّلها."
            }
        }
        return ScheduleResult(placed: placed.sorted { $0.start < $1.start }, unplaced: unplaced, reasons: reasons)
    }

    /// اقتراح ما يمكن حذفه حتى يكفي الوقت: الأقل أولوية ثم الأخير في الترتيب، ولا يقترح المواعيد الثابتة
    static func suggestRemovals(_ candidates: [Candidate], shortage: Int, gap: Int) -> [UUID] {
        guard shortage > 0 else { return [] }
        let ordered = candidates.filter { !$0.isFixed && !$0.atDayEnd }.sorted { a, b in
            if a.priority != b.priority { return a.priority.rawValue < b.priority.rawValue }
            return a.order > b.order
        }
        var left = shortage
        var out: [UUID] = []
        for c in ordered where left > 0 {
            out.append(c.taskID)
            left -= c.minutes + gap
        }
        return out
    }

    /// الوقت الذي تحتاجه المهمة من اليوم (مع التنقل)، والمهام التي تؤدى أثناء التنقل لا تُحسب
    static func neededMinutes(_ c: Candidate, gap: Int) -> Int {
        c.minutes + c.travelBefore + c.travelAfter + gap
    }
}
