import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// امتداد الودجت: ودجت المهام (الشاشة الرئيسية + شاشة القفل) وزر مركز التحكم.

@main
struct YawmiWidgets: WidgetBundle {
    var body: some Widget {
        UpcomingWidget()
        DailyLayoutWidget()
        QuickAddControl()
        AddTodayControl()
        PrayerDuaActivity()
    }
}

// MARK: - دعاء الصلاة على شاشة القفل

struct PrayerDuaActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PrayerDuaAttributes.self) { context in
            VStack(alignment: .leading, spacing: 6) {
                Text("دعاؤك لصلاة \(context.attributes.prayer) · \(Fmt.time(context.attributes.iqama))")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(context.state.duas.prefix(3), id: \.self) { Text($0).font(.headline).lineLimit(2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .environment(\.layoutDirection, .rightToLeft)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.duas.first ?? "").font(.headline).environment(\.layoutDirection, .rightToLeft)
                }
            } compactLeading: {
                Image(systemName: "hands.sparkles.fill")
            } compactTrailing: {
                Text(Fmt.time(context.attributes.iqama))
            } minimal: {
                Image(systemName: "hands.sparkles.fill")
            }
        }
    }
}

// MARK: - البيانات

struct UpcomingEntry: TimelineEntry {
    let date: Date
    let page: ChecklistPage
    /// الجارية أو القادمة، وإن لم توجد فأقدم ما فات (لودجت شاشة القفل)
    let focus: ChecklistItem?
    let after: ChecklistItem?
    let planID: UUID?
    let day: String?
    let widget: String

    var hasPlan: Bool { planID != nil }

    static var sample: UpcomingEntry {
        let now = Date()
        let items = [
            ChecklistItem(id: "1", title: "قراءة كتاب", start: now, end: now.addingTimeInterval(1800), colorIndex: 0),
            ChecklistItem(id: "2", title: "مشي عشرة آلاف خطوة", start: now.addingTimeInterval(3600), end: now.addingTimeInterval(7200), colorIndex: 1),
            ChecklistItem(id: "3", title: "الاتصال بالأهل", start: now.addingTimeInterval(7800), end: now.addingTimeInterval(9600), colorIndex: 2),
        ]
        return UpcomingEntry(date: now, page: ChecklistPage(items, requested: 0, size: 3, at: now),
                             focus: items[0], after: items[1], planID: UUID(), day: nil, widget: "sample")
    }
}

extension WidgetFamily {
    /// عدد الصفوف التي يتسع لها المقاس كاملة، فلا يُقص صف ويبقى كل عنصر قابلًا للوصول
    var checklistRows: Int {
        switch self {
        case .systemSmall: return 3
        case .systemLarge: return 9
        default: return 4
        }
    }
}

struct UpcomingProvider: TimelineProvider {
    func placeholder(in context: Context) -> UpcomingEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (UpcomingEntry) -> Void) {
        completion(context.isPreview ? .sample : Self.entry(at: Date(), state: Store.load(), family: context.family))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UpcomingEntry>) -> Void) {
        let state = Store.load()
        let now = Date()
        var dates: Set<Date> = [now]
        for b in state.upcomingBlocks(after: now) {
            if b.start > now { dates.insert(b.start) }
            dates.insert(b.end)
        }
        if let p = state.plan, p.dayEnd > now { dates.insert(p.dayEnd) }
        if let due = state.accountTask(at: now)?.start {
            dates.formUnion([due, due.addingTimeInterval(ChecklistItem.routineGrace)].filter { $0 > now })
        }
        let unique = Array(dates.sorted().prefix(40))
        let entries = unique.map { Self.entry(at: $0, state: state, family: context.family) }
        let next = unique.count > 1 ? (unique.last ?? now) : now.addingTimeInterval(3600)
        completion(Timeline(entries: entries, policy: .after(next)))
    }

    static func entry(at date: Date, state: AppState, family: WidgetFamily) -> UpcomingEntry {
        let items = state.pendingChecklist(at: date, includeRoutines: false)
        let widget = "upcoming-\(family.rawValue)"
        // بعد نهاية اليوم يبقى الودجت ما دام فيه شيء لم يُنجز
        let plan = state.plan.flatMap { date < $0.dayEnd || !items.isEmpty ? $0 : nil }
        let ahead = items.filter { $0.start != nil && !$0.isOverdue(at: date) }
        let rest = ahead.isEmpty ? items : ahead
        return UpcomingEntry(
            date: date,
            page: ChecklistPage(items, requested: WidgetPager.page(widget, plan: plan?.id), size: family.checklistRows, at: date),
            focus: rest.first, after: rest.dropFirst().first,
            planID: plan?.id, day: state.checklistDay(at: date), widget: widget
        )
    }
}

