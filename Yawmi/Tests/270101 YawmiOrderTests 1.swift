import XCTest
@testable import Yawmi

final class YawmiOrderTests: XCTestCase {
    private func at(_ minute: Int) -> Date { DayMath.at(minute: minute, on: Date(timeIntervalSince1970: 1_900_000_000)) }

    private func candidate(_ minutes: Int, order: Int = 0) -> Candidate {
        Candidate(taskID: UUID(), title: "مهمة \(order)", minutes: minutes, preferredMinute: nil, isFixed: false,
                  travelBefore: 0, travelAfter: 0, duringTravel: false, hostsOthers: false, atDayEnd: false,
                  priority: .normal, colorIndex: 0, order: order)
    }

    /// صلاة العشاء تنتهي 7:50، فأول مهمة 8:00 لا 7:50
    func testTasksStartOnQuarterHoursAfterPrayer() {
        let window = Interval(start: at(18 * 60), end: at(23 * 60))
        let isha = Interval(start: at(18 * 60), end: at(19 * 60 + 50))
        let r = Scheduler.distribute([candidate(20), candidate(30, order: 1), candidate(10, order: 2)], window: window, busy: [isha], gap: 0)
        XCTAssertEqual(r.placed.map(\.start), [at(20 * 60), at(20 * 60 + 30), at(21 * 60)])
        XCTAssertTrue(r.unplaced.isEmpty)
    }

    func testStartsOnQuarterHourWithGapAndUnevenNow() {
        let window = Interval(start: at(18 * 60), end: at(23 * 60))
        let r = Scheduler.distribute([candidate(15), candidate(25, order: 1)], window: window, busy: [], gap: 5, notBefore: at(18 * 60 + 20))
        XCTAssertEqual(r.placed.count, 2)
        for block in r.placed { XCTAssertEqual(DayMath.minuteOfDay(block.start) % 15, 0) }
    }

    func testGuestsInsideWalkStartOnQuarterHours() {
        var first = candidate(10); first.duringTravel = true
        var second = candidate(10, order: 1); second.duringTravel = true
        let walk = Interval(start: at(18 * 60), end: at(19 * 60 + 30))
        let r = Scheduler.distribute([first, second], window: walk, busy: [walk], existingTravel: [walk], gap: 0)
        XCTAssertEqual(r.placed.map(\.start), [at(18 * 60), at(18 * 60 + 15)])
    }

    /// تنقل عشر دقائق يبدأ 7:50: ما يُؤدّى أثناءه يبدأ معه
    func testGuestStartsWithShortTravel() {
        var guest = candidate(10); guest.duringTravel = true
        let travel = Interval(start: at(19 * 60 + 50), end: at(20 * 60))
        let r = Scheduler.distribute([guest], window: travel, busy: [travel], existingTravel: [travel], gap: 0)
        XCTAssertEqual(r.placed.first?.start, at(19 * 60 + 50))
    }

    func testUsableTimeCountsFromQuarterHour() {
        let window = Interval(start: at(18 * 60), end: at(20 * 60))
        XCTAssertEqual(Scheduler.usableMinutes(in: window, busy: [Interval(start: at(18 * 60), end: at(18 * 60 + 50))]), 60)
    }

    /// «يوم جديد» بترتيب القوائم، والمتكررة في قائمتها لا في قسم وحدها
    func testNewDayFollowsListOrder() throws {
        var state = AppState.initial()
        state.tasks = []
        let walk = TaskList(name: "المشي", sortIndex: 50), work = TaskList(name: "في الدوام", sortIndex: 40)
        state.lists += [walk, work]
        let week = try XCTUnwrap(state.listID(.week))
        let late = state.addTask(title: "مهمة الأسبوع", listID: week, minutes: 30, toToday: false)
        let call = state.addTask(title: "اتصال", listID: walk.id, minutes: 15, toToday: false)
        let steps = state.addTask(title: "خطوات", listID: walk.id, minutes: 60, toToday: false)
        let book = state.addTask(title: "كتاب", listID: work.id, minutes: 15, toToday: false)
        for id in [call.id, book.id] {
            let i = try XCTUnwrap(state.tasks.firstIndex { $0.id == id })
            state.tasks[i].recurrence.kind = .daily
        }
        // بقيت من الخطة السابقة، فلا تقفز إلى الأعلى
        var plan = DayPlan(dayKey: "2020-01-01", start: at(0), end: at(60))
        plan.tray = [steps.id, call.id]
        state.plan = plan

        let groups = state.newDayGroups(on: at(600)) { _ in true }
        XCTAssertEqual(groups.map(\.list.sortIndex), groups.map(\.list.sortIndex).sorted())
        XCTAssertEqual(groups.first { $0.list.id == walk.id }?.ids, [call.id, steps.id])
        XCTAssertEqual(groups.first { $0.list.id == work.id }?.ids, [book.id])
        XCTAssertEqual(groups.first { $0.list.id == week }?.ids, [late.id])
    }

    func testAccountDateStaysInItsDay() {
        let evening = at(18 * 60)
        XCTAssertEqual(Accountability.date(minute: 21 * 60, dayOf: evening), at(21 * 60))
        XCTAssertEqual(Accountability.date(minute: 30, dayOf: evening), DayMath.addDays(1, to: at(30)))
        var a = Accountability()
        XCTAssertTrue(a.move(to: Accountability.date(minute: 21 * 60, dayOf: evening), dayOf: evening))
        XCTAssertEqual(a.dueDate(at: evening), at(21 * 60))
    }
}
