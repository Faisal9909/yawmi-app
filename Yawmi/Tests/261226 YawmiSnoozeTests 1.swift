import XCTest
@testable import Yawmi

final class YawmiSnoozeTests: XCTestCase {
    private let day = DayMath.date(forKey: "2026-12-26")!
    private func at(_ minute: Int) -> Date { DayMath.at(minute: minute, on: day) }

    /// خط طول يوافق منطقة الجهاز، فتقع الصلوات في ساعاتها المعتادة أينما جرى الاختبار
    private var longitude: Double { Double(TimeZone.current.secondsFromGMT(for: day)) / 240 }

    private func fixture(recurring: Bool = false) -> (AppState, TaskItem, PlannedBlock) {
        var state = AppState.initial()
        state.settings.prayer.longitude = longitude
        let task = state.addTask(title: "قراءة", listID: state.listID(recurring ? .daily : .week), minutes: 30, toToday: false)
        let block = PlannedBlock(taskID: task.id, title: task.title, start: at(1110), minutes: 30)
        var plan = DayPlan(dayKey: "2026-12-26", start: at(1050), end: at(1500))
        plan.blocks = [block]
        state.plan = plan
        return (state, task, block)
    }

    func testSnoozeReturnsAfterTenMinutesWithoutTouchingTask() throws {
        for recurring in [false, true] {
            let (state, _, block) = fixture(recurring: recurring)
            let original = Snooze.block(block, day: "2026-12-26")
            let next = try XCTUnwrap(original.again(from: at(1112)))
            XCTAssertEqual(next.date, at(1122))
            XCTAssertTrue(next.canComplete)
            XCTAssertTrue(next.isWanted(in: state))
            // الحالة قيمة لا يستلمها التأجيل للتعديل: المهمة وموعدها والتكرار كما هي
            XCTAssertEqual(state.plan?.blocks, [block])
            XCTAssertEqual(state.tasks[0].isDone, false)
            XCTAssertNil(state.tasks[0].lastDoneDay)
            XCTAssertTrue(state.outcomes.isEmpty)
            // تأجيل ثانٍ من التنبيه العائد نفسه
            XCTAssertEqual(next.again(from: at(1123))?.date, at(1133))
            XCTAssertEqual(next.again(from: at(1123))?.id, original.id)
        }
    }

    func testCompletingTaskCancelsSnooze() throws {
        for recurring in [false, true] {
            var (state, task, block) = fixture(recurring: recurring)
            let next = try XCTUnwrap(Snooze.block(block, day: "2026-12-26").again(from: at(1112)))
            // منبه النظام مرتبط بالمهمة بلا كتلة محددة
            let alarm = try XCTUnwrap(Snooze(id: "alarm", title: "قراءة", date: at(1110), taskID: task.id).again(from: at(1112)))
            XCTAssertEqual(alarm.day, "2026-12-26")
            XCTAssertEqual(Snooze.active([next, alarm], state: state, now: at(1115)).count, 2)
            state.complete(taskID: task.id, dayKey: "2026-12-26")
            XCTAssertTrue(Snooze.active([next, alarm], state: state, now: at(1115)).isEmpty)
        }
    }

    func testRecurringSnoozeWorksAgainNextDay() throws {
        var (state, task, _) = fixture(recurring: true)
        state.complete(taskID: task.id, dayKey: "2026-12-25")
        let alarm = try XCTUnwrap(Snooze(id: "alarm", title: "قراءة", date: at(1110), taskID: task.id).again(from: at(1110)))
        XCTAssertTrue(alarm.isWanted(in: state))
    }

    func testMovedOrDeletedTaskAndExpiredSnoozeAreDropped() throws {
        var (state, task, block) = fixture()
        let next = try XCTUnwrap(Snooze.block(block, day: "2026-12-26").again(from: at(1112)))
        XCTAssertTrue(Snooze.active([next], state: state, now: at(1122)).isEmpty)
        state.plan?.blocks = []
        XCTAssertFalse(next.isWanted(in: state))
        state.tasks.removeAll { $0.id == task.id }
        XCTAssertFalse(Snooze(id: "alarm", title: "", date: at(1110), taskID: task.id).isWanted(in: state))
    }

    func testTravelBeforeFollowsTaskAndTravelAfterDoesNot() {
        var (state, task, block) = fixture()
        let before = PlannedBlock(taskID: task.id, title: "تنقل", start: at(1090), minutes: 20, kind: .travel, linkedTo: block.id, isBefore: true)
        let after = PlannedBlock(taskID: task.id, title: "تنقل", start: at(1140), minutes: 20, kind: .travel, linkedTo: block.id)
        state.plan?.blocks += [before, after]
        XCTAssertFalse(Snooze.block(before, day: "2026-12-26").canComplete)
        state.complete(taskID: task.id, dayKey: "2026-12-26")
        XCTAssertFalse(Snooze.block(before, day: "2026-12-26").isWanted(in: state))
        XCTAssertTrue(Snooze.block(after, day: "2026-12-26").isWanted(in: state))
    }