extension ChecklistItem {
    static let accountURL = URL(string: "yawmi://account")!
}

// MARK: - الواجهة

/// عدد المتبقي والفائت، وسهمان للتنقل بين الصفحات إن زادت على صفحة
struct ChecklistPageBar: View {
    let page: ChecklistPage
    let widget: String
    let planID: UUID?
    var compact = false

    var body: some View {
        HStack(spacing: 4) {
            if page.remaining > 0 {
                Text("\(Fmt.num(page.remaining)) متبقية").foregroundStyle(.secondary)
                if page.overdue > 0 && !compact {
                    Text("\(Fmt.num(page.overdue)) فائتة").foregroundStyle(.red)
                }
            }
            if page.count > 1, let planID {
                Spacer(minLength: 0)
                arrow("chevron.up", to: page.previous, planID, label: "الصفحة السابقة")
                Text("\(Fmt.num(page.index + 1))/\(Fmt.num(page.count))").monospacedDigit()
                arrow("chevron.down", to: page.next, planID, label: "الصفحة التالية")
            }
        }
        .font(.caption2.bold())
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private func arrow(_ symbol: String, to target: Int, _ planID: UUID, label: String) -> some View {
        Button(intent: TurnChecklistPageIntent(widget: widget, planID: planID, page: target)) {
            Image(systemName: symbol).frame(width: 26, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .accessibilityLabel(label)
    }
}

/// وقت العنصر، والفائت بالأحمر مع علامة
struct ChecklistTime: View {
    let item: ChecklistItem
    let date: Date

    var body: some View {
        if let start = item.start {
            if item.isOverdue(at: date) {
                HStack(spacing: 2) {
                    Image(systemName: "exclamationmark.circle.fill")
                    Text("فات \(Fmt.time(start))")
                }
                .fontWeight(.bold)
                .foregroundStyle(.red)
            } else {
                Text(!item.done && start <= date ? "الآن" : Fmt.time(start)).foregroundStyle(.secondary)
            }
        }
    }
}

struct UpcomingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: UpcomingEntry

    var body: some View {
        content
            .environment(\.layoutDirection, .rightToLeft)
            .environment(\.locale, Locale(identifier: "ar"))
            // حجم الخط محدود ليتسع المقاس لصفوف الصفحة كاملة
            .dynamicTypeSize(...DynamicTypeSize.large)
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryInline: inline
        case .accessoryRectangular: rectangular
        case .accessoryCircular: circular
        default: home
        }
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                if family == .systemSmall {
                    if entry.page.remaining == 0 { Text("يومي").font(.headline) }
                } else {
                    Text("يومي").font(.headline)
                }
                ChecklistPageBar(page: entry.page, widget: entry.widget, planID: entry.planID, compact: family != .systemLarge)
                if family != .systemSmall {
                    if entry.page.count == 1 { Spacer(minLength: 0) }
                    Link(destination: URL(string: "yawmi://add?to=today")!) {
                        Label("لليوم", systemImage: "plus.circle.fill")
                    }
                    Link(destination: URL(string: "yawmi://add?to=week")!) {
                        Label("للأسبوع", systemImage: "calendar.badge.plus")
                    }
                }
            }
            .font(.caption.bold())
            .lineLimit(1)
            if !entry.hasPlan {
                Text("ابدأ يومًا جديدًا من التطبيق").font(.subheadline).foregroundStyle(.secondary)
            } else if entry.page.items.isEmpty {
                Text("أنجزت مهام اليوم 👏").font(.subheadline)
            } else {
                ForEach(entry.page.items) { row($0) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ item: ChecklistItem) -> some View {
        HStack(spacing: 6) {
            if let taskID = item.taskID {
                Button(intent: CompleteTaskIntent(taskID: taskID, dayKey: entry.day)) { circle(item) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("أنجز \(item.title)")
            } else if item.isAccount {
                Link(destination: ChecklistItem.accountURL) { circle(item) }.accessibilityLabel("افتح \(item.title)")
            } else {
                circle(item)
            }
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.title).font(.subheadline).lineLimit(1)
                    ChecklistTime(item: item, date: entry.date).font(.caption2)
                }
                Spacer(minLength: 0)
            } else {
                Text(item.title).font(.subheadline).lineLimit(1)
                Spacer(minLength: 0)
                ChecklistTime(item: item, date: entry.date).font(.caption2).fixedSize()
            }
        }
    }

