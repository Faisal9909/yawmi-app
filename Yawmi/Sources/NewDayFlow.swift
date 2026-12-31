import SwiftUI

/// All wizard mutations stay in memory until the user approves the preview.
struct NewDaySession: View {
    let parent: AppModel
    @State private var baseline: AppState
    @StateObject private var draft: AppModel

    init(parent: AppModel) {
        self.parent = parent
        _baseline = State(initialValue: parent.state)
        _draft = StateObject(wrappedValue: AppModel(initialState: parent.state, persists: false))
    }

    var body: some View {
        NewDayFlow { proposed in
            var proposed = proposed
            proposed.previousPlan = baseline.plan
            let accepted = parent.adoptDraft(proposed, baseline: baseline)
            if !accepted { draft.notice = parent.notice; parent.notice = nil }
            return accepted
        }
        .yawmiEnvironment(draft)
        .alert(item: $draft.notice) { notice in
            Alert(title: Text("تعذر اعتماد اليوم"), message: Text(notice.message), dismissButton: .default(Text("حسنًا")))
        }
    }
}

// «يوم جديد»: زر واحد وأربع خطوات.
// ١ متى يبدأ يومك ومتى تنام · ٢ الاختيار · ٣ المدد · ٤ هل يكفي الوقت؟ ثم «وزّع».

