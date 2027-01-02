import SwiftUI

// الشاشة الرئيسية: التاريخ ونافذة اليوم والوقت الفارغ، ثم شريط المنجز، ثم التقويم، ثم الدرج.

struct TodayView: View {
    @EnvironmentObject private var model: AppModel
    @State private var editingWindow = false
    @State private var showingAlarms = false
    @State private var showingDayRecord = false
    @State private var showingRoutines = false
    @State private var showingWeeklyProgress = false
    @State private var showingTravel = false
    @State private var confirmRestore = false
    @State private var closingPlan: DayPlan?
    @State private var namingTemplate = false
    @State private var templateName = ""
    /// الرجوع للتطبيق يعيد قراءة ملاحظات «بيننا»
    @Environment(\.scenePhase) private var phase
    @AppStorage("calendarHintSeen") private var calendarHintSeen = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if #available(iOS 26.0, *) {
                    YawmiNextAlarmButton(isShowingSheet: showingAlarms) { showingAlarms = true }
                }
                TravelBannerView()
                // «بيننا» يظهر فقط إذا وصلت منه بنود مفتوحة
                if phase != .background, BaynanaTodayItem.hasOpenItems {
                    BaynanaTodaySection()
                }
                SyncCard(sync: model.sync)
                PrayerFocusCard()
                AccountTaskCard()
                if let plan = model.plan {
                    header(plan)
                    nowAndNext(plan)
                    if let feedback = model.manualFeedback {
                        HStack {
                            Text(feedback).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("إخفاء") { model.manualFeedback = nil }
                        }.padding(.horizontal).padding(.vertical, 4)
                    }
                    if !calendarHintSeen {
                        HStack {
                            Text("اضغط المهمة لتعديل وقتها، أو اضغط مطولًا ثم اسحبها. كبّر الجدول بإصبعين.")
                                .font(.caption)
                            Button("فهمت") { calendarHintSeen = true }
                        }.padding(.horizontal).padding(.vertical, 4)
                    }
                    if plan.isClosed {
                        ContentUnavailableView("أقفلت اليوم", systemImage: "moon.zzz",
                                               description: Text("جدول اليوم الجديد يظهر \(Fmt.time(plan.dayEnd))."))
                    } else {
                        DayCalendarView(plan: plan)
                    }
                    if !plan.tray.isEmpty { TrayView(plan: plan) }
                } else {
                    emptyState
                }
            }
            .overlay(alignment: .bottom) {
                UndoToast().animation(.spring, value: model.undo?.id)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        model.showNewDay = true
                    } label: {
                        Label("يوم جديد", systemImage: "sunrise")
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button { model.showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("الإعدادات")
                }
                ToolbarItem(placement: .principal) {
                    Text("يومي").font(.headline)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingAlarms = true } label: {
                        Image(systemName: "alarm")
                    }
                    .accessibilityLabel("المنبهات")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.quickAddTarget = "today"
                        model.showQuickAdd = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("إضافة مهمة لليوم")
                }
                if model.state.previousPlan != nil {
                    ToolbarItem(placement: .secondaryAction) {
                        Button("استعد الخطة السابقة") { confirmRestore = true }
                    }
                }
                if let plan = model.plan {
                    ToolbarItem(placement: .secondaryAction) {
                        Menu("خيارات اليوم") {
                            if !plan.isClosed && plan.end > Date() {
                                Button("تأخرت؟ أعد توزيع المتبقي", systemImage: "arrow.triangle.2.circlepath") { model.replanRemaining() }
                            }
                            Button("سجل اليوم", systemImage: "clock.arrow.circlepath") { showingDayRecord = true }
                            Button("وضع السفر والقصر والجمع", systemImage: "airplane") { showingTravel = true }
                            Button("عبادات اليوم", systemImage: "moon.stars") { showingRoutines = true }
                            Button("إنجاز الأسبوع", systemImage: "chart.bar") { showingWeeklyProgress = true }
                            Menu("أذكار النوم", systemImage: "moon.stars") {
                                Picker("موعد التذكير", selection: Binding(
                                    get: { model.state.settings.sleepRemembranceTiming },
                                    set: { timing in model.updateSettings { $0.sleepRemembranceTiming = timing } }
                                )) {
                                    ForEach(SleepRemembranceTiming.allCases) { timing in Text(timing.title).tag(timing) }
                                }
                            }
                            Button("احفظ اليوم كقالب") {
                                templateName = ""
                                namingTemplate = true
                            }
                            if !plan.isClosed {
                                Button("إقفال اليوم") { closingPlan = plan }
                            }
                        }
                    }
                }
            }
            .task(id: model.plan?.dayEnd) {
                // التطبيق مفتوح عند نهاية اليوم
                guard let end = model.plan?.dayEnd, end > Date() else { return }
                try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow + 1))
                if !Task.isCancelled { model.rollDayIfNeeded() }
            }
            .navigationDestination(isPresented: $model.showSettings) { SettingsView() }
            .sheet(isPresented: $editingWindow) {
                if let plan = model.plan {
                    DayWindowEditor(start: plan.start, end: plan.end, account: model.state.accountability.dueDate(at: plan.start)).yawmiEnvironment(model)
                }
            }
            .sheet(isPresented: $showingAlarms) {
                YawmiAlarmsSheet().yawmiEnvironment(model)
            }
            .sheet(isPresented: $showingDayRecord) {
                DayRecordView().yawmiEnvironment(model)
            }
            .sheet(isPresented: $showingRoutines) {
                RoutineChecklistView(title: "عبادات اليوم", items: model.state.dailyRoutines).yawmiEnvironment(model)
            }
            .sheet(isPresented: $showingWeeklyProgress) {
                NavigationStack { WeeklyProgressView().yawmiEnvironment(model) }
            }
            .sheet(isPresented: $showingTravel) {
                TravelHubSheet().yawmiEnvironment(model)
            }
            .sheet(item: $closingPlan) { plan in
                CloseDayView(plan: plan).yawmiEnvironment(model)
            }
            .alert("حفظ قالب اليوم", isPresented: $namingTemplate) {
                TextField("اسم القالب", text: $templateName)
                Button("حفظ") { model.saveTemplate(name: templateName) }
                Button("إلغاء", role: .cancel) {}
            }
            .confirmationDialog("استعادة الخطة السابقة؟", isPresented: $confirmRestore, titleVisibility: .visible) {
                Button("استعد الجدول السابق") { model.restorePreviousPlan() }
            } message: {
                Text("سيستبدل الجدول الحالي، مع الحفاظ على إنجاز المهام وتعديلاتها.")
            }
        }
    }

    /// سطر واحد: ما يجري الآن، أو التالي ووقته
    private func nowAndNext(_ plan: DayPlan) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let blocks = plan.blocks.filter { !$0.isTravel }.sorted { $0.start < $1.start }
            let current = blocks.filter { $0.start <= context.date && $0.end > context.date }
            let next = blocks.first { $0.start > context.date }
            HStack(spacing: 8) {
                if plan.isClosed {
                    Text("أقفلت اليوم").foregroundStyle(.secondary)
                } else if !current.isEmpty {
                    Text("الآن").foregroundStyle(.secondary)
                    Text(current.map { $0.title }.joined(separator: "، ")).fontWeight(.semibold).lineLimit(1)
                } else if let next {
                    Text("التالي").foregroundStyle(.secondary)
                    Text(next.title).fontWeight(.semibold).lineLimit(1)
                } else {
                    Text("لا شيء مجدول بعد الآن").foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if let next, current.isEmpty, !plan.isClosed {
                    Text(Fmt.time(next.start))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(Color.accentColor)
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal)
            .padding(.bottom, 4)
        }
    }

    private func header(_ plan: DayPlan) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            HStack(alignment: .center) {
                Text(Fmt.day(plan.start)).font(.headline)
                Spacer()
                Button {
                    editingWindow = true
                } label: {
                    freeText(plan, now: ctx.date)
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.plain)
                .accessibilityHint("من \(Fmt.time(plan.start)) إلى \(Fmt.time(plan.end))، اضغط للتعديل")
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
        }
    }

    /// الفراغ المتبقي: ما لك وما لأهلك
    @ViewBuilder
    private func freeText(_ plan: DayPlan, now: Date) -> some View {
        if plan.end < now {
            Text("انتهى اليوم").foregroundStyle(.secondary)
        } else {
            let free = model.freeSegments(from: now)
            let family = FreeTime.minutes(free, .family)
            HStack(spacing: 10) {
                Text("لي \(Fmt.duration(FreeTime.minutes(free, .mine)))").foregroundStyle(TimeOwner.mine.color)
                if family > 0 {
                    Text("لأهلي \(Fmt.duration(family))").foregroundStyle(TimeOwner.family.color)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 16) {
                TravelPrayerSummaryCard()
                    .padding(.top, 8)
                Image(systemName: model.state.settings.travel.isActive ? "airplane.circle.fill" : "sunrise.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(model.state.settings.travel.isActive ? .teal : .orange)
                    .padding(.top, model.state.settings.travel.isActive ? 8 : 36)
                Text(model.state.settings.travel.isActive ? "يوم سفر خفيف ومستمر" : "ابدأ يومك")
                    .font(.title2.bold())
                Text(model.state.settings.travel.isActive
                     ? "حافظ على أقل القليل من شريط «قليل مستمر» بالأعلى، أو ابدأ خطة ليومك إن رغبت بترتيب أوقاتك."
                     : "اختر مهام اليوم، وحدّد مددها، وتأكّد أن الوقت يكفي، ثم نوزّعها لك.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 32)
                Button {
                    model.showNewDay = true
                } label: {
                    Text("يوم جديد").font(.headline).frame(maxWidth: 220).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                if !model.state.settings.travel.isActive {
                    Button {
                        showingTravel = true
                    } label: {
                        Label("مسافر؟ فعّل وضع السفر والقصر والجمع", systemImage: "airplane")
                            .font(.subheadline)
                    }
                }
                if model.needsReview {
                    Button("راجع قوائم الأسبوع أولًا") { model.showReview = true }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 24)
        }
    }
}

struct RoutineChecklistView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var alarm: RoutineItem?
    let title: String
    let items: [RoutineItem]

    var body: some View {
        NavigationStack {
            List {
                if let plan = model.plan {
                    let visible = Set(model.state.dailyRoutines.map(\.id))
                    let rows = items.filter { visible.contains($0.id) }
                    if rows.isEmpty { Text("لا توجد عبادات ضمن نافذة اليوم.").foregroundStyle(.secondary) }
                    ForEach(rows) { item in
                        let done = plan.completedRoutines.contains(item.id)
                        HStack {
                            Button {
                                model.update { $0.setRoutineDone(item.id, planID: plan.id, done: !done) }
                            } label: {
                                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(done ? "أعد \(item.title)" : "أنجز \(item.title)")
                            VStack(alignment: .leading) {
                                Text(item.title)
                                Text(Fmt.time(item.start)).font(.caption).foregroundStyle(.secondary)
                                if let level = model.state.outcomes[plan.dayKey]?[item.anchor.outcomeID]?.level {
                                    Text(level.title).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if model.state.settings.trackCompletionLevels {
                                Menu("المستوى", systemImage: "chart.bar") {
                                    ForEach(CompletionLevel.allCases) { level in
                                        Button(level.title) {
                                            model.update { $0.setRoutineDone(item.id, planID: plan.id, done: level != .notDone, level: level) }
                                        }
                                    }
                                }.buttonStyle(.borderless)
                            }
                            Button { alarm = item } label: { Image(systemName: "alarm") }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("اضبط منبه \(item.title)")
                        }
                    }
                }
            }
            .navigationTitle(title)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        }
        .sheet(item: $alarm) { item in YawmiAlarmsSheet(routine: item).yawmiEnvironment(model) }
    }
}

private struct DayRecordView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let plan = model.plan {
                    let completed = plan.done.compactMap { model.state.task($0) }
                    let olderDeferrals = model.state.personal.signals.filter {
                        $0.kind == .deferred && $0.day == plan.dayKey
                    }.compactMap(\.task)
                    let ids = Set(plan.deferred.keys).union(olderDeferrals)
                    let postponed = ids.subtracting(plan.done).compactMap { model.state.task($0) }
                        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                    Section("المنجز") {
                        if completed.isEmpty { Text("لا توجد مهام منجزة.").foregroundStyle(.secondary) }
                        ForEach(completed) { task in
                            let outcome = model.state.outcomes[plan.dayKey]?[task.id.uuidString]
                            let detail = outcome.flatMap { $0.usedMinimum || $0.level != nil ? $0.statusLabel : nil }
                            row(task.title, detail: detail, canRestore: !plan.isClosed) {
                                model.restoreCompletedToday(task.id, planID: plan.id)
                            }
                            .contextMenu {
                                if model.state.settings.trackCompletionLevels {
                                    ForEach(CompletionLevel.allCases.filter { $0 != .notDone }) { level in
                                        Button(level.title) {
                                            model.update { $0.recordOutcome(task.id, day: plan.dayKey, level: level) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Section("المؤجل") {
                        if postponed.isEmpty { Text("لا توجد مهام مؤجلة.").foregroundStyle(.secondary) }
                        ForEach(postponed) { task in
                            let deferral = plan.deferred[task.id]
                            row(task.title, detail: deferral?.label, canRestore: !plan.isClosed && deferral != nil) {
                                model.restoreDeferredToday(task.id, planID: plan.id)
                            }
                        }
                    }
                }
            }
            .navigationTitle("سجل اليوم")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } }
            }
        }
    }

    private func row(_ title: String, detail: String?, canRestore: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            if canRestore {
                Button("استعد", action: action)
                    .buttonStyle(.borderless)
                    .accessibilityLabel("استعد \(title)")
            }
        }
    }
}

// MARK: - تعديل بداية اليوم ونهايته

struct DayWindowEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var start: Date
    @State var end: Date
    @State var account: Date

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("يبدأ يومك", selection: $start, displayedComponents: .hourAndMinute)
                DatePicker("وقت النوم", selection: $end, displayedComponents: .hourAndMinute)
                Text(summary).foregroundStyle(.secondary)
                if !model.state.accountability.active.isEmpty {
                    Section {
                        DatePicker("محاسبة اليوم", selection: $account, displayedComponents: .hourAndMinute)
                    } footer: {
                        Text("لهذا اليوم وحده. وفي الجدول اضغط عليها مطولًا ثم اسحبها. موعدها اليومي في الإعدادات.")
                    }
                }
                let affected = model.affectedByWindow(start: normalized.0, end: normalized.1)
                if !affected.isEmpty {
                    Section("ستعود إلى المهام غير المجدولة") {
                        ForEach(affected) { block in
                            Text(block.title)
                        }
                        Text("يشمل ذلك المهام التي يخرج تنقلها عن النافذة. لن يتغير وقت الموعد الثابت تلقائيًا.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let check = model.sleepCheck(bedtime: normalized.1) {
                    SleepCheckRow(check: check)
                }
            }
            .navigationTitle("نافذة اليوم")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") {
                        let (s, e) = normalized
                        model.setWindow(start: s, end: e)
                        moveAccount()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func moveAccount() {
        guard let plan = model.plan else { return }
        let chosen = Accountability.date(minute: account.minuteOfDay, dayOf: plan.start)
        if chosen != model.state.accountability.dueDate(at: plan.start) { model.moveAccount(to: chosen) }
    }

    private var normalized: (Date, Date) {
        let base = model.plan?.start ?? Date()
        let s = DayMath.at(minute: start.minuteOfDay, on: base)
        return (s, AppModel.endAfter(start: s, minute: end.minuteOfDay))
    }

    private var summary: String {
        let (s, e) = normalized
        return "من \(Fmt.time(s)) إلى \(Fmt.time(e)) (\(Fmt.duration(DayMath.minutes(from: s, to: e))))"
    }
}

struct SleepCheckRow: View {
    let check: SleepCheck

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(check.isShort ? "⚠️" : "🛌")
            VStack(alignment: .leading, spacing: 2) {
                Text("\(check.isTravel ? "أذان الفجر" : "إقامة الفجر") \(Fmt.time(check.fajrIqama))، ونومك \(Fmt.duration(check.minutes))")
                if check.isShort {
                    Text("النوم أقل من المطلوب، فكّر في النوم أبكر.")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .font(.callout)
    }
}

// MARK: - الدرج: مهام اليوم التي لم تُجدول

struct TrayView: View {
    @EnvironmentObject private var model: AppModel
    let plan: DayPlan
    @State private var editingTask: TaskItem?
    @State private var proposedParts: [PlannedBlock] = []
    @State private var showingSplit = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("غير مجدولة").font(.subheadline.bold())
                Text(Fmt.num(plan.tray.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if !plan.tray.isEmpty {
                    Button {
                        model.distributeTray()
                    } label: {
                        Label("وزّع", systemImage: "wand.and.stars")
                            .font(.subheadline)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            if !plan.tray.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(plan.tray, id: \.self) { id in
                            if let t = model.state.task(id) {
                                trayChip(t)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .sheet(item: $editingTask) { task in
            TaskEditor(task: task, isNew: false, applyToToday: true).yawmiEnvironment(model)
        }
        .confirmationDialog("تقسيم المهمة إلى فترتين", isPresented: $showingSplit, titleVisibility: .visible) {
            Button("اعتمد التقسيم") { model.applySplit(proposedParts, planID: plan.id) }
        } message: {
            Text(proposedParts.map { Fmt.range($0.start, $0.end) }.joined(separator: "، "))
        }
    }

    private func trayChip(_ t: TaskItem) -> some View {
        let minutes = model.trayMinutes(t.id)
        let color = Palette.color(model.state.colorIndex(of: t))
        return HStack(spacing: 6) {
            Text(t.title).font(.subheadline).lineLimit(1)
            Text(Fmt.duration(minutes)).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: 240, alignment: .leading)
        .accessibilityHint(plan.trayReasons[t.id.uuidString] ?? "اضغط لوضعها في أول فراغ")
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .draggable(t.id.uuidString) {
            Text(t.title)
                .padding(8)
                .background(color.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
        }
        .onTapGesture { model.placeNow(t.id) }
        .contextMenu {
            if !t.isFixed && !t.hostsOthers && !t.atDayEnd && minutes >= 30 {
                Button {
                    proposedParts = model.splitProposal(t)
                    if proposedParts.isEmpty {
                        model.notice = UserNotice(message: "لم نجد فراغين يكفيان لتقسيم المهمة اليوم.")
                    } else {
                        showingSplit = true
                    }
                } label: { Label("اقترح تقسيمها إلى فترتين", systemImage: "scissors") }
            }
            Button {
                editingTask = t
            } label: { Label("عدّل الوقت أو المدة", systemImage: "pencil") }
            Button {
                model.placeNow(t.id)
            } label: { Label("ضعها في أول فراغ", systemImage: "calendar.badge.plus") }
            Button {
                model.complete(t.id)
            } label: { Label("أنجزتها", systemImage: "checkmark.circle") }
            if t.isRecurring {
                Button {
                    model.complete(t.id, usedMinimum: true)
                } label: { Label("أنجزت أقل القليل", systemImage: "flame") }
            }
            Button {
                model.removeFromDay(t.id)
            } label: { Label("احذفها من اليوم", systemImage: "tray.and.arrow.up") }
            if !t.isRecurring {
                Button {
                    model.move(t.id, to: .later)
                } label: { Label("انقلها إلى «لاحقًا»", systemImage: "clock.arrow.circlepath") }
            }
        }
    }
}