    private func circle(_ item: ChecklistItem) -> some View {
        Image(systemName: "circle")
            .font(.body)
            .foregroundStyle(item.isOverdue(at: entry.date) ? Color.red : Palette.color(item.colorIndex))
    }

    private func moment(_ item: ChecklistItem) -> String {
        guard let start = item.start else { return "بلا وقت" }
        if item.isOverdue(at: entry.date) { return "فات \(Fmt.time(start))" }
        return start <= entry.date ? "الآن" : Fmt.time(start)
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let item = entry.focus {
                Text(moment(item)).font(.caption2).widgetAccentable()
                Text(item.title).font(.headline).lineLimit(entry.page.overdue > 0 ? 1 : 2)
                if entry.page.overdue > 0 {
                    Text("\(Fmt.num(entry.page.overdue)) فائتة لم تُنجز").font(.caption2).lineLimit(1)
                } else if let next = entry.after {
                    Text("بعدها: \(next.title)").font(.caption2).lineLimit(1)
                }
            } else {
                Text(entry.hasPlan ? "أنجزت مهام اليوم" : "ابدأ يومًا جديدًا").font(.headline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var inline: some View {
        if let item = entry.focus {
            Text("\(moment(item)) \(item.title)")
        } else {
            Text(entry.hasPlan ? "يومي: أُنجز كل شيء" : "يومي: ابدأ يومك")
        }
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Text(Fmt.num(entry.page.remaining)).font(.title3.bold())
                Text("متبقية").font(.caption2)
            }
        }
    }
}

struct UpcomingWidget: Widget {
    let kind = "YawmiUpcoming"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: UpcomingProvider()) { entry in
            UpcomingWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(entry.focus?.isAccount == true ? ChecklistItem.accountURL : URL(string: "yawmi://today"))
        }
        .configurationDisplayName("مهام اليوم")
        .description("مهام يومك غير المنجزة بأوقاتها، والفائت أولًا. أنجزها من هنا وتنقّل بينها بالسهمين.")
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge,
            .accessoryRectangular, .accessoryInline, .accessoryCircular,
        ])
    }
}

enum DailyWidgetLayout: String, AppEnum {
    case checklist, calendar
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "عرض الودجت"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .checklist: "قائمة تحقق",
        .calendar: "تقويم اليوم",
    ]
}

struct DailyWidgetOptions: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "عرض يومي"
    @Parameter(title: "العرض", default: .checklist) var layout: DailyWidgetLayout
}

