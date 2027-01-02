import XCTest
@testable import Yawmi

final class YawmiReviewTests: XCTestCase {
    private func sample() -> (AppState, [TaskItem]) {
        var state = AppState.initial()
        let daily = state.listID(.daily), week = state.listID(.week)
        let tasks = [("الوزن", daily), ("القرآن", daily), ("المشي", daily), ("التقرير", week)]
            .map { state.addTask(title: $0.0, listID: $0.1, minutes: 30, toToday: false) }
        return (state, tasks)
    }

    private func wrap(_ body: String) -> String { "# يومي\n\(body)\n# نهاية يومي" }
    private func code(_ id: UUID) -> String { "[#\(ReviewText.hex(id))]" }

    func testUntouchedExportChangesNothing() throws {
        var (state, tasks) = sample()
        let i = try XCTUnwrap(state.tasks.firstIndex { $0.id == tasks[3].id })
        state.tasks[i].title = "تقرير | الربع\nالأول"
        state.tasks[i].notes = "سطر\nثانٍ | ثالث"
        state.tasks[i].preferredMinute = 545
        state.tasks[i].isFixed = true
        state.tasks[i].priority = .high
        state.tasks[i].recurrence = Recurrence(kind: .weekdays, weekdays: [3, 1])
        state.tasks[i].minimumTitle = "صفحة"
        state.tasks[i].minimumDuration = 5
        state.tasks[0].recurrence = Recurrence(kind: .monthly, dayOfMonth: 15)
        state.tasks[1].recurrence = Recurrence()
        state.tasks[2].recurrence = Recurrence(kind: .interval, interval: 3)
        state.goals = [Goal(title: "ختمة", unit: "جزء", target: 30, dueDay: "2099-01-01", baseline: 4, taskID: tasks[2].id)]
        state.trackDaily(tasks[2])
        state.accountability.items[0].note = "في المسجد"
        let now = Date()
        state.plan = DayPlan(dayKey: DayMath.dayKey(now), start: now, end: now.addingTimeInterval(3600), tray: [tasks[2].id])
        let result = ReviewText.apply("مقدمة\n" + ReviewText.export(state) + "\n- كلام بعد النهاية", to: state)
        XCTAssertEqual(result.changes, [])
        XCTAssertEqual(result.problems, [])
        XCTAssertEqual(result.state, state)
    }

    func testEditMoveDeleteAddKeepIdentityAndLeaveTheRest() throws {
        let (state, tasks) = sample()
        let result = ReviewText.apply(wrap("""
        # القوائم
        ## كل يوم
        - \(code(tasks[1].id)) قراءة جزء | المدة ٤٥ | الوقت 21:00
        - حذف \(code(tasks[2].id)) المشي
        - \(code(tasks[3].id)) التقرير
        ## مشروع البيت
        - حذف الصور القديمة | المدة بلا | التكرار الأحد، الثلاثاء
        """), to: state)
        XCTAssertEqual(result.problems, [])
        let s = result.state
        let edited = try XCTUnwrap(s.task(tasks[1].id))
        XCTAssertEqual(edited.title, "قراءة جزء")
        XCTAssertEqual(edited.duration, 45)
        XCTAssertEqual(edited.preferredMinute, 1260)
        XCTAssertNil(s.task(tasks[2].id))
        XCTAssertEqual(s.task(tasks[3].id)?.listID, s.listID(.daily))
        XCTAssertEqual(s.task(tasks[3].id)?.recurrence.kind, .daily)
        XCTAssertEqual(s.task(tasks[0].id), state.task(tasks[0].id))
        let daily = try XCTUnwrap(s.listID(.daily))
        XCTAssertEqual(s.openTasks(in: daily).map(\.id), [tasks[0].id, tasks[1].id, tasks[3].id])
        let added = try XCTUnwrap(s.tasks.first { $0.title == "حذف الصور القديمة" })
        XCTAssertEqual(added.recurrence.weekdays, [1, 3])
        XCTAssertEqual(s.list(added.listID)?.name, "مشروع البيت")
        XCTAssertEqual(result.changes.map(\.kind), [.edit, .delete, .move, .add, .add])
    }

    func testReorderAndInsertOnlyAffectMentionedPositions() throws {
        let (state, tasks) = sample()
        let result = ReviewText.apply(wrap("""
        ## كل يوم
        - \(code(tasks[2].id)) المشي
        - جديدة
        - \(code(tasks[0].id)) الوزن
        """), to: state)
        let daily = try XCTUnwrap(result.state.listID(.daily))
        XCTAssertEqual(result.state.openTasks(in: daily).map(\.title), ["المشي", "جديدة", "القرآن", "الوزن"])
        XCTAssertTrue(result.changes.contains { $0.kind == .order })
    }

