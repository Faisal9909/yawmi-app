import AlarmKit
import AppIntents
import SwiftUI
import UIKit

struct YawmiAlarmsSheet: View {
    var appointment: PlannedBlock? = nil
    var routine: RoutineItem? = nil

    var body: some View {
        if #available(iOS 26.0, *) {
            SystemAlarmsView(appointment: appointment, routine: routine)
        } else {
            NavigationStack {
                ContentUnavailableView("تتطلب المنبهات iOS 26 أو أحدث", systemImage: "alarm")
                    .navigationTitle("المنبهات")
            }
        }
    }
}

@available(iOS 26.0, *)
struct YawmiAlarmMetadata: AlarmMetadata {}

@available(iOS 26.0, *)
private extension Alarm {
    func yawmiNextDate(after now: Date) -> Date? {
        switch schedule {
        case .fixed(let date)?: return date
        case .relative(let time)?:
            return DayMath.cal.nextDate(after: now, matching: DateComponents(hour: time.time.hour, minute: time.time.minute),
                                        matchingPolicy: .nextTime)
        default: return nil
        }
    }
}

@available(iOS 26.0, *)
@MainActor
enum YawmiDailyAlarms {
    struct Rule: Identifiable, Codable {
        var id: RoutineAlarmAnchor { anchor }
        let anchor: RoutineAlarmAnchor
        let title: String
        var occurrences: [UUID: Date] = [:]
    }

    static var rules: [Rule] {
        get {
            guard let data = UserDefaults.standard.data(forKey: "yawmiDailyAlarmRules") else { return [] }
            return (try? JSONDecoder().decode([Rule].self, from: data)) ?? []
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "yawmiDailyAlarmRules") }
    }

    private static var pendingRefresh: Task<Void, Never>?

    /// النظام يتيح زرًا واحدًا غير الإيقاف، وهو «تأجيل» في كل المنبهات
    static func configuration(id: UUID, title: String, schedule: Alarm.Schedule, snooze: Snooze, replenishes: Bool = false)
        -> AlarmManager.AlarmConfiguration<YawmiAlarmMetadata> {
        let localized = LocalizedStringResource(stringLiteral: title)
        let alert: AlarmPresentation.Alert
        let later = AlarmButton(text: "تأجيل", textColor: .white, systemImageName: "clock.arrow.circlepath")
        if #available(iOS 26.1, *) {
            alert = .init(title: localized, secondaryButton: later, secondaryButtonBehavior: .custom)
        } else {
            alert = .init(title: localized, stopButton: .init(text: "إيقاف", textColor: .white, systemImageName: "stop.fill"),
                          secondaryButton: later, secondaryButtonBehavior: .custom)
        }
        let attributes = AlarmAttributes(presentation: AlarmPresentation(alert: alert),
                                         metadata: YawmiAlarmMetadata(), tintColor: .orange)
        return .alarm(schedule: schedule, attributes: attributes,
                      stopIntent: replenishes ? ReplenishYawmiAlarmsIntent() : nil,
                      secondaryIntent: SnoozeYawmiAlarmIntent(alarmID: id, snooze: snooze), sound: .default)
    }

    static func refresh() async {
        let previous = pendingRefresh
        let next = Task {
            await previous?.value
            await reconcile()
        }
        pendingRefresh = next
        await next.value
    }

    private static func reconcile() async {
        let manager = AlarmManager.shared
        guard !rules.isEmpty, manager.authorizationState == .authorized, let alarms = try? manager.alarms else { return }
        let state = Store.load()
        let now = Date()
        let active = Set(alarms.map(\.id))
        // المنبهات المجدولة قبل زر التأجيل تُعاد جدولتها مرة واحدة ليظهر فيها
        let upgrade = !UserDefaults.standard.bool(forKey: "yawmiSnoozeInDailyAlarms")
        var pending: [(RoutineAlarmAnchor, Date)] = []
        for var rule in rules {
            // منبه الاستعداد المتكرر يحل محل منبه يومي للموعد نفسه، فلا يرنان معًا
            let replaced = state.settings.prayerAlerts && state.settings.prayer.enabled
                && state.focus.prayers.contains { rule.anchor == .prayer($0, .preparation) }
            let dates = replaced ? [] : Set(rule.anchor.dates(after: now, days: 7, state: state))
            for (id, date) in rule.occurrences {
                if !active.contains(id) {
                    rule.occurrences.removeValue(forKey: id)
                } else if date > now && (upgrade || !dates.contains(date)), (try? manager.cancel(id: id)) != nil {
                    rule.occurrences.removeValue(forKey: id)
                }
            }
            replace(rule)
            let saved = Set(rule.occurrences.values)
            pending += dates.subtracting(saved).map { (rule.anchor, $0) }
        }
        if upgrade { UserDefaults.standard.set(true, forKey: "yawmiSnoozeInDailyAlarms") }
        for (anchor, date) in pending.sorted(by: { $0.1 < $1.1 }) {
            guard let rule = rules.first(where: { $0.anchor == anchor }), date > Date() else { continue }
            let id = UUID()
            do {
                _ = try await manager.schedule(id: id, configuration: configuration(
                    id: id, title: rule.title, schedule: .fixed(date),
                    snooze: .anchor(anchor, title: rule.title, at: date, state: state), replenishes: true))
                if var latest = rules.first(where: { $0.anchor == anchor }) {
                    latest.occurrences[id] = date
                    replace(latest)
                } else {
                    try? manager.cancel(id: id)
                }
            } catch {
                break
            }
        }
    }

    private static func replace(_ rule: Rule) {
        var all = rules
        guard let index = all.firstIndex(where: { $0.anchor == rule.anchor }) else { return }
        all[index] = rule
        rules = all
    }
}

