import XCTest
@testable import Yawmi

/// تعديل جدول اليوم والإعدادات من النص
final class YawmiDayTextTests: XCTestCase {
    private let day = DayMath.date(forKey: "2099-03-10")!
    private var now: Date { at(18, 0) }
    private func at(_ hour: Int, _ minute: Int) -> Date { DayMath.at(minute: hour * 60 + minute, on: day) }
    private func wrap(_ body: String) -> String { "# يومي\n\(body)\n# نهاية يومي" }
    private func code(_ id: UUID) -> String { "[#\(ReviewText.hex(id))]" }

    /// يوم من 17:30 إلى 01:00: القراءة 18:00، وموعد 20:00 قبله تنقل، والمشي غير مجدول
    private func sample() -> (AppState, [TaskItem]) {
        var state = AppState.initial()
        state.settings.prayer.enabled = false
        let tasks = ["القراءة", "الموعد", "المشي", "الكتابة"].map { state.addTask(title: $0, listID: state.listID(.week), minutes: 30, toToday: false) }
        var plan = DayPlan(dayKey: "2099-03-10", start: at(17, 30), end: at(25, 0))
        let meeting = PlannedBlock(taskID: tasks[1].id, title: "الموعد", start: at(20, 0), minutes: 60, colorIndex: 2)
        plan.blocks = [
            PlannedBlock(taskID: tasks[0].id, title: "القراءة", start: at(18, 0), minutes: 30, colorIndex: 2),
            PlannedBlock(taskID: tasks[1].id, title: "تنقل إلى الموعد", start: at(19, 40), minutes: 20, kind: .travel, linkedTo: meeting.id, isBefore: true),
            meeting,
        ]
        plan.tray = [tasks[2].id]
        state.plan = plan
        return (state, tasks)
    }

    private func apply(_ body: String, _ state: AppState) -> ReviewText.Result { ReviewText.apply(wrap(body), to: state, now: now) }

    func testUntouchedExportWithScheduleChangesNothing() {
        var (state, _) = sample()
        state.settings.prayer.enabled = true
        let text = ReviewText.export(state, now: now)
        XCTAssertTrue(text.contains("# اليوم 2099-03-10"))
        XCTAssertTrue(text.contains("- نافذة اليوم | من 17:30 | إلى 01:00"))
        XCTAssertTrue(text.contains("(صلاة "))
        let result = ReviewText.apply(text, to: state, now: now)
        XCTAssertEqual(result.changes, [])
        XCTAssertEqual(result.problems, [])
        XCTAssertEqual(result.state, state)
        // وبلا يوم مفتوح
        state.plan = nil
        let empty = ReviewText.apply(ReviewText.export(state, now: now), to: state, now: now)
        XCTAssertEqual(empty.changes, [])
        XCTAssertEqual(empty.problems, [])
        XCTAssertNil(empty.state.plan)
    }

    func testMoveResizePlaceAndUnplace() throws {
        let (state, tasks) = sample()
        let blocks = try XCTUnwrap(state.plan?.blocks)
        let result = apply("""
        # اليوم 2099-03-10
        - \(code(blocks[2].id)) الموعد | الساعة 21:00 | المدة 45
        - \(code(blocks[1].id)) تنقل إلى الموعد | الساعة 19:40 | المدة 20
        - \(code(blocks[0].id)) القراءة | غير مجدولة
        - \(code(tasks[2].id)) المشي | الساعة 00:15
        - الكتابة | الساعة 18:30 | المدة 25
        - اتصال جديد | الساعة 23:00 | المدة 10
        """, state)
        XCTAssertEqual(result.problems, [])
        let plan = try XCTUnwrap(result.state.plan)
        func block(_ id: UUID) -> PlannedBlock? { plan.blocks.first { $0.taskID == id && !$0.isTravel } }
        XCTAssertEqual(block(tasks[1].id)?.start, at(21, 0))
        XCTAssertEqual(block(tasks[1].id)?.minutes, 45)
        // التنقل تبع موعده، وسطره القديم غير المعدّل لم يُرجعه
        XCTAssertEqual(plan.blocks.first { $0.isTravel }?.start, at(20, 40))
        XCTAssertEqual(plan.blocks.first { $0.isTravel }?.linkedTo, blocks[2].id)
        XCTAssertNil(block(tasks[0].id))
        XCTAssertEqual(plan.tray, [tasks[0].id])
        // بعد منتصف الليل من اليوم نفسه
        XCTAssertEqual(block(tasks[2].id)?.start, at(24, 15))
        XCTAssertEqual(block(tasks[3].id)?.minutes, 25)
        let added = try XCTUnwrap(result.state.tasks.first { $0.title == "اتصال جديد" })
        XCTAssertEqual(block(added.id)?.start, at(23, 0))
        // مدة القائمة لا تتغير
        XCTAssertEqual(result.state.task(tasks[1].id)?.duration, 30)
    }

    func testRemovingFromDayKeepsTaskAndDoneCompletesIt() throws {
        let (state, tasks) = sample()
        let blocks = try XCTUnwrap(state.plan?.blocks)
        let result = apply("# اليوم 2099-03-10\n- حذف \(code(blocks[2].id)) الموعد\n- حذف \(code(tasks[2].id)) المشي\n- \(code(blocks[0].id)) القراءة | تمت", state)
        XCTAssertEqual(result.problems, [])
        XCTAssertEqual(result.state.plan?.blocks, [])
        XCTAssertEqual(result.state.plan?.tray, [])
        XCTAssertNotNil(result.state.task(tasks[1].id))
        XCTAssertEqual(result.state.task(tasks[0].id)?.isDone, true)
    }

