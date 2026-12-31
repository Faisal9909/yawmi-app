import Foundation

// الأهداف: مستهدف، وما تحقق منه، وأين يُفترض أن تكون اليوم.

struct GoalEntry: Identifiable, Codable, Hashable {
    var id = UUID()
    var day: String
    var amount: Double
}

struct Goal: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var unit = "مرة"
    /// إجمالي ما تريد بلوغه، أو مقدار اليوم الواحد إذا كان الهدف يوميًا
    var target: Double = 1
    /// موعد الإنجاز (yyyy-MM-dd)، وفارغ يعني هدفًا يوميًا مستمرًا
    var dueDay: String? = nil
    var startDay: String = DayMath.dayKey(Date())
    /// ما كان متحققًا قبل يوم البداية
    var baseline: Double = 0
    /// مهمة متكررة يُحتسب إنجازها تلقائيًا
    var taskID: UUID? = nil
    var perCompletion: Double = 1
    var entries: [GoalEntry] = []

    var isDaily: Bool { dueDay == nil }
}

extension Goal {
    enum CodingKeys: String, CodingKey { case id, title, unit, target, dueDay, startDay, baseline, taskID, perCompletion, entries }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: c.value(.id, UUID()),
            title: c.value(.title, ""),
            unit: c.value(.unit, "مرة"),
            target: c.value(.target, 1),
            dueDay: c.value(.dueDay, String?.none),
            startDay: c.value(.startDay, DayMath.dayKey(Date())),
            baseline: c.value(.baseline, 0),
            taskID: c.value(.taskID, UUID?.none),
            perCompletion: c.value(.perCompletion, 1),
            entries: c.value(.entries, [])
        )
    }
}

enum GoalStatus: Equatable { case completed, ahead, onTrack, behind, farBehind, expired }

/// مقارنة المتحقق بالمفترض. يوم اليوم لا يُحسب تأخرًا قبل أن ينتهي.
struct GoalPace: Equatable {
    var done: Double
    var total: Double
    var expected: Double
    /// المعدل اليومي في الخطة، ثم المعدل الفعلي، ثم المطلوب من اليوم
    var planned: Double
    var actual: Double
    var needed: Double
    var remainingDays: Int
    /// موجب = أيام تأخر، سالب = أيام تقدم
    var lagDays: Double
    var status: GoalStatus

    var fraction: Double { total > 0 ? min(1, max(0, done / total)) : 0 }
    var expectedFraction: Double { total > 0 ? min(1, max(0, expected / total)) : 0 }

    var statusText: String {
        switch status {
        case .completed: return "اكتمل"
        case .ahead: return "متقدم \(Fmt.days(Int((-lagDays).rounded(.down))))"
        case .onTrack: return "على الخطة"
        case .behind: return "متأخر \(Fmt.days(Int((lagDays - 0.001).rounded(.up))))"
        case .farBehind: return "متأخر كثيرًا، \(Fmt.days(Int((lagDays - 0.001).rounded(.up))))"
        case .expired: return "انتهى الموعد"
        }
    }
}

extension AppState {
    static let dailyGoalWindow = 30

    func goal(_ id: UUID) -> Goal? { goals.first { $0.id == id } }

    /// المتحقق في يوم واحد: ما سجّلته بنفسك مع إنجاز المهمة المرتبطة كاملة
    func amount(of goal: Goal, on day: String) -> Double {
        var sum = goal.entries.filter { $0.day == day }.reduce(0) { $0 + $1.amount }
        if let id = goal.taskID {
            let status = wasCompleted(id, on: day)
            if status.completed && !status.usedMinimum { sum += goal.perCompletion }
        }
        return sum
    }

