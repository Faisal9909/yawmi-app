import ActivityKit
import AlarmKit
import AppIntents
import SwiftUI

// MARK: - منبه الاستعداد

/// زر «قمت أو مشغول»: يهدئ الرنات ويفتح الخيارات: قمت، أو أجّل، أو اختر الدعاء
@available(iOS 26.0, *)
struct ReadyForPrayerIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "قمت أستعد للصلاة"
    static var isDiscoverable = false
    static var openAppWhenRun = true

    @Parameter(title: "المنبه") var alarmID: String
    @Parameter(title: "الصلاة") var key: String

    init() {}
    init(alarmID: UUID, key: String) {
        self.alarmID = alarmID.uuidString
        self.key = key
    }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) { try? AlarmManager.shared.stop(id: id) }
        let focusKey = key
        Store.mutate { $0.pauseFocus(focusKey) }
        await PrayerFocusLink.open(key, ready: false)
        await YawmiFocusAlarms.refresh()
        return .result()
    }
}

/// زر الإيقاف: يهدأ خمس دقائق بدل أن يعود بعد دقيقتين، دون فتح التطبيق
@available(iOS 26.0, *)
struct PausePrayerFocusIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "أوقف منبه الاستعداد مؤقتًا"
    static var isDiscoverable = false
    @Parameter(title: "الصلاة") var key: String

    init() {}
    init(key: String) { self.key = key }

    func perform() async throws -> some IntentResult {
        let focusKey = key
        Store.mutate { $0.pauseFocus(focusKey) }
        NotificationCenter.default.post(name: YawmiShared.stateChangedNotification, object: nil)
        await YawmiFocusAlarms.refresh()
        await YawmiDailyAlarms.refresh()
        await YawmiAccountAlarms.refresh()
        return .result()
    }
}

@MainActor
enum PrayerFocusLink {
    nonisolated static let openKey = "openPrayerFocus"

    static func open(_ key: String, ready: Bool) {
        if ready { Store.mutate { $0.markFocusReady(key) } }
        UserDefaults.standard.set(key, forKey: openKey)
        NotificationCenter.default.post(name: YawmiShared.stateChangedNotification, object: nil)
    }
}

@available(iOS 26.0, *)
@MainActor
enum YawmiFocusAlarms {
    private static let storeKey = "yawmiFocusAlarms"
    struct Entry: Codable { let key: String; let date: Date; let title: String }

    static var scheduled: [UUID: Entry] {
        get { UserDefaults.standard.data(forKey: storeKey).flatMap { try? JSONDecoder().decode([UUID: Entry].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: storeKey) }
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
        let now = Date(), state = Store.load()
        let rings = state.focusRings(after: now)
        let active = Dictionary(uniqueKeysWithValues: alarms.map { ($0.id, $0) })
        var kept = scheduled
        for (id, entry) in kept {
            guard let alarm = active[id] else { kept.removeValue(forKey: id); continue }
            if alarm.state == .alerting {
                if state.focusSlot(key: entry.key, now: now).map(state.isFocusReady) == true { try? manager.stop(id: id) }
            } else if entry.date > now, !rings.contains(where: { $0.date == entry.date && $0.title == entry.title }),
                      (try? manager.cancel(id: id)) != nil {
                kept.removeValue(forKey: id)
            }
        }
        scheduled = kept
        let saved = Set(kept.values.map(\.date))
        // الرنات الأولى قبل التكرار، حتى لا تسقط إن بلغنا حد النظام
        for ring in rings.filter({ !saved.contains($0.date) }).sorted(by: { ($0.isFirst ? 0 : 1, $0.date) < ($1.isFirst ? 0 : 1, $1.date) }) {
            let id = UUID()
            scheduled[id] = Entry(key: ring.key, date: ring.date, title: ring.title)
            do {
                _ = try await manager.schedule(id: id, configuration: configuration(id: id, ring: ring))
            } catch {
                scheduled.removeValue(forKey: id)
                break
            }
        }
    }

    private static func configuration(id: UUID, ring: FocusRing) -> AlarmManager.AlarmConfiguration<YawmiAlarmMetadata> {
        let title = LocalizedStringResource(stringLiteral: ring.title)
        let ready = AlarmButton(text: "قمت / أجّل", textColor: .white, systemImageName: "figure.walk")
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = .init(title: title, secondaryButton: ready, secondaryButtonBehavior: .custom)
        } else {
            alert = .init(title: title, stopButton: .init(text: "إيقاف", textColor: .white, systemImageName: "stop.fill"),
                          secondaryButton: ready, secondaryButtonBehavior: .custom)
        }
        let attributes = AlarmAttributes(presentation: AlarmPresentation(alert: alert), metadata: YawmiAlarmMetadata(), tintColor: .teal)
        return .alarm(schedule: .fixed(ring.date), attributes: attributes, stopIntent: PausePrayerFocusIntent(key: ring.key),
                      secondaryIntent: ReadyForPrayerIntent(alarmID: id, key: ring.key), sound: .default)
    }
}

