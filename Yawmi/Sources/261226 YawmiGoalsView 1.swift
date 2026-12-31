import SwiftUI

// تبويب «أهدافي»: دائرة لكل هدف، والعلامة عليها مكانك المفترض اليوم.

struct GoalsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var editing: Goal?

    private var untracked: [TaskItem] {
        let used = Set(model.state.goals.compactMap(\.taskID))
        guard let daily = model.state.listID(.daily) else { return [] }
        return model.state.openTasks(in: daily).filter { $0.isRecurring && !used.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            List {
                if model.state.goals.isEmpty {
                    Section {
                        Text("اختر عادة لتتبعها، أو أضف هدفًا بموعد من زر +.")
                            .foregroundStyle(.secondary)
                    }
                    Section("من «كل يوم»") {
                        ForEach(untracked) { task in
                            Button { model.update { $0.trackDaily(task) } } label: {
                                Label(task.title, systemImage: "plus.circle")
                            }
                        }
                    }
                } else {
                    Section {
                        ForEach(model.state.goals) { goal in
                            NavigationLink { GoalDetailView(goalID: goal.id).yawmiEnvironment(model) } label: { GoalRow(goal: goal) }
                                .swipeActions(edge: .leading) {
                                    Button("+ \(Fmt.amount(goal.perCompletion))") {
                                        model.update { $0.addProgress(goal.id, amount: goal.perCompletion) }
                                    }.tint(.green)
                                }
                        }
                        .onMove { from, to in model.update { $0.goals.move(fromOffsets: from, toOffset: to) } }
                    }
                }
                Section {
                    NavigationLink("إنجاز الأسبوع") { WeeklyProgressView().yawmiEnvironment(model) }
                }
            }
            .navigationTitle("أهدافي")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        ReviewMenuItems()
                        Button("تحديث سريع بالنص", systemImage: "text.badge.plus") { model.goalUpdateText = GoalUpdateText(text: "") }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("خيارات الأهداف")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("هدف جديد", systemImage: "target") { editing = Goal(title: "") }
                        if !model.state.goals.isEmpty && !untracked.isEmpty {
                            Menu("تتبّع عادة") {
                                ForEach(untracked) { task in
                                    Button(task.title) { model.update { $0.trackDaily(task) } }
                                }
                            }
                        }
                    } label: { Image(systemName: "plus") }
                        .accessibilityLabel("إضافة هدف")
                }
            }
            .sheet(item: $editing) { goal in GoalEditor(goal: goal, isNew: true).yawmiEnvironment(model) }
        }
    }
}

private extension GoalStatus {
    var color: Color {
        switch self {
        case .completed, .ahead: return .green
        case .onTrack: return .blue
        case .behind: return .orange
        case .farBehind, .expired: return .red
        }
    }
}

struct GoalRing: View {
    let pace: GoalPace
    var size: CGFloat = 54
    var line: CGFloat = 6

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.2), lineWidth: line)
            Circle().trim(from: 0, to: pace.fraction)
                .stroke(pace.status.color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if pace.status != .completed {
                // علامة المكان المفترض اليوم
                Capsule().fill(Color.primary)
                    .frame(width: 3, height: line + 6)
                    .offset(y: -size / 2)
                    .rotationEffect(.degrees(360 * pace.expectedFraction))
            }
            Text("\(Fmt.num(Int((pace.fraction * 100).rounded(.down))))٪")
                .font(.system(size: size * 0.25, weight: .bold, design: .rounded))
        }
        .frame(width: size, height: size)
        .padding(4)
        // الدائرة تدور مع عقارب الساعة في كل الاتجاهات
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("تحقق \(Fmt.num(Int(pace.fraction * 100))) بالمئة، والمفترض \(Fmt.num(Int(pace.expectedFraction * 100)))")
    }
}

private struct GoalRow: View {
    @EnvironmentObject private var model: AppModel
    let goal: Goal

    var body: some View {
        let pace = model.state.pace(of: goal)
        HStack(spacing: 14) {
            GoalRing(pace: pace)
            VStack(alignment: .leading, spacing: 4) {
                Text(goal.title).lineLimit(2)
                Text(pace.statusText).font(.subheadline.weight(.semibold)).foregroundStyle(pace.status.color)
            }
        }
        .padding(.vertical, 4)
    }
}