@available(iOS 26.0, *)
struct ReplenishYawmiAlarmsIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "حدّث منبهات يومي"
    static var isDiscoverable = false
    func perform() async throws -> some IntentResult {
        await YawmiDailyAlarms.refresh()
        await YawmiAccountAlarms.refresh()
        await YawmiFocusAlarms.refresh()
        return .result()
    }
}

// MARK: - تنبيه «محاسبة اليوم»

@MainActor
enum YawmiAccountReminder {
    nonisolated static let openKey = "openAccountability"

    /// منبه النظام متاح ومسموح؛ وإلا يصل إشعار عادي
    static var usesSystemAlarm: Bool {
        if #available(iOS 26.0, *) { return AlarmManager.shared.authorizationState == .authorized }
        return false
    }

    static func requestIfNeeded() async {
        guard !ProcessInfo.processInfo.environment.keys.contains("XCTestConfigurationFilePath") else { return }
        if #available(iOS 26.0, *), AlarmManager.shared.authorizationState == .notDetermined {
            _ = try? await AlarmManager.shared.requestAuthorization()
        }
    }
}

/// زر المنبهات المجدولة من الإصدار السابق، حتى تُستبدل عند أول فتح
@available(iOS 26.0, *)
struct OpenAccountabilityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "افتح محاسبة اليوم"
    static var isDiscoverable = false
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(true, forKey: YawmiAccountReminder.openKey)
        NotificationCenter.default.post(name: YawmiShared.stateChangedNotification, object: nil)
        await YawmiAccountAlarms.refresh()
        return .result()
    }
}

/// منبهات سبعة أيام، لكل يوم موعده وتكرار واحد. اليوم المكتمل يُلغى ما بقي له.
@available(iOS 26.0, *)
@MainActor
enum YawmiAccountAlarms {
    static var scheduled: [UUID: Date] {
        get {
            guard let data = UserDefaults.standard.data(forKey: "yawmiAccountAlarms") else { return [:] }
            return (try? JSONDecoder().decode([UUID: Date].self, from: data)) ?? [:]
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "yawmiAccountAlarms") }
    }

    private static var pending: Task<Void, Never>?

    static func refresh() async {
        let previous = pending
        let next = Task {
            await previous?.value
            await reconcile()
        }
        pending = next
        await next.value
    }

    private static func reconcile() async {
        let manager = AlarmManager.shared
        guard manager.authorizationState == .authorized, let alarms = try? manager.alarms else { return }
        let now = Date()
        let account = Store.load().accountability
        let wanted = Set(account.reminderDates(after: now, snoozedTo: Snooze.accountDate(in: SnoozeBook.all())))
        let upgrade = !UserDefaults.standard.bool(forKey: "yawmiSnoozeInAccountAlarms")
        let active = Dictionary(uniqueKeysWithValues: alarms.map { ($0.id, $0) })
        var kept = scheduled
        for (id, date) in kept {
            guard let alarm = active[id] else { kept.removeValue(forKey: id); continue }
            if alarm.state == .alerting {
                if account.isComplete(on: Accountability.key(0, now: date)) { try? manager.stop(id: id) }
            } else if date > now && (upgrade || !wanted.contains(date)), (try? manager.cancel(id: id)) != nil {
                kept.removeValue(forKey: id)
            }
        }
        scheduled = kept
        if upgrade { UserDefaults.standard.set(true, forKey: "yawmiSnoozeInAccountAlarms") }
        for date in wanted.subtracting(kept.values).sorted() {
            let id = UUID()
            // نسجّل المعرّف قبل الجدولة حتى لا يبقى منبه لا نعرفه
            scheduled[id] = date
            do {
                _ = try await manager.schedule(id: id, configuration: YawmiDailyAlarms.configuration(
                    id: id, title: "محاسبة اليوم", schedule: .fixed(date), snooze: .account(at: date), replenishes: true))
            } catch {
                scheduled.removeValue(forKey: id)
                break
            }
        }
    }
}

