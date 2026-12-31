import XCTest
@testable import Yawmi

final class YawmiAccountabilityTests: XCTestCase {
    private let noon = DayMath.date(forKey: "2026-12-26")!.addingTimeInterval(12 * 3600)
    private func key(_ offset: Int) -> String { Accountability.key(offset, now: noon) }

    private func account(marked offsets: [Int]) -> (Accountability, UUID) {
        let item = AccountItem(title: "غداء صحي")
        var account = Accountability(items: [item])
        for offset in offsets { account.marks[key(offset)] = [item.id.uuidString] }
        return (account, item.id)
    }

    func testStreakBestAndLast30() {
        let (a, id) = account(marked: [0, -1, -2, -10, -11, -12, -13, -40])
        XCTAssertEqual(a.streak(id, now: noon), 3)
        XCTAssertEqual(a.bestStreak(id), 4)
        XCTAssertEqual(a.successes(id, now: noon), 7)
        let (none, other) = account(marked: [])
        XCTAssertEqual(none.streak(other, now: noon), 0)
        XCTAssertEqual(none.bestStreak(other), 0)
    }

    func testMissingYesterdaySuspendsStreakUntilDayEnds() {
        var (a, id) = account(marked: [-2, -3, -4])
        XCTAssertEqual(a.streak(id, now: noon), 3)
        XCTAssertTrue(a.toggle(id, on: key(0), now: noon))
        XCTAssertEqual(a.streak(id, now: noon), 3)
        // انتهى اليوم دون تسجيل أمس
        XCTAssertEqual(a.streak(id, now: DayMath.addDays(1, to: noon)), 1)
        XCTAssertTrue(a.toggle(id, on: key(-1), now: noon))
        XCTAssertEqual(a.streak(id, now: noon), 5)
    }

    func testOnlyTodayAndYesterdayCanBeToggledAndSecondTapClears() {
        var (a, id) = account(marked: [])
        XCTAssertFalse(a.toggle(id, on: key(-2), now: noon))
        XCTAssertFalse(a.toggle(id, on: key(1), now: noon))
        XCTAssertTrue(a.toggle(id, on: key(-1), now: noon))
        XCTAssertTrue(a.isMarked(id, on: key(-1)))
        XCTAssertTrue(a.toggle(id, on: key(-1), now: noon))
        XCTAssertFalse(a.isMarked(id, on: key(-1)))
    }

    func testMissedIsAnAnswerAndDiffersFromForgotten() throws {
        var (a, id) = account(marked: [-1, -2, -3])
        let other = AccountItem(title: "عشاء صحي")
        a.setActive(a.active + [other])
        XCTAssertNil(a.answer(id, on: key(0)))
        XCTAssertEqual(a.streak(id, now: noon), 3)
        // «لم يتم» يقطع الستريك فورًا، والنسيان لا يقطعه
        a.toggle(id, .missed, on: key(0), now: noon)
        XCTAssertEqual(a.answer(id, on: key(0)), .missed)
        XCTAssertEqual(a.streak(id, now: noon), 0)
        XCTAssertEqual(a.misses(id, now: noon), 1)
        XCTAssertEqual(a.unanswered(on: key(0)), 1)
        XCTAssertFalse(a.isComplete(on: key(0)))
        a.toggle(other.id, on: key(0), now: noon)
        XCTAssertTrue(a.isComplete(on: key(0)))
        // الإجابتان لا تجتمعان، واللمسة الثانية تلغي
        a.toggle(id, .done, on: key(0), now: noon)
        XCTAssertEqual(a.answer(id, on: key(0)), .done)
        XCTAssertEqual(a.streak(id, now: noon), 4)
        a.toggle(id, .missed, on: key(0), now: noon)
        a.toggle(id, .missed, on: key(0), now: noon)
        XCTAssertNil(a.answer(id, on: key(0)))
        // أمس الذي لم يتم يبدأ العد من اليوم
        a.toggle(id, .missed, on: key(-1), now: noon)
        a.toggle(id, .done, on: key(0), now: noon)
        XCTAssertEqual(a.streak(id, now: noon), 1)
        XCTAssertFalse(a.toggle(id, .missed, on: key(-2), now: noon))
        XCTAssertEqual(try JSONDecoder().decode(Accountability.self, from: JSONEncoder().encode(a)), a)
    }

    func testReviewTextCarriesMissedAnswer() throws {
        let state = AppState.initial()
        let item = state.accountability.active[0]
        let text = "# يومي\n# المحاسبة\n- \(ReviewText.Codes(state)[item.id]) \(item.title) | لم تتم\n# نهاية يومي"
        let result = ReviewText.apply(text, to: state, now: noon)
        XCTAssertEqual(result.problems, [])
        XCTAssertEqual(result.state.accountability.answer(item.id, on: key(0)), .missed)
        XCTAssertTrue(ReviewText.export(result.state, now: noon).contains("لم تتم اليوم"))
    }

