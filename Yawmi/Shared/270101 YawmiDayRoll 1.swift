import Foundation

// اليوم الجديد يبدأ وحده بعد نهاية اليوم (الرابعة فجرًا، أو نهاية نافذتك إن تجاوزتها)، ولو بلا خطة.

extension AppState {
    /// نافذة اليوم من إعداداتك. بلا وقت بداية محدد يبدأ من الآن
    func defaultWindow(on day: Date, now: Date) -> Interval {
        let startMinute = settings.travel.isActive ? settings.travel.travelStartMinute : settings.defaultStartMinute
        let endMinute = settings.travel.isActive ? settings.travel.travelEndMinute : settings.defaultEndMinute
        let start = startMinute.map { DayMath.at(minute: $0, on: day) } ?? DayMath.roundNearest(now, step: 15)
        var end = DayMath.at(minute: endMinute, on: start)
        if end <= start { end = DayMath.addDays(1, to: end) }
        return Interval(start: start, end: end)
    }

    /// الخطة التي تستحق الاستعادة: اليوم الفارغ لا يحل محل ما قبله
    var planWorthKeeping: DayPlan? {
        guard let plan else { return previousPlan }
        let empty = plan.blocks.isEmpty && plan.done.isEmpty && plan.completedRoutines.isEmpty && plan.deferred.isEmpty
        return empty ? previousPlan : plan
    }

    /// يفتح جدول اليوم الجديد فارغًا إذا انتهى السابق.
    /// مهام المرة الواحدة غير المنجزة وما أجّلته إلى اليوم تنتظر في «غير مجدولة»، والمتكررة تبدأ من جديد.
    @discardableResult
    mutating func rollDay(now: Date = Date()) -> Bool {
        guard let old = plan, now >= old.dayEnd else { return false }
        let window = defaultWindow(on: Accountability.day(of: now), now: now)
        var next = DayPlan(dayKey: DayMath.dayKey(window.start), start: window.start, end: window.end)
        guard next.dayKey > old.dayKey, next.dayEnd > now else { return false }
        let left = old.blocks.filter { !$0.isTravel }.sorted { $0.start < $1.start }.map(\.taskID) + old.tray
        let due = tasks.map(\.id).filter { personal.deferredUntil[$0] == next.dayKey }
        var seen = Set<UUID>()
        for id in left + due where seen.insert(id).inserted {
            guard let task = task(id), !task.isDone else { continue }
            if task.isRecurring ? !due.contains(id) : !personal.available(id, on: next.dayKey) { continue }
            next.tray.append(id)
            let planned = old.blocks.filter { $0.taskID == id && !$0.isTravel }.reduce(0) { $0 + $1.minutes }
            if let minutes = planned > 0 ? planned : old.trayMinutes[id.uuidString] ?? duration(of: task) {
                next.trayMinutes[id.uuidString] = minutes
            }
        }
        previousPlan = planWorthKeeping
        plan = next
        return true
    }
}
