import SwiftUI
import UIKit

// القوائم: «كل يوم» و«هذا الأسبوع» و«لاحقًا»، وتعديل المهام، والإضافة السريعة، ومراجعة الأسبوع.

struct ListsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var editingTask: TaskItem?
    @State private var editingList: TaskList?
    @State private var orderingList: TaskList?
    @State private var showDone = false
    @State private var confirmDeleteList: TaskList?

    var body: some View {
        NavigationStack {
            List {
                if model.needsReview {
                    Section {
                        Button { model.showReview = true } label: {
                            Label("راجع قوائم الأسبوع", systemImage: "calendar.badge.checkmark")
                        }
                    }
                }
                ForEach(model.state.sortedLists) { list in
                    Section {
                        let tasks = model.state.openTasks(in: list.id)
                        if tasks.isEmpty {
                            Text("فارغة").foregroundStyle(.secondary).font(.callout)
                        }
                        ForEach(tasks) { t in
                            TaskRow(task: t)
                                .contentShape(Rectangle())
                                .onTapGesture { editingTask = t }
                                .contextMenu {
                                    if t.isRecurring {
                                        Button {
                                            model.complete(t.id, usedMinimum: true)
                                        } label: { Label("أنجزت أقل القليل", systemImage: "flame.fill") }
                                    }
                                    if model.state.settings.trackCompletionLevels {
                                        ForEach(CompletionLevel.allCases) { level in
                                            Button(level.title) { model.complete(t.id, level: level) }
                                        }
                                    }
                                }
                                .swipeActions(edge: .leading) {
                                    Button {
                                        model.complete(t.id)
                                    } label: { Label("أنجزتها", systemImage: "checkmark") }
                                        .tint(.green)
                                    if model.plan != nil && list.kind != .later {
                                        Button {
                                            model.addToToday(t.id)
                                        } label: { Label("لليوم", systemImage: "sun.max") }
                                            .tint(.orange)
                                    }
                                }
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        model.deleteTask(t.id)
                                    } label: { Label("حذف", systemImage: "trash") }
                                    if list.kind == .week {
                                        Button {
                                            model.move(t.id, to: .later)
                                        } label: { Label("لاحقًا", systemImage: "clock.arrow.circlepath") }
                                            .tint(.brown)
                                    } else if list.kind == .later {
                                        Button {
                                            model.move(t.id, to: .week)
                                        } label: { Label("هذا الأسبوع", systemImage: "calendar") }
                                            .tint(.blue)
                                    }
                                }
                        }
                        .onMove { source, destination in
                            var ids = tasks.map(\.id)
                            ids.move(fromOffsets: source, toOffset: destination)
                            model.update { $0.reorderTasks(in: list.id, to: ids) }
                        }
                        Button {
                            editingTask = newTask(in: list)
                        } label: {
                            Label("مهمة", systemImage: "plus")
                        }
                    } header: {
                        HStack {
                            ListDot(colorIndex: list.colorIndex)
                            Text(list.name)
                            Text("(\(Fmt.num(model.state.openTasks(in: list.id).count)))").foregroundStyle(.secondary)
                            Spacer()
                            Menu {
                                Button("ترتيب المهام") { orderingList = list }
                                Button("تعديل القائمة") { editingList = list }
                                if list.kind.canDelete {
                                    Button("حذف القائمة", role: .destructive) { confirmDeleteList = list }
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                        }
                    }
                }
                let done = model.state.tasks.filter { !$0.isRecurring && $0.isDone }
                if !done.isEmpty {
                    Section {
                        DisclosureGroup(isExpanded: $showDone) {
                            ForEach(done) { t in
                                HStack {
                                    Text(t.title).strikethrough().foregroundStyle(.secondary)
                                    Spacer()
                                    Button("أعدها") { model.restoreTask(t.id) }
                                        .buttonStyle(.borderless)
                                        .font(.caption)
                                }
                            }
                            Button("امسح المنجزة", role: .destructive) { model.clearDone() }
                        } label: {
                            Text("المنجزة (\(Fmt.num(done.count)))")
                        }
                    }
                }
            }
            .navigationTitle("القوائم")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button("مراجعة الأسبوع", systemImage: "calendar.badge.checkmark") { model.showReview = true }
                        ReviewMenuItems()
                    } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("خيارات القوائم")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editingList = TaskList(name: "", kind: .custom, colorIndex: Palette.task)
                    } label: {
                        Label("قائمة جديدة", systemImage: "folder.badge.plus")
                    }
                }
            }
            .sheet(item: $editingTask) { t in
                TaskEditor(task: t, isNew: model.state.task(t.id) == nil).yawmiEnvironment(model)
            }
            .sheet(item: $orderingList) { l in
                ListOrderView(list: l, tasks: model.state.openTasks(in: l.id)).yawmiEnvironment(model)
            }
            .sheet(item: $editingList) { l in
                ListEditor(list: l, isNew: !model.state.lists.contains { $0.id == l.id }).yawmiEnvironment(model)
            }
            .confirmationDialog(
                "حذف القائمة؟",
                isPresented: Binding(get: { confirmDeleteList != nil }, set: { if !$0 { confirmDeleteList = nil } }),
                titleVisibility: .visible
            ) {
                Button("حذف", role: .destructive) {
                    if let l = confirmDeleteList { model.deleteList(l.id) }
                    confirmDeleteList = nil
                }
            } message: {
                Text("مهامها تنتقل إلى «هذا الأسبوع».")
            }
            .overlay(alignment: .bottom) {
                UndoToast().animation(.spring, value: model.undo?.id)
            }
        }
    }

    private func newTask(in list: TaskList) -> TaskItem {
        var t = TaskItem(title: "", listID: list.id)
        if list.kind == .daily { t.recurrence = Recurrence(kind: .daily) }
        return t
    }
}

