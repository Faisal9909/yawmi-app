import XCTest
@testable import Yawmi

final class YawmiDayRollTests: XCTestCase {
    private let day = DayMath.cal.startOfDay(for: Date(timeIntervalSince1970: 1_900_000_000))
    private func at(_ minute: Int, _ offset: Int = 0) -> Date { DayMath.at(minute: minute, on: DayMath.addDays(offset, to: day)) }

    private func fixture() throws -> (AppState, TaskItem, TaskItem, TaskItem) {
        var state = AppState.initial()
        let open = state.addTask(title: "لم تنجز", listID: nil, minutes: 45, toToday: false)
        let done = state.addTask(title: "أنجزت", listID: nil, minutes: 30, toToday: false)
        let habit = state.addTask(title: "ورد", listID: nil, minutes: 15, toToday: false)
        state.tasks[try XCTUnwrap(state.tasks.firstIndex { $0.id == habit.id })].recurrence.kind = .daily
        state.tasks[try XCTUnwrap(state.tasks.firstIndex { $0.id == done.id })].isDone = true
        var plan = DayPlan(dayKey: DayMath.dayKey(day), start: at(1050), end: at(75, 1))
        for (i, task) in [open, done, habit].enumerated() {
            plan.blocks.append(PlannedBlock(taskID: task.id, title: task.title, start: at(1200 + i * 60), minutes: 45, colorIndex: 0))
        }
        state.plan = plan
        return (state, open, done, habit)
    }

    func testOldDayStaysUntilFour() throws {
        var (state, _, _, _) = try fixture()
        XCTAssertFalse(state.rollDay(now: at(3 * 60 + 59, 1)))
        XCTAssertEqual(state.plan?.dayKey, DayMath.dayKey(day))
    }

    func testNewDayOpensEmptyWithYourWindow() throws {
        var (state, open, _, _) = try fixture()
        let old = state.plan
        XCTAssertTrue(state.rollDay(now: at(4 * 60, 1)))
        let plan = try XCTUnwrap(state.plan)
        XCTAssertEqual(plan.dayKey, DayMath.dayKey(DayMath.addDays(1, to: day)))
        XCTAssertEqual(plan.start, at(state.settings.defaultStartMinute ?? 0, 1))
        XCTAssertEqual(DayMath.minuteOfDay(plan.end), state.settings.defaultEndMinute)
        XCTAssertTrue(plan.blocks.isEmpty)
        XCTAssertEqual(plan.tray, [open.id], "غير المنجزة وحدها تنتظر، والمتكررة تبدأ من جديد")
        XCTAssertEqual(plan.trayMinutes[open.id.uuidString], 45)
        XCTAssertEqual(state.previousPlan, old)
        XCTAssertFalse(state.rollDay(now: at(10 * 60, 1)), "مرة واحدة في اليوم")
    }

    func testEmptyDayDoesNotReplaceThePreviousPlan() throws {
        var (state, _, _, _) = try fixture()
        let old = state.plan
        state.rollDay(now: at(600, 1))
        XCTAssertEqual(state.planWorthKeeping, old)
        XCTAssertTrue(state.rollDay(now: at(600, 5)), "أيام بلا فتح التطبيق")
        XCTAssertEqual(state.previousPlan, old)
        XCTAssertEqual(state.plan?.dayKey, DayMath.dayKey(DayMath.addDays(5, to: day)))
    }

    func testTaskDeferredToTodayWaitsInTray() throws {
        var (state, open, _, habit) = try fixture()
        let tomorrow = DayMath.dayKey(DayMath.addDays(1, to: day))
        state.plan?.blocks = []
        state.personal.deferredUntil = [habit.id: tomorrow, open.id: DayMath.dayKey(DayMath.addDays(3, to: day))]
        state.rollDay(now: at(600, 1))
        XCTAssertEqual(state.plan?.tray, [habit.id])
    }
}
