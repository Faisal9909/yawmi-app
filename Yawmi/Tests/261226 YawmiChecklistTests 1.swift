import XCTest
@testable import Yawmi

final class YawmiChecklistTests: XCTestCase {
    private let day = DayMath.date(forKey: "2026-12-26")!
    private func at(_ minute: Int) -> Date { DayMath.at(minute: minute, on: day) }

    /// خط طول يوافق منطقة الجهاز، فتقع الصلوات في ساعاتها المعتادة أينما جرى الاختبار
    private var longitude: Double { Double(TimeZone.current.secondsFromGMT(for: day)) / 240 }

    /// خطة من ٥:٣٠ م إلى ١:٠٠ ص، مهمة كل نصف ساعة
    private func state(tasks count: Int, recurring: Bool = false) -> (AppState, [UUID]) {
        var state = AppState.initial()
        state.settings.prayer.enabled = false
        state.settings.sleepRemembranceTiming = .off
        state.accountability.items = []
        var plan = DayPlan(dayKey: "2026-12-26", start: at(1050), end: at(1500))
        var ids: [UUID] = []
        for i in 0..<count {
            let task = state.addTask(title: "مهمة \(i)", listID: state.listID(recurring ? .daily : .week), minutes: 30, toToday: false)
            plan.blocks.append(PlannedBlock(taskID: task.id, title: task.title, start: at(1050 + i * 30), minutes: 30))
            ids.append(task.id)
        }
        state.plan = plan
        return (state, ids)
    }

    private func ids(_ state: AppState, at date: Date, routines: Bool = false) -> [UUID?] {
        state.pendingChecklist(at: date, includeRoutines: routines).map(\.taskID)
    }

    func testOverdueStaysFirstUntilChecked() {
        var (s, tasks) = state(tasks: 3)
        let now = at(1085) // انتهت الأولى وبدأت الثانية
        XCTAssertEqual(ids(s, at: now), tasks)
        let items = s.pendingChecklist(at: now, includeRoutines: false)
        XCTAssertEqual(items.map { $0.isOverdue(at: now) }, [true, false, false])
        // قبل نهاية نافذة اليوم وبعدها
        XCTAssertEqual(ids(s, at: at(1499)), tasks)
        XCTAssertEqual(ids(s, at: at(1530)), tasks)
        s.complete(taskID: tasks[0], dayKey: "2026-12-26")
        XCTAssertEqual(ids(s, at: now), Array(tasks.dropFirst()))
        XCTAssertEqual(s.finishedChecklist(at: now).map(\.taskID), [tasks[0]])
    }

    func testOverdueLongTaskComesBeforeRunningAndUntimedComesLast() {
        var (s, tasks) = state(tasks: 2)
        s.plan?.blocks[0].minutes = 120
        let tray = s.addTask(title: "بلا وقت", listID: s.listID(.week), minutes: nil, toToday: false)
        s.plan?.tray = [tray.id]
        XCTAssertEqual(ids(s, at: at(1120)), [tasks[1], tasks[0], tray.id])
    }

    func testSplitTaskAppearsOnceWithItsComingPart() {
        var (s, tasks) = state(tasks: 1)
        s.plan?.blocks.append(PlannedBlock(taskID: tasks[0], title: "مهمة", start: at(1200), minutes: 30, part: 2))
        let items = s.pendingChecklist(at: at(1100), includeRoutines: false)
        XCTAssertEqual(items.map(\.start), [at(1200)])
        XCTAssertFalse(items[0].isOverdue(at: at(1100)))
        XCTAssertTrue(s.pendingChecklist(at: at(1240), includeRoutines: false)[0].isOverdue(at: at(1240)))
    }

    func testUncheckedRoutineStaysAndCheckedLeaves() throws {
        var (s, _) = state(tasks: 0)
        s.settings.prayer.enabled = true
        s.settings.prayer.longitude = longitude
        let late = at(1495)
        let routines = s.pendingChecklist(at: late, includeRoutines: true)
        let first = try XCTUnwrap(routines.first)
        XCTAssertEqual(routines.count, s.dailyRoutines.count)
        XCTAssertTrue(first.isOverdue(at: late))
        s.setRoutineDone(try XCTUnwrap(first.routineID), planID: s.plan!.id, done: true)
        XCTAssertFalse(s.pendingChecklist(at: late, includeRoutines: true).contains { $0.id == first.id })
    }

    func testDayEndsAtFourForRecurringOnly() {
        let four = at(24 * 60 + 240)
        let (daily, dailyIDs) = state(tasks: 2, recurring: true)
        XCTAssertEqual(daily.plan?.dayEnd, four)
        XCTAssertEqual(ids(daily, at: four.addingTimeInterval(-60)), dailyIDs)
        XCTAssertEqual(daily.checklistDay(at: four.addingTimeInterval(-60)), "2026-12-26")
        XCTAssertTrue(ids(daily, at: four).isEmpty)
        XCTAssertNil(daily.checklistDay(at: four))
        // مهمة المرة الواحدة لا تخرج إلا بالتشييك
        let (once, onceIDs) = state(tasks: 2)
        XCTAssertEqual(ids(once, at: four.addingTimeInterval(6 * 3600)), onceIDs)
        // نافذة تمتد بعد الرابعة لا تُقطع
        var long = daily
        long.plan?.end = four.addingTimeInterval(3600)
        XCTAssertEqual(long.plan?.dayEnd, four.addingTimeInterval(3600))
        // خطة تبدأ بعد منتصف الليل تنتهي في الرابعة نفسها
        XCTAssertEqual(DayPlan(dayKey: "2026-12-26", start: at(30), end: at(120)).dayEnd, at(240))
    }