/// سطر واحد: الاسم، ثم الوقت أو المدة. بقية التفاصيل عند فتح المهمة.
struct TaskRow: View {
    @EnvironmentObject private var model: AppModel
    let task: TaskItem

    private var trailing: String? {
        if let minute = task.preferredMinute { return Fmt.time(DayMath.at(minute: minute, on: Date())) }
        return model.state.duration(of: task).map(Fmt.duration)
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(task.title)
            if task.priority == .high {
                Image(systemName: "exclamationmark").font(.caption.bold()).foregroundStyle(.red).accessibilityLabel("أولوية عالية")
            }
            Spacer(minLength: 8)
            if task.isRecurring && model.state.wasCompleted(task.id, on: model.state.activeDayKey).completed {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("أُنجزت اليوم")
            } else if let trailing {
                Text(trailing).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - تعديل مهمة

struct TaskEditor: View {
    enum TimeMode: String, CaseIterable, Identifiable {
        case noTime, preferred, fixed
        var id: String { rawValue }
        var title: String {
            switch self {
            case .noTime: return "بلا وقت"
            case .preferred: return "وقت مفضّل"
            case .fixed: return "موعد ثابت"
            }
        }
    }

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var task: TaskItem
    @State private var timeMode: TimeMode
    @State private var time: Date
    @State private var confirmDelete = false
    @State private var applyToToday: Bool
    let isNew: Bool
    let onSaved: ((UUID) -> Void)?

    init(task: TaskItem, isNew: Bool, applyToToday: Bool = false, onSaved: ((UUID) -> Void)? = nil) {
        _task = State(initialValue: task)
        _applyToToday = State(initialValue: applyToToday)
        let mode: TimeMode = task.preferredMinute == nil ? .noTime : (task.isFixed ? .fixed : .preferred)
        _timeMode = State(initialValue: mode)
        _time = State(initialValue: DayMath.at(minute: task.preferredMinute ?? 21 * 60, on: Date()))
        self.isNew = isNew
        self.onSaved = onSaved
    }

    private let travelOptions = [0, 10, 15, 20, 30, 45, 60, 90]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("عنوان المهمة", text: $task.title)
                    Picker("القائمة", selection: $task.listID) {
                        ForEach(model.state.sortedLists) { l in
                            Text(l.name).tag(l.id)
                        }
                    }
                }
                Section("المدة") {
                    DurationChips(minutes: $task.duration, allowNone: true)
                    if task.duration == nil, let l = model.state.list(task.listID), let d = l.defaultDuration {
                        Text("بلا مدة تعني مدة القائمة (\(Fmt.duration(d))).").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section {
                    Picker("الوقت", selection: $timeMode) {
                        ForEach(TimeMode.allCases) { m in Text(m.title).tag(m) }
                    }
                    .pickerStyle(.segmented)
                    if timeMode != .noTime {
                        DatePicker(timeMode == .fixed ? "وقت الموعد" : "الساعة", selection: $time, displayedComponents: .hourAndMinute)
                    }
                    if timeMode == .fixed {
                        Picker("تنقل قبله", selection: $task.travelBefore) {
                            ForEach(travelOptions, id: \.self) { m in Text(m == 0 ? "بلا تنقل" : Fmt.duration(m)).tag(m) }
                        }
                        Picker("تنقل بعده", selection: $task.travelAfter) {
                            ForEach(travelOptions, id: \.self) { m in Text(m == 0 ? "بلا تنقل" : Fmt.duration(m)).tag(m) }
                        }
                    }
                } footer: {
                    switch timeMode {
                    case .noTime: Text("توزَّع على أول فراغ مناسب.")
                    case .preferred: Text("توضع في وقتها، وإذا وقع على صلاة تتأخر حتى تنتهي.")
                    case .fixed: Text("توضع في وقتها تمامًا. التنقل اختياري، ويظهر منفصلًا يمكنك تحريكه أو فصله عن الموعد.")
                    }
                }
                Section {
                    Toggle("يمكن أداؤها أثناء التنقل أو المشي (استماع أو اتصال)", isOn: $task.duringTravel)
                    Toggle("يمكن أداء مهام أخرى أثناءها (مثل المشي)", isOn: $task.hostsOthers)
                    Toggle("آخر شيء قبل النوم", isOn: $task.atDayEnd)
                    Toggle("نبّهني عند بدايتها", isOn: $task.alertAtStart)
                }
                Section("الأولوية") {
                    Picker("الأولوية", selection: $task.priority) {
                        ForEach(Priority.allCases.reversed()) { p in Text(p.title).tag(p) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("التكرار") {
                    Picker("التكرار", selection: $task.recurrence.kind) {
                        ForEach(RecurrenceKind.allCases) { k in Text(k.title).tag(k) }
                    }
                    switch task.recurrence.kind {
                    case .weekdays:
                        WeekdayPicker(selection: $task.recurrence.weekdays, firstWeekday: model.state.settings.weekStartDay)
                    case .interval:
                        Stepper("كل \(Fmt.num(task.recurrence.interval)) أيام", value: $task.recurrence.interval, in: 2...60)
                    case .monthly:
                        Stepper("اليوم \(Fmt.num(task.recurrence.dayOfMonth)) من الشهر", value: $task.recurrence.dayOfMonth, in: 1...31)
                    default:
                        EmptyView()
                    }
                }
                Section {
                    TextField("وصف أقل القليل (مثل: صفحة واحدة، ٥ د مشي)", text: $task.minimumTitle)
                    DurationChips(minutes: $task.minimumDuration, options: [5, 10, 15, 20, 30], allowNone: true)
                    Toggle("إخفاء مؤقت أثناء السفر", isOn: $task.pauseInTravel)
                } header: {
                    Text("أقل القليل والسفر")
                } footer: {
                    Text("قليل مستمر خير من كثير منقطع: تُستخدم نسخة أقل القليل عند السفر أو ضيق الوقت لتحفظ استمرارية عادتك.")
                }
                Section("ملاحظات") {
                    TextField("ملاحظات", text: $task.notes, axis: .vertical)
                        .lineLimit(2...6)
                }
                if !isNew {
                    if let plan = model.plan,
                       plan.blocks.contains(where: { $0.taskID == task.id }) || plan.tray.contains(task.id) {
                        Section {
                            Toggle("طبّق الوقت والمدة والتنقل على اليوم أيضًا", isOn: $applyToToday)
                        } footer: {
                            Text("عند تفعيل الخيار تعاد جدولة هذه المهمة، وتبقى دون جدولة إذا تعارض وقتها. بدونه تبقى أوقات اليوم الحالية كما هي.")
                        }
                    }
                    Section {
                        if model.plan != nil {
                            Button("أضفها إلى درج اليوم") {
                                save()
                                model.addToToday(task.id)
                            }
                        }
                        Button("تكرار بنفس الخصائص") {
                            model.duplicateTask(task.id)
                            dismiss()
                        }
                        Button("حذف المهمة", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(isNew ? (timeMode == .fixed ? "موعد ثابت" : "مهمة جديدة") : "تعديل المهمة")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") { save() }
                        .disabled(task.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .confirmationDialog("حذف المهمة؟", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("حذف", role: .destructive) {
                    model.deleteTask(task.id)
                    dismiss()
                }
            } message: {
                Text("لا يمكن التراجع عن الحذف.")
            }
        }
    }

    private func save() {
        var t = task
        t.preferredMinute = timeMode == .noTime ? nil : time.minuteOfDay
        t.isFixed = timeMode == .fixed
        if !t.isFixed {
            t.travelBefore = 0
            t.travelAfter = 0
        }
        if t.recurrence.kind == .weekdays && t.recurrence.weekdays.isEmpty {
            t.recurrence.weekdays = [DayMath.cal.component(.weekday, from: Date())]
        }
        if let d = t.duration { t.duration = max(5, d) }
        t.minimumTitle = t.minimumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if let md = t.minimumDuration { t.minimumDuration = max(5, md) }
        model.saveTask(t, applyToToday: applyToToday)
        onSaved?(t.id)
        dismiss()
    }
}

struct WeekdayPicker: View {
    @Binding var selection: [Int]
    let firstWeekday: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Weekdays.ordered(from: firstWeekday), id: \.self) { d in
                let on = selection.contains(d)
                Button {
                    if on { selection.removeAll { $0 == d } } else { selection.append(d) }
                } label: {
                    Text(Weekdays.name(d))
                        .font(.system(size: 10, weight: on ? .bold : .regular))
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background(on ? Color.accentColor : Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle(on ? Color.white : Color.primary)
                }
                .buttonStyle(.borderless)
            }
        }
    }
}

// MARK: - تعديل قائمة

struct ListEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var list: TaskList
    let isNew: Bool

    init(list: TaskList, isNew: Bool) {
        _list = State(initialValue: list)
        self.isNew = isNew
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("اسم القائمة", text: $list.name)
                Section("اللون") {
                    Picker("اللون", selection: $list.colorIndex) {
                        ForEach(0..<Palette.colors.count, id: \.self) { i in
                            Text(Palette.names[i]).foregroundStyle(Palette.color(i)).tag(i)
                        }
                    }
                }
                Section("المدة الافتراضية لمهامها") {
                    DurationChips(minutes: $list.defaultDuration, allowNone: true)
                }
            }
            .navigationTitle(isNew ? "قائمة جديدة" : "تعديل القائمة")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") {
                        model.saveList(list)
                        dismiss()
                    }
                    .disabled(list.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

// MARK: - الإضافة السريعة

struct QuickAddView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var listID: UUID?
    @State private var minutes: Int?
    @State private var toToday = false
    @FocusState private var focused: Bool

    private var target: String { model.quickAddTarget }
    private var hasActiveDay: Bool { model.plan.map { $0.end > Date() && !$0.isClosed } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                TextField("ما المهمة؟", text: $title)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(add)
                if target == "normal" {
                    Picker("القائمة", selection: $listID) {
                        ForEach(model.state.sortedLists) { l in
                            Text(l.name).tag(Optional(l.id))
                        }
                    }
                }
                Section("المدة") {
                    DurationChips(minutes: $minutes, allowNone: true)
                }
                if target == "normal" && hasActiveDay {
                    Toggle("أضفها إلى درج اليوم", isOn: $toToday)
                }
                if target == "today" {
                    Text(hasActiveDay
                         ? "توضع في أول فراغ من الآن، وإن لم تجد فراغًا تبقى في الدرج."
                         : "لم تبدأ يومك بعد، فتُضاف إلى «هذا الأسبوع».")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(target == "today" ? "مهمة لليوم" : (target == "week" ? "مهمة لهذا الأسبوع" : "إضافة سريعة"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("أضف", action: add)
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if listID == nil { listID = model.state.listID(.week) ?? model.state.sortedLists.first?.id }
                focused = true
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func add() {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let m = minutes
        switch target {
        case "today":
            model.addTaskToToday(title: clean, minutes: m)
        case "week":
            let lid = model.state.listID(.week)
            model.update { s in _ = s.addTask(title: clean, listID: lid, minutes: m, toToday: false) }
        default:
            let lid = listID
            let today = toToday
            model.update { s in _ = s.addTask(title: clean, listID: lid, minutes: m, toToday: today) }
        }
        dismiss()
    }
}

// MARK: - مراجعة الأسبوع

struct WeeklyProgressView: View {
    @EnvironmentObject private var model: AppModel
    @State private var weekOffset = 0
    @State private var addingRecord = false

    private var start: Date {
        DayMath.addDays(weekOffset * 7, to: DayMath.weekStart(Date(), firstWeekday: model.state.settings.weekStartDay))
    }

    private func records(on day: Date) -> [TaskOutcome] {
        let key = DayMath.dayKey(day)
        var rows = model.state.outcomes[key] ?? [:]
        let legacy = Set(model.state.personal.signals.filter { $0.day == key && $0.kind == .completed }.compactMap(\.task))
        for task in model.state.tasks where legacy.contains(task.id) || task.lastDoneDay == key || task.doneAt.map(DayMath.dayKey) == key {
            let id = task.id.uuidString
            if rows[id] == nil { rows[id] = TaskOutcome(id: id, title: task.title, level: nil) }
        }
        return rows.values.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        let days = (0..<7).map { DayMath.addDays($0, to: start) }.filter { $0 <= Date() }
        let all = days.map { records(on: $0) }
        let count = all.joined().filter(\.completed).count
        let previous = (1...7).map { records(on: DayMath.addDays(-$0, to: start)) }.joined().filter(\.completed).count
        let dayCounts = all.map { $0.filter(\.completed).count }
        let peak = max(1, dayCounts.max() ?? 0)
        List {
            Section {
                HStack {
                    Button("السابق", systemImage: "chevron.forward") { weekOffset -= 1 }.buttonStyle(.borderless)
                    Spacer()
                    Text(Fmt.day(start)).font(.subheadline.bold())
                    Spacer()
                    Button("التالي", systemImage: "chevron.backward") { weekOffset += 1 }
                        .buttonStyle(.borderless).disabled(weekOffset == 0)
                }
                LabeledContent("الإنجازات المسجلة", value: Fmt.num(count))
                LabeledContent("الأسبوع السابق", value: Fmt.num(previous))
                Button("سجّل إنجازًا ليوم سابق", systemImage: "plus.circle") { addingRecord = true }
            }
            Section("اتجاه الأسبوع") {
                ForEach(Array(days.enumerated()), id: \.offset) { pair in
                    LabeledContent {
                        ProgressView(value: Double(dayCounts[pair.offset]), total: Double(peak))
                            .frame(width: 100)
                            .accessibilityHidden(true)
                        Text(all[pair.offset].isEmpty ? "غير مسجل" : Fmt.num(dayCounts[pair.offset]))
                            .font(.caption)
                    } label: {
                        Text(Fmt.day(pair.element))
                    }
                }
            }
            Section("الاستمرارية (قليل مستمر)") {
                let recurring = model.state.tasks.filter(\.isRecurring)
                if recurring.isEmpty {
                    Text("أضف مهامًا تتكرر يوميًا لتتبع استمراريتها هنا.").foregroundStyle(.secondary)
                } else {
                    ForEach(recurring) { task in
                        let c = model.state.continuity(for: task.id)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(task.title)
                                Spacer()
                                Text(c.currentStreak > 0 ? "سلسلة \(Fmt.num(c.currentStreak)) أيام" : "ابدأ اليوم بأقل القليل")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(c.currentStreak > 0 ? .orange : .secondary)
                            }
                            HStack(spacing: 8) {
                                Text("آخر ٧ أيام: \(Fmt.num(c.activeInLast7Days)) من ٧")
                                if c.minimumDaysInLast7 > 0 {
                                    Text("منها \(Fmt.num(c.minimumDaysInLast7)) بأقل القليل")
                                        .foregroundStyle(.teal)
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("حسب المهمة") {
                let byTask = Dictionary(grouping: all.joined().filter(\.completed), by: \.id)
                if byTask.isEmpty { Text("لا توجد إنجازات مسجلة لهذا الأسبوع.").foregroundStyle(.secondary) }
                ForEach(byTask.keys.sorted { (byTask[$0]?.last?.title ?? "") < (byTask[$1]?.last?.title ?? "") }, id: \.self) { id in
                    if let entries = byTask[id], let last = entries.last {
                        LabeledContent(last.title, value: "\(Fmt.num(entries.count)) أيام")
                    }
                }
            }
            ForEach(Array(days.enumerated()), id: \.offset) { pair in
                Section(Fmt.day(pair.element)) {
                    let rows = all[pair.offset]
                    if rows.isEmpty { Text("لا يوجد تسجيل").foregroundStyle(.secondary) }
                    ForEach(rows) { row in
                        LabeledContent(row.title, value: row.statusLabel)
                    }
                }
            }
        }
        .navigationTitle("إنجاز الأسبوع")
        .sheet(isPresented: $addingRecord) {
            BackfillProgressView(date: min(Date(), DayMath.addDays(6, to: start))).yawmiEnvironment(model)
        }
    }
}

private struct BackfillProgressView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var selected = Set<UUID>()
    @State private var level: CompletionLevel?
    @State private var extraTitles = ""

    init(date: Date) { _date = State(initialValue: date) }

    private var addedTitles: [String] {
        extraTitles.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("اليوم", selection: $date, in: ...Date(), displayedComponents: .date)
                if model.state.settings.trackCompletionLevels {
                    Picker("المستوى", selection: $level) {
                        Text("منجز دون تقييم").tag(CompletionLevel?.none)
                        ForEach(CompletionLevel.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                }
                TextField("مهام إضافية، سطر لكل مهمة", text: $extraTitles, axis: .vertical)
                ForEach(model.state.sortedLists) { list in
                    Section(list.name) {
                        ForEach(model.state.tasks.filter { $0.listID == list.id }) { task in
                            Toggle(task.title, isOn: Binding(get: { selected.contains(task.id) }, set: { checked in
                                if checked { selected.insert(task.id) } else { selected.remove(task.id) }
                            }))
                        }
                    }
                }
            }
            .navigationTitle("تسجيل إنجاز سابق")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("احفظ") {
                        let day = DayMath.dayKey(date)
                        let titles = addedTitles
                        model.update { state in
                            for id in selected { state.recordOutcome(id, day: day, level: level) }
                            for title in titles { state.recordHistoricalOutcome(title: title, day: day, level: level) }
                        }
                        dismiss()
                    }.disabled(selected.isEmpty && addedTitles.isEmpty)
                }
            }
        }
    }
}

struct WeeklyReviewView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private var oneOffs: [TaskItem] {
        let st = model.state
        return st.tasks
            .filter { !$0.isRecurring && !$0.isDone && (st.kind(of: $0) == .week || st.kind(of: $0) == .later) }
            .sorted { a, b in
                let ka = st.kind(of: a) == .week ? 0 : 1
                let kb = st.kind(of: b) == .week ? 0 : 1
                if ka != kb { return ka < kb }
                return a.createdAt < b.createdAt
            }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("لكل مهمة: «هذا الأسبوع» تظهر لك خيارًا في «يوم جديد»، و«لاحقًا» تختفي حتى المراجعة القادمة.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    NavigationLink("إنجاز الأسبوع") { WeeklyProgressView().yawmiEnvironment(model) }
                }
                Section {
                    ForEach(oneOffs) { t in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(t.title)
                            Picker("", selection: Binding(
                                get: { model.state.kind(of: t) },
                                set: { model.move(t.id, to: $0) }
                            )) {
                                Text("هذا الأسبوع").tag(ListKind.week)
                                Text("لاحقًا").tag(ListKind.later)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .navigationTitle("مراجعة الأسبوع")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text("مراجعة الأسبوع").font(.headline)
                        Text("يبدأ \(Fmt.day(DayMath.weekStart(Date(), firstWeekday: model.state.settings.weekStartDay)))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("انتهيت") {
                        model.finishReview()
                        dismiss()
                    }
                }
            }
        }
    }
}