    func pace(of goal: Goal, today: Date = Date()) -> GoalPace {
        let now = DayMath.cal.startOfDay(for: today)
        var start = DayMath.date(forKey: goal.startDay).map { DayMath.cal.startOfDay(for: $0) } ?? now
        func days(_ a: Date, _ b: Date) -> Int { DayMath.cal.dateComponents([.day], from: a, to: b).day ?? 0 }
        if goal.isDaily { start = max(start, DayMath.addDays(1 - Self.dailyGoalWindow, to: now)) }

        let elapsed = max(0, days(start, now))
        var done = goal.isDaily ? 0 : goal.baseline
        for offset in 0...max(0, min(elapsed, 1500)) {
            done += amount(of: goal, on: DayMath.dayKey(DayMath.addDays(offset, to: start)))
        }
        let baseline = goal.isDaily ? 0 : goal.baseline
        let due = goal.dueDay.flatMap(DayMath.date(forKey:))
        let totalDays = due.map { max(1, days(start, $0) + 1) } ?? (elapsed + 1)
        let total = goal.isDaily ? goal.target * Double(totalDays) : goal.target
        let planned = max(0.0001, (total - baseline) / Double(totalDays))
        let expected = baseline + planned * Double(min(elapsed, totalDays))
        let countsToday = amount(of: goal, on: DayMath.dayKey(now)) > 0
        let actual = max(0, done - baseline) / Double(max(1, elapsed + (countsToday ? 1 : 0)))
        let remainingDays = goal.isDaily ? 1 : max(0, totalDays - elapsed)
        let needed = max(0, total - done) / Double(max(1, remainingDays))
        let lag = (expected - done) / planned

        let status: GoalStatus
        if !goal.isDaily && done >= total { status = .completed }
        else if remainingDays == 0 { status = .expired }
        else if lag > max(2, Double(elapsed) * 0.2) { status = .farBehind }
        else if lag > 0.01 { status = .behind }
        else if lag <= -2 { status = .ahead }
        else { status = .onTrack }

        return GoalPace(done: done, total: total, expected: expected, planned: planned, actual: actual,
                        needed: needed, remainingDays: remainingDays, lagDays: lag, status: status)
    }

    /// الموعد المتوقع بمعدلك الفعلي، أو بمعدل الخطة إن لم تبدأ بعد
    func projectedDue(_ goal: Goal, today: Date = Date()) -> String? {
        let p = pace(of: goal, today: today)
        guard !goal.isDaily, p.done < p.total else { return nil }
        let rate = p.actual > 0 ? p.actual : p.planned
        let countsToday = amount(of: goal, on: DayMath.dayKey(today)) > 0
        let needed = Int(min(3650, ((p.total - p.done) / rate).rounded(.up)))
        return DayMath.dayKey(DayMath.addDays(countsToday ? needed : needed - 1, to: DayMath.cal.startOfDay(for: today)))
    }

    /// المستهدف الواقعي بمعدلك الفعلي
    func realisticTarget(_ goal: Goal, today: Date = Date()) -> Double? {
        let p = pace(of: goal, today: today)
        guard p.actual > 0 else { return nil }
        if goal.isDaily {
            let value = max(0.5, (p.actual * 2).rounded(.down) / 2)
            return value < goal.target ? value : nil
        }
        let countsToday = amount(of: goal, on: DayMath.dayKey(today)) > 0
        let value = (p.done + p.actual * Double(max(0, p.remainingDays - (countsToday ? 1 : 0)))).rounded(.down)
        return value > p.done && value < p.total ? value : nil
    }

    // MARK: كتابة

    mutating func addProgress(_ goalID: UUID, amount: Double, day: String = DayMath.dayKey(Date())) {
        guard amount != 0, let i = goals.firstIndex(where: { $0.id == goalID }) else { return }
        goals[i].entries.append(GoalEntry(day: day, amount: amount))
    }

    /// «وصلت إلى ١٤»: نسجّل الفرق عن المحسوب الآن فلا يتكرر شيء
    mutating func setProgress(_ goalID: UUID, total: Double, today: Date = Date()) {
        guard let g = goal(goalID) else { return }
        addProgress(goalID, amount: total - pace(of: g, today: today).done, day: DayMath.dayKey(today))
    }

    /// يبدأ خطة جديدة من اليوم مع حفظ ما تحقق
    mutating func replan(_ goalID: UUID, target: Double? = nil, dueDay: String? = nil, today: Date = Date()) {
        guard let i = goals.firstIndex(where: { $0.id == goalID }) else { return }
        let key = DayMath.dayKey(today)
        if !goals[i].isDaily {
            goals[i].baseline = pace(of: goals[i], today: today).done - amount(of: goals[i], on: key)
        }
        goals[i].startDay = key
        if let target { goals[i].target = target }
        if let dueDay { goals[i].dueDay = dueDay }
    }

    /// هدف يومي من مهمة متكررة، ويبدأ من أول إنجاز مسجّل في آخر ٣٠ يومًا
    mutating func trackDaily(_ task: TaskItem, today: Date = Date()) {
        let keys = (0..<Self.dailyGoalWindow).map { DayMath.dayKey(DayMath.addDays(-$0, to: today)) }
        let first = keys.last { wasCompleted(task.id, on: $0).completed } ?? DayMath.dayKey(today)
        goals.append(Goal(title: task.title, unit: task.title.contains("جزء") ? "جزء" : "مرة", startDay: first, taskID: task.id))
    }
}