struct GoalDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let goalID: UUID
    @State private var editing: Goal?
    @State private var reached = ""
    @State private var confirmDelete = false

    var body: some View {
        if let goal = model.state.goal(goalID) {
            let pace = model.state.pace(of: goal)
            List {
                Section {
                    VStack(spacing: 18) {
                        GoalRing(pace: pace, size: 150, line: 14)
                        Text(pace.statusText).font(.title3.bold()).foregroundStyle(pace.status.color)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    LabeledContent("تحقق", value: "\(Fmt.amount(pace.done)) من \(Fmt.amount(pace.total)) \(goal.unit)")
                    LabeledContent("المفترض إلى أمس", value: Fmt.amount(pace.expected))
                    if let due = goal.dueDay.flatMap(DayMath.date(forKey:)) {
                        LabeledContent("الموعد", value: Fmt.day(due))
                    }
                } footer: {
                    if goal.isDaily { Text("يُحسب على آخر ٣٠ يومًا.") }
                }

                advice(goal, pace)

                Section("سجّل") {
                    Button {
                        model.update { $0.addProgress(goalID, amount: goal.perCompletion) }
                    } label: { Label("أضف \(Fmt.amount(goal.perCompletion)) \(goal.unit)", systemImage: "plus.circle.fill") }
                    HStack {
                        TextField("وصلت إلى", text: $reached).keyboardType(.decimalPad)
                        Button("احفظ") {
                            if let value = Fmt.parseDouble(reached) { model.update { $0.setProgress(goalID, total: value) } }
                            reached = ""
                        }
                        .buttonStyle(.borderless)
                        .disabled(Fmt.parseDouble(reached) == nil)
                    }
                }

                if !goal.entries.isEmpty {
                    Section("ما سجّلته") {
                        ForEach(goal.entries.reversed()) { entry in
                            LabeledContent(DayMath.date(forKey: entry.day).map(Fmt.day) ?? entry.day,
                                           value: Fmt.amount(entry.amount))
                                .swipeActions {
                                    Button("حذف", role: .destructive) {
                                        model.update { s in
                                            guard let i = s.goals.firstIndex(where: { $0.id == goalID }) else { return }
                                            s.goals[i].entries.removeAll { $0.id == entry.id }
                                        }
                                    }
                                }
                        }
                    }
                }
                Section { Button("حذف الهدف", role: .destructive) { confirmDelete = true } }
            }
            .navigationTitle(goal.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("تعديل") { editing = goal } }
            .sheet(item: $editing) { GoalEditor(goal: $0, isNew: false).yawmiEnvironment(model) }
            .confirmationDialog("حذف الهدف؟", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("حذف", role: .destructive) {
                    dismiss()
                    model.update { $0.goals.removeAll { $0.id == goalID } }
                }
            } message: { Text("تبقى المهمة المرتبطة وسجلها كما هما.") }
        }
    }

    /// خيارات واضحة عند التأخر: زد، أو مدّد، أو خفّض
    @ViewBuilder
    private func advice(_ goal: Goal, _ pace: GoalPace) -> some View {
        let behind = pace.status == .behind || pace.status == .farBehind || pace.status == .expired
        if behind {
            Section("خياراتك") {
                if goal.isDaily {
                    Text("متوسطك \(Fmt.amount(pace.actual)) \(goal.unit) في اليوم، والمستهدف \(Fmt.amount(goal.target)).")
                } else if pace.status != .expired {
                    Label("زد إلى \(Fmt.amount(pace.needed)) \(goal.unit) يوميًا\(minutesText(goal, pace.needed))", systemImage: "arrow.up")
                }
                if let due = model.state.projectedDue(goal), due != goal.dueDay, let date = DayMath.date(forKey: due) {
                    Button { model.update { $0.replan(goalID, dueDay: due) } } label: {
                        Label("انقل الموعد إلى \(Fmt.day(date))", systemImage: "calendar")
                    }
                }
                if pace.status != .expired, let target = model.state.realisticTarget(goal) {
                    Button { model.update { $0.replan(goalID, target: target) } } label: {
                        Label("خفّض المستهدف إلى \(Fmt.amount(target)) \(goal.unit)", systemImage: "arrow.down")
                    }
                }
            }
        } else if pace.status == .ahead && !goal.isDaily {
            Section("خياراتك") {
                Label("يكفيك \(Fmt.amount(pace.needed)) \(goal.unit) يوميًا\(minutesText(goal, pace.needed))", systemImage: "arrow.down")
            }
        }
    }

    private func minutesText(_ goal: Goal, _ amount: Double) -> String {
        guard goal.perCompletion > 0, let task = goal.taskID.flatMap({ model.state.task($0) }),
              let minutes = model.state.duration(of: task) else { return "" }
        return "، نحو \(Fmt.duration(max(1, Int((Double(minutes) * amount / goal.perCompletion).rounded()))))"
    }
}