struct YawmiAlarmLabel: Codable {
    let title: String
    let date: Date
    var daily: Bool? = nil
    var taskID: UUID? = nil

    /// المنبه اليومي المتكرر بلا يوم ثابت، فيُحدَّد يومه لحظة تأجيله
    func snooze(anchor: RoutineAlarmAnchor?, id: UUID, state: AppState) -> Snooze {
        if let anchor { return .anchor(anchor, title: title, at: date, state: state) }
        return Snooze(id: "alarm-\(id)", title: title, date: date, taskID: taskID)
    }
}

/// المنبهات التي ضُبطت مفردة أو في وقت محدد من شاشة «المنبهات»
@available(iOS 26.0, *)
@MainActor
enum YawmiStandaloneAlarms {
    static let labelsKey = "yawmiSystemAlarmLabels"
    private static let upgradedKey = "yawmiSnoozeInStandaloneAlarms"

    private static var labels: [UUID: YawmiAlarmLabel] {
        get { UserDefaults.standard.data(forKey: labelsKey).flatMap { try? JSONDecoder().decode([UUID: YawmiAlarmLabel].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: labelsKey) }
    }

    /// يستبدل ما ضُبط قبل زر التأجيل بنسخة مطابقة فيها الزر. الجديد يُجدول قبل إلغاء القديم.
    static func addSnoozeToExisting() async {
        let manager = AlarmManager.shared
        guard !UserDefaults.standard.bool(forKey: upgradedKey),
              manager.authorizationState == .authorized, let alarms = try? manager.alarms else { return }
        let managed = Set(YawmiDailyAlarms.rules.flatMap { $0.occurrences.keys })
            .union(YawmiAccountAlarms.scheduled.keys).union(YawmiFocusAlarms.scheduled.keys).union(SnoozeBook.all().compactMap(\.alarmID))
        let state = Store.load()
        for alarm in alarms where !managed.contains(alarm.id) && alarm.state == .scheduled {
            guard let schedule = alarm.schedule, let label = labels[alarm.id] else { continue }
            if case .fixed(let date) = schedule, date <= Date() { continue }
            let anchor: RoutineAlarmAnchor? = label.daily == true ? nil : PrayerName.allCases.lazy.flatMap { prayer in
                PrayerAlarmMoment.allCases.map { (prayer, $0) }
            }.first { "\($0.1.title) · \($0.0.title)" == label.title }.map { .prayer($0.0, $0.1) }
            let id = UUID()
            do {
                _ = try await manager.schedule(id: id, configuration: YawmiDailyAlarms.configuration(
                    id: id, title: label.title, schedule: schedule, snooze: label.snooze(anchor: anchor, id: id, state: state)))
            } catch {
                return
            }
            labels[id] = label
            if (try? manager.cancel(id: alarm.id)) != nil {
                labels.removeValue(forKey: alarm.id)
            } else {
                try? manager.cancel(id: id)
                labels.removeValue(forKey: id)
            }
        }
        UserDefaults.standard.set(true, forKey: upgradedKey)
    }
}

@available(iOS 26.0, *)
struct YawmiNextAlarmButton: View {
    let isShowingSheet: Bool
    let open: () -> Void
    @Environment(\.scenePhase) private var phase
    @State private var alarms: [Alarm] = []

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            if let date = alarms.compactMap({ $0.yawmiNextDate(after: context.date) }).filter({ $0 > context.date }).min() {
                Button(action: open) {
                    Label("المنبه القادم \(Fmt.time(date))", systemImage: "alarm.fill")
                        .font(.footnote.weight(.semibold).monospacedDigit())
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.vertical, 4)
            }
        }
        .task(id: isShowingSheet || phase != .active) {
            guard !isShowingSheet, phase == .active else { return }
            let manager = AlarmManager.shared
            alarms = (try? manager.alarms) ?? []
            for await update in manager.alarmUpdates {
                guard !Task.isCancelled else { return }
                alarms = update
            }
        }
    }
}