    func testCheckingAfterMidnightCountsForPlanDay() {
        var (s, tasks) = state(tasks: 1, recurring: true)
        s.complete(taskID: tasks[0], dayKey: s.checklistDay(at: at(1560)))
        XCTAssertEqual(s.task(tasks[0])?.lastDoneDay, "2026-12-26")
    }

    // MARK: محاسبة اليوم

    func testAccountIsATaskUntilEveryItemIsMarked() throws {
        var (s, tasks) = state(tasks: 1)
        let items = [AccountItem(title: "غداء صحي"), AccountItem(title: "عشاء صحي")]
        s.accountability.items = items
        s.accountability.reminderEnabled = false // إيقاف التنبيه لا يلغي المهمة
        let before = s.pendingChecklist(at: at(1060), includeRoutines: false)
        XCTAssertEqual(before.map(\.isAccount), [false, true])
        XCTAssertEqual(before[1].start, at(22 * 60))
        XCTAssertFalse(before[1].isOverdue(at: at(22 * 60 + 14)))
        // تبقى فائتة بعد منتصف الليل حتى تكتمل البنود
        let late = at(24 * 60 + 30)
        s.complete(taskID: tasks[0], dayKey: "2026-12-26")
        s.accountability.toggle(items[0].id, on: "2026-12-26", now: late)
        let pending = s.pendingChecklist(at: late, includeRoutines: false)
        XCTAssertEqual(pending.map(\.isAccount), [true])
        XCTAssertTrue(pending[0].isOverdue(at: late))
        XCTAssertTrue(pending[0].title.contains("\(Fmt.num(1)) من \(Fmt.num(2))"))
        s.accountability.toggle(items[1].id, on: "2026-12-26", now: late)
        XCTAssertTrue(s.pendingChecklist(at: late, includeRoutines: false).isEmpty)
        XCTAssertTrue(s.finishedChecklist(at: late).contains { $0.isAccount && $0.done })
        // يوم الخطة انتهى فلا تعلق فيه
        s.accountability.marks = [:]
        XCTAssertTrue(s.pendingChecklist(at: at(24 * 60 + 240), includeRoutines: false).isEmpty)
    }

    func testAccountDueAfterMidnightStaysInItsDay() {
        var s = AppState.initial()
        s.accountability.reminderMinute = 60
        XCTAssertEqual(s.accountTask(at: at(1200))?.start, at(24 * 60 + 60))
        XCTAssertEqual(s.accountTask(at: at(24 * 60 + 90))?.start, at(24 * 60 + 60))
        s.accountability.items = []
        XCTAssertNil(s.accountTask(at: at(1200)))
    }

    @MainActor func testAccountLinkOpensItsList() {
        let model = AppModel(initialState: .initial(), persists: false)
        model.showQuickAdd = true
        model.handle(url: URL(string: "yawmi://account")!)
        XCTAssertEqual(model.tab, 3)
        XCTAssertEqual(model.accountFocus, 1)
        XCTAssertFalse(model.showQuickAdd)
    }

    // MARK: التنقل

    private func page(_ s: AppState, _ index: Int, size: Int = 4) -> ChecklistPage {
        ChecklistPage(s.pendingChecklist(at: at(1040), includeRoutines: false), requested: index, size: size, at: at(1040))
    }

    func testEmptyAndSinglePage() {
        let empty = page(state(tasks: 0).0, 3)
        XCTAssertEqual([empty.index, empty.count, empty.remaining, empty.next, empty.previous], [0, 1, 0, 0, 0])
        let full = page(state(tasks: 4).0, 0)
        XCTAssertEqual([full.items.count, full.count, full.remaining], [4, 1, 4])
    }

    func testPagesReachEveryItemAndWrap() {
        let (s, tasks) = state(tasks: 9)
        var seen: [UUID?] = []
        var current = page(s, 0)
        XCTAssertEqual(current.count, 3)
        XCTAssertEqual(current.previous, 2)
        for _ in 0..<3 {
            seen += current.items.map(\.taskID)
            current = page(s, current.next)
        }
        XCTAssertEqual(seen, tasks)
        XCTAssertEqual(current.index, 0)
    }

    func testCheckingLastItemOfLastPageFallsBackToPreviousPage() {
        var (s, tasks) = state(tasks: 5)
        XCTAssertEqual(page(s, 1).items.map(\.taskID), [tasks[4]])
        s.complete(taskID: tasks[4], dayKey: "2026-12-26")
        let after = page(s, 1)
        XCTAssertEqual([after.index, after.count, after.items.count], [0, 1, 4])
    }

    func testStoredPageResetsWithNewPlan() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "yawmi-pager-tests"))
        defer { defaults.removePersistentDomain(forName: "yawmi-pager-tests") }
        let plan = UUID()
        WidgetPager.setPage(2, "daily", plan: plan.uuidString, defaults: defaults)
        XCTAssertEqual(WidgetPager.page("daily", plan: plan, defaults: defaults), 2)
        XCTAssertEqual(WidgetPager.page("upcoming-1", plan: plan, defaults: defaults), 0)
        XCTAssertEqual(WidgetPager.page("daily", plan: UUID(), defaults: defaults), 0)
        XCTAssertEqual(WidgetPager.page("daily", plan: nil, defaults: defaults), 0)
    }
}
