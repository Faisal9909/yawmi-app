import XCTest
@testable import Yawmi

final class YawmiPrayerFocusTests: XCTestCase {
    private let noon = DayMath.at(minute: 12 * 60, on: Date(timeIntervalSince1970: 1_900_000_000))

    private func maghrib(_ state: AppState) throws -> PrayerSlot {
        try XCTUnwrap(PrayerCalculator.daySlots(on: noon, settings: state.settings.prayer).first { $0.name == .maghrib })
    }

    func testDefaultsToMaghribAndIshaEveryTwoMinutes() throws {
        let state = AppState.initial()
        let slot = try maghrib(state)
        XCTAssertEqual(Set(state.focusSlots(from: noon, to: DayMath.addDays(1, to: noon)).map(\.name)), [.maghrib, .isha])
        let rings = state.focusRings(after: noon).filter { $0.key == slot.focusKey }
        XCTAssertEqual(rings.map(\.date), (0..<5).map { slot.start.addingTimeInterval(Double($0) * 120) })
        XCTAssertTrue(rings.allSatisfy { $0.date < slot.iqama })
        // بعد يومين الرنة الأولى وحدها
        XCTAssertTrue(state.focusRings(after: noon).filter { $0.date > DayMath.addDays(2, to: noon) }.allSatisfy(\.isFirst))
    }

    func testReadyStopsOnlyThatPrayer() throws {
        var state = AppState.initial()
        let slot = try maghrib(state)
        state.markFocusReady(slot.focusKey, now: noon)
        XCTAssertFalse(state.focusRings(after: noon).contains { $0.key == slot.focusKey })
        XCTAssertTrue(state.focusRings(after: noon).contains { $0.key.hasPrefix("isha") })
        XCTAssertTrue(state.focusRings(after: noon).contains { $0.key.hasPrefix("maghrib") }, "غدًا يرن من جديد")
    }

    func testChoosingDuaMarksReadyAndRotatesSuggestions() throws {
        var state = AppState.initial()
        let slot = try maghrib(state)
        var plan = DayPlan(dayKey: DayMath.dayKey(noon), start: noon, end: DayMath.addDays(1, to: noon))
        plan.blocks = []
        state.plan = plan
        let first = try XCTUnwrap(state.focus.suggestions().first)
        state.toggleDua(first.id, for: slot.focusKey, now: noon)
        XCTAssertTrue(state.isFocusReady(slot))
        XCTAssertEqual(state.focus.chosenTexts(slot.focusKey), [first.text])
        XCTAssertEqual(state.plan?.completedRoutines, [slot.routineID(.preparation), slot.routineID(.supplications)])
        XCTAssertFalse(state.focus.suggestions().contains { $0.id == first.id })
        state.toggleDua(first.id, for: slot.focusKey, now: noon)
        XCTAssertEqual(state.focus.chosenTexts(slot.focusKey), [])
        XCTAssertEqual(state.plan?.completedRoutines, [slot.routineID(.preparation)])
    }

    func testBusySnoozeComesBackThenRepeatsEvenAfterIqama() throws {
        var state = AppState.initial()
        let slot = try maghrib(state)
        let pressed = slot.iqama.addingTimeInterval(-120)
        state.snoozeFocus(slot.focusKey, minutes: 10, now: pressed)
        let back = pressed.addingTimeInterval(600)
        XCTAssertEqual(state.focusRings(after: pressed).filter { $0.key == slot.focusKey }.map(\.date), [0, 300, 600].map { back.addingTimeInterval($0) })
        XCTAssertNotNil(state.currentFocus(at: back))
        state.markFocusReady(slot.focusKey, now: back)
        XCTAssertFalse(state.focusRings(after: pressed).contains { $0.key == slot.focusKey })
    }

    func testStopButtonPausesBeforeIqamaAndEndsAfterIt() throws {
        var state = AppState.initial()
        let slot = try maghrib(state)
        state.pauseFocus(slot.focusKey, now: slot.start)
        XCTAssertEqual(state.focus.snoozed[slot.focusKey], slot.start.addingTimeInterval(300))
        state.pauseFocus(slot.focusKey, now: slot.iqama.addingTimeInterval(60))
        XCTAssertFalse(state.focusRings(after: slot.start).contains { $0.key == slot.focusKey })
        XCTAssertTrue(state.focusRings(after: slot.start).contains { $0.key.hasPrefix("isha") })
    }

    func testSnoozeBeyondPrayerTimeDoesNotRing() throws {
        var state = AppState.initial()
        let slot = try maghrib(state)
        state.snoozeFocus(slot.focusKey, minutes: 15, now: state.focusLimit(slot).addingTimeInterval(-60))
        XCTAssertTrue(state.focus.skipped.contains(slot.focusKey))
    }

    func testOffSwitches() {
        var state = AppState.initial()
        state.settings.prayerAlerts = false
        XCTAssertTrue(state.focusRings(after: noon).isEmpty)
        state.settings.prayerAlerts = true
        state.focus.prayers = []
        XCTAssertTrue(state.focusRings(after: noon).isEmpty)
    }

    func testSavedDataWithoutFocusKeepsDefaultsAndRoundTrips() throws {
        var state = AppState.initial()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        json["focus"] = nil
        let old = try JSONDecoder().decode(AppState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.focus.prayers, [.maghrib, .isha])
        XCTAssertEqual(old.focus.duas.count, 6)
        XCTAssertEqual(old.focus.duas, PrayerFocus.starterDuas())
        state.focus.prayers = []
        state.focus.duas = []
        let back = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(back.focus, state.focus)
    }

    func testOldRecordsArePruned() {
        var focus = PrayerFocus()
        focus.ready = ["isha-preparation-2020-01-01"]
        focus.chosen = ["isha-preparation-2020-01-01": [UUID()]]
        focus.prune(now: noon)
        XCTAssertTrue(focus.ready.isEmpty && focus.chosen.isEmpty)
    }
}
