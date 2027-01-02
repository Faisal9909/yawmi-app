import SwiftUI
import XCTest
@testable import Yawmi

final class YawmiGoalTests: XCTestCase {
    private let today = DayMath.date(forKey: "2026-12-26")!
    private func key(_ offset: Int) -> String { DayMath.dayKey(DayMath.addDays(offset, to: today)) }

    /// ٣٠ جزءًا في ٣٠ يومًا، مضى منها ١٠
    private func khatma(done: Double) -> (AppState, Goal) {
        var state = AppState.initial()
        var goal = Goal(title: "ختم القرآن", unit: "جزء", target: 30, dueDay: key(19), startDay: key(-10))
        if done > 0 { goal.entries = [GoalEntry(day: key(-1), amount: done)] }
        state.goals = [goal]
        return (state, goal)
    }

    func testPaceStatusesAndTodayIsNotLate() {
        for (done, status) in [(10.0, GoalStatus.onTrack), (11, .onTrack), (13, .ahead), (9, .behind), (4, .farBehind), (30, .completed)] {
            let (state, goal) = khatma(done: done)
            let pace = state.pace(of: goal, today: today)
            XCTAssertEqual(pace.status, status, "\(done)")
            XCTAssertEqual(pace.expected, 10, accuracy: 0.001)
        }
        let (state, goal) = khatma(done: 5)
        XCTAssertEqual(state.pace(of: goal, today: today).needed, 1.25, accuracy: 0.001)
        XCTAssertEqual(state.pace(of: goal, today: DayMath.addDays(20, to: today)).status, .expired)
    }

    func testAdviceReplansWithoutLosingProgress() throws {
        var (state, goal) = khatma(done: 5)
        // المعدل نصف جزء: ٢٥ جزءًا تحتاج ٥٠ يومًا تبدأ من اليوم
        let due = try XCTUnwrap(state.projectedDue(goal, today: today))
        XCTAssertEqual(due, key(49))
        XCTAssertEqual(state.realisticTarget(goal, today: today), 15)
        state.addProgress(goal.id, amount: 1, day: key(0))
        state.replan(goal.id, dueDay: due, today: today)
        let updated = try XCTUnwrap(state.goal(goal.id))
        let pace = state.pace(of: updated, today: today)
        XCTAssertEqual(pace.done, 6, accuracy: 0.001)
        XCTAssertNotEqual(pace.status, .behind)
        XCTAssertNotEqual(pace.status, .farBehind)
    }

    func testDailyGoalCountsLinkedCompletionsButNotMinimum() throws {
        var state = AppState.initial()
        let task = state.addTask(title: "قراءة جزء من القرآن", listID: state.listID(.daily), minutes: 30, toToday: false)
        for offset in [-4, -3, -1] { state.recordOutcome(task.id, day: key(offset), level: nil) }
        state.recordOutcome(task.id, day: key(-2), level: nil, usedMinimum: true)
        state.trackDaily(task, today: today)
        let goal = try XCTUnwrap(state.goals.first)
        XCTAssertEqual(goal.startDay, key(-4))
        XCTAssertEqual(goal.unit, "جزء")
        let pace = state.pace(of: goal, today: today)
        XCTAssertEqual(pace.done, 3, accuracy: 0.001)
        XCTAssertEqual(pace.expected, 4, accuracy: 0.001)
        XCTAssertEqual(pace.status, .behind)
        XCTAssertEqual(state.realisticTarget(goal, today: today), 0.5)
    }

    func testTextUpdatesAddSetCreateAndReportFailures() throws {
        var state = AppState.initial()
        let created = GoalText.apply("هدف: ختم القرآن | ٣٠ جزء | 2027-01-24 | 5\nهدف: قراءة كتاب | 10 صفحة يوميًا", to: &state, today: today)
        XCTAssertEqual(created.applied, 2)
        XCTAssertTrue(created.failed.isEmpty)
        guard state.goals.count == 2 else { return }
        XCTAssertEqual(state.goals[1].target, 10)
        XCTAssertEqual(state.goals[1].unit, "صفحة")
        XCTAssertTrue(state.goals[1].isDaily)

        let result = GoalText.apply("القرآن +٢\nختم القران = 14\nكتاب +5\nشيء آخر +1\nكلام", to: &state, today: today)
        XCTAssertEqual(result.applied, 3)
        XCTAssertEqual(result.failed, ["شيء آخر +1", "كلام"])
        XCTAssertEqual(state.pace(of: state.goals[0], today: today).done, 14, accuracy: 0.001)
        XCTAssertEqual(state.pace(of: state.goals[1], today: today).done, 5, accuracy: 0.001)
        // تكرار «وصلت إلى» لا يضاعف
        _ = GoalText.apply("ختم القرآن = 14", to: &state, today: today)
        XCTAssertEqual(state.pace(of: state.goals[0], today: today).done, 14, accuracy: 0.001)
        XCTAssertEqual(GoalText.apply("هدف: ختم القرآن | 30 جزء | 2027-01-24", to: &state, today: today).applied, 0)

        let saved = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(saved.goals, state.goals)
        XCTAssertEqual(Fmt.parseDouble(Fmt.amount(2.5)), 2.5)
    }