// MARK: - بطاقة شاشة القفل

enum PrayerDuaCard {
    /// تُنهى فور عرضها مع موعد إزالة، فيزيلها النظام عند الإقامة ولو كان التطبيق مغلقًا
    @MainActor static func show(_ duas: [String], for slot: PrayerSlot) async {
        for old in Activity<PrayerDuaAttributes>.activities { await old.end(nil, dismissalPolicy: .immediate) }
        guard !duas.isEmpty, slot.iqama > Date(), ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let content = ActivityContent(state: PrayerDuaAttributes.ContentState(duas: duas), staleDate: slot.iqama)
        guard let card = try? Activity.request(attributes: PrayerDuaAttributes(prayer: slot.title, iqama: slot.iqama), content: content) else { return }
        await card.end(content, dismissalPolicy: .after(slot.iqama))
    }
}

// MARK: - اختيار الدعاء

struct FocusTarget: Identifiable, Equatable {
    let id: String
}

struct DuaPickerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let key: String
    @State private var suggested: [UUID] = []
    @State private var newDua = ""

    var body: some View {
        let focus = model.state.focus
        let slot = model.state.focusSlot(key: key, now: Date())
        NavigationStack {
            List {
                if let slot {
                    Section {
                        TimelineView(.everyMinute) { context in
                            let left = DayMath.minutes(from: context.date, to: slot.iqama)
                            Text(left > 0 ? "بقي على صلاة \(slot.title) \(Fmt.duration(left))" : "حان وقت صلاة \(slot.title)")
                                .font(.headline)
                        }
                    }
                    if !model.state.isFocusReady(slot) { busySection }
                }
                Section("بماذا تدعو؟ اضغط واحدًا أو أكثر") {
                    ForEach(suggested.compactMap { id in focus.duas.first { $0.id == id } }) { row($0, slot: slot) }
                    if focus.duas.isEmpty { Text("أضف دعاءك الأول.").foregroundStyle(.secondary) }
                }
                let rest = focus.duas.filter { !suggested.contains($0.id) }
                if !rest.isEmpty {
                    Section("بقية أدعيتي") { ForEach(rest) { row($0, slot: slot) } }
                }
                Section {
                    TextField("دعاء جديد", text: $newDua, axis: .vertical)
                    Button("أضفه واختره") { add(slot) }
                        .disabled(newDua.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("تحديد الأدعية")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        }
        // يثبت الترتيب أثناء الاختيار
        .onAppear { if suggested.isEmpty { suggested = focus.suggestions().map(\.id) } }
    }

    private var busySection: some View {
        Section {
            Button { act { $0.markFocusReady(key) } } label: {
                Label("قمت أستعد", systemImage: "figure.walk").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            HStack {
                ForEach(PrayerFocus.snoozeOptions, id: \.self) { minutes in
                    Button("بعد \(Fmt.num(minutes))") {
                        act { $0.snoozeFocus(key, minutes: minutes) }
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("ذكّرني بعد \(Fmt.num(minutes)) دقائق")
                }
            }
            Button("لا تنبّهني لهذه الصلاة") {
                act { $0.skipFocus(key) }
                dismiss()
            }
            .foregroundStyle(.secondary)
        } header: {
            Text("مشغول؟ أجّلها بالدقائق")
        }
    }

    /// يحفظ ويحدّث المنبهات فورًا
    private func act(_ change: (inout AppState) -> Void) {
        model.update(change)
        model.rescheduleNow()
    }

    private func row(_ dua: DuaItem, slot: PrayerSlot?) -> some View {
        let on = model.state.focus.chosen[key]?.contains(dua.id) == true
        return Button { toggle(dua.id, slot) } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(on ? .teal : .secondary)
                Text(dua.text).font(.title3).foregroundStyle(Color.primary)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func toggle(_ id: UUID, _ slot: PrayerSlot?) {
        model.update { $0.toggleDua(id, for: key) }
        // نوقف الرنات المتبقية فورًا
        model.rescheduleNow()
        guard let slot else { return }
        let texts = model.state.focus.chosenTexts(key)
        Task { await PrayerDuaCard.show(texts, for: slot) }
    }

    private func add(_ slot: PrayerSlot?) {
        let item = DuaItem(text: newDua.trimmingCharacters(in: .whitespacesAndNewlines))
        newDua = ""
        model.update { $0.focus.duas.insert(item, at: 0) }
        toggle(item.id, slot)
    }
}

/// بطاقة «اليوم» وقت الاستعداد: اختر دعاءك، ثم تعرض ما اخترته
struct PrayerFocusCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let slot = model.state.currentFocus(at: context.date) {
                let texts = model.state.focus.chosenTexts(slot.focusKey)
                Button { model.focusTarget = FocusTarget(id: slot.focusKey) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "hands.sparkles.fill").font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("صلاة \(slot.title) · \(Fmt.time(slot.iqama))").font(.caption)
                            Text(texts.isEmpty ? "اختر دعاءك لهذه الصلاة" : texts.joined(separator: "\n")).fontWeight(.semibold)
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.teal)
                    .padding(12)
                    .background(Color.teal.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal)
                .padding(.vertical, 6)
            }
        }
    }
}

// MARK: - الإعدادات

struct PrayerFocusSection: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Section {
            ForEach(PrayerName.allCases) { name in
                Toggle(name.title, isOn: Binding(
                    get: { model.state.focus.prayers.contains(name) },
                    set: { on in
                        model.update { if on { $0.focus.prayers.insert(name) } else { $0.focus.prayers.remove(name) } }
                        if on { Task { await YawmiAccountReminder.requestIfNeeded(); model.rescheduleNow() } }
                    }
                ))
            }
            NavigationLink("أدعيتي (\(Fmt.num(model.state.focus.duas.count)))") { DuaListEditor() }
        } header: {
            Text("منبه الاستعداد واختيار الدعاء")
        } footer: {
            Text("يرن عند بدء الاستعداد. «إيقاف» يهدئه خمس دقائق، و«قمت / أجّل» يفتح الخيارات: قمت أستعد، أو التأجيل 5 أو 10 أو 15 دقيقة، أو اختيار دعائك. يتطلب المنبه iOS 26 أو أحدث، وتشغيل تنبيهات الصلاة.")
        }
    }
}

struct DuaListEditor: View {
    @EnvironmentObject private var model: AppModel
    @State private var newDua = ""

    var body: some View {
        List {
            Section {
                TextField("دعاء جديد", text: $newDua, axis: .vertical)
                Button("أضف") {
                    let text = newDua.trimmingCharacters(in: .whitespacesAndNewlines)
                    newDua = ""
                    model.update { $0.focus.duas.insert(DuaItem(text: text), at: 0) }
                }
                .disabled(newDua.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Section {
                ForEach(model.state.focus.duas) { Text($0.text) }
                    .onDelete { at in model.update { $0.focus.duas.remove(atOffsets: at) } }
                    .onMove { from, to in model.update { $0.focus.duas.move(fromOffsets: from, toOffset: to) } }
            }
        }
        .navigationTitle("أدعيتي")
        .toolbar { EditButton() }
    }
}