struct NewDayFlow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let onCommit: (AppState) -> Bool

    enum Choice { case today, skip }

    struct PickSection: Identifiable {
        let id: String
        let title: String
        let ids: [UUID]
    }

    @State private var step = 0
    @State private var startTime = Date()
    @State private var endTime = Date()
    @State private var choices: [UUID: Choice] = [:]
    @State private var minutes: [UUID: Int] = [:]
    @State private var removed: Set<UUID> = []
    @State private var ready = false
    @State private var newTitle = ""
    @State private var newAppointment: TaskItem?
    @State private var selectedDay = Date()
    @State private var templateOrder: [UUID] = []
    @State private var suggestedTimes: [UUID: Int] = [:]
    @State private var minimumTasks: Set<UUID> = []
    @State private var minimumMode = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                switch step {
                case 0: windowStep
                case 1: pickStep
                case 2: durationStep
                default: fitStep
                }
                bottomBar
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إلغاء") { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(stepTitle).font(.headline)
                        Text("الخطوة \(Fmt.num(step + 1)) من \(Fmt.num(4))").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .sheet(item: $newAppointment) { t in
                TaskEditor(task: t, isNew: true) { id in
                    choices[id] = .today
                }
                .yawmiEnvironment(model)
            }
        }
        .onAppear {
            guard !ready else { return }
            let (s, e) = model.defaultWindow()
            startTime = s
            selectedDay = s
            endTime = e
            minimumMode = model.state.settings.travel.isActive && model.state.settings.travel.preferMinimumHabits
            preselectFixed()
            preselectDeferred()
            ready = true
        }
    }

    private var stepTitle: String {
        switch step {
        case 0: return "متى يبدأ يومك؟"
        case 1: return "ماذا ستفعل اليوم؟"
        case 2: return "كم تستغرق؟"
        default: return "معاينة خطة اليوم"
        }
    }

    // MARK: - الحسابات

    private var window: Interval {
        let s = DayMath.at(minute: startTime.minuteOfDay, on: selectedDay)
        return Interval(start: s, end: AppModel.endAfter(start: s, minute: endTime.minuteOfDay))
    }

    private var dayKey: String { DayMath.dayKey(window.start) }

    private func uniq(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// المواعيد الثابتة المستحقة اليوم تُختار تلقائيًا (ويمكنك إلغاؤها)
    private func preselectFixed() {
        let st = model.state
        let day = window.start
        for t in st.tasks where t.isFixed && t.preferredMinute != nil && st.kind(of: t) != .later
            && st.personal.available(t.id, on: dayKey) {
            if st.isOpen(t) || st.isDueRecurring(t, on: day) { choices[t.id] = .today }
        }
    }

    private func preselectDeferred() {
        for (id, day) in model.state.personal.deferredUntil where day == dayKey && choices[id] == nil {
            choices[id] = .today
        }
    }

    private var sections: [PickSection] {
        let st = model.state
        let day = window.start
        var used = Set<UUID>()
        var out: [PickSection] = []

        func visible(_ t: TaskItem) -> Bool {
            let pausedForTravel = model.state.settings.travel.isActive && t.pauseInTravel && choices[t.id] != .today
            return !pausedForTravel && choices[t.id] != .skip && st.kind(of: t).showsInNewDay && st.personal.available(t.id, on: dayKey)
        }

        if let p = st.plan {
            let ids = uniq(p.blocks.filter { !$0.isTravel }.map { $0.taskID } + p.tray).filter { id in
                guard let t = st.task(id) else { return false }
                return st.isOpen(t) && visible(t)
            }
            if !ids.isEmpty { out.append(PickSection(id: "left", title: "لم تُنجز في الخطة السابقة", ids: ids)) }
            used.formUnion(ids)
        }

        let recurring = st.tasks.filter {
            !used.contains($0.id) && $0.isRecurring && $0.lastDoneDay != dayKey && visible($0)
                && (st.isDueRecurring($0, on: day) || st.personal.deferredUntil[$0.id] == dayKey)
        }.map(\.id)
        if !recurring.isEmpty { out.append(PickSection(id: "daily", title: "كل يوم", ids: recurring)) }
        used.formUnion(recurring)

        for l in st.sortedLists where l.kind.showsInNewDay {
            let ids = st.tasks.filter { $0.listID == l.id && !used.contains($0.id) && st.isOpen($0) && visible($0) }.map { $0.id }
            if !ids.isEmpty { out.append(PickSection(id: l.id.uuidString, title: l.name, ids: ids)) }
            used.formUnion(ids)
        }
        return out
    }

    private var picked: [UUID] {
        let visible = sections.flatMap { $0.ids }
        return uniq(templateOrder.filter { visible.contains($0) } + visible).filter { choices[$0] == .today }
    }

    private var familiarTasks: [TaskItem] {
        guard model.state.personal.learning else { return [] }
        let eligible = Set(sections.flatMap { $0.ids })
        let weekday = DayMath.cal.component(.weekday, from: selectedDay)
        let matching = model.state.personal.signals.filter { event in
            guard event.kind == .completed, event.day < dayKey,
                  let date = DayMath.date(forKey: event.day) else { return false }
            return DayMath.cal.component(.weekday, from: date) == weekday
        }
        var counts: [UUID: Int] = [:]
        for event in matching {
            if let id = event.task, eligible.contains(id) { counts[id, default: 0] += 1 }
        }
        return model.state.tasks.filter { counts[$0.id, default: 0] >= 2 && choices[$0.id] == nil }
            .sorted { counts[$0.id, default: 0] > counts[$1.id, default: 0] }
            .prefix(3).map { $0 }
    }

    private var included: [UUID] { picked.filter { !removed.contains($0) } }

    private func minutesFor(_ id: UUID) -> Int {
        if let m = minutes[id] { return m }
        if let t = model.state.task(id) {
            if minimumTasks.contains(id) { return model.state.resolvedMinimumDuration(of: t) }
            if let m = model.state.duration(of: t) { return m }
        }
        return 30
    }

    private var needsDuration: [UUID] {
        let st = model.state
        return picked.filter { id in
            guard let t = st.task(id) else { return false }
            if minimumTasks.contains(id) { return false }
            return st.settings.askDurationAlways || st.duration(of: t) == nil
        }
    }

    private var candidates: [Candidate] {
        included.enumerated().compactMap { pair -> Candidate? in
            guard let t = model.state.task(pair.element) else { return nil }
            var task = t
            if !task.isFixed { task.preferredMinute = suggestedTimes[task.id] ?? task.preferredMinute }
            return model.candidate(task, minutes: minutesFor(pair.element), order: pair.offset, isMinimum: minimumTasks.contains(t.id))
        }
    }

    /// مهام متكررة مختارة بمدتها الكاملة يمكن تخفيفها إلى «أقل القليل» بدل حذفها عند ضيق الوقت
    private var shrinkableToMinimum: [TaskItem] {
        included.compactMap { id -> TaskItem? in
            guard !minimumTasks.contains(id), let t = model.state.task(id), t.isRecurring, !t.isFixed else { return nil }
            let current = minutesFor(id)
            let minDur = model.state.resolvedMinimumDuration(of: t)
            return minDur < current ? t : nil
        }
    }

    private var availableMinutes: Int { Scheduler.freeMinutes(in: window, busy: model.busy(in: window)) }
    private var neededMinutes: Int { model.neededMinutes(candidates) }
    private var diff: Int { availableMinutes - neededMinutes }
    private var preview: ScheduleResult {
        Scheduler.distribute(candidates, window: window, busy: model.busy(in: window), gap: model.gap)
    }

    struct PreviewEvent: Identifiable {
        let id: String
        let title: String
        let start: Date
        let end: Date
    }

    private var previewEvents: [PreviewEvent] {
        let tasks = preview.placed.map { PreviewEvent(id: "\($0.taskID)-\($0.isTravel)-\($0.isBefore)", title: $0.title, start: $0.start, end: $0.end) }
        let prayers = model.prayers(in: window).map { PreviewEvent(id: "prayer-\($0.id)", title: "صلاة \($0.title)", start: $0.start, end: $0.end) }
        return (tasks + prayers).sorted { $0.start < $1.start }
    }

    private var suggested: [UUID] {
        Scheduler.suggestRemovals(candidates, shortage: -diff, gap: model.gap)
    }

    // MARK: - ١ النافذة

    private var windowStep: some View {
        let w = window
        let prayers = model.prayers(in: w)
        return Form {
            if model.state.settings.travel.isActive {
                let travel = model.state.settings.travel
                let da = travel.prayer.dhuhrAsrMode(on: dayKey)
                let mi = travel.prayer.maghribIshaMode(on: dayKey)
                let dayStops = travel.stopsForDay(dayKey)
                Section("وضع السفر · \(travel.destination.isEmpty ? model.state.settings.prayer.placeName : travel.destination)") {
                    if let hotel = travel.hotel(on: dayKey) {
                        LabeledContent("السكن", value: hotel)
                    }
                    Picker("الظهر والعصر اليوم", selection: Binding(
                        get: { da },
                        set: { model.setDayPrayerCombine(dhuhrAsr: $0, maghribIsha: mi, dayKey: dayKey) }
                    )) {
                        ForEach(PrayerCombineMode.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("المغرب والعشاء اليوم", selection: Binding(
                        get: { mi },
                        set: { model.setDayPrayerCombine(dhuhrAsr: da, maghribIsha: $0, dayKey: dayKey) }
                    )) {
                        ForEach(PrayerCombineMode.allCases) { Text($0.title).tag($0) }
                    }
                    if !dayStops.isEmpty {
                        Button {
                            let added = model.importTripStops(for: dayKey, scheduleIntoCurrentPlan: false)
                            for stop in dayStops {
                                if let task = model.state.tasks.first(where: { $0.title == stop.title && !$0.isDone }) {
                                    choices[task.id] = .today
                                    minutes[task.id] = stop.duration
                                }
                            }
                            if added == 0 { preselectFixed() }
                        } label: {
                            Label("أضف محطات رحلة اليوم (\(Fmt.num(dayStops.count)))", systemImage: "airplane")
                        }
                    }
                }
            }
            if !model.state.personal.templates.isEmpty {
                Section("قوالب أيامي") {
                    ForEach(model.state.personal.templates) { template in
                        let tasks = template.tasks.compactMap { model.state.task($0) }
                        DisclosureGroup {
                            ForEach(tasks) { task in
                                HStack {
                                    Text(task.title)
                                    Spacer()
                                    if let minutes = template.minutes[task.id] {
                                        Text(Fmt.duration(minutes)).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Button("استخدم هذا القالب") { applyTemplate(template) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(template.name)
                                Text("\(Fmt.num(tasks.count)) مهام")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if let pattern = model.state.personal.suggestedWindow(on: selectedDay) {
                Section("اقتراح من نمطك") {
                    Button("استخدم أوقاتك المعتادة لهذا اليوم") {
                        startTime = DayMath.at(minute: pattern.start, on: selectedDay)
                        endTime = DayMath.at(minute: pattern.end, on: selectedDay)
                    }
                    Text("\(Fmt.time(DayMath.at(minute: pattern.start, on: selectedDay))) إلى \(Fmt.time(DayMath.at(minute: pattern.end, on: selectedDay)))، بناءً على \(Fmt.num(pattern.count)) أيام سابقة.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                DatePicker("تاريخ اليوم", selection: $selectedDay, displayedComponents: .date)
                DatePicker("يبدأ يومك", selection: $startTime, displayedComponents: .hourAndMinute)
                DatePicker("وقت النوم", selection: $endTime, displayedComponents: .hourAndMinute)
            } footer: {
                Text("لا يُحفظ شيء قبل اعتماد الخطة.")
            }
            Section {
                LabeledContent("المدة", value: Fmt.duration(w.minutes))
                LabeledContent("من", value: "\(Fmt.day(w.start)) \(Fmt.time(w.start))")
                LabeledContent("إلى", value: "\(Fmt.day(w.end)) \(Fmt.time(w.end))")
                if !prayers.isEmpty {
                    LabeledContent("الصلوات", value: prayers.map { $0.title }.joined(separator: "، "))
                }
                if let check = model.sleepCheck(bedtime: w.end) {
                    SleepCheckRow(check: check)
                }
            }
        }
    }

    // MARK: - ٢ الاختيار

    private var pickStep: some View {
        List {
            Section {
                Toggle("وضع أقل القليل (قليل مستمر)", isOn: Binding(
                    get: { minimumMode },
                    set: { enabled in
                        minimumMode = enabled
                        for id in picked {
                            guard let t = model.state.task(id), t.isRecurring else { continue }
                            if enabled {
                                minimumTasks.insert(id)
                                minutes[id] = model.state.resolvedMinimumDuration(of: t)
                            } else {
                                minimumTasks.remove(id)
                                minutes.removeValue(forKey: id)
                            }
                        }
                    }
                ))
            }
            if !familiarTasks.isEmpty {
                Section("مهام اعتدت إنجازها في هذا اليوم من الأسبوع") {
                    ForEach(familiarTasks) { task in
                        Button("أضف «\(task.title)» إلى اليوم") { choices[task.id] = .today }
                    }
                }
            }
            Section {
                HStack {
                    TextField("مهمة جديدة لليوم", text: $newTitle)
                        .onSubmit(addNew)
                    Button("أضف", action: addNew)
                        .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Button {
                    var t = TaskItem(title: "", listID: model.state.listID(.week) ?? UUID())
                    t.isFixed = true
                    t.preferredMinute = DayMath.minuteOfDay(DayMath.roundUp(Date().addingTimeInterval(3600), step: 15))
                    t.duration = 60
                    newAppointment = t
                } label: {
                    Label("موعد ثابت جديد (مع تنقل قبله وبعده)", systemImage: "calendar.badge.clock")
                }
            }
            if sections.isEmpty {
                Text("لا توجد مهام مفتوحة. أضف مهمة من الأعلى أو من شاشة القوائم.")
                    .foregroundStyle(.secondary)
            }
            ForEach(sections) { sec in
                Section(sec.title) {
                    ForEach(sec.ids, id: \.self) { id in
                        if let t = model.state.task(id) { pickRow(t) }
                    }
                }
            }
            let pausedInTravel = model.state.settings.travel.isActive
                ? model.state.tasks.filter { $0.pauseInTravel && choices[$0.id] != .today && ($0.isRecurring || !$0.isDone) }
                : []
            if !pausedInTravel.isEmpty {
                Section("متوقفة مؤقتًا أثناء السفر") {
                    ForEach(pausedInTravel) { task in
                        HStack {
                            Text(task.title).foregroundStyle(.secondary)
                            Spacer()
                            Button("أضف لليوم") { choices[task.id] = .today }
                        }
                    }
                }
            }
            let skipped = model.state.tasks.filter { choices[$0.id] == .skip }
            if !skipped.isEmpty {
                Section("مهام تخطيتها") {
                    ForEach(skipped) { task in
                        HStack {
                            Text(task.title)
                            Spacer()
                            Button("استعادة") { choices[task.id] = nil }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func applyTemplate(_ template: DayTemplate) {
        startTime = DayMath.at(minute: template.start, on: selectedDay)
        endTime = DayMath.at(minute: template.end, on: selectedDay)
        templateOrder = template.tasks
        choices = [:]
        removed = []
        suggestedTimes = [:]
        minutes = template.minutes
        preselectFixed()
        preselectDeferred()
        for id in template.tasks { choices[id] = .today }
    }

    private func addNew() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        var newID: UUID?
        model.update { s in newID = s.addTask(title: title, listID: nil, minutes: nil, toToday: false).id }
        if let id = newID { choices[id] = .today }
        newTitle = ""
    }

    private func pickRow(_ t: TaskItem) -> some View {
        let st = model.state
        let isToday = choices[t.id] == .today
        let isMinimum = minimumTasks.contains(t.id)
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).lineLimit(2)
                HStack(spacing: 6) {
                    if isMinimum {
                        Text(st.minimumSummary(of: t)).foregroundStyle(.orange)
                    } else if let d = st.duration(of: t) {
                        Text(Fmt.duration(d))
                    }
                    if let pm = t.preferredMinute {
                        Text("\(t.isFixed ? "📌" : "⏰") \(Fmt.time(DayMath.at(minute: pm, on: Date())))")
                    }
                    if t.isFixed && (t.travelBefore > 0 || t.travelAfter > 0) { Text("🚗") }
                    if t.priority == .high { Text("❗️") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            pickButton("اليوم", system: "sun.max.fill", on: isToday && !isMinimum, tint: .orange) {
                if isToday && !isMinimum {
                    choices[t.id] = nil
                } else {
                    choices[t.id] = .today
                    if t.isRecurring && minimumMode {
                        minimumTasks.insert(t.id)
                        minutes[t.id] = st.resolvedMinimumDuration(of: t)
                    } else {
                        minimumTasks.remove(t.id)
                        minutes.removeValue(forKey: t.id)
                    }
                }
            }
            if t.isRecurring {
                pickButton("الأقل", system: "flame.fill", on: isToday && isMinimum, tint: .teal) {
                    if isToday && isMinimum {
                        choices[t.id] = nil
                        minimumTasks.remove(t.id)
                        minutes.removeValue(forKey: t.id)
                    } else {
                        choices[t.id] = .today
                        minimumTasks.insert(t.id)
                        minutes[t.id] = st.resolvedMinimumDuration(of: t)
                    }
                }
            }
            pickButton("أنجزتها", system: "checkmark", on: false, tint: .green) {
                let key = dayKey
                let useMin = isMinimum || (t.isRecurring && minimumMode)
                model.update { $0.complete(taskID: t.id, dayKey: key, usedMinimum: useMin) }
                choices[t.id] = nil
                minimumTasks.remove(t.id)
            }
            if t.isRecurring {
                pickButton("تخطَّ", system: "xmark", on: false, tint: .gray) {
                    choices[t.id] = .skip
                    minimumTasks.remove(t.id)
                }
            } else {
                pickButton("لاحقًا", system: "clock.arrow.circlepath", on: false, tint: .brown) {
                    model.move(t.id, to: .later)
                    choices[t.id] = nil
                }
            }
        }
        .padding(.vertical, 2)
        .listRowBackground(isToday ? (isMinimum ? Color.teal.opacity(0.10) : Color.orange.opacity(0.12)) : nil)
    }

    private func pickButton(_ title: String, system: String, on: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Image(systemName: system).font(.system(size: 13, weight: .bold))
                Text(title).font(.caption)
            }
            .frame(minWidth: 42, minHeight: 44)
            .background(on ? tint : tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(on ? Color.white : tint)
        }
        .buttonStyle(.borderless)
    }

    // MARK: - ٣ المدد

    private var durationStep: some View {
        List {
            if needsDuration.isEmpty {
                Text("كل المهام لها مدة 👍").foregroundStyle(.secondary)
            }
            ForEach(needsDuration, id: \.self) { id in
                if let t = model.state.task(id) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(t.title).font(.headline)
                        DurationChips(minutes: Binding(
                            get: { minutes[id] ?? model.state.duration(of: t) },
                            set: { minutes[id] = $0 }
                        ))
                        if let last = model.state.personal.lastDuration(id) {
                            Button("استخدم آخر مدة، \(Fmt.duration(last))") { minutes[id] = last }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - ٤ هل يكفي الوقت؟

    private var fitStep: some View {
        let d = diff
        let sug = Set(suggested)
        return List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    if preview.unplaced.isEmpty {
                        Text("يمكن جدولة جميع المهام المختارة").font(.title2.bold()).foregroundStyle(.green)
                        Text("راجع الأوقات قبل اعتماد الخطة.").font(.headline)
                    } else {
                        Text("بعض المهام تحتاج قرارًا").font(.title2.bold()).foregroundStyle(.orange)
                        Text("ستبقى \(Fmt.num(preview.unplaced.count)) مهام دون جدولة، مع توضيح السبب.").font(.headline)
                    }
                    Text("المتاح \(Fmt.duration(availableMinutes)) بعد الصلوات، والمهام تحتاج \(Fmt.duration(neededMinutes)) مع التنقل.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                if d < 0 && !shrinkableToMinimum.isEmpty {
                    Button {
                        for task in shrinkableToMinimum {
                            minimumTasks.insert(task.id)
                            minutes[task.id] = model.state.resolvedMinimumDuration(of: task)
                        }
                    } label: {
                        Label("خفّف العادات إلى أقل القليل (\(Fmt.num(shrinkableToMinimum.count))) بدل حذفها", systemImage: "flame.fill")
                    }
                }
                if d < 0 && !sug.isEmpty {
                    Button {
                        removed.formUnion(sug)
                    } label: {
                        Label("احذف المقترح (\(Fmt.num(sug.count)))", systemImage: "scissors")
                    }
                }
            }
            Section("مهام اليوم") {
                ForEach(picked, id: \.self) { id in
                    if let t = model.state.task(id) {
                        fitRow(t, suggested: sug.contains(id))
                    }
                }
            }
            Section("معاينة الجدول مع الصلاة والتنقل") {
                if previewEvents.isEmpty { Text("لا توجد عناصر في الجدول بعد.").foregroundStyle(.secondary) }
                ForEach(previewEvents) { event in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(event.title)
                        Text(Fmt.range(event.start, event.end)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !preview.unplaced.isEmpty {
                Section("ستبقى دون جدولة") {
                    ForEach(preview.unplaced, id: \.taskID) { candidate in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(candidate.title)
                            Text(preview.reasons[candidate.taskID] ?? "لا يوجد فراغ مناسب.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if model.plan != nil {
                Section {
                    Text("اعتماد هذه الخطة يستبدل الجدول الحالي. تحتفظ الصفحة الرئيسية بالخطة السابقة لاستعادتها، ولا تلغي الاستعادة إنجاز المهام أو تعديلاتها.")
                        .font(.callout)
                }
            }
        }
    }

    private func fitRow(_ t: TaskItem, suggested: Bool) -> some View {
        let isOut = removed.contains(t.id)
        let m = minutesFor(t.id)
        return HStack(spacing: 8) {
            Button {
                if isOut { removed.remove(t.id) } else { removed.insert(t.id) }
            } label: {
                Image(systemName: isOut ? "circle" : "checkmark.circle.fill")
                    .foregroundStyle(isOut ? Color.secondary : Color.accentColor)
                    .font(.title3)
            }
            .buttonStyle(.borderless)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).strikethrough(isOut).lineLimit(2)
                if t.isRecurring && !isOut {
                    let isMin = minimumTasks.contains(t.id)
                    Button(isMin ? "أقل القليل · \(model.state.minimumSummary(of: t)) (اضغط للعودة للكامل)"
                                 : "بدّل إلى أقل القليل (\(Fmt.duration(model.state.resolvedMinimumDuration(of: t))))") {
                        if isMin {
                            minimumTasks.remove(t.id)
                            minutes.removeValue(forKey: t.id)
                        } else {
                            minimumTasks.insert(t.id)
                            minutes[t.id] = model.state.resolvedMinimumDuration(of: t)
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(isMin ? .teal : .orange)
                }
                if let last = model.state.personal.lastDuration(t.id), last != m {
                    Button("استخدم آخر مدة، \(Fmt.duration(last))") { minutes[t.id] = last }
                        .buttonStyle(.borderless).font(.caption)
                }
                if !t.isFixed, t.preferredMinute == nil, let suggestion = model.state.personal.typicalTime(t.id) {
                    Button(suggestedTimes[t.id] == nil ? "اقترح وقتك المعتاد، \(Fmt.time(DayMath.at(minute: suggestion, on: selectedDay)))" : "ألغ استخدام الوقت المعتاد") {
                        suggestedTimes[t.id] = suggestedTimes[t.id] == nil ? suggestion : nil
                    }
                    .buttonStyle(.borderless).font(.caption)
                }
                if suggested && !isOut {
                    Text("مقترح حذفها").font(.caption2).foregroundStyle(.orange)
                } else if t.isFixed && (t.travelBefore + t.travelAfter) > 0 {
                    Text("🚗 تنقل \(Fmt.duration(t.travelBefore + t.travelAfter))").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                minutes[t.id] = max(15, m - 15)
            } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .disabled(isOut || m <= 15)
            Text(Fmt.duration(m)).font(.subheadline.monospacedDigit()).frame(minWidth: 44)
            Button {
                minutes[t.id] = m + 15
            } label: { Image(systemName: "plus.circle") }
                .buttonStyle(.borderless)
                .disabled(isOut)
        }
        .opacity(isOut ? 0.5 : 1)
    }

    // MARK: - الأزرار في الأسفل

    private var bottomBar: some View {
        HStack {
            if step > 0 {
                Button("رجوع") { goBack() }
                    .buttonStyle(.bordered)
            }
            Spacer()
            if step == 1 {
                Text("اخترت \(Fmt.num(picked.count))").font(.footnote).foregroundStyle(.secondary)
                Spacer()
            }
            if step < 3 {
                Button("التالي") { goNext() }
                    .buttonStyle(.borderedProminent)
            } else {
                Button {
                    distribute()
                } label: {
                    Label("اعتمد الخطة", systemImage: "checkmark").bold()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .background(.bar)
    }

    private func goNext() {
        switch step {
        case 0:
            preselectDeferred()
            step = 1
        case 1: step = needsDuration.isEmpty ? 3 : 2
        default: step = 3
        }
    }

    private func goBack() {
        if step == 3 && needsDuration.isEmpty {
            step = 1
        } else {
            step = max(0, step - 1)
        }
    }

    private func distribute() {
        let w = window
        var chosen: [UUID: Int] = [:]
        for id in included {
            if let m = minutes[id] { chosen[id] = m }
        }
        model.startDay(start: w.start, end: w.end, picked: included, minutes: chosen, preferredTimes: suggestedTimes, minimumTasks: minimumTasks.intersection(included))
        if onCommit(model.state) { dismiss() }
    }
}
