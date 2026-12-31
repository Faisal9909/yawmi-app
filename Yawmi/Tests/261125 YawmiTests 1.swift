import XCTest
@testable import Yawmi

final class YawmiRegressionTests: XCTestCase {
    @MainActor func testBaynanaItemKeepsSourceIdentityAndIsAddedOnlyOnce() throws {
        let id = UUID()
        let data = Data("""
        [{"id":"\(id.uuidString)","text":"  ملاحظة مهمة  ","level":"important"}]
        """.utf8)
        let item = try XCTUnwrap(JSONDecoder().decode([BaynanaTodayItem].self, from: data).first)
        let model = AppModel(initialState: AppState.initial(), persists: false)
        XCTAssertFalse(model.canScheduleBaynanaItem)
        model.addBaynanaToToday(item)
        model.addBaynanaToToday(item)

        let matches = model.state.tasks.filter { $0.id == id }
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches.first?.title, "ملاحظة مهمة")
        XCTAssertEqual(matches.first?.priority, .high)
        XCTAssertEqual(matches.first?.listID, model.state.listID(.week))
        XCTAssertEqual(item.sourceURL?.lastPathComponent, id.uuidString)
    }

    func testDailyPrayerAlarmUsesEachDaysCalculatedPrayerTime() {
        let day = DayMath.cal.startOfDay(for: Date(timeIntervalSince1970: 1_900_000_000))
        let state = AppState()
        let dates = RoutineAlarmAnchor.prayer(.fajr, .adhan).dates(after: day, days: 3, state: state)
        let expected = (0..<3).compactMap { offset in
            PrayerCalculator.times(on: DayMath.addDays(offset, to: day), settings: state.settings.prayer)[.fajr]
        }
        XCTAssertEqual(dates, expected)
    }

    func testHistoricalOutcomeDoesNotCompleteTodayAndUsesOneRecordPerTask() {
        var state = AppState.initial()
        let task = state.addTask(title: "قراءة", listID: nil, minutes: nil, toToday: false)
        let day = "2026-11-28"
        state.recordOutcome(task.id, day: day, level: .notDone)
        XCTAssertFalse(state.outcomes[day]?[task.id.uuidString]?.completed == true)
        state.recordHistoricalOutcome(title: task.title, day: day, level: .high)
        XCTAssertEqual(state.outcomes[day]?.count, 1)
        XCTAssertEqual(state.outcomes[day]?[task.id.uuidString]?.level, .high)
        XCTAssertFalse(state.task(task.id)?.isDone == true)
    }

    func testCalendarMoveStepOnlyChangesFiveMinuteTasks() {
        XCTAssertEqual(DayMath.calendarMoveStep(minutes: 5), 5)
        XCTAssertEqual(DayMath.calendarMoveStep(minutes: 10), 15)
        XCTAssertEqual(DayMath.calendarMoveStep(minutes: 40), 15)
        XCTAssertEqual(DayMath.calendarMoveStep(minutes: 20, isTravel: true), 5)
    }

    func testSleepRemembranceTracksBedtimeAcrossMidnight() {
        let midnight = DayMath.cal.startOfDay(for: Date(timeIntervalSince1970: 1_900_000_000))
        var state = AppState()
        state.plan = DayPlan(dayKey: DayMath.dayKey(midnight.addingTimeInterval(-3600)),
                             start: midnight.addingTimeInterval(-3600), end: midnight)
        XCTAssertEqual(state.sleepRemembranceTime, midnight.addingTimeInterval(-300))
        state.settings.sleepRemembranceTiming = .afterBed
        XCTAssertEqual(state.sleepRemembranceTime, midnight.addingTimeInterval(300))
        state.plan?.end = midnight.addingTimeInterval(1800)
        XCTAssertEqual(state.sleepRemembranceTime, midnight.addingTimeInterval(2100))
        state.settings.sleepRemembranceTiming = .off
        XCTAssertNil(state.sleepRemembranceTime)
    }

    @MainActor func testDailyDeferralSurvivesWithLearningDisabledAndCanBeRestored() async throws {
        let (model, task, _) = fixture()
        let plan = try XCTUnwrap(model.plan)
        model.update { $0.personal.learning = false }
        model.closeDay([task.id: .tomorrow], planID: plan.id, closing: false)
        let saved = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(model.state))
        XCTAssertEqual(saved.plan?.deferred[task.id]?.label, "غدًا")
        XCTAssertFalse(saved.personal.available(task.id, on: plan.dayKey))
        model.restoreDeferredToday(task.id, planID: plan.id)
        XCTAssertNil(model.plan?.deferred[task.id])
        XCTAssertTrue(model.plan?.tray.contains(task.id) == true)
        XCTAssertTrue(model.state.personal.available(task.id, on: plan.dayKey))
    }

    @MainActor func testCompletedTaskCanReturnToTrayAfterQuickUndoExpires() async throws {
        let (model, task, _) = fixture()
        let plan = try XCTUnwrap(model.plan)
        model.complete(task.id)
        model.undo = nil
        model.restoreCompletedToday(task.id, planID: plan.id)
        XCTAssertFalse(model.plan?.done.contains(task.id) == true)
        XCTAssertTrue(model.plan?.tray.contains(task.id) == true)
        XCTAssertFalse(model.state.task(task.id)?.isDone == true)
    }

    func testPrayerAlarmUsesNextAdhanAndCurrentIqama() throws {
        var settings = PrayerSettings()
        settings.enabled = false
        let day = DayMath.cal.startOfDay(for: Date(timeIntervalSince1970: 1_850_000_000))
        let adhan = try XCTUnwrap(PrayerCalculator.times(on: day, settings: settings)[.fajr])
        let tomorrow = DayMath.addDays(1, to: day)
        let nextAdhan = try XCTUnwrap(PrayerCalculator.times(on: tomorrow, settings: settings)[.fajr])
        let iqama = PrayerCalculator.slot(.fajr, adhan: adhan, isFriday: false, settings: settings).iqama
        XCTAssertEqual(PrayerCalculator.nextAlarmTime(for: .fajr, atIqama: false, after: adhan, settings: settings), nextAdhan)
        XCTAssertEqual(PrayerCalculator.nextAlarmTime(for: .fajr, atIqama: true, after: adhan, settings: settings), iqama)
    }
    func testLearningNeedsSeparateDaysAndCanBeStopped() {
        let id = UUID()
        var planning = PersonalPlanning()
        planning.record(PlanningSignal(kind: .manual, task: id, day: "2026-11-25", minute: 1100, minutes: 25))
        planning.record(PlanningSignal(kind: .manual, task: id, day: "2026-11-25", minute: 1105, minutes: 30))
        XCTAssertNil(planning.typicalTime(id))
        planning.record(PlanningSignal(kind: .completed, task: id, day: "2026-11-26", minute: 1100, minutes: 35))
        XCTAssertEqual(planning.typicalTime(id), 1080)
        XCTAssertEqual(planning.lastDuration(id), 35)
        planning.learning = false
        planning.record(PlanningSignal(kind: .manual, task: id, day: "2026-11-27", minutes: 90))
        XCTAssertEqual(planning.signals.count, 2)
        XCTAssertNil(planning.lastDuration(id))
    }

    @MainActor func testCloseDayDefersTaskWithoutCompletingIt() async {
        let (model, task, _) = fixture()
        guard let plan = model.plan else { return XCTFail("Missing plan") }
        model.closeDay([task.id: .tomorrow], planID: plan.id)
        XCTAssertTrue(model.plan?.isClosed == true)
        XCTAssertTrue(model.plan?.blocks.isEmpty == true)
        XCTAssertEqual(model.state.task(task.id)?.isDone, false)
        XCTAssertFalse(model.state.personal.available(task.id, on: plan.dayKey))
        XCTAssertTrue(model.state.personal.available(task.id, on: DayMath.dayKey(DayMath.addDays(1, to: plan.start))))
    }

    @MainActor func testReplanPreservesPinnedBlock() async {
        let (model, _, block) = fixture()
        model.pin(block.id)
        model.replanRemaining(now: block.start.addingTimeInterval(-3600))
        XCTAssertEqual(model.plan?.blocks.first(where: { $0.id == block.id })?.start, block.start)
        XCTAssertTrue(model.plan?.blocks.first(where: { $0.id == block.id })?.isPinned == true)
    }

    @MainActor func testSplitKeepsOneTaskAndTotalDuration() async {
        let (model, task, block) = fixture()
        model.update { state in
            let busy = state.addTask(title: "فاصل", listID: nil, minutes: 40, toToday: false)
            state.plan?.blocks = [PlannedBlock(taskID: busy.id, title: busy.title, start: block.start.addingTimeInterval(600), minutes: 40)]
            state.plan?.end = block.start.addingTimeInterval(80 * 60)
            state.plan?.tray = [task.id]
            state.plan?.trayMinutes[task.id.uuidString] = 60
        }
        let parts = model.splitProposal(task, now: block.start.addingTimeInterval(-1800))
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(Set(parts.map(\.taskID)), [task.id])
        XCTAssertEqual(parts.reduce(0) { $0 + $1.minutes }, 60)
        guard let plan = model.plan, let first = parts.first, let last = parts.last else { return XCTFail("Missing parts") }
        model.applySplit(parts, planID: plan.id)
        model.finishPart(first)
        XCTAssertEqual(model.state.task(task.id)?.isDone, false)
        model.finishPart(last)
        XCTAssertEqual(model.state.task(task.id)?.isDone, true)
    }
    private func at(_ minute: Int) -> Date {
        DayMath.at(minute: minute, on: Date(timeIntervalSince1970: 1_900_000_000))
    }
    private var window: Interval { Interval(start: at(1080), end: at(1200)) }
    private func candidate(minutes: Int = 30, fixed: Int? = nil) -> Candidate {
        Candidate(taskID: UUID(), title: "اختبار", minutes: minutes, preferredMinute: fixed,
                  isFixed: fixed != nil, travelBefore: 0, travelAfter: 0,
                  duringTravel: false, hostsOthers: false, atDayEnd: false,
                  priority: .normal, colorIndex: 0, order: 0)
    }
    func testFixedOutsideWindowIsNotMoved() {
        let task = candidate(fixed: 1020)
        let r = Scheduler.distribute([task], window: window, busy: [], gap: 0)
        XCTAssertTrue(r.placed.isEmpty)
        XCTAssertEqual(r.unplaced.map(\.taskID), [task.taskID])
        XCTAssertNotNil(r.reasons[task.taskID])
    }
    func testFixedCannotCrossBedtime() {
        XCTAssertTrue(Scheduler.distribute([candidate(minutes: 60, fixed: 1185)], window: window, busy: [], gap: 0).placed.isEmpty)
    }
    func testFixedRespectsCurrentTime() {
        XCTAssertTrue(Scheduler.distribute([candidate(fixed: 1095)], window: window, busy: [], gap: 0, notBefore: at(1140)).placed.isEmpty)
    }
    func testFixedChecksTravelAndPrayer() {
        var task = candidate(fixed: 1110)
        task.travelBefore = 20
        let r = Scheduler.distribute([task], window: window, busy: [Interval(start: at(1085), end: at(1100))], gap: 0)
        XCTAssertTrue(r.placed.isEmpty)
        task.travelBefore = 45
        XCTAssertTrue(Scheduler.distribute([task], window: window, busy: [], gap: 0).placed.isEmpty)
    }
    func testConflictingFixedAppointmentsStayUnscheduled() {
        let tasks = [candidate(minutes: 60, fixed: 1080), candidate(fixed: 1110)]
        let r = Scheduler.distribute(tasks, window: window, busy: [], gap: 0)
        XCTAssertEqual(r.placed.count, 1)
        XCTAssertEqual(r.unplaced.map(\.taskID), [tasks[1].taskID])
    }
    func testFragmentedTimeDoesNotPromiseFit() {
        let busy = [Interval(start: at(1120), end: at(1140))]
        XCTAssertEqual(Scheduler.freeMinutes(in: window, busy: busy), 100)
        XCTAssertEqual(Scheduler.distribute([candidate(minutes: 90)], window: window, busy: busy, gap: 0).unplaced.count, 1)
    }
    func testEndOfDayTaskCannotBePutInPast() {
        var task = candidate()
        task.atDayEnd = true
        let r = Scheduler.distribute([task], window: window, busy: [Interval(start: at(1140), end: at(1200))], gap: 0, notBefore: at(1140))
        XCTAssertTrue(r.placed.isEmpty)
    }
    func testGuestCanUseRemainingTimeInOngoingHost() {
        var task = candidate(minutes: 20)
        task.duringTravel = true
        let host = Interval(start: at(1080), end: at(1140))
        let r = Scheduler.distribute([task], window: host, busy: [host], existingTravel: [host], gap: 0, notBefore: at(1110))
        XCTAssertEqual(r.placed.first?.start, at(1110))
        XCTAssertTrue(r.unplaced.isEmpty)
    }
    func testGuestsDoNotOverlapEachOther() {
        var first = candidate(minutes: 40)
        first.duringTravel = true
        var second = candidate(minutes: 40)
        second.duringTravel = true
        let host = Interval(start: at(1080), end: at(1140))
        let r = Scheduler.distribute([first, second], window: host, busy: [host], existingTravel: [host], gap: 0)
        XCTAssertEqual(r.placed.count, 1)
        XCTAssertEqual(r.unplaced.count, 1)
    }
    func testCrossMidnightFixedAppointment() {
        let overnight = Interval(start: at(1380), end: DayMath.addDays(1, to: at(60)))
        let r = Scheduler.distribute([candidate(fixed: 15)], window: overnight, busy: [], gap: 0)
        XCTAssertEqual(r.placed.first?.start, DayMath.addDays(1, to: at(15)))
    }
    @MainActor private func fixture() -> (AppModel, TaskItem, PlannedBlock) {
        var state = AppState.initial()
        state.settings.prayer.enabled = false
        let task = state.addTask(title: "المهمة", listID: nil, minutes: 30, toToday: false)
        let block = PlannedBlock(taskID: task.id, title: task.title, start: at(1110), minutes: 30, colorIndex: 0)
        var plan = DayPlan(dayKey: DayMath.dayKey(at(1080)), start: at(1080), end: at(1320))
        plan.blocks = [block]
        state.plan = plan
        return (AppModel(initialState: state, persists: false), task, block)
    }
    @MainActor func testUndoPreservesInterveningTaskAndTitleEdit() async {
        let (model, task, block) = fixture()
        model.complete(task.id)
        model.update { s in
            _ = s.addTask(title: "إضافة لاحقة", listID: nil, minutes: 15, toToday: false)
            s.tasks[0].title = "عنوان معدل"
        }
        model.performUndo()
        XCTAssertEqual(model.state.tasks.count, 2)
        XCTAssertEqual(model.state.task(task.id)?.title, "عنوان معدل")
        XCTAssertEqual(model.state.task(task.id)?.isDone, false)
        XCTAssertEqual(model.plan?.blocks.first?.start, block.start)
        XCTAssertEqual(model.plan?.blocks.first?.title, "عنوان معدل")
    }
    @MainActor func testUndoDoesNotResurrectDeletedTask() async {
        let (model, task, _) = fixture()
        model.complete(task.id)
        model.deleteTask(task.id)
        model.performUndo()
        XCTAssertNil(model.state.task(task.id))
    }
    @MainActor func testShorteningWindowReturnsTaskToTray() async {
        let (model, task, _) = fixture()
        model.setWindow(start: at(1080), end: at(1120))
        XCTAssertTrue(model.plan?.blocks.isEmpty == true)
        XCTAssertTrue(model.plan?.tray.contains(task.id) == true)
        XCTAssertNotNil(model.plan?.trayReasons[task.id.uuidString])
    }
    @MainActor func testInvalidManualMoveDoesNotChangePlan() async {
        let (model, _, block) = fixture()
        let previous = model.plan
        XCTAssertFalse(model.retime(block.id, start: at(1310), minutes: 30))
        XCTAssertEqual(model.plan, previous)
        XCTAssertNotNil(model.notice)
    }
    @MainActor func testManualMoveAllowsOverlapWithoutTravelFlag() async {
        let (model, _, block) = fixture()
        model.update { s in
            let other = s.addTask(title: "مشي", listID: nil, minutes: 60, toToday: false)
            s.plan?.blocks.append(PlannedBlock(taskID: other.id, title: other.title, start: at(1200), minutes: 60, colorIndex: 0))
        }
        XCTAssertTrue(model.retime(block.id, start: at(1215), minutes: 30))
        XCTAssertEqual(model.plan?.blocks.first(where: { $0.id == block.id })?.start, at(1215))
        XCTAssertNil(model.notice)
        XCTAssertNotNil(model.manualFeedback)
    }
    @MainActor func testManualTrayPlacementCanMoveFixedAppointmentAndOverlap() async {
        let (model, _, block) = fixture()
        var fixedID = UUID()
        model.update { s in
            var fixed = s.addTask(title: "موعد", listID: nil, minutes: 30, toToday: true)
            fixed.isFixed = true
            fixed.preferredMinute = 1200
            fixedID = fixed.id
            s.tasks[s.tasks.count - 1] = fixed
        }
        XCTAssertTrue(model.placeFromTray(fixedID, at: block.start))
        XCTAssertEqual(model.plan?.blocks.first(where: { $0.taskID == fixedID })?.start, block.start)
        XCTAssertFalse(model.plan?.tray.contains(fixedID) ?? true)
        XCTAssertNil(model.notice)
    }
    @MainActor func testDraftCancelDoesNotChangeParent() async {
        let (parent, task, _) = fixture()
        let draft = AppModel(initialState: parent.state, persists: false)
        draft.complete(task.id)
        draft.update { _ = $0.addTask(title: "مسودة", listID: nil, minutes: nil, toToday: false) }
        XCTAssertEqual(parent.state.tasks.count, 1)
        XCTAssertEqual(parent.state.task(task.id)?.isDone, false)
    }
    @MainActor func testStaleDraftDoesNotOverwriteNewTask() async {
        let (parent, _, _) = fixture()
        let baseline = parent.state
        parent.update { _ = $0.addTask(title: "تغيير لاحق", listID: nil, minutes: nil, toToday: false) }
        XCTAssertFalse(parent.adoptDraft(baseline, baseline: baseline))
        XCTAssertEqual(parent.state.tasks.count, 2)
    }
    @MainActor func testDraftCanBeAdoptedWhenUnchanged() async {
        let (parent, task, _) = fixture()
        let baseline = parent.state
        let draft = AppModel(initialState: baseline, persists: false)
        draft.complete(task.id)
        XCTAssertTrue(parent.adoptDraft(draft.state, baseline: baseline))
        XCTAssertEqual(parent.state.task(task.id)?.isDone, true)
    }
    @MainActor func testDraftAdoptedWhenSameDataWasReloaded() async throws {
        // Sets and UUID-keyed dictionaries encode in hash order; two separately
        // decoded copies of the same state must still count as unchanged.
        var state = AppState.initial()
        state.settings.prayer.enabled = false
        let task = state.addTask(title: "المهمة", listID: nil, minutes: 30, toToday: false)
        var plan = DayPlan(dayKey: DayMath.dayKey(at(1080)), start: at(1080), end: at(1320))
        plan.completedRoutines = Set((0..<20).map { "routine-\($0)" })
        plan.minimumTasks = Set((0..<20).map { _ in UUID() })
        plan.deferred = Dictionary(uniqueKeysWithValues: (0..<20).map { _ in (UUID(), DayDeferral(label: "لاحقًا", minutes: 10)) })
        state.plan = plan
        state.personal.deferredUntil = Dictionary(uniqueKeysWithValues: (0..<20).map { _ in (UUID(), "2030-01-01") })
        let data = try JSONEncoder().encode(state)
        let reloaded = try JSONDecoder().decode(AppState.self, from: data)
        let baseline = try JSONDecoder().decode(AppState.self, from: data)
        let parent = AppModel(initialState: reloaded, persists: false)
        let draft = AppModel(initialState: baseline, persists: false)
        draft.complete(task.id)
        XCTAssertTrue(parent.adoptDraft(draft.state, baseline: baseline))
        XCTAssertNil(parent.notice)
        XCTAssertEqual(parent.state.task(task.id)?.isDone, true)
    }
    @MainActor func testTaskEditsRequireExplicitApplyToToday() async {
        let (model, original, block) = fixture()
        var task = original
        task.duration = 45
        model.saveTask(task)
        XCTAssertEqual(model.plan?.blocks.first?.minutes, block.minutes)
        model.saveTask(task, applyToToday: true)
        XCTAssertEqual(model.plan?.blocks.first?.minutes, 45)
    }
    @MainActor func testReplanKeepsRunningTaskAndMovesOverdueTask() async {
        let (model, task, block) = fixture()
        var overdueID = UUID()
        model.update { s in
            let overdue = s.addTask(title: "متأخرة", listID: nil, minutes: 15, toToday: false)
            overdueID = overdue.id
            s.plan?.blocks.append(PlannedBlock(taskID: overdue.id, title: overdue.title, start: at(1080), minutes: 15, colorIndex: 0))
        }
        model.replanRemaining(now: at(1120))
        XCTAssertEqual(model.plan?.blocks.first(where: { $0.taskID == task.id })?.start, block.start)
        let moved = model.plan?.blocks.first(where: { $0.taskID == overdueID })
        XCTAssertNotNil(moved)
        XCTAssertTrue((moved?.start ?? at(0)) >= at(1140))
    }
    @MainActor func testHistoryRestoresPlanWithoutUndoingCompletion() async {
        let (model, task, _) = fixture()
        let original = model.plan
        model.startDay(start: at(1080), end: at(1200), picked: [task.id], minutes: [:])
        XCTAssertEqual(model.state.previousPlan, original)
        model.complete(task.id)
        model.restorePreviousPlan()
        XCTAssertTrue(model.plan?.blocks.isEmpty == true)
        XCTAssertEqual(model.state.task(task.id)?.isDone, true)
    }
    func testOlderStateDecodesWithNewFields() throws {
        var state = AppState.initial()
        state.plan = DayPlan(dayKey: "2030-03-17", start: at(1080), end: at(1200))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        json["previousPlan"] = nil
        json["version"] = 5
        var plan = try XCTUnwrap(json["plan"] as? [String: Any])
        plan["id"] = nil
        plan["trayReasons"] = nil
        json["plan"] = plan
        var decoded = try JSONDecoder().decode(AppState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.previousPlan)
        XCTAssertTrue(decoded.plan?.trayReasons.isEmpty == true)
        XCTAssertTrue(decoded.migrate())
        XCTAssertEqual(decoded.version, 8)
    }

    func testTravelQasrAndJamCombinesSlotsAndRemovesMosqueIqamaDelay() throws {
        var settings = AppSettings()
        TravelPreset.applyPhuket2026(to: &settings)
        let day = try XCTUnwrap(DayMath.date(forKey: "2026-12-13")) // الأحد في بوكيت
        let adhan = PrayerCalculator.times(on: day, settings: settings.prayer)
        let slots = PrayerCalculator.daySlots(on: day, settings: settings.prayer, travel: settings.travel)

        // الفجر + (الظهر والعصر تقديم) + (المغرب والعشاء تأخير) = ٣ مواقيت
        XCTAssertEqual(slots.count, 3)
        XCTAssertEqual(slots[0].name, .fajr)
        XCTAssertEqual(slots[0].iqama, adhan[.fajr])
        XCTAssertFalse(slots[0].isQasr)

        XCTAssertEqual(slots[1].name, .dhuhr)
        XCTAssertEqual(slots[1].secondaryName, .asr)
        XCTAssertEqual(slots[1].combineMode, .taqdeem)
        XCTAssertEqual(slots[1].iqama, adhan[.dhuhr])
        XCTAssertTrue(slots[1].isQasr)

        XCTAssertEqual(slots[2].name, .isha)
        XCTAssertEqual(slots[2].secondaryName, .maghrib)
        XCTAssertEqual(slots[2].combineMode, .takheer)
        XCTAssertEqual(slots[2].iqama, adhan[.isha])
        XCTAssertTrue(slots[2].isQasr)
        XCTAssertNotNil(slots[2].start(for: .witr))

        // تخصيص يوم واحد: الظهر والعصر تأخير، والمغرب والعشاء تقديم
        settings.travel.prayer.setDayOverride(dayKey: "2026-12-13", dhuhrAsr: .takheer, maghribIsha: .taqdeem)
        let custom = PrayerCalculator.daySlots(on: day, settings: settings.prayer, travel: settings.travel)
        XCTAssertEqual(custom.count, 3)
        XCTAssertEqual(custom[1].name, .asr)
        XCTAssertEqual(custom[1].secondaryName, .dhuhr)
        XCTAssertEqual(custom[1].iqama, adhan[.asr])
        XCTAssertEqual(custom[2].name, .maghrib)
        XCTAssertEqual(custom[2].secondaryName, .isha)
        XCTAssertEqual(custom[2].iqama, adhan[.maghrib])
        XCTAssertNotNil(custom[2].start(for: .witr))
    }

    func testTravelFridaySkipsJumuahUnlessOptedIn() throws {
        var settings = AppSettings()
        TravelPreset.applyPhuket2026(to: &settings)
        let friday = try XCTUnwrap(DayMath.date(forKey: "2026-12-18")) // الجمعة يوم العودة

        let defaultSlots = PrayerCalculator.daySlots(on: friday, settings: settings.prayer, travel: settings.travel)
        XCTAssertFalse(defaultSlots.contains(where: \.isJumuah))
        XCTAssertEqual(defaultSlots.count, 3)

        settings.travel.prayer.jumuahInTravel = true
        let jumuahSlots = PrayerCalculator.daySlots(on: friday, settings: settings.prayer, travel: settings.travel)
        XCTAssertTrue(jumuahSlots.contains(where: \.isJumuah))
        XCTAssertTrue(jumuahSlots.contains(where: { $0.name == .asr && $0.secondaryName == nil && $0.isQasr }))
    }

    func testTravelAlarmsSuppressMergedPrayersAndKeepWitr() throws {
        var state = AppState.initial()
        TravelPreset.applyPhuket2026(to: &state.settings)
        state.settings.travel.prayer.dhuhrAsr = .taqdeem
        state.settings.travel.prayer.maghribIsha = .taqdeem
        let day = try XCTUnwrap(DayMath.date(forKey: "2026-12-13"))

        let asrDates = RoutineAlarmAnchor.prayer(.asr, .iqama).dates(after: day, days: 2, state: state)
        XCTAssertTrue(asrDates.isEmpty)

        let dhuhrDates = RoutineAlarmAnchor.prayer(.dhuhr, .iqama).dates(after: day, days: 2, state: state)
        XCTAssertEqual(dhuhrDates.count, 2)

        let witrDates = RoutineAlarmAnchor.prayer(.isha, .witr).dates(after: day, days: 2, state: state)
        XCTAssertEqual(witrDates.count, 2)
    }

    func testDeferredEntryRemindersOnlyAppearForTakheerWhenEnabled() throws {
        var settings = AppSettings()
        TravelPreset.applyPhuket2026(to: &settings)
        let day = try XCTUnwrap(DayMath.date(forKey: "2026-12-13"))
        let end = DayMath.addDays(1, to: day)

        XCTAssertTrue(PrayerCalculator.deferredEntryReminders(from: day, to: end, settings: settings.prayer, travel: settings.travel).isEmpty)

        settings.travel.prayer.remindDeferredEntry = true
        let reminders = PrayerCalculator.deferredEntryReminders(from: day, to: end, settings: settings.prayer, travel: settings.travel)
        // في الإعداد الافتراضي لبوكيت: المغرب والعشاء جمع تأخير، والظهر والعصر تقديم
        XCTAssertEqual(reminders.count, 1)
        XCTAssertTrue(reminders[0].title.contains("المغرب"))
    }

    @MainActor func testPhuketPresetSavesAndRestoresHomeSettingsCleanly() {
        let model = AppModel(initialState: AppState.initial(), persists: false)
        XCTAssertEqual(model.state.settings.prayer.placeName, "جدة")
        XCTAssertEqual(model.state.settings.prayer.method, .ummAlQura)

        model.activatePhuketTrip()
        XCTAssertTrue(model.state.settings.travel.isActive)
        XCTAssertEqual(model.state.settings.prayer.placeName, "بوكيت")
        XCTAssertEqual(model.state.settings.prayer.method, .mwl)
        XCTAssertEqual(model.state.settings.travel.endDayKey, "2026-12-18")
        XCTAssertFalse(model.state.settings.travel.stopsForDay("2026-12-18").isEmpty)
        XCTAssertEqual(model.state.settings.travel.homeSnapshot?.placeName, "جدة")

        model.setTravelActive(false)
        XCTAssertFalse(model.state.settings.travel.isActive)
        XCTAssertEqual(model.state.settings.prayer.placeName, "جدة")
        XCTAssertEqual(model.state.settings.prayer.method, .ummAlQura)
        XCTAssertNil(model.state.settings.travel.homeSnapshot)
    }

    func testMinimumHabitPreservesContinuityStreakAndRecordsUsedMinimum() throws {
        var state = AppState.initial()
        let dailyID = try XCTUnwrap(state.listID(.daily))
        var task = state.addTask(title: "قراءة", listID: dailyID, minutes: 30, toToday: false)
        task.minimumTitle = "صفحة واحدة"
        task.minimumDuration = 5
        state.tasks[0] = task

        let today = try XCTUnwrap(DayMath.date(forKey: "2026-12-12"))
        let day1 = DayMath.dayKey(DayMath.addDays(-2, to: today))
        let day2 = DayMath.dayKey(DayMath.addDays(-1, to: today))
        let day3 = DayMath.dayKey(today)

        state.complete(taskID: task.id, dayKey: day1, usedMinimum: false)
        state.complete(taskID: task.id, dayKey: day2, usedMinimum: true)
        state.complete(taskID: task.id, dayKey: day3, usedMinimum: true)

        let stats = state.continuity(for: task.id, asOf: today)
        XCTAssertEqual(stats.currentStreak, 3)
        XCTAssertEqual(stats.activeInLast7Days, 3)
        XCTAssertEqual(stats.minimumDaysInLast7, 2)
        XCTAssertTrue(stats.doneToday)
        XCTAssertEqual(state.outcomes[day3]?[task.id.uuidString]?.statusLabel, "أقل القليل")
    }

    @MainActor func testMinimumHabitUndoWithoutActivePlan() throws {
        var state = AppState.initial()
        let dailyID = try XCTUnwrap(state.listID(.daily))
        let task = state.addTask(title: "مشي", listID: dailyID, minutes: 45, toToday: false)
        let model = AppModel(initialState: state, persists: false)

        XCTAssertNil(model.plan)
        model.complete(task.id, usedMinimum: true)
        XCTAssertTrue(model.state.continuity(for: task.id).doneToday)
        XCTAssertEqual(model.state.outcomes[model.state.activeDayKey]?[task.id.uuidString]?.usedMinimum, true)

        model.performUndo()
        XCTAssertFalse(model.state.continuity(for: task.id).doneToday)
    }

    func testOlderV6StateDecodesWithTravelAndMinimumDefaults() throws {
        var state = AppState.initial()
        let task = state.addTask(title: "قراءة", listID: state.listID(.daily), minutes: 30, toToday: false)
        state.recordOutcome(task.id, day: "2026-12-12", level: nil, usedMinimum: true)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        var settings = try XCTUnwrap(json["settings"] as? [String: Any])
        settings["travel"] = nil
        json["settings"] = settings
        var tasks = try XCTUnwrap(json["tasks"] as? [[String: Any]])
        tasks[0]["minimumTitle"] = nil
        tasks[0]["minimumDuration"] = nil
        tasks[0]["pauseInTravel"] = nil
        json["tasks"] = tasks

        let decoded = try JSONDecoder().decode(AppState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(decoded.settings.travel.isActive)
        XCTAssertEqual(decoded.tasks.first?.minimumTitle, "")
        XCTAssertNil(decoded.tasks.first?.minimumDuration)
        XCTAssertEqual(decoded.tasks.first?.pauseInTravel, false)
        XCTAssertEqual(decoded.resolvedMinimumDuration(of: try XCTUnwrap(decoded.tasks.first)), 10)
    }

    func testUpgradeOrdersDailyListLogicallyOnceAndKeepsOtherLists() throws {
        var state = AppState.initial()
        state.tasks = []
        state.version = 6
        let daily = try XCTUnwrap(state.listID(.daily)), week = try XCTUnwrap(state.listID(.week))
        let titles = ["الاتصال بصديق", "مشي عشرة آلاف خطوة", "القراءة مع زوجتي", "إجراء تجارب الذكاء الاصطناعي",
                      "الاستماع لبودكاست النماذج التشغيلية", "قراءة كتاب الداء والدواء", "الاستماع لمحاضرة موطا مالك",
                      "قراءة جزء من القرآن", "إلقاء الدرس على الأهل", "تسجيل الوزن اليومي", "تحديد الوجبات الصحية"]
        for (i, title) in titles.enumerated() {
            var task = TaskItem(title: title, listID: daily, recurrence: Recurrence(kind: .daily))
            task.createdAt = Date(timeIntervalSince1970: Double(i))
            state.tasks.append(task)
        }
        var older = TaskItem(title: "عادية", listID: week)
        older.createdAt = Date(timeIntervalSince1970: 1)
        var urgent = TaskItem(title: "مهمة", listID: week, priority: .high)
        urgent.createdAt = Date(timeIntervalSince1970: 2)
        state.tasks += [older, urgent]

        XCTAssertTrue(state.migrate())
        XCTAssertEqual(state.version, 8)
        XCTAssertEqual(state.openTasks(in: daily).map(\.title), [
            "تسجيل الوزن اليومي", "تحديد الوجبات الصحية", "قراءة جزء من القرآن", "قراءة كتاب الداء والدواء",
            "الاستماع لمحاضرة موطا مالك", "الاستماع لبودكاست النماذج التشغيلية", "إجراء تجارب الذكاء الاصطناعي",
            "مشي عشرة آلاف خطوة", "القراءة مع زوجتي", "إلقاء الدرس على الأهل", "الاتصال بصديق"])
        XCTAssertEqual(state.openTasks(in: week).map(\.title), ["مهمة", "عادية"])

        let manual = Array(state.openTasks(in: daily).map(\.id).reversed())
        state.reorderTasks(in: daily, to: manual)
        XCTAssertFalse(state.migrate())
        let saved = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(saved.openTasks(in: daily).map(\.id), manual)
        XCTAssertEqual(saved.openTasks(in: week).map(\.title), ["مهمة", "عادية"])
        XCTAssertEqual(saved.tasks.count, titles.count + 2)
    }
}