    // MARK: الصلاة

    func testPrayerSnoozeNeverReturnsAfterItsTime() throws {
        var settings = PrayerSettings()
        settings.longitude = longitude
        let times = PrayerCalculator.times(on: day, settings: settings)
        let nextFajr = try XCTUnwrap(PrayerCalculator.times(on: DayMath.addDays(1, to: day), settings: settings)[.fajr])
        let sunrise = try XCTUnwrap(PrayerCalculator.sunrise(on: day, settings: settings))
        XCTAssertGreaterThan(sunrise, times[.fajr]!)
        XCTAssertLessThan(sunrise, times[.dhuhr]!)
        let maghrib = times[.maghrib]!
        let ends: [PrayerName: Date] = [
            .fajr: sunrise, .dhuhr: times[.asr]!, .asr: maghrib, .maghrib: times[.isha]!,
            .isha: maghrib.addingTimeInterval(nextFajr.timeIntervalSince(maghrib) / 2),
        ]
        for slot in PrayerCalculator.daySlots(on: day, settings: settings) {
            let snooze = Snooze.prayer(slot, moment: .iqama, id: "iqama", title: slot.title, at: slot.iqama, settings: settings)
            let end = try XCTUnwrap(ends[slot.name])
            XCTAssertEqual(snooze.until, end, slot.title)
            XCTAssertNotNil(snooze.again(from: end.addingTimeInterval(-601)))
            XCTAssertNil(snooze.again(from: end.addingTimeInterval(-600)))
            XCTAssertNil(snooze.again(from: end.addingTimeInterval(60)))
        }
        XCTAssertEqual(PrayerCalculator.windowEnd(of: .isha, witr: true, after: times[.isha]!, settings: settings), nextFajr)
        // بعد منتصف الليل يبقى الوتر حتى الفجر نفسه
        XCTAssertEqual(PrayerCalculator.windowEnd(of: .isha, witr: true, after: DayMath.addDays(1, to: day).addingTimeInterval(60), settings: settings), nextFajr)
    }

    func testCheckedPrayerCancelsItsSnooze() throws {
        var (state, _, _) = fixture()
        let isha = try XCTUnwrap(PrayerCalculator.slots(from: at(1050), to: at(1500), settings: state.settings.prayer).first { $0.name == .isha })
        let snooze = Snooze.prayer(isha, moment: .preparation, id: "prep", title: "", at: isha.start, settings: state.settings.prayer)
        let alarm = Snooze.anchor(.prayer(.isha, .iqama), title: "", at: isha.iqama, state: state)
        XCTAssertEqual(alarm.until, snooze.until)
        XCTAssertTrue(snooze.isWanted(in: state) && alarm.isWanted(in: state))
        state.setRoutineDone(isha.routineID(.iqama), planID: state.plan!.id, done: true)
        XCTAssertFalse(snooze.isWanted(in: state) || alarm.isWanted(in: state))
    }

    // MARK: محاسبة اليوم والسجل

    func testAccountSnoozeReplacesAdjacentRepeatOnly() throws {
        var state = AppState.initial()
        let ten = at(22 * 60)
        let snooze = try XCTUnwrap(Snooze.account(at: ten).again(from: ten.addingTimeInterval(20)))
        let dates = state.accountability.reminderDates(after: ten.addingTimeInterval(20), snoozedTo: snooze.date)
        XCTAssertEqual(dates.first, DayMath.addDays(1, to: ten))
        XCTAssertEqual(state.accountability.reminderDates(after: ten.addingTimeInterval(20)).first, ten.addingTimeInterval(900))
        // يبقى مسجّلًا بعد عودته حتى لا يرن التكرار بعدها بدقائق
        XCTAssertEqual(Snooze.active([snooze], state: state, now: snooze.date.addingTimeInterval(60)), [snooze])
        for item in state.accountability.active { state.accountability.marks["2026-12-26", default: []].insert(item.id.uuidString) }
        XCTAssertFalse(snooze.isWanted(in: state))
    }

    func testPayloadRoundTripsAndBookKeepsOneSnoozePerAlert() throws {
        let (_, _, block) = fixture()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "yawmi-snooze-tests"))
        defer { defaults.removePersistentDomain(forName: "yawmi-snooze-tests") }
        let first = try XCTUnwrap(Snooze.block(block, day: "2026-12-26").again(from: at(1112)))
        XCTAssertEqual(Snooze(payload: first.payload), first)
        XCTAssertNil(Snooze(payload: "x"))
        XCTAssertNil(Snooze(payload: nil))
        let second = try XCTUnwrap(first.again(from: at(1123)))
        SnoozeBook.put(first, defaults)
        SnoozeBook.put(second, defaults)
        XCTAssertEqual(SnoozeBook.all(defaults), [second])
    }
}