struct DailyWidgetEntry: TimelineEntry {
    static let widget = "daily"

    let date: Date
    let layout: DailyWidgetLayout
    let planID: UUID?
    var day: String? = nil
    let rows: [ChecklistItem]
    /// لقائمة التحقق فقط
    var page: ChecklistPage? = nil
}

struct DailyWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DailyWidgetEntry {
        let sample = UpcomingEntry.sample
        return DailyWidgetEntry(date: sample.date, layout: .checklist, planID: nil, rows: sample.page.items)
    }

    func snapshot(for configuration: DailyWidgetOptions, in context: Context) async -> DailyWidgetEntry {
        let state = Store.load()
        if context.isPreview && state.plan == nil {
            let sample = placeholder(in: context)
            return DailyWidgetEntry(date: sample.date, layout: configuration.layout, planID: nil, rows: sample.rows)
        }
        return entry(configuration.layout, state: state, at: Date())
    }

    func timeline(for configuration: DailyWidgetOptions, in context: Context) async -> Timeline<DailyWidgetEntry> {
        let state = Store.load()
        let now = Date()
        var boundaries: Set<Date> = []
        if let plan = state.plan {
            boundaries = Set(plan.blocks.filter { !$0.isTravel }.flatMap { [$0.start, $0.end] }
                + state.dailyRoutines.flatMap { [$0.start, $0.start.addingTimeInterval(ChecklistItem.routineGrace)] })
            boundaries.insert(plan.dayEnd)
            if let due = state.accountTask(at: now)?.start {
                boundaries.formUnion([due, due.addingTimeInterval(ChecklistItem.routineGrace)])
            }
        }
        // إن زادت المواعيد على الحد أُعيد حساب الجدول عند آخرها
        let dates = [now] + boundaries.filter { $0 > now }.sorted().prefix(24)
        let entries = dates.map { entry(configuration.layout, state: state, at: $0) }
        return Timeline(entries: entries, policy: .after(max(dates.last ?? now, now.addingTimeInterval(1800))))
    }

    private func entry(_ layout: DailyWidgetLayout, state: AppState, at date: Date) -> DailyWidgetEntry {
        guard let plan = state.plan else { return DailyWidgetEntry(date: date, layout: layout, planID: nil, rows: []) }
        if layout == .checklist {
            let pending = state.pendingChecklist(at: date, includeRoutines: true)
            let page = ChecklistPage(pending, requested: WidgetPager.page(DailyWidgetEntry.widget, plan: plan.id),
                                     size: WidgetFamily.systemLarge.checklistRows, at: date)
            // المنجز يملأ ما بقي من الصفحة الأخيرة فقط
            let room = page.index == page.count - 1 ? WidgetFamily.systemLarge.checklistRows - page.items.count : 0
            let ended = date >= plan.dayEnd && pending.isEmpty
            return DailyWidgetEntry(date: date, layout: layout, planID: ended ? nil : plan.id, day: state.checklistDay(at: date),
                                    rows: page.items + state.finishedChecklist(at: date).prefix(room), page: page)
        }
        var rows = plan.blocks.filter { !$0.isTravel }.map {
            ChecklistItem(id: $0.id.uuidString, title: $0.title, start: $0.start, end: $0.end, taskID: $0.taskID)
        }
        rows += state.dailyRoutines.map {
            ChecklistItem(id: $0.id, title: $0.title, start: $0.start, routineID: $0.id, done: plan.completedRoutines.contains($0.id))
        }
        if date < plan.dayEnd, let account = state.accountTask(at: date) { rows.append(account) }
        rows.sort { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
        if let first = rows.firstIndex(where: { ($0.end ?? $0.start ?? .distantPast) >= date }) {
            rows = Array(rows.dropFirst(max(0, first - 1)))
        } else {
            rows = Array(rows.suffix(7))
        }
        return DailyWidgetEntry(date: date, layout: layout, planID: plan.id, rows: Array(rows.prefix(7)))
    }
}

