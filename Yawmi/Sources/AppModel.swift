import SwiftUI
import WidgetKit

struct UndoInfo: Identifiable {
    let id = UUID()
    let message: String
    let previous: AppState
    let taskID: UUID
}

struct UserNotice: Identifiable {
    let id = UUID()
    let message: String
}

struct SleepCheck {
    var bedtime: Date
    var fajrIqama: Date
    var minutes: Int
    var isShort: Bool
    var isTravel: Bool = false
}

/// يمسك حالة التطبيق ويحسب اليوم وينظّم التنبيهات.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var state: AppState
    @Published var showQuickAdd = false
    /// وجهة الإضافة السريعة: today = توضع في اليوم مباشرة، week = قائمة «هذا الأسبوع»
    @Published var quickAddTarget = "normal"
    @Published var showNewDay = false
    @Published var showReview = false
    @Published var undo: UndoInfo?
    @Published var tab = 0
    @Published var notice: UserNotice?
    @Published var manualFeedback: String?
    @Published var goalUpdateText: GoalUpdateText?
    /// يزيد كلما فُتح التطبيق من تنبيه «محاسبة اليوم»
    @Published var accountFocus = 0
    /// الصلاة المفتوح اختيار أدعيتها
    @Published var focusTarget: FocusTarget?
    @Published var showReviewPaste = false
    @Published var showSettings = false
    let assistant = AssistantChat()
    let sync = DataSync()
    @Published var openProposal: SyncProposal?
    @Published var confirmReviewUndo = false
    /// الحالة قبل آخر لصق للتعديلات، وتبقى محفوظة بعد إغلاق التطبيق
    @Published private(set) var reviewBackup: AppState?
    private var reviewBackupURL: URL { Store.folder.appendingPathComponent("yawmi-before-review.json") }
    private let persists: Bool

    let location = LocationService()
    private var undoTask: Task<Void, Never>?
    private var alertTask: Task<Void, Never>?
    /// إعادة جدولة التنبيهات واحدة تلو الأخرى، حتى لا تحذف جدولةٌ ما أضافته جدولةٌ أخرى
    private var alertChain: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    init(initialState: AppState? = nil, persists: Bool = true) {
        self.persists = persists
        state = initialState ?? Store.load()
        guard persists else { return }
        sync.state = { [weak self] in self?.state }
        sync.applyWork = { [weak self] text in
            guard let self, let next = WorkList.apply(text, to: self.state) else { return }
            self.update { $0 = next }
        }
        if let data = try? Data(contentsOf: reviewBackupURL) {
            reviewBackup = try? JSONDecoder().decode(AppState.self, from: data)
        }
        observer = NotificationCenter.default.addObserver(forName: YawmiShared.stateChangedNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reloadFromDisk() }
        }
    }

    // MARK: - الحفظ

    func update(_ body: (inout AppState) -> Void) {
        var s = state
        body(&s)
        state = s
        guard persists else { return }
        Store.save(s)
        sync.changed()
        scheduleAlerts()
    }

    // MARK: - لصق التعديلات

    func applyReview(_ text: String) {
        let previous = state
        let result = ReviewText.apply(text, to: previous)
        guard !result.changes.isEmpty else { return }
        if persists, let data = try? JSONEncoder().encode(previous) {
            try? data.write(to: reviewBackupURL, options: .atomic)
        }
        reviewBackup = previous
        undo = nil
        update { $0 = result.state }
    }

    func undoReview() {
        guard var previous = reviewBackup else { return }
        _ = previous.migrate()
        reviewBackup = nil
        if persists { try? FileManager.default.removeItem(at: reviewBackupURL) }
        undo = nil
        update { $0 = previous }
    }

    private func saveQuietly(_ s: AppState) {
        state = s
        if persists { Store.save(s); sync.changed() }
    }

    /// يفتح جدول اليوم الجديد بعد نهاية السابق
    func rollDayIfNeeded(now: Date = Date()) {
        var next = state
        if next.rollDay(now: now) { update { $0 = next } }
    }

    func reloadFromDisk() {
        state = Store.load()
        rollDayIfNeeded()
        sync.changed()
        if UserDefaults.standard.bool(forKey: "openReview") {
            UserDefaults.standard.set(false, forKey: "openReview")
            showReview = true
        }
        if UserDefaults.standard.bool(forKey: YawmiAccountReminder.openKey) {
            UserDefaults.standard.set(false, forKey: YawmiAccountReminder.openKey)
            openAccount()
        }
        if let key = UserDefaults.standard.string(forKey: PrayerFocusLink.openKey) {
            UserDefaults.standard.removeObject(forKey: PrayerFocusLink.openKey)
            openFocus(key)
        }
        scheduleAlerts()
    }

    /// يفتح محاسبة اليوم من التنبيه أو الودجت أو شاشة «اليوم»
    func openAccount() {
        showReview = false
        showQuickAdd = false
        showReviewPaste = false
        openProposal = nil
        goalUpdateText = nil
        tab = 3
        accountFocus += 1
    }

    /// يفتح اختيار الدعاء من المنبه أو الإشعار. النافذة المفتوحة تُغلق أولًا
    func openFocus(_ key: String) {
        let busy = showReview || showQuickAdd || showReviewPaste || openProposal != nil || goalUpdateText != nil
        showReview = false
        showQuickAdd = false
        showReviewPaste = false
        openProposal = nil
        goalUpdateText = nil
        tab = 0
        Task {
            if busy { try? await Task.sleep(nanoseconds: 600_000_000) }
            focusTarget = FocusTarget(id: key)
        }
    }

    func becameActive() {
        reloadFromDisk()
        refreshBaynana()
        if let target = Store.consumeQuickAddRequest() {
            quickAddTarget = target
            showQuickAdd = true
        }
        Task { await sync.now() }
        Task {
            _ = await Notifier.requestAuthorization()
            if !self.state.focus.prayers.isEmpty { await YawmiAccountReminder.requestIfNeeded() }
            self.rescheduleNow()
        }
    }

    func handle(url: URL) {
        guard url.scheme == "yawmi" else { return }
        switch url.host {
        case "add":
            let to = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "to" })?.value
            quickAddTarget = to ?? "normal"
            showQuickAdd = true
        case "newday": showNewDay = true
        case "review": showReview = true
        case "today":
            tab = 0
            showSettings = false
        case "account": openAccount()
        case "goals":
            // yawmi://goals?text=... يفتح التحديث جاهزًا، والتطبيق بعد موافقتك
            tab = 4
            if let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "text" })?.value, !text.isEmpty {
                goalUpdateText = GoalUpdateText(text: text)
            }
        default: break
        }
    }

    func quickAddRequested() {
        if let target = Store.consumeQuickAddRequest() {
            quickAddTarget = target
            showQuickAdd = true
        }
    }

    func scheduleAlerts() {
        guard persists else { return }
        alertTask?.cancel()
        alertTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self, !Task.isCancelled else { return }
            self.rescheduleNow()
        }
    }

    func rescheduleNow() {
        let previous = alertChain
        let snapshot = state
        alertChain = Task {
            await previous?.value
            Snoozer.refresh(snapshot)
            await Notifier.reschedule(snapshot)
            if #available(iOS 26.0, *) {
                await YawmiStandaloneAlarms.addSnoozeToExisting()
                await YawmiDailyAlarms.refresh()
                await YawmiAccountAlarms.refresh()
                await YawmiFocusAlarms.refresh()
            }
        }
    }

    // MARK: - حسابات اليوم

    var plan: DayPlan? { state.plan }
    var gap: Int { state.settings.gapMinutes }

    func prayers(in window: Interval) -> [PrayerSlot] {
        PrayerCalculator.slots(from: window.start, to: window.end, settings: state.settings.prayer, travel: state.settings.travel)
    }

    /// الصلوات (ومعها إن أردت مهام الخطة والتنقل)
    func busy(in window: Interval, includeBlocks: Bool = false, excluding blockID: UUID? = nil) -> [Interval] {
        var out = prayers(in: window).map { Interval(start: $0.start, end: $0.end) }
        if includeBlocks, let p = state.plan {
            let g = Double(gap) * 60
            for b in p.blocks where b.id != blockID {
                out.append(Interval(start: b.start, end: b.end.addingTimeInterval(b.isTravel ? 0 : g)))
            }
        }
        return out
    }

    func placementIssue(_ p: DayPlan, changed: Set<UUID>) -> String? {
        state.placementIssue(p, changed: changed)?.message
    }

    /// Manual placement is the user's decision. Overlaps are informational;
    /// only invisible placements outside the displayed day are rejected.
    private func allowManualPlacement(_ p: DayPlan, changed: Set<UUID>) -> Bool {
        if p.blocks.contains(where: { changed.contains($0.id) && ($0.start < p.start || $0.end > p.end) }) {
            notice = UserNotice(message: "الوقت خارج نافذة اليوم. وسّع بداية اليوم أو نهايته ليظهر العنصر في الجدول.")
            return false
        }
        manualFeedback = placementIssue(p, changed: changed) == nil ? nil
            : "حفظ التعديل. يوجد تداخل في الوقت؛ التحريك اليدوي متاح حسب اختيارك."
        return true
    }

    func affectedByWindow(start: Date, end: Date) -> [PlannedBlock] {
        guard let p = plan else { return [] }
        let ids = Set(p.blocks.filter { $0.start < start || $0.end > end }.map { $0.taskID })
        return p.blocks.filter { ids.contains($0.taskID) && !$0.isTravel }
    }

    /// Draft edits are isolated. Reject a stale draft rather than overwrite a
    /// widget/Siri edit made while the wizard was open.
    ///
    /// The check compares content, not JSON bytes: sets and UUID-keyed
    /// dictionaries (completed routines, minimum tasks, deferrals) encode in
    /// hash order, which differs between two copies of the same data. Byte
    /// comparison therefore rejected every approval once the state had been
    /// reloaded from disk, even when nothing had changed.
    func adoptDraft(_ draft: AppState, baseline: AppState) -> Bool {
        /// Round-trips through the stored format so in-memory values compare
        /// equal to what a reload from disk would produce.
        func normalized(_ value: AppState) -> AppState? {
            guard let data = try? JSONEncoder().encode(value) else { return nil }
            return try? JSONDecoder().decode(AppState.self, from: data)
        }
        let latest = persists && FileManager.default.fileExists(atPath: Store.fileURL.path) ? Store.load() : state
        guard let base = normalized(baseline), normalized(state) == base, normalized(latest) == base else {
            notice = UserNotice(message: "تغيرت البيانات أثناء إعداد اليوم. أغلق المسودة وأعد فتحها حتى لا تفقد التغييرات الجديدة.")
            return false
        }
        undo = nil
        update { $0 = draft }
        return true
    }

    func restorePreviousPlan() {
        guard var previous = state.previousPlan else { return }
        let sameDay = state.plan.flatMap { $0.dayKey == previous.dayKey ? $0 : nil }
        let removedForToday = Set(sameDay?.deferred.compactMap { $0.value.blockID == nil ? $0.key : nil } ?? [])
        let active = Set(state.tasks.filter {
            !removedForToday.contains($0.id) && state.personal.available($0.id, on: previous.dayKey)
                && ($0.isRecurring ? $0.lastDoneDay != previous.dayKey : !$0.isDone)
        }.map { $0.id })
        previous.blocks.removeAll { !active.contains($0.taskID) && !$0.isTravel }
        previous.tray.removeAll { !active.contains($0) }
        let existing = Set(state.tasks.map { $0.id })
        previous.blocks.removeAll { !existing.contains($0.taskID) }
        if let sameDay {
            previous.done = sameDay.done
            previous.deferred = sameDay.deferred
            previous.completedRoutines = sameDay.completedRoutines
        }
        update { s in
            let current = s.plan
            s.plan = previous
            s.previousPlan = current
        }
        undo = nil
        notice = UserNotice(message: "استعيدت الخطة السابقة مع الحفاظ على المهام والتعديلات الحالية.")
    }

    func replanRemaining(now: Date = Date()) {
        guard let p = plan, !p.isClosed, p.end > now else {
            notice = UserNotice(message: "انتهى اليوم. ابدأ يومًا جديدًا لإعادة التخطيط.")
            return
        }
        let protected = Set(p.blocks.filter { $0.isPinned || $0.part != nil || ($0.start <= now && $0.end > now) }.map(\.taskID))
        let movable = p.blocks.filter { !$0.isTravel && !protected.contains($0.taskID) }
        let ids = Set(movable.map { $0.taskID })
        var next = p
        next.blocks.removeAll { ids.contains($0.taskID) }
        var ordered = p.tray
        for b in movable where !ordered.contains(b.taskID) { ordered.append(b.taskID) }
        let candidates = ordered.enumerated().compactMap { pair -> Candidate? in
            guard let t = state.task(pair.element) else { return nil }
            let old = movable.first { $0.taskID == t.id }
            let isMin = p.minimumTasks.contains(t.id) || (old?.isMinimum ?? false)
            var c = candidate(t, minutes: old?.minutes ?? trayMinutes(t.id), order: pair.offset, isMinimum: isMin)
            if c.isFixed, let old { c.preferredMinute = DayMath.minuteOfDay(old.start) }
            return c
        }
        let occupied = prayers(in: p.window).map { Interval(start: $0.start, end: $0.end) }
            + next.blocks.map { Interval(start: $0.start, end: $0.end.addingTimeInterval(Double($0.isTravel ? 0 : gap) * 60)) }
        let result = Scheduler.distribute(candidates, window: p.window, busy: occupied,
                                          existingTravel: hostIntervals(next), gap: gap,
                                          notBefore: DayMath.roundUp(now, step: 5))
        next.blocks += result.placed
        next.tray = result.unplaced.map { $0.taskID }
        for c in result.unplaced { next.trayMinutes[c.taskID.uuidString] = c.minutes }
        next.trayReasons = Dictionary(uniqueKeysWithValues: result.reasons.map { ($0.key.uuidString, $0.value) })
        update { $0.plan = next }
        notice = UserNotice(message: result.unplaced.isEmpty ? "أعيد توزيع المهام المتبقية. بقيت المهمة الجارية في وقتها." : "أعيد التوزيع وبقيت \(Fmt.num(result.unplaced.count)) مهام دون جدولة. راجع أسبابها أسفل اليوم.")
    }

    /// الفراغات في اليوم مقسومة بينك وبين أهلك
    func freeSegments(from now: Date? = nil) -> [FreeSegment] {
        guard let p = state.plan else { return [] }
        let start = max(now ?? p.start, p.start)
        guard start < p.end else { return [] }
        let gaps = Scheduler.free(in: Interval(start: start, end: p.end), busy: busy(in: p.window, includeBlocks: true))
        return FreeTime.segments(gaps, family: state.settings.familyTime?.intervals(in: p.window) ?? [], changes: p.ownedTimes)
    }

    func setOwner(_ owner: TimeOwner, of span: Interval) {
        update { $0.plan?.setOwner(owner, of: span) }
    }

    func sleepCheck(bedtime: Date) -> SleepCheck? {
        guard let fajr = PrayerCalculator.nextFajrIqama(after: bedtime, settings: state.settings.prayer, travel: state.settings.travel) else { return nil }
        let m = DayMath.minutes(from: bedtime, to: fajr)
        return SleepCheck(bedtime: bedtime, fajrIqama: fajr, minutes: m, isShort: m < state.settings.minSleepHours * 60, isTravel: state.settings.travel.isActive)
    }

    func defaultWindow(now: Date = Date()) -> (Date, Date) {
        let st = state.settings
        let startMinute = st.travel.isActive ? st.travel.travelStartMinute : st.defaultStartMinute
        let endMinute = st.travel.isActive ? st.travel.travelEndMinute : st.defaultEndMinute
        let start: Date
        if let m = startMinute {
            start = DayMath.at(minute: m, on: now)
        } else {
            start = DayMath.roundNearest(now, step: 15)
        }
        return (start, Self.endAfter(start: start, minute: endMinute))
    }

    static func endAfter(start: Date, minute: Int) -> Date {
        var end = DayMath.at(minute: minute, on: start)
        if end <= start { end = DayMath.addDays(1, to: end) }
        return end
    }

    func candidate(_ t: TaskItem, minutes: Int, order: Int, isMinimum: Bool = false) -> Candidate {
        state.candidate(t, minutes: minutes, order: order, isMinimum: isMinimum)
    }

    /// الوقت الذي تحتاجه مجموعة مهام. ما يُؤدّى أثناء التنقل أو المشي لا يُحسب إذا اتسع له وقتهما.
    func neededMinutes(_ cands: [Candidate]) -> Int {
        var pool = cands.reduce(0) { $0 + $1.travelBefore + $1.travelAfter + ($1.hostsOthers ? $1.minutes : 0) }
        var total = 0
        for c in cands {
            if c.duringTravel && !c.hostsOthers && !c.isFixed && pool >= c.minutes {
                pool -= c.minutes
                continue
            }
            total += Scheduler.neededMinutes(c, gap: gap)
        }
        return total
    }

    // MARK: - يوم جديد

    func startDay(start: Date, end: Date, picked: [UUID], minutes: [UUID: Int], preferredTimes: [UUID: Int] = [:], minimumTasks: Set<UUID> = []) {
        let window = Interval(start: start, end: end)
        var cands: [Candidate] = []
        for (i, id) in picked.enumerated() {
            guard var t = state.task(id) else { continue }
            if !t.isFixed { t.preferredMinute = preferredTimes[id] ?? t.preferredMinute }
            let isMin = minimumTasks.contains(id)
            let dur = minutes[id] ?? (isMin ? state.resolvedMinimumDuration(of: t) : (state.duration(of: t) ?? 30))
            cands.append(candidate(t, minutes: dur, order: i, isMinimum: isMin))
        }
        let result = Scheduler.distribute(cands, window: window, busy: busy(in: window), gap: gap)
        update { s in
            for (id, m) in minutes where !minimumTasks.contains(id) {
                guard let i = s.tasks.firstIndex(where: { $0.id == id }) else { continue }
                if s.duration(of: s.tasks[i]) == nil { s.tasks[i].duration = m }
            }
            var p = DayPlan(dayKey: DayMath.dayKey(start), start: start, end: end)
            if let sameDay = s.plan, sameDay.dayKey == p.dayKey {
                p.done = sameDay.done
                p.deferred = sameDay.deferred
                p.completedRoutines = sameDay.completedRoutines
            }
            p.blocks = result.placed
            p.tray = result.unplaced.map { $0.taskID }
            for c in result.unplaced { p.trayMinutes[c.taskID.uuidString] = c.minutes }
            p.trayReasons = Dictionary(uniqueKeysWithValues: result.reasons.map { ($0.key.uuidString, $0.value) })
            p.minimumTasks = minimumTasks
            s.previousPlan = s.planWorthKeeping
            s.plan = p
            s.personal.record(PlanningSignal(kind: .plan, day: p.dayKey, minute: DayMath.minuteOfDay(start),
                                             endMinute: DayMath.minuteOfDay(end)))
            for c in cands {
                s.personal.record(PlanningSignal(kind: .plan, task: c.taskID, day: p.dayKey, minutes: c.minutes))
            }
        }
    }

    func setWindow(start: Date, end: Date) {
        update { s in
            guard var p = s.plan else { return }
            p.start = start
            p.end = end > start ? end : DayMath.addDays(1, to: end)
            p.dayKey = DayMath.dayKey(start)
            let outside = Set(p.blocks.filter { $0.start < p.start || $0.end > p.end }.map { $0.taskID })
            for id in outside {
                if let b = p.blocks.first(where: { $0.taskID == id && !$0.isTravel }) {
                    if !p.tray.contains(id) { p.tray.append(id) }
                    p.trayMinutes[id.uuidString] = p.blocks.filter { $0.taskID == b.taskID && !$0.isTravel }.reduce(0) { $0 + $1.minutes }
                    p.trayReasons[id.uuidString] = "المهمة أو تنقلها خارج نافذة اليوم بعد تعديلها. عدّل الوقت أو أعد توزيعها."
                }
            }
            p.blocks.removeAll { outside.contains($0.taskID) }
            s.plan = p
        }
    }

    // MARK: - داخل اليوم

    func complete(_ taskID: UUID, level: CompletionLevel? = nil, usedMinimum: Bool? = nil) {
        let previous = state
        let title = state.task(taskID)?.title ?? ""
        if level == .notDone {
            update { state in state.recordOutcome(taskID, day: state.plan?.dayKey ?? state.activeDayKey, level: level) }
            manualFeedback = "سُجلت «\(title)» دون إنجاز."
            return
        }
        let isMin = usedMinimum ?? (state.plan?.minimumTasks.contains(taskID) ?? false)
        update { $0.complete(taskID: taskID, level: level, usedMinimum: usedMinimum) }
        let msg = isMin ? "أنجزت أقل القليل من «\(title)» · استمر" : "أنجزت «\(title)»"
        showUndo(msg, previous: previous, taskID: taskID)
    }

    func showUndo(_ message: String, previous: AppState, taskID: UUID) {
        undoTask?.cancel()
        undo = UndoInfo(message: message, previous: previous, taskID: taskID)
        undoTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.undo = nil
        }
    }

    func performUndo() {
        guard let u = undo else { return }
        undoTask?.cancel()
        undo = nil
        guard let old = u.previous.task(u.taskID) else { return }
        update { s in
            guard let i = s.tasks.firstIndex(where: { $0.id == u.taskID }) else { return }
            s.tasks[i].isDone = old.isDone
            s.tasks[i].doneAt = old.doneAt
            s.tasks[i].lastDoneDay = old.lastDoneDay
            let completionDay = u.previous.plan?.dayKey ?? u.previous.activeDayKey
            s.personal.signals.removeAll { $0.task == u.taskID && $0.kind == .completed && $0.day == completionDay }
            let key = u.taskID.uuidString
            s.outcomes[completionDay]?[key] = u.previous.outcomes[completionDay]?[key]
            guard var p = s.plan, let before = u.previous.plan, p.id == before.id else { return }
            p.done.removeAll { $0 == u.taskID }
            // Restore this task only; intervening additions and edits stay intact.
            if !p.blocks.contains(where: { $0.taskID == u.taskID && !$0.isTravel }),
               before.blocks.contains(where: { $0.taskID == u.taskID && !$0.isTravel }) || before.tray.contains(u.taskID) {
                var restored = before.blocks.filter { $0.taskID == u.taskID && !$0.isTravel }
                for j in restored.indices { restored[j].title = s.tasks[i].title }
                var proposal = p
                proposal.blocks += restored
                if !restored.isEmpty && placementIssue(proposal, changed: Set(restored.map { $0.id })) == nil {
                    p = proposal
                } else {
                    if !p.tray.contains(u.taskID) { p.tray.append(u.taskID) }
                    p.trayMinutes[u.taskID.uuidString] = restored.first?.minutes ?? before.trayMinutes[u.taskID.uuidString] ?? 30
                    p.trayReasons[u.taskID.uuidString] = "أعيدت بعد التراجع. اختر وقتها أو ضعها في أول فراغ."
                }
            }
            s.plan = p
        }
    }

    /// تغيير بداية المهمة أو مدتها. التنقل المرتبط يتبعها: «قبل» يتبع البداية و«بعد» يتبع النهاية.
    /// تحريك التنقل نفسه يفصله عن الموعد.
    @discardableResult
    func retime(_ id: UUID, start: Date, minutes: Int) -> Bool {
        guard var proposal = state.plan, let index = proposal.blocks.firstIndex(where: { $0.id == id }) else { return false }
        let original = proposal.blocks[index]
        proposal.blocks[index].start = start
        proposal.blocks[index].minutes = max(5, minutes)
        if !original.isTravel {
            for j in proposal.blocks.indices where proposal.blocks[j].linkedTo == id {
                let delta = proposal.blocks[j].isBefore ? start.timeIntervalSince(original.start) : proposal.blocks[index].end.timeIntervalSince(original.end)
                proposal.blocks[j].start = proposal.blocks[j].start.addingTimeInterval(delta)
            }
        }
        let changed = Set(proposal.blocks.filter { $0.id == id || $0.linkedTo == id }.map { $0.id })
        guard allowManualPlacement(proposal, changed: changed) else { return false }
        update { s in
            guard var p = s.plan, let i = p.blocks.firstIndex(where: { $0.id == id }) else { return }
            let old = p.blocks[i]
            let newMinutes = max(5, minutes)
            p.blocks[i].start = start
            p.blocks[i].minutes = newMinutes
            if old.isTravel {
                if start != old.start { p.blocks[i].linkedTo = nil }
            } else {
                let dStart = start.timeIntervalSince(old.start)
                let dEnd = p.blocks[i].end.timeIntervalSince(old.end)
                for j in p.blocks.indices where p.blocks[j].linkedTo == id {
                    p.blocks[j].start = p.blocks[j].start.addingTimeInterval(p.blocks[j].isBefore ? dStart : dEnd)
                }
                if newMinutes != old.minutes,
                   let t = s.tasks.firstIndex(where: { $0.id == old.taskID }), s.tasks[t].duration == nil {
                    s.tasks[t].duration = newMinutes
                }
            }
            s.plan = p
            if !old.isTravel { s.learnManualPlacement(taskID: old.taskID, blockID: id) }
        }
        return true
    }

    func moveBlock(_ id: UUID, to start: Date) {
        guard let b = state.plan?.blocks.first(where: { $0.id == id }) else { return }
        retime(id, start: start, minutes: b.minutes)
    }

    func resizeBlock(_ id: UUID, minutes: Int) {
        guard let b = state.plan?.blocks.first(where: { $0.id == id }) else { return }
        retime(id, start: b.start, minutes: minutes)
    }

    func detach(_ blockID: UUID) {
        update { s in
            guard var p = s.plan, let i = p.blocks.firstIndex(where: { $0.id == blockID }) else { return }
            p.blocks[i].linkedTo = nil
            s.plan = p
        }
    }

    func removeBlock(_ blockID: UUID) {
        update { s in
            guard var p = s.plan else { return }
            p.blocks.removeAll { $0.id == blockID || $0.linkedTo == blockID }
            s.plan = p
        }
    }

    /// يعيد المهمة من التقويم إلى الدرج (ومعها التنقل المرتبط بها)
    func unplace(_ blockID: UUID) {
        update { s in
            guard var p = s.plan, let i = p.blocks.firstIndex(where: { $0.id == blockID }) else { return }
            let b = p.blocks[i]
            let remaining = p.blocks.filter { $0.taskID == b.taskID && !$0.isTravel }.reduce(0) { $0 + $1.minutes }
            p.blocks.removeAll { $0.taskID == b.taskID }
            if !p.tray.contains(b.taskID) { p.tray.append(b.taskID) }
            p.trayMinutes[b.taskID.uuidString] = remaining
            p.trayReasons.removeValue(forKey: b.taskID.uuidString)
            s.plan = p
        }
    }

    /// يحذف المهمة من اليوم كله (تبقى في قائمتها)
    func removeFromDay(_ taskID: UUID) {
        update { s in
            guard var p = s.plan else { return }
            p.blocks.removeAll { $0.taskID == taskID }
            p.tray.removeAll { $0 == taskID }
            s.plan = p
        }
    }

    func trayMinutes(_ taskID: UUID) -> Int {
        if let m = state.plan?.trayMinutes[taskID.uuidString] { return m }
        if let t = state.task(taskID), let m = state.duration(of: t) { return m }
        return 30
    }

    @discardableResult
    func placeFromTray(_ taskID: UUID, at start: Date) -> Bool {
        guard let t = state.task(taskID), var proposal = state.plan else { return false }
        let isMin = proposal.minimumTasks.contains(taskID)
        let c = candidate(t, minutes: trayMinutes(taskID), order: 0, isMinimum: isMin)
        let block = PlannedBlock(taskID: taskID, title: c.title, start: start, minutes: c.minutes, colorIndex: c.colorIndex, isMinimum: isMin)
        let additions = [block] + Scheduler.travelBlocks(for: c, start: start, parentID: block.id)
        proposal.blocks.removeAll { $0.taskID == taskID }
        proposal.blocks += additions
        guard allowManualPlacement(proposal, changed: Set(additions.map { $0.id })) else { return false }
        proposal.tray.removeAll { $0 == taskID }
        proposal.trayReasons.removeValue(forKey: taskID.uuidString)
        update {
            $0.plan = proposal
            $0.learnManualPlacement(taskID: taskID, blockID: block.id)
        }
        return true
    }

    func addToToday(_ taskID: UUID) {
        guard let t = state.task(taskID) else { return }
        update { s in
            guard var p = s.plan, !p.isClosed, !p.tray.contains(taskID), !p.blocks.contains(where: { $0.taskID == taskID && !$0.isTravel }) else { return }
            p.tray.append(taskID)
            if let m = s.duration(of: t) { p.trayMinutes[taskID.uuidString] = m }
            s.plan = p
        }
    }

    /// يوزّع ما في الدرج على الفراغات من الآن
    func distributeTray() {
        guard let p = state.plan, !p.tray.isEmpty else { return }
        var cands: [Candidate] = []
        for (i, id) in p.tray.enumerated() {
            guard let t = state.task(id) else { continue }
            cands.append(candidate(t, minutes: trayMinutes(id), order: i, isMinimum: p.minimumTasks.contains(id)))
        }
        let r = Scheduler.distribute(
            cands, window: p.window, busy: busy(in: p.window, includeBlocks: true),
            existingTravel: hostIntervals(p), gap: gap, notBefore: DayMath.roundUp(Date(), step: 5)
        )
        update { s in
            guard var q = s.plan else { return }
            q.blocks += r.placed
            q.tray = r.unplaced.map { $0.taskID }
            q.trayReasons = Dictionary(uniqueKeysWithValues: r.reasons.map { ($0.key.uuidString, $0.value) })
            s.plan = q
        }
        if !r.unplaced.isEmpty { notice = UserNotice(message: "بقيت \(Fmt.num(r.unplaced.count)) مهام دون جدولة. يظهر السبب تحت كل مهمة.") }
    }

    /// أوقات في الخطة يمكن أداء غيرها معها: التنقل والمهام مثل المشي
    func hostIntervals(_ p: DayPlan) -> [Interval] {
        let guests = p.blocks.filter { !($0.isTravel) && (state.task($0.taskID)?.duringTravel ?? false) && !(state.task($0.taskID)?.hostsOthers ?? false) }
            .map { Interval(start: $0.start, end: $0.end) }
        return p.blocks
            .filter { $0.isTravel || (state.task($0.taskID)?.hostsOthers ?? false) }
            .flatMap { Scheduler.free(in: Interval(start: $0.start, end: $0.end), busy: guests) }
    }

    /// يضع مهمة من الدرج في أول فراغ مناسب من الآن (أو بجانب التنقل والمشي إن كانت تؤدى معهما)
    func placeNow(_ taskID: UUID) {
        guard let p = state.plan, p.end > Date(), !p.isClosed, let t = state.task(taskID) else {
            notice = UserNotice(message: "انتهى اليوم أو لم يبدأ بعد. ابدأ يومًا جديدًا لجدولة المهمة.")
            return
        }
        let c = candidate(t, minutes: trayMinutes(taskID), order: 0, isMinimum: p.minimumTasks.contains(taskID))
        var otherPlan = p
        otherPlan.blocks.removeAll { $0.taskID == taskID }
        let occupied = prayers(in: p.window).map { Interval(start: $0.start, end: $0.end) }
            + otherPlan.blocks.map { Interval(start: $0.start, end: $0.end.addingTimeInterval(Double($0.isTravel ? 0 : gap) * 60)) }
        let r = Scheduler.distribute(
            [c], window: p.window, busy: occupied,
            existingTravel: hostIntervals(otherPlan), gap: gap, notBefore: DayMath.roundUp(Date(), step: 5)
        )
        guard !r.placed.isEmpty else {
            let reason = r.reasons[taskID] ?? "لا يوجد فراغ مناسب. قلّل المدة أو مدّد اليوم أو أجّل المهمة."
            update { $0.plan?.trayReasons[taskID.uuidString] = reason }
            notice = UserNotice(message: reason)
            return
        }
        update { s in
            guard var q = s.plan else { return }
            q.blocks.removeAll { $0.taskID == taskID }
            q.blocks += r.placed
            q.tray.removeAll { $0 == taskID }
            q.trayReasons.removeValue(forKey: taskID.uuidString)
            s.plan = q
        }
    }

    /// زر «لليوم» في الودجت: مهمة في «هذا الأسبوع» وتوضع مباشرة في اليوم
    func addTaskToToday(title: String, minutes: Int?) {
        var newID: UUID?
        update { s in newID = s.addTask(title: title, listID: s.listID(.week), minutes: minutes, toToday: true).id }
        if let id = newID { placeNow(id) }
    }

    /// الحذف من التقويم: مهام «هذا الأسبوع» ترجع للدرج، والمتكررة تُحذف من اليوم
    func removeFromCalendar(_ blockID: UUID) {
        guard let b = state.plan?.blocks.first(where: { $0.id == blockID }) else { return }
        if b.isTravel {
            removeBlock(blockID)
        } else if state.task(b.taskID)?.isRecurring ?? false {
            removeFromDay(b.taskID)
        } else {
            unplace(blockID)
        }
    }

    /// تكرار مهمة أو تنقل بنفس خصائصه، ويوضع بعده مباشرة
    func duplicate(_ blockID: UUID) {
        guard let b = state.plan?.blocks.first(where: { $0.id == blockID }) else { return }
        update { s in
            guard var q = s.plan else { return }
            var copy = b
            copy.id = UUID()
            copy.linkedTo = nil
            copy.start = b.end
            if !b.isTravel, let t = s.task(b.taskID) {
                var nt = t
                nt.id = UUID()
                nt.isDone = false
                nt.doneAt = nil
                nt.lastDoneDay = nil
                nt.createdAt = Date()
                if t.isRecurring {
                    nt.recurrence = Recurrence()
                    nt.listID = s.listID(.week) ?? t.listID
                }
                s.tasks.append(nt)
                copy.taskID = nt.id
                copy.part = nil
                copy.isPinned = false
                if nt.isFixed {
                    q.tray.append(nt.id)
                    q.trayMinutes[nt.id.uuidString] = copy.minutes
                    q.trayReasons[nt.id.uuidString] = "نسخة من موعد ثابت. عدّل وقتها قبل جدولتها لتجنب تكرار الموعد في الوقت نفسه."
                    s.plan = q
                    return
                }
            }
            if copy.end > q.end {
                copy.start = max(q.start, q.end.addingTimeInterval(-Double(copy.minutes) * 60))
            }
            q.blocks.append(copy)
            if let reason = placementIssue(q, changed: [copy.id]) {
                notice = UserNotice(message: reason)
                if !copy.isTravel {
                    if !q.tray.contains(copy.taskID) { q.tray.append(copy.taskID) }
                    q.trayMinutes[copy.taskID.uuidString] = copy.minutes
                    q.trayReasons[copy.taskID.uuidString] = reason
                }
                q.blocks.removeAll { $0.id == copy.id }
            }
            s.plan = q
        }
    }

    /// تكرار مهمة في قائمتها بنفس خصائصها
    @discardableResult
    func duplicateTask(_ taskID: UUID) -> UUID? {
        guard let t = state.task(taskID) else { return nil }
        var nt = t
        nt.id = UUID()
        nt.isDone = false
        nt.doneAt = nil
        nt.lastDoneDay = nil
        nt.createdAt = Date()
        update { s in s.tasks.append(nt) }
        return nt.id
    }

    /// منطق الألوان: كل يوم أزرق، هذا الأسبوع برتقالي، الموعد الثابت بنفسجي،
    /// والتنقل والمشي (أوقات يمكن أداء غيرها معها) رمادي، والصلاة أخضر.
    func blockColor(_ b: PlannedBlock) -> Color {
        if b.isTravel { return .gray }
        guard let t = state.task(b.taskID) else { return Palette.color(b.colorIndex) }
        if t.hostsOthers { return .gray }
        if t.isFixed { return .purple }
        switch state.kind(of: t) {
        case .daily: return .blue
        case .week: return .orange
        case .later: return .brown
        case .custom: return Palette.color(state.colorIndex(of: t))
        }
    }

    // MARK: - القوائم والمهام

    func saveTask(_ task: TaskItem, applyToToday: Bool = false) {
        var t = task
        t.title = t.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.title.isEmpty else { return }
        update { s in
            if let i = s.tasks.firstIndex(where: { $0.id == t.id }) {
                s.tasks[i] = t
            } else {
                s.tasks.append(t)
            }
            if var p = s.plan {
                for i in p.blocks.indices where p.blocks[i].taskID == t.id && !p.blocks[i].isTravel {
                    p.blocks[i].title = t.title
                    p.blocks[i].colorIndex = s.colorIndex(of: t)
                }
                if applyToToday && (p.blocks.contains(where: { $0.taskID == t.id }) || p.tray.contains(t.id)) {
                    p.blocks.removeAll { $0.taskID == t.id }
                    if !p.tray.contains(t.id) { p.tray.append(t.id) }
                    p.trayMinutes[t.id.uuidString] = s.duration(of: t) ?? 30
                }
                s.plan = p
            }
        }
        if applyToToday && state.plan?.tray.contains(t.id) == true { placeNow(t.id) }
    }

    func deleteTask(_ id: UUID) {
        update { s in
            s.tasks.removeAll { $0.id == id }
            if var p = s.plan {
                p.blocks.removeAll { $0.taskID == id }
                p.tray.removeAll { $0 == id }
                s.plan = p
            }
        }
    }

    func restoreTask(_ id: UUID) {
        update { s in
            guard let i = s.tasks.firstIndex(where: { $0.id == id }) else { return }
            s.tasks[i].isDone = false
            s.tasks[i].doneAt = nil
        }
    }

    func clearDone() {
        update { s in s.tasks.removeAll { !$0.isRecurring && $0.isDone } }
    }

    /// نقل مهمة بين «هذا الأسبوع» و«لاحقًا»
    func move(_ taskID: UUID, to kind: ListKind) {
        update { s in
            guard let lid = s.listID(kind), let i = s.tasks.firstIndex(where: { $0.id == taskID }) else { return }
            let original = s.tasks[i]
            s.tasks[i].listID = lid
            if kind == .later, var p = s.plan {
                let duration = p.blocks.filter { $0.taskID == taskID && !$0.isTravel }.reduce(0) { $0 + $1.minutes }
                if duration > 0 || p.tray.contains(taskID) {
                    p.deferred[taskID] = DayDeferral(
                        label: "لاحقًا", minutes: duration > 0 ? duration : (p.trayMinutes[taskID.uuidString] ?? s.duration(of: original) ?? 30),
                        previousList: original.listID, movedToList: lid, previousDeferredUntil: s.personal.deferredUntil[taskID]
                    )
                    s.personal.record(PlanningSignal(kind: .deferred, task: taskID, day: p.dayKey))
                }
                p.blocks.removeAll { $0.taskID == taskID }
                p.tray.removeAll { $0 == taskID }
                p.trayMinutes.removeValue(forKey: taskID.uuidString)
                p.trayReasons.removeValue(forKey: taskID.uuidString)
                s.plan = p
            }
        }
    }

    func finishReview() {
        update { s in s.settings.reviewedWeekKey = s.weekKey }
    }

    var needsReview: Bool { state.settings.reviewedWeekKey != state.weekKey }

    func saveList(_ list: TaskList) {
        var l = list
        l.name = l.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !l.name.isEmpty else { return }
        update { s in
            if let i = s.lists.firstIndex(where: { $0.id == l.id }) {
                s.lists[i] = l
            } else {
                l.sortIndex = (s.lists.map { $0.sortIndex }.max() ?? 0) + 1
                s.lists.append(l)
            }
        }
    }

    func deleteList(_ id: UUID) {
        guard state.list(id)?.kind.canDelete == true else { return }
        let fallback = state.listID(.week)
        update { s in
            s.lists.removeAll { $0.id == id }
            for i in s.tasks.indices where s.tasks[i].listID == id {
                if let f = fallback { s.tasks[i].listID = f }
            }
        }
    }

    func updateSettings(_ body: (inout AppSettings) -> Void) {
        update { s in body(&s.settings) }
    }

    func locateMe() async -> Bool {
        guard let loc = await location.locate() else { return false }
        let name = await LocationService.placeName(for: loc) ?? "موقعي"
        updateSettings { st in
            st.prayer.latitude = loc.coordinate.latitude
            st.prayer.longitude = loc.coordinate.longitude
            st.prayer.placeName = name
        }
        return true
    }

    // MARK: - وضع السفر والقصر والجمع

    func setTravelActive(_ active: Bool) {
        updateSettings { $0.setTravelActive(active) }
    }

    func activatePhuketTrip() {
        updateSettings { st in
            TravelPreset.applyPhuket2026(to: &st)
        }
        notice = UserNotice(message: "فُعّل وضع الرحلة التجريبية مع القصر والجمع وتفعيل أقل القليل. عند إيقافه تعود إعدادات الإقامة تلقائيًا.")
    }

    func applyTravelCity(_ city: TravelCities.City) {
        updateSettings { $0.applyTravelCity(city) }
    }

    func setDayPrayerCombine(dhuhrAsr: PrayerCombineMode, maghribIsha: PrayerCombineMode, dayKey: String? = nil) {
        let key = dayKey ?? state.activeDayKey
        updateSettings { st in
            st.travel.prayer.setDayOverride(dayKey: key, dhuhrAsr: dhuhrAsr, maghribIsha: maghribIsha)
        }
    }

    @discardableResult
    func importTripStops(for dayKey: String, scheduleIntoCurrentPlan: Bool = true) -> Int {
        let stops = state.settings.travel.stopsForDay(dayKey)
        guard !stops.isEmpty else { return 0 }
        var addedIDs: [UUID] = []
        update { s in
            let listID = s.listID(.week) ?? s.lists.first?.id ?? UUID()
            for stop in stops {
                if let existing = s.tasks.first(where: { $0.title == stop.title && !$0.isDone }) {
                    if scheduleIntoCurrentPlan, s.plan?.dayKey == dayKey, s.plan?.isClosed == false,
                       s.plan?.blocks.contains(where: { $0.taskID == existing.id }) == false,
                       s.plan?.tray.contains(existing.id) == false {
                        s.plan?.tray.append(existing.id)
                        s.plan?.trayMinutes[existing.id.uuidString] = stop.duration
                        addedIDs.append(existing.id)
                    }
                    continue
                }
                var t = TaskItem(title: stop.title, listID: listID)
                t.duration = stop.duration
                t.preferredMinute = stop.minute
                t.isFixed = true
                t.notes = [stop.area, stop.detail].filter { !$0.isEmpty }.joined(separator: " · ")
                t.priority = stop.isAnchor ? .high : .normal
                s.tasks.append(t)
                if scheduleIntoCurrentPlan, s.plan?.dayKey == dayKey, s.plan?.isClosed == false {
                    s.plan?.tray.append(t.id)
                    s.plan?.trayMinutes[t.id.uuidString] = stop.duration
                }
                addedIDs.append(t.id)
            }
        }
        if scheduleIntoCurrentPlan, state.plan?.dayKey == dayKey && state.plan?.isClosed == false {
            for id in addedIDs { placeNow(id) }
        }
        return addedIDs.count
    }
}
