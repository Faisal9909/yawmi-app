import SwiftUI

// تبويب «المهم»: قائمة تشييك بسيطة لما يهم اليوم، بلا جدول زمني.
// العادات (بأقل القليل)، ومهام اليوم، والعبادات، ومراجعة الأسبوع عند حلولها.

struct ImportantChecklistView: View {
    @EnvironmentObject private var model: AppModel

    private var dayKey: String { model.plan?.dayKey ?? model.state.activeDayKey }
    private var travelActive: Bool { model.state.settings.travel.isActive }

    /// ما اخترته في «يوم جديد» فقط: المجدول والدرج والمنجز، بلا تكرار وبترتيب الجدول
    private var chosen: [TaskItem] {
        guard let plan = model.plan else { return [] }
        var seen = Set<UUID>()
        var ids: [UUID] = []
        let scheduled = plan.blocks.filter { !$0.isTravel }.sorted { $0.start < $1.start }.map(\.taskID)
        for id in scheduled + plan.tray + plan.done where !seen.contains(id) {
            seen.insert(id)
            ids.append(id)
        }
        return ids.compactMap { model.state.task($0) }
    }

    private var habits: [TaskItem] { chosen.filter(\.isRecurring) }

    /// مهام اليوم غير المتكررة: غير المنجزة أولًا ثم بالأولوية
    private var dayTasks: [TaskItem] {
        chosen.filter { !$0.isRecurring }
            .sorted { a, b in
                let ad = isDone(a), bd = isDone(b)
                if ad != bd { return !ad }
                return a.priority.rawValue > b.priority.rawValue
            }
    }

    private func isDone(_ task: TaskItem) -> Bool {
        model.plan?.done.contains(task.id) == true || model.state.wasCompleted(task.id, on: dayKey).completed
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            List {
                Section { AccountabilitySection() }.id("account")

                summary

                if model.needsReview {
                    Section {
                        Button {
                            model.showReview = true
                        } label: {
                            row(title: "راجع قوائم الأسبوع", detail: "أسبوع جديد", done: false, tint: .yellow)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if !habits.isEmpty {
                    Section("العادات") {
                        ForEach(habits) { habitRow($0) }
                    }
                }

                if !dayTasks.isEmpty {
                    Section("مهام اليوم") {
                        ForEach(dayTasks) { taskRow($0) }
                    }
                }

                if habits.isEmpty && dayTasks.isEmpty {
                    Section {
                        VStack(spacing: 10) {
                            Text(model.plan == nil ? "لم تبدأ يومك بعد" : "لم تختر مهامًا لهذا اليوم").font(.headline)
                            Text("ما تختاره في «يوم جديد» يظهر هنا فقط.").foregroundStyle(.secondary)
                            Button("يوم جديد") { model.showNewDay = true }.buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                }
            }
            .onChange(of: model.accountFocus, initial: true) { _, count in
                if count > 0 { withAnimation { proxy.scrollTo("account", anchor: .top) } }
            }
            }
            .navigationTitle("المهم")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu { ReviewMenuItems() } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("خيارات المراجعة")
                }
            }
            .overlay(alignment: .bottom) {
                UndoToast().animation(.spring, value: model.undo?.id)
            }
        }
    }

    // MARK: - الملخص

    private var summary: some View {
        let habitDone = habits.filter { model.state.wasCompleted($0.id, on: dayKey).completed }.count
        let taskDone = dayTasks.filter(isDone).count
        let account = model.state.accountTask(at: Date())
        let total = habits.count + dayTasks.count + (account == nil ? 0 : 1)
        let done = habitDone + taskDone + (account?.done == true ? 1 : 0)
        return Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(Fmt.day(model.plan?.start ?? Date())).font(.headline)
                    Spacer()
                    if total > 0 {
                        Text("\(Fmt.num(done)) من \(Fmt.num(total))")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(done == total ? .green : .secondary)
                    }
                }
                if total > 0 {
                    ProgressView(value: Double(done), total: Double(total))
                        .tint(done == total ? .green : .accentColor)
                }
                if travelActive {
                    Label("في السفر: لمسة واحدة تسجّل أقل القليل", systemImage: "airplane")
                        .font(.caption)
                        .foregroundStyle(.teal)
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - الصفوف

    private func habitRow(_ task: TaskItem) -> some View {
        let status = model.state.wasCompleted(task.id, on: dayKey)
        let detail = status.usedMinimum ? "أقل القليل" : nil
        return Button {
            toggle(task, done: status.completed, minimum: travelActive || model.plan?.minimumTasks.contains(task.id) == true)
        } label: {
            row(title: task.title, detail: detail, done: status.completed, tint: .orange)
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .leading) {
            if !status.completed {
                Button("كاملة") { model.complete(task.id, usedMinimum: false) }.tint(.green)
                Button("أقل القليل") { model.complete(task.id, usedMinimum: true) }.tint(.orange)
            }
        }
    }

    private func taskRow(_ task: TaskItem) -> some View {
        let done = isDone(task)
        let scheduled = model.plan?.blocks.first { $0.taskID == task.id && !$0.isTravel }
        let detail = done ? nil : scheduled.map { Fmt.time($0.start) }
        return Button {
            toggle(task, done: done, minimum: nil)
        } label: {
            row(title: task.title, detail: detail, done: done, tint: task.priority == .high ? .red : .accentColor)
        }
        .buttonStyle(.plain)
    }

    private func toggle(_ task: TaskItem, done: Bool, minimum: Bool?) {
        if done {
            if let plan = model.plan, plan.done.contains(task.id) {
                model.restoreCompletedToday(task.id, planID: plan.id)
            }
        } else {
            model.complete(task.id, usedMinimum: minimum)
        }
    }

    private func row(title: String, detail: String?, done: Bool, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(done ? .green : tint)
            Text(title)
                .strikethrough(done)
                .foregroundStyle(done ? .secondary : .primary)
            Spacer(minLength: 8)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(done ? "\(title)، منجزة" : title)
    }
}