    func testMovingOneDayKeepsTheDailyTime() throws {
        var (a, _) = account(marked: [])
        let nine = DayMath.at(minute: 21 * 60, on: noon), tomorrow = DayMath.addDays(1, to: noon)
        XCTAssertTrue(a.move(to: nine, dayOf: noon))
        XCTAssertEqual(a.dueDate(at: noon), nine)
        XCTAssertEqual(a.dueDate(at: tomorrow), DayMath.at(minute: 22 * 60, on: tomorrow))
        XCTAssertEqual(Array(a.reminderDates(after: noon).prefix(3)),
                       [nine, nine.addingTimeInterval(900), DayMath.at(minute: 22 * 60, on: tomorrow)])
        XCTAssertEqual(try JSONDecoder().decode(Accountability.self, from: JSONEncoder().encode(a)), a)
        // بعد منتصف الليل يبقى في اليوم نفسه، وما بعد الرابعة يوم آخر
        let late = DayMath.at(minute: 30, on: tomorrow)
        XCTAssertTrue(a.move(to: late, dayOf: noon))
        XCTAssertEqual(a.dueDate(at: noon), late)
        XCTAssertEqual(a.reminderDates(after: noon).first, late)
        XCTAssertFalse(a.move(to: DayMath.at(minute: 5 * 60, on: tomorrow), dayOf: noon))
        // الرجوع إلى الموعد اليومي يمحو النقل، وتغيير الموعد اليومي يسري فورًا
        XCTAssertTrue(a.move(to: DayMath.at(minute: 22 * 60, on: noon), dayOf: noon))
        XCTAssertEqual(a.moves, [:])
        a.move(to: nine, dayOf: noon)
        a.dailyMinute = 20 * 60
        XCTAssertEqual(a.dueDate(at: noon), DayMath.at(minute: 20 * 60, on: noon))
    }

    func testDayStartsAtFour() {
        let midnight = DayMath.cal.startOfDay(for: noon)
        XCTAssertEqual(Accountability.key(0, now: midnight.addingTimeInterval(30 * 60)), "2026-12-25")
        XCTAssertEqual(Accountability.key(0, now: midnight.addingTimeInterval(4 * 3600)), "2026-12-26")
    }

    func testDeletingItemKeepsHistoryAndEditingKeepsOrder() throws {
        var (a, id) = account(marked: [0, -1])
        let added = AccountItem(title: "عشاء صحي")
        a.setActive([added, a.items[0]])
        XCTAssertEqual(a.active.map(\.id), [added.id, id])
        a.setActive([added])
        XCTAssertEqual(a.active.map(\.id), [added.id])
        XCTAssertEqual(a.items.first { $0.id == id }?.isDeleted, true)
        XCTAssertTrue(a.isMarked(id, on: key(-1)))
        let saved = try JSONDecoder().decode(Accountability.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(saved, a)
        XCTAssertEqual(saved.bestStreak(id), 2)
    }

    func testReminderRepeatsOnceAndStopsWhenComplete() {
        var (a, id) = account(marked: [])
        let ten = DayMath.at(minute: 22 * 60, on: noon)
        XCTAssertEqual(Array(a.reminderDates(after: noon).prefix(2)), [ten, ten.addingTimeInterval(900)])
        XCTAssertEqual(a.reminderDates(after: noon).count, 14)
        // بعد الرنة الأولى يبقى التكرار وحده لهذا اليوم
        XCTAssertEqual(a.reminderDates(after: ten.addingTimeInterval(60)).first, ten.addingTimeInterval(900))
        a.toggle(id, on: key(0), now: noon)
        XCTAssertEqual(a.reminderDates(after: noon).first, DayMath.at(minute: 22 * 60, on: DayMath.addDays(1, to: noon)))
        a.toggle(id, on: key(0), now: noon)
        XCTAssertEqual(a.reminderDates(after: noon).first, ten)
        a.reminderEnabled = false
        XCTAssertTrue(a.reminderDates(after: noon).isEmpty)
    }

    func testReminderAfterMidnightBelongsToPreviousDay() {
        var (a, id) = account(marked: [])
        a.reminderMinute = 30
        a.marks[key(0)] = [id.uuidString]
        // تنبيه ١٢:٣٠ الليلة يخص اليوم المكتمل فلا يصل
        XCTAssertEqual(a.reminderDates(after: noon).first, DayMath.at(minute: 30, on: DayMath.addDays(2, to: noon)))
    }

    func testUpgradeKeepsExistingDataAndAddsStandardItemsOnce() throws {
        var state = AppState.initial()
        let task = state.addTask(title: "قراءة", listID: state.listID(.daily), minutes: 30, toToday: false)
        state.recordOutcome(task.id, day: "2026-12-25", level: nil)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        json["accountability"] = nil
        json["version"] = 7
        var decoded = try JSONDecoder().decode(AppState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(decoded.migrate())
        XCTAssertEqual(decoded.tasks, state.tasks)
        XCTAssertEqual(decoded.lists, state.lists)
        XCTAssertEqual(decoded.outcomes, state.outcomes)
        XCTAssertEqual(decoded.accountability.active.count, 5)
        // حذف الكل لا يعيد القائمة المبدئية
        decoded.accountability.setActive([])
        XCTAssertFalse(decoded.migrate())
        XCTAssertTrue(decoded.accountability.active.isEmpty)
    }
}
