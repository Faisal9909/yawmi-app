import XCTest
@testable import Yawmi

/// لمن الفراغ: لك أو لأهلك
final class YawmiFreeTimeTests: XCTestCase {
    // 2099-03-10 ثلاثاء (٣)
    private let day = DayMath.date(forKey: "2099-03-10")!
    private func at(_ hour: Int, _ minute: Int = 0) -> Date { DayMath.at(minute: hour * 60 + minute, on: day) }
    private func span(_ a: Date, _ b: Date) -> Interval { Interval(start: a, end: b) }
    private var window: Interval { span(at(17), at(25)) }

    func testGapsSplitAtFamilyTimeAndAllAreMineWithoutIt() {
        let gaps = [span(at(17), at(18)), span(at(19), at(23))]
        XCTAssertEqual(FreeTime.segments(gaps, family: [], changes: []).map(\.owner), [.mine, .mine])
        let family = FamilyTime(startMinute: 20 * 60, endMinute: 22 * 60).intervals(in: window)
        let split = FreeTime.segments(gaps, family: family, changes: [])
        XCTAssertEqual(split.map(\.owner), [.mine, .mine, .family, .mine])
        XCTAssertEqual(split[2].span, span(at(20), at(22)))
        XCTAssertEqual(FreeTime.minutes(split, .mine), 180)
        XCTAssertEqual(FreeTime.minutes(split, .family), 120)
    }

    func testFamilyTimeCrossesMidnightAndFollowsItsStartDay() {
        let late = FamilyTime(startMinute: 23 * 60, endMinute: 30)
        XCTAssertEqual(late.intervals(in: window), [span(at(23), at(24, 30))])
        XCTAssertEqual(FamilyTime(startMinute: 23 * 60, endMinute: 30, weekdays: [3]).intervals(in: window), [span(at(23), at(24, 30))])
        XCTAssertEqual(FamilyTime(startMinute: 23 * 60, endMinute: 30, weekdays: [4]).intervals(in: window), [])
        XCTAssertEqual(FamilyTime(startMinute: 600, endMinute: 600).intervals(in: window), [])
    }

    func testChangingAGapWinsForThatDayAndCanBeReversed() {
        var plan = DayPlan(dayKey: "2099-03-10", start: at(17), end: at(25))
        let gap = span(at(19), at(23))
        let family = FamilyTime(startMinute: 20 * 60, endMinute: 22 * 60).intervals(in: window)
        plan.setOwner(.mine, of: span(at(20), at(22)))
        let mine = FreeTime.segments([gap], family: family, changes: plan.ownedTimes)
        XCTAssertEqual(mine, [FreeSegment(span: gap, owner: .mine)])
        plan.setOwner(.family, of: gap)
        XCTAssertEqual(plan.ownedTimes.count, 1)
        XCTAssertEqual(FreeTime.segments([gap], family: family, changes: plan.ownedTimes).map(\.owner), [.family])
    }

    @MainActor
    func testTodayCountsOnlyWhatIsLeftAroundTasks() {
        var state = AppState.initial()
        state.settings.prayer.enabled = false
        state.settings.familyTime = FamilyTime(startMinute: 20 * 60, endMinute: 22 * 60)
        var plan = DayPlan(dayKey: "2099-03-10", start: at(17), end: at(25))
        plan.blocks = [PlannedBlock(taskID: UUID(), title: "مهمة", start: at(20), minutes: 30)]
        state.plan = plan
        let model = AppModel(initialState: state, persists: false)
        let left = model.freeSegments(from: at(19))
        XCTAssertEqual(FreeTime.minutes(left, .mine), 60 + 180)
        XCTAssertEqual(FreeTime.minutes(left, .family), 90)
        model.setOwner(.mine, of: span(at(20, 30), at(22)))
        XCTAssertEqual(FreeTime.minutes(model.freeSegments(from: at(19)), .family), 0)
        XCTAssertEqual(model.freeSegments(from: at(26)), [])
    }

    func testSavedStateKeepsOwnersAndOldStateStillOpens() throws {
        var state = AppState.initial()
        state.settings.familyTime = FamilyTime(startMinute: 1200, endMinute: 1320, weekdays: [5, 6])
        var plan = DayPlan(dayKey: "2099-03-10", start: at(17), end: at(25))
        plan.setOwner(.family, of: span(at(18), at(19)))
        state.plan = plan
        XCTAssertEqual(try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(state)), state)
        let old = try JSONDecoder().decode(DayPlan.self, from: Data(#"{"dayKey":"2099-03-10"}"#.utf8))
        XCTAssertEqual(old.ownedTimes, [])
        XCTAssertNil(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).familyTime)
    }

    func testFamilyTimeAsTextSetting() throws {
        var state = AppState.initial()
        let time = try XCTUnwrap(ReviewSetting.find("وقت الأهل"))
        let days = try XCTUnwrap(ReviewSetting.find("أيام وقت الأهل"))
        XCTAssertEqual(time.get(state), "بلا")
        XCTAssertTrue(time.set(&state, "20:00 إلى 22:30"))
        XCTAssertTrue(days.set(&state, "الخميس، الجمعة"))
        XCTAssertEqual(state.settings.familyTime, FamilyTime(startMinute: 1200, endMinute: 1350, weekdays: [5, 6]))
        XCTAssertEqual(time.get(state), "20:00 إلى 22:30")
        XCTAssertEqual(days.get(state), "الخميس، الجمعة")
        XCTAssertFalse(time.set(&state, "20:00"))
        XCTAssertFalse(days.set(&state, "شهريًا يوم 3"))
        XCTAssertTrue(time.set(&state, "بلا"))
        XCTAssertNil(state.settings.familyTime)
    }
}