    func testBadLinesAreReportedAndNotPartlyApplied() {
        let (state, tasks) = sample()
        let result = ReviewText.apply(wrap("""
        # القوائم
        ## كل يوم
        - \(code(tasks[0].id)) اسم آخر | المدة طويلة
        - [#ffffffffffff] مجهولة
        - حذف: القرآن
        - \(code(tasks[1].id)) القرآن
        - \(code(tasks[1].id)) مكرر
        ## [#ffffffffffff] قائمة مجهولة
        - لا تضعني في مكان آخر
        # قسم غريب
        - ولا أنا
        """), to: state)
        XCTAssertEqual(result.problems.count, 8)
        XCTAssertEqual(result.changes, [])
        XCTAssertEqual(result.state, state)
    }

    func testDeletingListMovesItsTasksAndStandardListsStay() throws {
        var (state, _) = sample()
        let list = TaskList(name: "عمل", kind: .custom, sortIndex: 9)
        state.lists.append(list)
        let task = state.addTask(title: "بند", listID: list.id, minutes: nil, toToday: false)
        let daily = try XCTUnwrap(state.listID(.daily))
        let week = try XCTUnwrap(state.listID(.week)), later = try XCTUnwrap(state.listID(.later))
        let result = ReviewText.apply(wrap("""
        ## حذف \(code(list.id)) عمل
        ## حذف \(code(daily)) كل يوم
        ## حذف \(code(week)) هذا الأسبوع
        ## حذف \(code(later)) لاحقًا
        """), to: state)
        XCTAssertNil(result.state.list(list.id))
        // «كل يوم» تُحذف بطلب المستخدم، و«هذا الأسبوع» و«لاحقًا» أساسيتان
        XCTAssertNil(result.state.list(daily))
        XCTAssertNotNil(result.state.list(week))
        XCTAssertNotNil(result.state.list(later))
        XCTAssertEqual(result.state.task(task.id)?.listID, state.listID(.week))
        XCTAssertEqual(result.problems.count, 2)
    }

    func testGoalsAndAccountability() throws {
        var (state, tasks) = sample()
        let goal = Goal(title: "ختمة", unit: "جزء", target: 30, dueDay: "2099-01-01")
        state.goals = [goal]
        let items = state.accountability.active
        let result = ReviewText.apply(wrap("""
        # الأهداف
        - مشي يومي | المستهدف 1 مرة يوميًا | العادة \(code(tasks[2].id))
        - \(code(goal.id)) ختم القرآن | المستهدف 60 حزب | الموعد 2099-02-01 | وصلت 14
        - ناقص | المستهدف 5
        # المحاسبة
        - \(code(items[1].id)) غداء خفيف | المعيار بلا سكر
        - حذف \(code(items[3].id)) سناك
        - النوم قبل ١١ | تمت
        """), to: state)
        XCTAssertEqual(result.problems.count, 1)
        let s = result.state
        XCTAssertEqual(s.goals.map(\.title), ["مشي يومي", "ختم القرآن"])
        XCTAssertEqual(s.goals.first?.taskID, tasks[2].id)
        let updated = try XCTUnwrap(s.goal(goal.id))
        XCTAssertEqual(updated.target, 60)
        XCTAssertEqual(updated.unit, "حزب")
        XCTAssertEqual(updated.dueDay, "2099-02-01")
        XCTAssertEqual(s.pace(of: updated).done, 14, accuracy: 0.001)
        XCTAssertEqual(s.accountability.active.map(\.title), ["الصلوات الخمس في وقتها", "غداء خفيف", "النوم قبل ١١", "عشاء صحي", "الخشوع في صلاتي المغرب والعشاء"])
        XCTAssertEqual(s.accountability.active[1].note, "بلا سكر")
        XCTAssertTrue(s.accountability.items.contains { $0.id == items[3].id && $0.isDeleted })
        XCTAssertTrue(s.accountability.isMarked(s.accountability.active[2].id, on: Accountability.key(0, now: Date())))
    }

    func testOldFormatsStillWorkWithoutDuplicates() {
        let text = "## العمل\n- [ ] كتابة تقرير [مدة ٣٥ د]\n- [x] راجع الملف"
        let first = ReviewText.apply(text, to: .initial())
        XCTAssertEqual(first.problems, [])
        XCTAssertEqual(first.state.tasks.map(\.title), ["كتابة تقرير", "راجع الملف"])
        XCTAssertEqual(first.state.tasks.first?.duration, 35)
        XCTAssertEqual(first.state.tasks.last?.isDone, true)
        XCTAssertEqual(ReviewText.apply(text, to: first.state).changes, [])

        var state = AppState.initial()
        state.goals = [Goal(title: "ختم القرآن", unit: "جزء", target: 30, dueDay: "2099-01-01")]
        let quick = ReviewText.apply("القرآن +2", to: state)
        XCTAssertEqual(quick.state.goals[0].entries.map(\.amount), [2])
    }

    @MainActor func testApplyCanBeUndone() {
        let (state, tasks) = sample()
        let model = AppModel(initialState: state, persists: false)
        model.applyReview(wrap("## كل يوم\n- حذف \(code(tasks[0].id)) الوزن"))
        XCTAssertNil(model.state.task(tasks[0].id))
        model.undoReview()
        XCTAssertEqual(model.state, state)
        XCTAssertNil(model.reviewBackup)
    }
}