@available(iOS 26.0, *)
@MainActor
private struct SystemAlarmsView: View {
    private enum Source: Hashable { case prayer, date, routine }
    private typealias LabelRecord = YawmiAlarmLabel

    let routine: RoutineItem?
    let appointment: PlannedBlock?
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @AppStorage(YawmiStandaloneAlarms.labelsKey) private var labelsData = Data()
    @AppStorage("yawmiDailyAlarmRules") private var ruleData = Data()
    @State private var source: Source
    @State private var prayer: PrayerName = .fajr
    @State private var moment: PrayerAlarmMoment = .adhan
    @State private var repeatDaily = true
    @State private var chosenDate: Date
    @State private var label: String
    @State private var shownAfter = Date()
    @State private var alarms: [Alarm] = []
    @State private var denied = false
    @State private var saving = false
    @State private var status: String?
    @State private var error: String?

    private let manager = AlarmManager.shared

    init(appointment: PlannedBlock?, routine: RoutineItem?) {
        self.appointment = appointment
        self.routine = routine
        _source = State(initialValue: routine != nil ? .routine : appointment == nil ? .prayer : .date)
        _chosenDate = State(initialValue: appointment?.start ?? DayMath.roundUp(Date().addingTimeInterval(60), step: 1))
        _label = State(initialValue: appointment?.title ?? "")
    }

    private var records: [UUID: LabelRecord] {
        (try? JSONDecoder().decode([UUID: LabelRecord].self, from: labelsData)) ?? [:]
    }

    private var rules: [YawmiDailyAlarms.Rule] {
        (try? JSONDecoder().decode([YawmiDailyAlarms.Rule].self, from: ruleData)) ?? []
    }

    private var anchor: RoutineAlarmAnchor? {
        switch source {
        case .prayer: return .prayer(prayer, moment)
        case .routine: return routine?.anchor
        case .date: return nil
        }
    }

    private var target: Date? {
        if let anchor {
            if !repeatDaily, source == .routine, let routine, routine.start > shownAfter { return routine.start }
            return anchor.dates(after: shownAfter, days: 1, state: model.state).first
        }
        let start = DayMath.cal.dateInterval(of: .minute, for: chosenDate)?.start ?? chosenDate
        guard repeatDaily else { return start }
        let minute = DayMath.minuteOfDay(start)
        return DayMath.cal.nextDate(after: shownAfter, matching: DateComponents(hour: minute / 60, minute: minute % 60),
                                    matchingPolicy: .nextTime)
    }

    private var alarmTitle: String {
        if source == .prayer { return "\(moment.title) · \(prayer.title)" }
        if source == .routine, let routine { return routine.title }
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "منبه يومي" : trimmed
    }

