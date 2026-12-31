import Foundation

struct DayTemplate: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var start: Int
    var end: Int
    var tasks: [UUID]
    var minutes: [UUID: Int]
}

struct PlanningSignal: Identifiable, Codable, Equatable {
    enum Kind: String, Codable { case plan, manual, completed, deferred }
    var id = UUID()
    var kind: Kind
    var task: UUID?
    var day: String
    var minute: Int?
    var minutes: Int?
    var withTravel = false
    var endMinute: Int? = nil
}

struct PersonalPlanning: Codable, Equatable {
    var learning = true
    var templates: [DayTemplate] = []
    var deferredUntil: [UUID: String] = [:]
    var signals: [PlanningSignal] = []

    func available(_ task: UUID, on day: String) -> Bool {
        deferredUntil[task].map { $0 <= day } ?? true
    }

    mutating func record(_ signal: PlanningSignal) {
        guard learning else { return }
        signals.removeAll { $0.kind == signal.kind && $0.task == signal.task && $0.day == signal.day }
        signals.append(signal)
        if signals.count > 800 { signals.removeFirst(signals.count - 800) }
    }

    func lastDuration(_ task: UUID) -> Int? {
        guard learning else { return nil }
        return signals.reversed().first { $0.task == task && $0.minutes != nil }?.minutes
    }

    func typicalTime(_ task: UUID) -> Int? {
        guard learning else { return nil }
        let observations = signals.filter { $0.task == task && ($0.kind == .manual || $0.kind == .completed) }
        var buckets: [Int: Set<String>] = [:]
        for event in observations {
            if let minute = event.minute { buckets[minute / 30 * 30, default: []].insert(event.day) }
        }
        return buckets.keys.sorted().max { (buckets[$0]?.count ?? 0) < (buckets[$1]?.count ?? 0) }
            .flatMap { (buckets[$0]?.count ?? 0) >= 2 ? $0 : nil }
    }

    func suggestedWindow(on date: Date) -> (start: Int, end: Int, count: Int)? {
        guard learning else { return nil }
        let weekday = DayMath.cal.component(.weekday, from: date)
        let sameWeekday = signals.filter { event in
            guard event.kind == .plan, event.task == nil, let day = DayMath.date(forKey: event.day) else { return false }
            return DayMath.cal.component(.weekday, from: day) == weekday
        }
        let recent = Array(sameWeekday.suffix(6))
        guard recent.count >= 2 else { return nil }
        let starts = recent.compactMap(\.minute).sorted()
        let ends = recent.compactMap(\.endMinute).sorted()
        guard starts.count == recent.count, ends.count == recent.count else { return nil }
        let index = (recent.count - 1) / 2
        return (starts[index], ends[index], recent.count)
    }
}

extension AppState {
    mutating func learnManualPlacement(taskID: UUID, blockID: UUID) {
        guard let plan, let block = plan.blocks.first(where: { $0.id == blockID }) else { return }
        let withTravel = plan.blocks.contains { other in
            other.taskID != taskID && (other.isTravel || task(other.taskID)?.hostsOthers == true)
                && other.start <= block.start && other.end >= block.end
        }
        let total = plan.blocks.filter { $0.taskID == taskID && !$0.isTravel }.reduce(0) { $0 + $1.minutes }
        personal.record(PlanningSignal(kind: .manual, task: taskID, day: plan.dayKey,
                                       minute: DayMath.minuteOfDay(block.start), minutes: total, withTravel: withTravel))
    }
}