// MARK: - التحديث بالنص

/// أسطر يكتبها المستخدم أو يلصقها من محادثة:
///   القرآن +2
///   القرآن = 14
///   هدف: ختم القرآن | 30 جزء | 2027-01-25 | 5      (الأخير ما أُنجز، اختياري)
///   هدف: قراءة القرآن | 1 جزء يوميًا
enum GoalText {
    static func apply(_ text: String, to state: inout AppState, today: Date = Date()) -> (applied: Int, failed: [String]) {
        var applied = 0
        var failed: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if applyLine(line, to: &state, today: today) { applied += 1 } else { failed.append(line) }
        }
        return (applied, failed)
    }

    private static func applyLine(_ line: String, to state: inout AppState, today: Date) -> Bool {
        if line.hasPrefix("هدف:") {
            guard let goal = newGoal(String(line.dropFirst(4)), today: today),
                  !state.goals.contains(where: { key($0.title) == key(goal.title) }) else { return false }
            state.goals.append(goal)
            return true
        }
        guard let mark = line.lastIndex(where: { "+=-".contains($0) }),
              let value = Fmt.parseDouble(String(line[line.index(after: mark)...])), value >= 0,
              let id = match(String(line[..<mark]), in: state.goals) else { return false }
        switch line[mark] {
        case "=": state.setProgress(id, total: value, today: today)
        case "-": state.addProgress(id, amount: -value, day: DayMath.dayKey(today))
        default: state.addProgress(id, amount: value, day: DayMath.dayKey(today))
        }
        return true
    }

    private static func newGoal(_ text: String, today: Date) -> Goal? {
        let parts = text.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2, !parts[0].isEmpty else { return nil }
        var words = parts[1].split(separator: " ").map(String.init)
        guard let first = words.first, let amount = Fmt.parseDouble(first), amount > 0 else { return nil }
        words.removeFirst()
        let daily = words.last.map { key($0).hasPrefix("يومي") } ?? false
        if daily { words.removeLast() }
        var goal = Goal(title: parts[0], target: amount, startDay: DayMath.dayKey(today))
        if !words.isEmpty { goal.unit = words.joined(separator: " ") }
        if daily { return parts.count == 2 ? goal : nil }
        guard parts.count >= 3 else { return nil }
        let day = Fmt.latinDigits(parts[2])
        guard DayMath.date(forKey: day) != nil, day >= goal.startDay else { return nil }
        goal.dueDay = day
        if parts.count > 3 {
            guard let done = Fmt.parseDouble(parts[3]), done >= 0, done < amount else { return nil }
            goal.baseline = done
        }
        return goal
    }

    /// الاسم كاملًا، أو جزء منه إذا دلّ على هدف واحد فقط
    private static func match(_ name: String, in goals: [Goal]) -> UUID? {
        let wanted = key(name)
        guard !wanted.isEmpty else { return nil }
        if let exact = goals.first(where: { key($0.title) == wanted }) { return exact.id }
        let partial = goals.filter { key($0.title).contains(wanted) }
        return partial.count == 1 ? partial[0].id : nil
    }

    private static func key(_ text: String) -> String { Fmt.searchKey(text) }
}

extension Fmt {
    /// صيغة موحّدة للمقارنة: بلا تشكيل، وبهمزات وتاء مربوطة موحّدة
    static func searchKey(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().precomposedStringWithCanonicalMapping
        var out = String(String.UnicodeScalarView(trimmed.unicodeScalars.filter { $0.properties.generalCategory != .nonspacingMark }))
        for (from, to) in [("أ", "ا"), ("إ", "ا"), ("آ", "ا"), ("ى", "ي"), ("ة", "ه")] {
            out = out.replacingOccurrences(of: from, with: to)
        }
        return out
    }

    static func latinDigits(_ text: String) -> String {
        String(text.map { c -> Character in
            guard let n = c.wholeNumberValue, (0...9).contains(n) else { return c == "٫" ? "." : c }
            return Character(String(n))
        })
    }

    static func parseDouble(_ text: String) -> Double? {
        let value = Double(latinDigits(text).trimmingCharacters(in: .whitespaces))
        return value.flatMap { $0.isFinite ? $0 : nil }
    }

    /// رقم بخانة عشرية واحدة عند الحاجة
    static func amount(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(locale))
    }

    static func days(_ n: Int) -> String {
        switch n {
        case 1: return "يومًا"
        case 2: return "يومين"
        case 3...10: return "\(num(n)) أيام"
        default: return "\(num(n)) يومًا"
        }
    }
}