    var body: some View {
        NavigationStack {
            Form {
                if denied {
                    Section {
                        Text("اسمح لـ«يومي» بالوصول إلى المنبهات من إعدادات الآيفون.")
                        Button("افتح الإعدادات") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                }
                Section("منبه جديد") {
                    Picker("نوع المنبه", selection: $source) {
                        Text("صلاة").tag(Source.prayer)
                        Text("وقت محدد").tag(Source.date)
                        if routine != nil { Text("عبادة").tag(Source.routine) }
                    }.pickerStyle(.segmented)
                    Toggle("كرره يوميًا", isOn: $repeatDaily)
                    if source == .prayer {
                        Picker("الصلاة", selection: $prayer) {
                            ForEach(PrayerName.allCases) { Text($0.title).tag($0) }
                        }
                        Picker("وقت الرنين", selection: $moment) {
                            ForEach(PrayerAlarmMoment.allCases.filter { $0 != .witr || prayer == .isha }) {
                                Text($0.title).tag($0)
                            }
                        }
                        .onChange(of: prayer) { _, name in
                            if name != .isha && moment == .witr { moment = .iqama }
                        }
                    } else if source == .date {
                        TextField("اسم المنبه (اختياري)", text: $label)
                        DatePicker("الموعد", selection: $chosenDate, displayedComponents: repeatDaily ? .hourAndMinute : [.date, .hourAndMinute])
                    } else if let routine {
                        Text(routine.title)
                    }
                    if repeatDaily && anchor != nil {
                        Text("يجهّز يومي حتى سبعة مواعيد حسب الحساب لكل يوم، ويحدّثها عند فتح التطبيق أو إيقاف المنبه.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if source == .prayer && model.state.settings.travel.isActive {
                        Text("وضع السفر مفعّل: تتبع المنبهات إعدادات القصر والجمع ودخول الوقت، ولا يرنّ منبّه لصلاة مدمجة مع غيرها.")
                            .font(.caption).foregroundStyle(.teal)
                    }
                    if let target, target > shownAfter {
                        LabeledContent("الرنين القادم", value: dateText(target))
                    } else {
                        Text("لا يوجد موعد قادم. راجع الوقت أو إعدادات العبادة.")
                            .foregroundStyle(.secondary)
                    }
                    Button(saving ? "جار الضبط…" : "اضبط المنبه") { Task { await schedule() } }
                        .disabled(saving || denied || target.map { $0 <= shownAfter } != false)
                    if let status { Text(status).foregroundStyle(.secondary) }
                }
                Section("المنبهات المضبوطة") {
                    let managed = Set(rules.flatMap { $0.occurrences.keys }).union(YawmiAccountAlarms.scheduled.keys).union(YawmiFocusAlarms.scheduled.keys)
                    let standalone = alarms.filter { !managed.contains($0.id) }
                    let snoozed = SnoozeBook.all()
                    if standalone.isEmpty && rules.isEmpty { Text("لا توجد منبهات نشطة.").foregroundStyle(.secondary) }
                    ForEach(rules) { rule in
                        alarmRow(title: rule.title, detail: rule.occurrences.values.filter { $0 > Date() }.min().map {
                            "يومي · \(dateText($0))"
                        } ?? "يومي · لا يوجد موعد مجدول") { cancel(rule) }
                    }
                    ForEach(standalone, id: \.id) { alarm in
                        let next = alarm.yawmiNextDate(after: Date()) ?? records[alarm.id]?.date
                        alarmRow(title: records[alarm.id]?.title ?? snoozed.first { $0.alarmID == alarm.id }.map { "\($0.title) (مؤجَّل)" } ?? "منبه يومي", detail: next.map {
                            records[alarm.id]?.daily == true ? "يومي · \(dateText($0))" : dateText($0)
                        }) { cancel(alarm) }
                    }
                }
            }
            .navigationTitle("المنبهات")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() }.disabled(saving) } }
            .interactiveDismissDisabled(saving)
            .alert("تعذر ضبط المنبهات", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("حسنًا") { error = nil }
            } message: { Text(error ?? "") }
            .task {
                refresh()
                for await _ in manager.alarmUpdates { refresh() }
            }
            .onChange(of: phase) { _, next in if next == .active { shownAfter = Date(); refresh() } }
        }
    }

    private func alarmRow(title: String, detail: String?, cancel: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Button(role: .destructive, action: cancel) {
                Image(systemName: "xmark.circle").accessibilityLabel("ألغ \(title)")
            }.buttonStyle(.borderless).disabled(saving)
        }
    }

    private func dateText(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).hour().minute().locale(Locale(identifier: "ar_SA")))
    }

    private func refresh() {
        denied = manager.authorizationState == .denied
        alarms = (try? manager.alarms) ?? []
    }

    @MainActor private func schedule() async {
        guard !saving, let date = target, date > Date() else { shownAfter = Date(); return }
        saving = true
        status = nil
        let title = alarmTitle, repeated = repeatDaily, ruleAnchor = anchor
        defer { saving = false }
        do {
            let authorization = manager.authorizationState == .notDetermined
                ? try await manager.requestAuthorization() : manager.authorizationState
            guard authorization == .authorized else { denied = true; return }
            guard date > Date() else { shownAfter = Date(); return }
            if repeated, let ruleAnchor {
                if !YawmiDailyAlarms.rules.contains(where: { $0.anchor == ruleAnchor }) {
                    YawmiDailyAlarms.rules.append(.init(anchor: ruleAnchor, title: title))
                }
                await YawmiDailyAlarms.refresh()
                let dates = YawmiDailyAlarms.rules.first { $0.anchor == ruleAnchor }?.occurrences.values.filter { $0 > Date() } ?? []
                if dates.isEmpty, case .prayer(let name, .preparation) = ruleAnchor, model.state.focus.prayers.contains(name) {
                    YawmiDailyAlarms.rules.removeAll { $0.anchor == ruleAnchor }
                    status = "منبه الاستعداد لهذه الصلاة يعمل أصلًا من الإعدادات."
                    return
                }
                if dates.isEmpty {
                    error = "حُفظ التكرار، وتعذر جدولة موعد في النظام الآن."
                    return
                }
                status = "ضُبط التكرار اليومي، والمواعيد المجدولة الآن: \(Fmt.num(dates.count))."
            } else {
                let schedule: Alarm.Schedule
                if repeated {
                    let minute = DayMath.minuteOfDay(date)
                    schedule = .relative(.init(time: .init(hour: minute / 60, minute: minute % 60),
                                               repeats: .weekly([.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday])))
                } else {
                    schedule = .fixed(date)
                }
                let taskID = source == .date ? appointment?.taskID : nil
                let label = LabelRecord(title: title, date: date, daily: repeated, taskID: taskID)
                let id = UUID()
                let alarm = try await manager.schedule(id: id, configuration: YawmiDailyAlarms.configuration(
                    id: id, title: title, schedule: schedule, snooze: label.snooze(anchor: ruleAnchor, id: id, state: model.state)))
                var updated = records.filter { record in record.value.date >= Date() || alarms.contains { $0.id == record.key } }
                if repeated, let taskID {
                    for old in alarms where records[old.id]?.taskID == taskID && records[old.id]?.daily == true {
                        if (try? stop(old)) != nil { updated.removeValue(forKey: old.id) }
                    }
                }
                updated[alarm.id] = label
                if let data = try? JSONEncoder().encode(updated) { labelsData = data }
                status = repeated ? "ضُبط المنبه يوميًا." : "تم ضبط المنبه."
            }
            shownAfter = Date()
            refresh()
        } catch {
            self.error = "تعذر ضبط المنبه. تحقق من الصلاحية والوقت، ثم حاول مجددًا."
            refresh()
        }
    }

    private func cancel(_ rule: YawmiDailyAlarms.Rule) {
        var failed: [UUID: Date] = [:]
        for (id, date) in rule.occurrences {
            guard let alarm = alarms.first(where: { $0.id == id }) else { continue }
            do { try stop(alarm) }
            catch { failed[id] = date }
        }
        var all = YawmiDailyAlarms.rules
        if let index = all.firstIndex(where: { $0.anchor == rule.anchor }) {
            if failed.isEmpty { all.remove(at: index) }
            else { all[index].occurrences = failed }
        }
        YawmiDailyAlarms.rules = all
        if !failed.isEmpty { error = "تعذر إلغاء أحد المواعيد. حاول مرة أخرى." }
        status = nil
        refresh()
    }

    private func cancel(_ alarm: Alarm) {
        do {
            try stop(alarm)
            var updated = records
            updated.removeValue(forKey: alarm.id)
            if let data = try? JSONEncoder().encode(updated) { labelsData = data }
            status = nil
            refresh()
        } catch {
            self.error = "تعذر إلغاء المنبه. حاول مرة أخرى."
            refresh()
        }
    }

    private func stop(_ alarm: Alarm) throws {
        if alarm.state == .alerting {
            try manager.stop(id: alarm.id)
            if case .relative? = alarm.schedule, try manager.alarms.contains(where: { $0.id == alarm.id }) {
                try manager.cancel(id: alarm.id)
            }
        } else {
            try manager.cancel(id: alarm.id)
        }
    }
}