    func testOlderStateWithoutGoalsStillDecodes() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(AppState.initial())) as? [String: Any])
        json["goals"] = nil
        XCTAssertTrue(try JSONDecoder().decode(AppState.self, from: JSONSerialization.data(withJSONObject: json)).goals.isEmpty)
    }

    /// صور الشاشات للمراجعة بالعين (تُرفع مع نتائج الفحص)
    @MainActor func testRenderScreens() async throws {
        var state = AppState.initial()
        let now = Date()
        func day(_ offset: Int) -> String { DayMath.dayKey(DayMath.addDays(offset, to: now)) }
        let daily = state.listID(.daily)
        let titles = ["تسجيل الوزن اليومي", "تحديد الوجبات الصحية", "قراءة جزء من القرآن", "قراءة كتاب الداء والدواء",
                      "الاستماع لبودكاست النماذج التشغيلية", "القراءة مع زوجتي", "الاتصال بصديق"]
        let tasks = titles.map { state.addTask(title: $0, listID: daily, minutes: 30, toToday: false) }
        state.recordOutcome(tasks[2].id, day: day(0), level: nil)
        for offset in [-6, -5, -3] { state.recordOutcome(tasks[3].id, day: day(offset), level: nil) }
        for offset in -4...0 { state.recordOutcome(tasks[0].id, day: day(offset), level: nil) }
        var khatma = Goal(title: "ختم القرآن", unit: "جزء", target: 30, dueDay: day(14), startDay: day(-15), taskID: tasks[2].id)
        khatma.entries = [GoalEntry(day: day(-3), amount: 6)]
        state.goals = [khatma]
        state.trackDaily(tasks[3])
        state.trackDaily(tasks[0])
        state.goals.append(Goal(title: "إنهاء كتاب التشغيل", unit: "صفحة", target: 300, dueDay: day(19), startDay: day(-10),
                                entries: [GoalEntry(day: day(-1), amount: 150)]))
        var plan = DayPlan(dayKey: day(0), start: DayMath.roundUp(now.addingTimeInterval(-3600), step: 60), end: now.addingTimeInterval(7 * 3600))
        for (i, task) in tasks[3...5].enumerated() {
            plan.blocks.append(PlannedBlock(taskID: task.id, title: task.title, start: plan.start.addingTimeInterval(Double(i) * 4500), minutes: 45, colorIndex: 0))
        }
        plan.tray = [tasks[6].id]
        plan.done = [tasks[2].id]
        state.plan = plan
        let familyStart = DayMath.minuteOfDay(plan.start.addingTimeInterval(5 * 3600))
        state.settings.familyTime = FamilyTime(startMinute: familyStart, endMinute: (familyStart + 90) % 1440)
        for (i, item) in state.accountability.active.enumerated() {
            for offset in 0...(i * 2) where offset > 0 || i < 2 {
                state.accountability.marks[Accountability.key(-offset, now: now), default: []].insert(item.id.uuidString)
            }
        }
        state.accountability.toggle(state.accountability.active[2].id, .missed, on: Accountability.key(0, now: now), now: now)
        // موعد المحاسبة مضى قبل قليل، فتظهر بطاقتها
        state.accountability.reminderMinute = max(Accountability.dayStartMinute, DayMath.minuteOfDay(now) - 30)
        state.budget = Budget(balance: 12000, items: [BudgetItem(title: "إيجار", amount: 4000, note: "يُسدد 25 يناير"),
                                                      BudgetItem(title: "ملابس", amount: 750.5), BudgetItem(title: "هدية", amount: 600, isPaid: true)])
        let model = AppModel(initialState: state, persists: false)
        model.sync.proposals = [SyncProposal(id: "x", note: "قصّرت القراءة ونقلت القراءة مع زوجتي.", block: "")]
        let empty = AppModel(initialState: { var s = state; s.goals = []; return s }(), persists: false)

        let codes = ReviewText.Codes(state)
        let reviewText = """
        # يومي
        # القوائم
        ## كل يوم
        - \(codes[tasks[3].id]) قراءة كتاب الداء والدواء | المدة 20 | الوقت 21:00
        - حذف \(codes[tasks[6].id]) الاتصال
        - تمارين الإطالة | المدة 10
        - [#ffffffff] مجهولة
        ## هذا الأسبوع
        - \(codes[tasks[5].id]) القراءة مع زوجتي
        # نهاية يومي
        """
        let dayText = """
        # يومي
        # اليوم \(day(0))
        - \(codes[plan.blocks[0].id]) \(tasks[3].title) | الساعة \(ReviewText.clock(plan.start.addingTimeInterval(5 * 3600))) | المدة 20
        - \(codes[plan.blocks[1].id]) \(tasks[4].title) | غير مجدولة
        - \(codes[tasks[6].id]) الاتصال بصديق | الساعة \(ReviewText.clock(plan.blocks[2].start))
        # الإعدادات
        - وقت النوم: 00:30
        - إقامة الفجر بعد الأذان: 30
        # نهاية يومي
        """
        XCTAssertEqual(ReviewText.apply(dayText, to: state).problems, [])
        let chat = AssistantChat(key: { "sk-ant-test" })
        chat.messages = [.init(role: .user, text: "خفف جدولي هذا الأسبوع", payload: ""),
                         .init(role: .assistant, text: "أقترح تقصير القراءة ونقل القراءة مع زوجتي إلى هذا الأسبوع.\n" + reviewText, payload: "")]
        let folder = URL(fileURLWithPath: "/tmp/yawmi-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let screens: [(String, AnyView)] = [
            ("goals", AnyView(GoalsView().yawmiEnvironment(model))),
            ("goals-empty", AnyView(GoalsView().yawmiEnvironment(empty))),
            ("goal-detail", AnyView(NavigationStack { GoalDetailView(goalID: khatma.id) }.yawmiEnvironment(model))),
            ("goal-editor", AnyView(GoalEditor(goal: khatma, isNew: false).yawmiEnvironment(model))),
            ("goal-text", AnyView(GoalUpdateView(text: "القرآن +2").yawmiEnvironment(model))),
            ("review-paste", AnyView(ReviewPasteView(text: reviewText).yawmiEnvironment(model))),
            ("proposal", AnyView(ReviewPasteView(text: dayText, proposal: SyncProposal(id: "d", note: "أخّرت القراءة وقدّمت النوم.", block: dayText)).yawmiEnvironment(model))),
            ("duas", AnyView(DuaPickerView(key: PrayerCalculator.today(settings: state.settings.prayer).last?.focusKey ?? "").yawmiEnvironment(model))),
            ("focus-settings", AnyView(NavigationStack { Form { PrayerFocusSection() } }.yawmiEnvironment(model))),
            ("sync", AnyView(Form { SyncSection(sync: DataSync(token: { nil })) }.yawmiEnvironment(model))),
            ("assistant", AnyView(NavigationStack { AssistantView(chat: chat) }.yawmiEnvironment(model))),
            ("assistant-key", AnyView(Form { AssistantKeySection() }.yawmiEnvironment(model))),
            ("lists", AnyView(ListsView().yawmiEnvironment(model))),
            ("list-order", AnyView(ListOrderView(list: state.sortedLists[0], tasks: tasks).yawmiEnvironment(model))),
            ("important", AnyView(ImportantChecklistView().yawmiEnvironment(model))),
            ("account-editor", AnyView(AccountItemsEditor(items: state.accountability.active).yawmiEnvironment(model))),
            ("account-detail", AnyView(AccountItemDetail(item: state.accountability.active[4]).yawmiEnvironment(model))),
            ("settings", AnyView(NavigationStack { SettingsView() }.yawmiEnvironment(model))),
            ("day-calendar", AnyView(DayCalendarView(plan: plan).yawmiEnvironment(model))),
            ("today", AnyView(TodayView().yawmiEnvironment(model))),
            ("budget", AnyView(BudgetView().yawmiEnvironment(model))),
            ("new-day", AnyView(NewDayFlow { _ in true }.yawmiEnvironment(model))),
            ("new-day-pick", AnyView(NewDayFlow(step: 1) { _ in true }.yawmiEnvironment(model))),
            ("new-day-fit", AnyView(NewDayFlow(step: 3) { _ in true }.yawmiEnvironment(model))),
            ("week-progress", AnyView(NavigationStack { WeeklyProgressView() }.yawmiEnvironment(model))),
            ("block", AnyView(BlockSheet(block: plan.blocks[1]).yawmiEnvironment(model))),
            ("window", AnyView(DayWindowEditor(start: plan.start, end: plan.end, account: plan.start).yawmiEnvironment(model))),
            ("root", AnyView(RootView().yawmiEnvironment(model))),
        ]
        for (name, view) in screens {
            let window = UIWindow(windowScene: scene)
            window.overrideUserInterfaceStyle = .dark
            window.rootViewController = UIHostingController(rootView: view)
            window.makeKeyAndVisible()
            try await Task.sleep(nanoseconds: 700_000_000)
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1.5; return f }())
                .image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            let data = try XCTUnwrap(image.pngData())
            try data.write(to: folder.appendingPathComponent("\(name).png"))
            window.isHidden = true
        }
    }
}