    func testWindowEvictsAndRejectsOutsideTimes() throws {
        let (state, tasks) = sample()
        let result = apply("# اليوم 2099-03-10\n- نافذة اليوم | إلى 20:30\n- \(code(tasks[2].id)) المشي | الساعة 22:00", state)
        XCTAssertEqual(result.problems.count, 1)
        let plan = try XCTUnwrap(result.state.plan)
        XCTAssertEqual(plan.end, at(20, 30))
        XCTAssertEqual(plan.start, at(17, 30))
        XCTAssertEqual(Set(plan.tray), [tasks[1].id, tasks[2].id])
        XCTAssertEqual(plan.blocks.map(\.taskID), [tasks[0].id])
    }

    func testOverlapIsReportedInPreview() {
        let (state, tasks) = sample()
        let result = apply("# اليوم 2099-03-10\n- \(code(tasks[2].id)) المشي | الساعة 20:15", state)
        XCTAssertEqual(result.changes.count, 1)
        XCTAssertTrue(result.changes[0].detail.contains("تتداخل مع مهمة أخرى"))
    }

    func testAccountabilityMovesForThisDayOnly() {
        let (state, _) = sample()
        XCTAssertTrue(ReviewText.export(state, now: now).contains("- محاسبة اليوم | الساعة 22:00"))
        let result = apply("# اليوم 2099-03-10\n- محاسبة اليوم | الساعة 00:15", state)
        XCTAssertEqual(result.problems, [])
        XCTAssertEqual(result.changes.count, 1)
        XCTAssertEqual(result.state.accountability.dueDate(at: now), at(24, 15))
        XCTAssertEqual(result.state.accountability.reminderMinute, 22 * 60)
        XCTAssertEqual(apply("# اليوم 2099-03-10\n- محاسبة اليوم | الساعة 05:00", state).problems.count, 1)
    }

    func testScheduleOfAnotherDayIsNotApplied() {
        let (state, tasks) = sample()
        for heading in ["# اليوم 2099-03-09", "# اليوم"] {
            let result = apply("\(heading)\n- \(code(tasks[2].id)) المشي | الساعة 22:00\n- المشي | الساعة 22:00", state)
            XCTAssertEqual(result.state, state)
            XCTAssertEqual(result.problems.count, 1)
        }
    }

    func testStartingTheDayFromText() throws {
        var (state, tasks) = sample()
        state.plan = nil
        XCTAssertEqual(apply("# اليوم 2099-03-10\n- \(code(tasks[0].id)) القراءة | الساعة 19:00", state).problems.count, 1)
        let result = apply("# اليوم 2099-03-10\n- نافذة اليوم | من 17:30 | إلى 01:00\n- \(code(tasks[0].id)) القراءة | الساعة 19:00", state)
        XCTAssertEqual(result.problems, [])
        let plan = try XCTUnwrap(result.state.plan)
        XCTAssertEqual(plan.dayKey, "2099-03-10")
        XCTAssertEqual(plan.end, at(25, 0))
        XCTAssertEqual(plan.blocks.first?.start, at(19, 0))
    }

    func testSettingsAcceptOnlyAppValues() throws {
        let (state, _) = sample()
        let daily = try XCTUnwrap(state.listID(.daily))
        let result = apply("""
        # الإعدادات
        - وقت النوم: ٠٠:٣٠
        - بداية اليوم: من الآن
        - إقامة الفجر بعد الأذان: 30
        - المدينة: الرياض
        - تنبيه المحاسبة: لا
        - \(code(daily)) مدة قائمة كل يوم: 20
        - \(code(daily)) لون قائمة كل يوم: أخضر
        - الوتر: 7
        - إعداد غريب: 1
        """, state)
        let s = result.state.settings
        XCTAssertEqual(s.defaultEndMinute, 30)
        XCTAssertNil(s.defaultStartMinute)
        XCTAssertEqual(s.prayer.iqamaOffset(.fajr), 30)
        XCTAssertEqual(s.prayer.placeName, "الرياض")
        XCTAssertEqual(s.prayer.latitude, 24.7136)
        XCTAssertEqual(s.prayer.witrMinutes, 5)
        XCTAssertFalse(result.state.accountability.reminderEnabled)
        XCTAssertEqual(result.state.list(daily)?.defaultDuration, 20)
        XCTAssertEqual(result.state.list(daily)?.colorIndex, 1)
        XCTAssertEqual(result.changes.count, 7)
        XCTAssertEqual(result.problems.count, 2)
    }

    func testEverySettingReadsBackItsOwnValue() {
        XCTAssertEqual(Set(ReviewSetting.all.map { Fmt.searchKey($0.name) }).count, ReviewSetting.all.count)
        let state = AppState.initial()
        for setting in ReviewSetting.all {
            var copy = state
            XCTAssertTrue(setting.set(&copy, setting.get(state)), setting.name)
            XCTAssertEqual(setting.get(copy), setting.get(state), setting.name)
        }
    }

    func testStoppingTravelRestoresHomeEvenWithUnchangedLines() {
        var (state, _) = sample()
        state.settings.setTravelActive(true)
        state.settings.applyTravelCity(TravelCities.all[0])
        let text = ReviewText.export(state, now: now).replacingOccurrences(of: "وضع السفر: نعم", with: "وضع السفر: لا")
        let result = ReviewText.apply(text, to: state, now: now)
        XCTAssertEqual(result.problems, [])
        XCTAssertFalse(result.state.settings.travel.isActive)
        XCTAssertEqual(result.state.settings.prayer.placeName, "جدة")
    }
}