struct GoalEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var goal: Goal
    @State private var hasDue: Bool
    @State private var due: Date
    @State private var target: String
    @State private var baseline: String
    @State private var perCompletion: String
    let isNew: Bool

    init(goal: Goal, isNew: Bool) {
        _goal = State(initialValue: goal)
        _hasDue = State(initialValue: isNew || goal.dueDay != nil)
        _due = State(initialValue: goal.dueDay.flatMap(DayMath.date(forKey:)) ?? DayMath.addDays(29, to: Date()))
        _target = State(initialValue: isNew ? "" : Fmt.amount(goal.target))
        _baseline = State(initialValue: goal.baseline == 0 ? "" : Fmt.amount(goal.baseline))
        _perCompletion = State(initialValue: Fmt.amount(goal.perCompletion))
        self.isNew = isNew
    }

    private var result: Goal? {
        var g = goal
        g.title = g.title.trimmingCharacters(in: .whitespacesAndNewlines)
        g.unit = g.unit.trimmingCharacters(in: .whitespacesAndNewlines)
        if g.unit.isEmpty { g.unit = "مرة" }
        guard !g.title.isEmpty, let amount = Fmt.parseDouble(target), amount > 0,
              let each = Fmt.parseDouble(perCompletion), each > 0 else { return nil }
        g.target = amount
        g.perCompletion = each
        g.dueDay = hasDue ? DayMath.dayKey(due) : nil
        g.baseline = 0
        if hasDue && !baseline.isEmpty {
            guard let done = Fmt.parseDouble(baseline), done >= 0, done < amount else { return nil }
            g.baseline = done
        }
        return g
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("الهدف، مثل ختم القرآن", text: $goal.title)
                    Picker("النوع", selection: $hasDue) {
                        Text("أنهيه بتاريخ").tag(true)
                        Text("كل يوم").tag(false)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    field(hasDue ? "المستهدف كاملًا" : "المستهدف كل يوم", text: $target)
                    LabeledContent("الوحدة") {
                        TextField("جزء، صفحة، مرة", text: $goal.unit).multilineTextAlignment(.trailing)
                    }
                    if hasDue {
                        DatePicker("الموعد", selection: $due, in: Date()..., displayedComponents: .date)
                        field("أنجزت منه قبل البداية", text: $baseline)
                    }
                }
                Section {
                    Picker("المهمة المرتبطة", selection: $goal.taskID) {
                        Text("بلا").tag(UUID?.none)
                        ForEach(model.state.tasks.filter(\.isRecurring)) { Text($0.title).tag(Optional($0.id)) }
                    }
                    field(goal.taskID == nil ? "مقدار كل إضافة" : "كل إنجاز يساوي", text: $perCompletion)
                } footer: {
                    if goal.taskID != nil { Text("إنجاز المهمة كاملة يُحتسب هنا تلقائيًا.") }
                }
            }
            .navigationTitle(isNew ? "هدف جديد" : "تعديل الهدف")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("احفظ") {
                        guard let g = result else { return }
                        model.update { s in
                            if let i = s.goals.firstIndex(where: { $0.id == g.id }) { s.goals[i] = g } else { s.goals.append(g) }
                        }
                        dismiss()
                    }
                    .disabled(result == nil)
                }
            }
        }
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField("٠", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
        }
    }
}

struct GoalUpdateText: Identifiable {
    let id = UUID()
    var text: String
}

/// لصق تحديث جاهز من المحادثة أو كتابته. لا يُطبَّق شيء قبل الضغط على «طبّق».
struct GoalUpdateView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var text: String
    @State private var failed: [String] = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("القرآن +1", text: $text, axis: .vertical).lineLimit(3...10)
                    PasteButton(payloadType: String.self) { values in
                        let pasted = values.joined(separator: "\n")
                        Task { @MainActor in text = pasted }
                    }
                } footer: {
                    Text("سطر لكل هدف: «القرآن +2» للإضافة، و«القرآن = 14» لما وصلت إليه.")
                }
                if !failed.isEmpty {
                    Section("لم أفهم هذه الأسطر") { ForEach(failed, id: \.self) { Text($0).foregroundStyle(.red) } }
                }
            }
            .navigationTitle("تحديث الأهداف")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("طبّق") {
                        var result: (applied: Int, failed: [String]) = (0, [])
                        model.update { result = GoalText.apply(text, to: &$0) }
                        failed = result.failed
                        // تبقى الأسطر غير المفهومة وحدها حتى لا يُطبَّق غيرها مرتين
                        text = result.failed.joined(separator: "\n")
                        if failed.isEmpty { dismiss() }
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
