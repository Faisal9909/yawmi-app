import XCTest
@testable import Yawmi

final class YawmiBaynanaListTests: XCTestCase {
    private func note(_ text: String, _ level: BaynanaNote.Level = .normal, id: UUID = UUID()) -> BaynanaNote {
        BaynanaNote(id: id, text: text, level: level)
    }

    func testNotesBecomeOrdinaryTasksInTheirOwnList() throws {
        let urgent = note("  الجزمة ", .urgent), normal = note("نضبط السي في")
        let state = try XCTUnwrap(BaynanaList.apply([urgent, normal], to: .initial()))
        let list = try XCTUnwrap(state.lists.first { $0.name == "بيننا" })
        XCTAssertEqual(state.openTasks(in: list.id).map(\.title), ["الجزمة", "نضبط السي في"])
        XCTAssertEqual(state.task(urgent.id)?.priority, .high)
        // تظهر في «يوم جديد» مثل بقية القوائم
        XCTAssertEqual(state.newDayGroups(on: Date()) { _ in true }.first { $0.list.id == list.id }?.ids, [urgent.id, normal.id])
        XCTAssertNil(BaynanaList.apply([urgent, normal], to: state))
    }

    func testDoneOrDeletedHereDoesNotComeBack() throws {
        let a = note("أ"), b = note("ب")
        var state = try XCTUnwrap(BaynanaList.apply([a, b], to: .initial()))
        state.complete(taskID: a.id)
        state.tasks.removeAll { $0.id == b.id }
        XCTAssertNil(BaynanaList.apply([a, b], to: state))
        state.tasks.removeAll()
        XCTAssertNil(BaynanaList.apply([a, b], to: state))
    }

    func testClosedThereLeavesListAndDayAndEditedTextFollows() throws {
        let a = note("أ"), b = note("ب")
        var state = try XCTUnwrap(BaynanaList.apply([a, b], to: .initial()))
        state.plan = DayPlan(dayKey: "2099-03-10", start: Date(), end: Date().addingTimeInterval(3600))
        state.plan?.tray = [a.id, b.id]
        let next = try XCTUnwrap(BaynanaList.apply([note("ب بعد التعديل", id: b.id)], to: state))
        XCTAssertNil(next.task(a.id))
        XCTAssertEqual(next.plan?.tray, [b.id])
        XCTAssertEqual(next.task(b.id)?.title, "ب بعد التعديل")
    }

    func testTaskAddedEarlierStaysWhereItIs() throws {
        let a = note("أ")
        var old = AppState.initial()
        _ = old.addTask(title: "أ", listID: old.listID(.week), minutes: nil, toToday: false, id: a.id)
        let state = try XCTUnwrap(BaynanaList.apply([a], to: old))
        XCTAssertEqual(state.tasks.count, 1)
        XCTAssertEqual(state.task(a.id)?.listID, state.listID(.week))
    }

    func testSeenNotesSurviveSaving() throws {
        let state = try XCTUnwrap(BaynanaList.apply([note("أ")], to: .initial()))
        let copy = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(copy.baynanaNotes, state.baynanaNotes)
    }

    @MainActor func testDailyListCanBeDeletedAndDoesNotReturn() throws {
        var state = AppState.initial()
        let daily = try XCTUnwrap(state.listID(.daily))
        let task = state.addTask(title: "تمارين التركيز", listID: daily, minutes: 15, toToday: false)
        let model = AppModel(initialState: state, persists: false)
        model.deleteList(daily)
        XCTAssertNil(model.state.listID(.daily))
        XCTAssertEqual(model.state.task(task.id)?.listID, model.state.listID(.week))
        XCTAssertEqual(model.state.task(task.id)?.recurrence.kind, .daily)
        var saved = model.state
        _ = saved.migrate()
        XCTAssertNil(saved.listID(.daily))
    }
}