struct DailyLayoutWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "YawmiDailyLayout", intent: DailyWidgetOptions.self, provider: DailyWidgetProvider()) { entry in
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(entry.layout == .checklist ? "قائمة اليوم" : "تقويم اليوم").font(.headline)
                    if let page = entry.page {
                        ChecklistPageBar(page: page, widget: DailyWidgetEntry.widget, planID: entry.planID)
                    }
                }
                if entry.rows.isEmpty {
                    Text(entry.planID == nil ? "ابدأ يومًا جديدًا من التطبيق" : "لا توجد عناصر في الجدول")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(entry.rows) { row in
                    HStack(spacing: 8) {
                        if entry.layout == .checklist {
                            check(row, entry)
                        } else if let start = row.start {
                            Text(Fmt.time(start)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                .frame(width: 62, alignment: .leading)
                            Capsule().fill(row.routineID == nil ? Color.cyan : Color.teal).frame(width: 3, height: 19)
                        }
                        Text(row.title).font(.subheadline).lineLimit(1).foregroundStyle(row.done ? .secondary : .primary)
                        Spacer(minLength: 0)
                        if entry.layout == .checklist {
                            ChecklistTime(item: row, date: entry.date).font(.caption2.monospacedDigit()).fixedSize()
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .environment(\.layoutDirection, .rightToLeft)
            .environment(\.locale, Locale(identifier: "ar"))
            .dynamicTypeSize(...DynamicTypeSize.large)
            .containerBackground(.fill.tertiary, for: .widget)
            .widgetURL(URL(string: "yawmi://today"))
        }
        .configurationDisplayName("يومي الكبير")
        .description("اختر قائمة تحقق تفاعلية أو تقويمًا لأوقات مهام اليوم وعباداته.")
        .supportedFamilies([.systemLarge])
    }

    @ViewBuilder
    private func check(_ row: ChecklistItem, _ entry: DailyWidgetEntry) -> some View {
        if let routineID = row.routineID, let planID = entry.planID {
            Button(intent: SetRoutineCompletionIntent(routineID: routineID, planID: planID, done: !row.done)) {
                checkmark(row.done, overdue: row.isOverdue(at: entry.date))
            }.buttonStyle(.plain).accessibilityLabel(row.done ? "أعد \(row.title)" : "أنجز \(row.title)")
        } else if let taskID = row.taskID, !row.done {
            Button(intent: CompleteTaskIntent(taskID: taskID, dayKey: entry.day)) { checkmark(false, overdue: row.isOverdue(at: entry.date)) }
                .buttonStyle(.plain).accessibilityLabel("أنجز \(row.title)")
        } else if row.isAccount {
            Link(destination: ChecklistItem.accountURL) { checkmark(row.done, overdue: row.isOverdue(at: entry.date)) }
                .accessibilityLabel("افتح \(row.title)")
        } else {
            checkmark(row.done).accessibilityHidden(true)
        }
    }

    private func checkmark(_ done: Bool, overdue: Bool = false) -> some View {
        Image(systemName: done ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(done ? Color.green : overdue ? Color.red : Color.teal)
    }
}

// MARK: - مركز التحكم

struct QuickAddControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "YawmiQuickAddControl") {
            ControlWidgetButton(action: OpenQuickAddIntent()) {
                Label("أضف مهمة", systemImage: "plus.circle")
            }
        }
        .displayName("أضف مهمة في يومي")
        .description("يفتح نافذة الإضافة السريعة.")
    }
}

struct AddTodayControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "YawmiAddTodayControl") {
            ControlWidgetButton(action: AddToTodayIntent()) {
                Label("مهمة لليوم", systemImage: "sun.max")
            }
        }
        .displayName("أضف مهمة لليوم في يومي")
        .description("المهمة توضع في يومك مباشرة.")
    }
}
