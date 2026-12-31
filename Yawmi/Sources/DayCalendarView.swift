import SwiftUI

// التقويم اليومي: يوم واحد متصل من البداية حتى النوم ولو تجاوز منتصف الليل، تنزل فيه بالتمرير.
// التحكم: اضغط مطولًا (نصف ثانية) على المهمة فتُرفع ويتوقف التمرير، ثم اسحبها لتغيير مكانها.
// إذا رفعتها وتركتها بلا سحب تظهر نقطتا الطول: العلوية للبداية والشرطة السفلية للنهاية.
// اللمس العادي والتمرير لا يغيّران شيئًا. السحب يراعي دقة تثبيت المهام القصيرة.
// السحب يُقاس على الشاشة كلها، لأن قياسه داخل المهمة المتحركة يجعلها تتذبذب.
// المواقع الأفقية بـ padding(.leading) لتعمل صحيحًا من اليمين.

struct DayCalendarView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    let plan: DayPlan

    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    @State private var selected: PlannedBlock?
    @State private var selectedPrayer: PrayerSlot?
    @State private var editingID: UUID?

    @ScaledMetric(relativeTo: .caption) private var labelWidth: CGFloat = 54
    private let activeInk = Color(red: 0.04, green: 0.42, blue: 0.44)
    private var markerInk: Color { colorScheme == .dark ? Color(red: 0.43, green: 0.84, blue: 0.82) : activeInk }
    /// ١٫٤ نقطة لكل دقيقة: الساعة ٨٤ نقطة، وتكبّر أو تصغّر بإصبعين
    private let baseScale: CGFloat = 1.4

    private static let accountBlockID = UUID()

    struct HourRow: Identifiable {
        let id: Int
        let start: Date
        let end: Date
    }

    var body: some View {
        GeometryReader { geo in
            let ppm = baseScale * min(3, max(0.5, zoom * pinch))
            let rows = hourRows()
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    grid(rows: rows, width: geo.size.width, ppm: ppm)
                        .overlay(alignment: .topLeading) {
                            TimelineView(.periodic(from: .now, by: 60)) { context in
                                items(width: geo.size.width, ppm: ppm, now: context.date)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { editingID = nil }
                        .dropDestination(for: String.self) { list, location in
                            guard let s = list.first, let id = UUID(uuidString: s) else { return false }
                            let minutes = Double(max(0, location.y) / ppm)
                            let step = DayMath.calendarMoveStep(minutes: model.trayMinutes(id))
                            let t = DayMath.roundNearest(plan.start.addingTimeInterval(minutes * 60), step: step)
                            return model.placeFromTray(id, at: t)
                        }
                        .padding(.vertical, 8)
                }
                .scrollDisabled(editingID != nil)
                .onAppear { scrollToNow(proxy, rows: rows) }
                .onChange(of: plan.start) { _, _ in scrollToNow(proxy, rows: rows) }
            }
        }
        .simultaneousGesture(
            MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value.magnification }
                .onEnded { value in zoom = min(3, max(0.5, zoom * value.magnification)) }
        )
        .sensoryFeedback(.impact(weight: .medium), trigger: editingID)
        .sheet(item: $selected) { b in
            BlockSheet(block: b).yawmiEnvironment(model)
        }
        .sheet(item: $selectedPrayer) { prayer in
            let sheetTitle = prayer.travelDetail.map { "\(prayer.title) · \($0)" } ?? prayer.title
            RoutineChecklistView(title: sheetTitle, items: prayer.routineItems).yawmiEnvironment(model)
        }
    }

    private func scrollToNow(_ proxy: ScrollViewProxy, rows: [HourRow]) {
        let now = Date()
        guard now > plan.start, now < plan.end,
              let i = rows.firstIndex(where: { $0.start <= now && now < $0.end }) else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            withAnimation { proxy.scrollTo(max(0, i - 1), anchor: .top) }
        }
    }

    private func y(_ d: Date, _ ppm: CGFloat) -> CGFloat {
        CGFloat(d.timeIntervalSince(plan.start) / 60) * ppm
    }

    // MARK: الشبكة (صف لكل ساعة)

    private func hourRows() -> [HourRow] {
        var out: [HourRow] = []
        var cursor = plan.start
        var next = DayMath.roundUp(plan.start, step: 60)
        if next <= cursor { next = cursor.addingTimeInterval(3600) }
        var i = 0
        while cursor < plan.end && i < 60 {
            let e = min(next, plan.end)
            out.append(HourRow(id: i, start: cursor, end: e))
            cursor = e
            next = next.addingTimeInterval(3600)
            i += 1
        }
        return out
    }

    private func grid(rows: [HourRow], width: CGFloat, ppm: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                let h = CGFloat(DayMath.minutes(from: row.start, to: row.end)) * ppm
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.22))
                        .frame(width: max(1, width - labelWidth), height: 0.5)
                        .padding(.leading, labelWidth)
                    if row.id == 0 || DayMath.minuteOfDay(row.start) % 60 == 0 {
                        Text(Fmt.hour(row.start))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: labelWidth - 4)
                            .offset(y: -6)
                    }
                }
                .frame(width: width, height: max(1, h), alignment: .topLeading)
                .id(row.id)
            }
        }
        .frame(width: width, alignment: .topLeading)
    }

    // MARK: العناصر فوق الشبكة

    private func items(width: CGFloat, ppm: CGFloat, now: Date) -> some View {
        let contentW = max(40, width - labelWidth - 6)
        let totalH = CGFloat(DayMath.minutes(from: plan.start, to: plan.end)) * ppm
        let prayers = model.prayers(in: plan.window)
        // محاسبة اليوم مربع بين المهام في موعدها
        let account = accountBlock
        var layout = plan.blocks.map { LayoutItem(id: $0.id, start: $0.start, end: $0.end) }
        if let account {
            layout.append(LayoutItem(id: Self.accountBlockID, start: account.due, end: account.due.addingTimeInterval(ChecklistItem.routineGrace)))
        }
        let cols = Self.columns(layout)

        return ZStack(alignment: .topLeading) {
            Color.clear.frame(width: width, height: totalH)

            ForEach(prayers) { p in
                prayerBand(p, contentW: contentW, totalH: totalH, ppm: ppm)
            }

            ForEach(model.freeSegments().filter { $0.span.minutes >= 15 }) { segment in
                FreeBand(segment: segment, width: contentW, height: CGFloat(segment.span.minutes) * ppm, isPast: segment.span.end <= now)
                    .padding(.leading, labelWidth)
                    .offset(y: max(0, y(segment.span.start, ppm)))
                    .allowsHitTesting(editingID == nil)
            }

            ForEach(plan.blocks) { b in
                let col = cols[b.id] ?? (0, 1)
                let colW = contentW / CGFloat(max(1, col.1))
                BlockView(
                    block: b,
                    planStart: plan.start,
                    planEnd: plan.end,
                    ppm: ppm,
                    width: max(20, colW - 2),
                    color: !b.isTravel && b.start <= now && now < b.end ? activeInk : model.blockColor(b),
                    isPast: b.end <= now,
                    editingID: $editingID,
                    onTap: { selected = b }
                )
                .padding(.leading, labelWidth + colW * CGFloat(col.0))
                .offset(y: max(0, y(b.start, ppm)))
                .zIndex(editingID == b.id ? 10 : 1)
            }

            if let account {
                let col = cols[Self.accountBlockID] ?? (0, 1)
                let colW = contentW / CGFloat(max(1, col.1))
                AccountBlockView(
                    item: account.item,
                    due: account.due,
                    plan: plan,
                    now: now,
                    ppm: ppm,
                    width: max(20, colW - 2),
                    blockID: Self.accountBlockID,
                    editingID: $editingID
                )
                .padding(.leading, labelWidth + colW * CGFloat(col.0))
                .offset(y: max(0, y(account.due, ppm)))
                .zIndex(editingID == Self.accountBlockID ? 10 : 1)
            }

            if now >= plan.start && now < plan.end {
                HStack(spacing: 0) {
                    Text("الآن")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(activeInk, in: Capsule())
                        .frame(width: labelWidth, alignment: .trailing)
                    Rectangle().fill(markerInk).frame(width: contentW, height: 2)
                }
                .offset(y: max(0, y(now, ppm) - 9))
                .zIndex(2)
                .allowsHitTesting(false)
                .accessibilityLabel("الآن، \(Fmt.time(now))")
            }
        }
        .frame(width: width, height: totalH, alignment: .topLeading)
    }

    /// موعد محاسبة اليوم إن وقع داخل نافذة الجدول
    private var accountBlock: (item: ChecklistItem, due: Date)? {
        guard let item = model.state.accountTask(at: plan.start), let due = item.start,
              due >= plan.start, due < plan.end else { return nil }
        return (item, due)
    }

    /// يظل نطاق الاستعداد مرئيا، وتبيّن العلامة وقت الإقامة الفعلي على الخط الزمني.
    private func prayerBand(_ p: PrayerSlot, contentW: CGFloat, totalH: CGFloat, ppm: CGFloat) -> some View {
        let top = max(0, y(p.start, ppm))
        let bottom = min(totalH, y(p.end, ppm))
        let iqamaY = y(p.iqama, ppm)
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.teal.opacity(0.13))
                .frame(width: contentW, height: max(1, bottom - top))
                .padding(.leading, labelWidth)
                .offset(y: top)
                .allowsHitTesting(false)
            if iqamaY >= 0 && iqamaY < totalH {
                let prayerID = p.routineItems.first { $0.anchor == .prayer(p.name, .iqama) }?.id
                let completed = prayerID.map { plan.completedRoutines.contains($0) } ?? false
                Button { selectedPrayer = p } label: {
                    VStack(spacing: 1) {
                        Image(systemName: completed ? "checkmark.circle.fill" : "moon.stars.fill")
                        Text(p.title).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(width: labelWidth)
                    .frame(minHeight: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(markerInk)
                .offset(y: max(0, iqamaY - 15))
                .accessibilityLabel("مهام \(p.title)، الإقامة \(Fmt.time(p.iqama))")
            }
        }
    }

    // MARK: الأعمدة (المتداخلة تظهر جنبًا إلى جنب)

    struct LayoutItem {
        let id: UUID
        let start: Date
        let end: Date
    }

    static func columns(_ items: [LayoutItem]) -> [UUID: (Int, Int)] {
        let sorted = items.sorted { $0.start == $1.start ? $0.end > $1.end : $0.start < $1.start }
        var result: [UUID: (Int, Int)] = [:]
        var colEnds: [Date] = []
        var assigned: [(UUID, Int)] = []
        var clusterEnd = Date.distantPast

        func flush() {
            let n = max(1, colEnds.count)
            for (id, c) in assigned { result[id] = (c, n) }
            assigned = []
            colEnds = []
        }

        for it in sorted {
            if it.start >= clusterEnd && !assigned.isEmpty { flush() }
            if let c = colEnds.firstIndex(where: { $0 <= it.start }) {
                colEnds[c] = it.end
                assigned.append((it.id, c))
            } else {
                colEnds.append(it.end)
                assigned.append((it.id, colEnds.count - 1))
            }
            clusterEnd = max(clusterEnd, it.end)
        }
        flush()
        return result
    }
}

// MARK: - الفراغ داخل التقويم

extension TimeOwner {
    var color: Color { self == .mine ? .green : .pink }
    var icon: String { self == .mine ? "person.fill" : "house.fill" }
}

/// لمسة تختار صاحب الفراغ لهذا اليوم
struct FreeBand: View {
    @EnvironmentObject private var model: AppModel
    let segment: FreeSegment
    let width: CGFloat
    let height: CGFloat
    let isPast: Bool

    var body: some View {
        let owner = segment.owner
        Menu {
            Picker("لمن هذا الوقت؟", selection: Binding(
                get: { owner },
                set: { model.setOwner($0, of: segment.span) }
            )) {
                ForEach(TimeOwner.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
            }
        } label: {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6).fill(owner.color.opacity(0.12))
                if height >= 16 {
                    Label("\(owner.title) · \(Fmt.duration(segment.span.minutes))", systemImage: owner.icon)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(owner.color)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.top, height >= 30 ? 6 : 1)
                }
            }
            .frame(width: max(20, width - 2), height: max(4, height - 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isPast ? 0.45 : 1)
        .accessibilityLabel("\(owner.title)، \(Fmt.range(segment.span.start, segment.span.end))")
        .accessibilityHint("اضغط لتغيير صاحب الوقت")
    }
}

// MARK: - محاسبة اليوم داخل التقويم

/// لمسة تفتحها، وضغط مطوّل ثم سحب ينقل موعدها في هذا اليوم فقط
struct AccountBlockView: View {
    @EnvironmentObject private var model: AppModel
    let item: ChecklistItem
    let due: Date
    let plan: DayPlan
    let now: Date
    let ppm: CGFloat
    let width: CGFloat
    let blockID: UUID
    @Binding var editingID: UUID?

    @GestureState private var moveDY: CGFloat = 0

    private var isEditing: Bool { editingID == blockID }

    var body: some View {
        let tint: Color = item.done ? .green : (item.isOverdue(at: now) ? .red : .orange)
        let start = moveDY == 0 ? due : moved(by: moveDY)
        HStack(spacing: 4) {
            Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
            Text(item.title).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            if isEditing { Text(Fmt.time(start)).monospacedDigit() }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .frame(width: width, height: max(24, 15 * ppm))
        .background(tint.opacity(isEditing ? 0.35 : 0.2), in: RoundedRectangle(cornerRadius: 6))
        .overlay { if isEditing { RoundedRectangle(cornerRadius: 6).stroke(tint, lineWidth: 1.5) } }
        .contentShape(Rectangle())
        .offset(y: CGFloat(start.timeIntervalSince(due) / 60) * ppm)
        .onTapGesture {
            if isEditing { editingID = nil } else { model.openAccount() }
        }
        .gesture(pickUpGesture)
        .gesture(dragGesture, including: isEditing ? .all : .subviews)
        .sensoryFeedback(.selection, trigger: start)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(Fmt.time(due))
        .accessibilityAdjustableAction { direction in
            commit(shifted(due.addingTimeInterval(direction == .increment ? 900 : -900)))
        }
    }

    /// داخل نافذة الجدول، وداخل يوم المحاسبة الذي ينتهي الرابعة فجرًا
    private func shifted(_ target: Date) -> Date {
        let nextDay = DayMath.addDays(1, to: Accountability.day(of: plan.start))
        let limit = min(plan.end, DayMath.at(minute: Accountability.dayStartMinute, on: nextDay))
        let latest = max(plan.start, limit.addingTimeInterval(-ChecklistItem.routineGrace))
        return min(max(DayMath.roundNearest(target, step: 15), plan.start), latest)
    }

    private func moved(by translation: CGFloat) -> Date {
        shifted(due.addingTimeInterval(Double(translation / ppm) * 60))
    }

    private func commit(_ date: Date) {
        if date != due { model.moveAccount(to: date) }
    }

    private var pickUpGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.5, maximumDistance: 6)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .updating($moveDY) { value, state, _ in
                if case .second(true, let drag?) = value { state = drag.translation.height }
            }
            .onChanged { value in
                if case .second(true, _) = value, editingID != blockID { editingID = blockID }
            }
            .onEnded { value in
                guard case .second(true, let drag?) = value, abs(drag.translation.height) > 4 else { return }
                commit(moved(by: drag.translation.height))
                editingID = nil
            }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($moveDY) { value, state, _ in state = value.translation.height }
            .onEnded { value in
                commit(moved(by: value.translation.height))
                editingID = nil
            }
    }
}

// MARK: - المهمة أو التنقل داخل التقويم

struct BlockView: View {
    @EnvironmentObject private var model: AppModel
    let block: PlannedBlock
    let planStart: Date
    let planEnd: Date
    let ppm: CGFloat
    let width: CGFloat
    let color: Color
    let isPast: Bool
    @Binding var editingID: UUID?
    let onTap: () -> Void

    @GestureState private var moveDY: CGFloat = 0
    @GestureState private var topDY: CGFloat = 0
    @GestureState private var bottomDY: CGFloat = 0

    private var isEditing: Bool { editingID == block.id }
    private var step: Int { block.isTravel ? 5 : 15 }

    var body: some View {
        let start = previewStart
        let end = previewEnd
        let minutes = max(5, DayMath.minutes(from: start, to: end))
        let h = max(12, CGFloat(minutes) * ppm)
        let shift = CGFloat(start.timeIntervalSince(block.start) / 60) * ppm

        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6)
                .fill(color.opacity(isEditing ? 0.65 : (isPast ? 0.4 : 0.88)))
                .shadow(radius: isEditing ? 6 : 0)

            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 0) {
                    // الكتل القصيرة: سطر واحد فقط حتى لا تتراكب النصوص
                    let compact = h < 30 && !isEditing
                    Text((block.part.map { "\(block.title) · الجزء \(Fmt.num($0))" } ?? block.title)
                         + (compact && block.isMinimum ? " · أقل القليل" : ""))
                        .font(h < 20 ? .caption2.bold() : .caption.bold())
                        .lineLimit(h > 34 ? 2 : 1)
                    if block.isPinned && !compact {
                        Image(systemName: "pin.fill").font(.caption2).accessibilityLabel("وقت مثبت")
                    }
                    if block.isMinimum && !compact {
                        Text("أقل القليل")
                            .font(.system(size: 8, weight: .semibold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.white.opacity(0.25), in: Capsule())
                    }
                    // الوقت مقروء من الجدول، ويظهر هنا أثناء التعديل فقط
                    if isEditing {
                        Text("\(Fmt.time(start)) · \(Fmt.duration(minutes))")
                            .font(.system(size: 9))
                    }
                }
                Spacer(minLength: 0)
                if isEditing && h >= 18 {
                    Button {
                        editingID = nil
                    } label: {
                        Text("تم")
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.3), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                if !block.isTravel && !isEditing && h >= 18 {
                    Button {
                        model.finishPart(block)
                    } label: {
                        Image(systemName: "circle")
                            .font(.system(size: min(18, h - 4)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("إنجاز \(block.title)")
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, h < 20 ? 0 : 2)

            VStack {
                Spacer(minLength: 0)
                Capsule()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: 26, height: 4)
                    .frame(maxWidth: .infinity)
                    .frame(height: min(14, max(6, h / 3)))
                    .contentShape(Rectangle())
                    .gesture(bottomGesture, including: isEditing ? .all : .none)
            }
        }
        .frame(width: width, height: max(8, h - 1.5), alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .frame(width: width, height: h, alignment: .top)
        .overlay(alignment: .topLeading) {
            if isEditing { handle(color).gesture(topGesture).offset(x: 0, y: -11) }
        }
        .offset(y: shift)
        .onTapGesture {
            if isEditing { editingID = nil } else { onTap() }
        }
        .gesture(pickUpGesture)
        .gesture(dragGesture, including: isEditing ? .all : .subviews)
        .sensoryFeedback(.selection, trigger: start)
        .sensoryFeedback(.selection, trigger: end)
    }

    private func handle(_ color: Color) -> some View {
        Circle()
            .fill(Color.white)
            .overlay(Circle().stroke(color, lineWidth: 2.5))
            .frame(width: 14, height: 14)
            .frame(width: 34, height: 34)
            .contentShape(Rectangle())
    }

    // MARK: المعاينة أثناء السحب

    private func movedStart(by translation: CGFloat) -> Date {
        let target = block.start.addingTimeInterval(Double(translation / ppm) * 60)
        let step = DayMath.calendarMoveStep(minutes: block.minutes, isTravel: block.isTravel)
        let snapped = DayMath.roundNearest(target, step: step)
        let latest = planEnd.addingTimeInterval(-Double(block.minutes) * 60)
        return min(max(snapped, planStart), max(planStart, latest))
    }

    private var previewStart: Date {
        if moveDY != 0 {
            return movedStart(by: moveDY)
        }
        if topDY != 0 {
            let s = DayMath.roundNearest(block.start.addingTimeInterval(Double(topDY / ppm) * 60), step: step)
            return min(max(s, planStart), block.end.addingTimeInterval(-Double(step) * 60))
        }
        return block.start
    }

    private var previewEnd: Date {
        if moveDY != 0 {
            return previewStart.addingTimeInterval(Double(block.minutes) * 60)
        }
        if bottomDY != 0 {
            let e = DayMath.roundNearest(block.end.addingTimeInterval(Double(bottomDY / ppm) * 60), step: step)
            return max(min(e, planEnd), block.start.addingTimeInterval(Double(step) * 60))
        }
        return block.end
    }

    private func commit() {
        let s = previewStart, e = previewEnd
        if s != block.start || e != block.end {
            model.retime(block.id, start: s, minutes: DayMath.minutes(from: s, to: e))
        }
    }

    // MARK: الإيماءات

    /// ضغط مطوّل يرفع المهمة ويوقف التمرير، ثم السحب يحركها في نفس اللمسة.
    /// يبقى مفعّلًا دائمًا: تعطيله أثناء اللمسة كان يقطع السحب ويرجع المهمة لمكانها.
    private var pickUpGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.5, maximumDistance: 6)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .updating($moveDY) { value, state, _ in
                if case .second(true, let drag?) = value { state = drag.translation.height }
            }
            .onChanged { value in
                if case .second(true, _) = value, editingID != block.id { editingID = block.id }
            }
            .onEnded { value in
                guard case .second(true, let drag?) = value, abs(drag.translation.height) > 4 else { return }
                let clamped = movedStart(by: drag.translation.height)
                if clamped != block.start { model.retime(block.id, start: clamped, minutes: block.minutes) }
                editingID = nil
            }
    }

    /// بعد رفعها: سحب عادي يحركها
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($moveDY) { value, state, _ in state = value.translation.height }
            .onEnded { value in
                let clamped = movedStart(by: value.translation.height)
                if clamped != block.start { model.retime(block.id, start: clamped, minutes: block.minutes) }
                editingID = nil
            }
    }

    private var topGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .updating($topDY) { value, state, _ in state = value.translation.height }
            .onEnded { value in
                let s0 = DayMath.roundNearest(block.start.addingTimeInterval(Double(value.translation.height / ppm) * 60), step: step)
                let s = min(max(s0, planStart), block.end.addingTimeInterval(-Double(step) * 60))
                if s != block.start { model.retime(block.id, start: s, minutes: DayMath.minutes(from: s, to: block.end)) }
            }
    }

    private var bottomGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .updating($bottomDY) { value, state, _ in state = value.translation.height }
            .onEnded { value in
                let e0 = DayMath.roundNearest(block.end.addingTimeInterval(Double(value.translation.height / ppm) * 60), step: step)
                let e = max(min(e0, planEnd), block.start.addingTimeInterval(Double(step) * 60))
                if e != block.end { model.retime(block.id, start: block.start, minutes: DayMath.minutes(from: block.start, to: e)) }
            }
    }
}

// MARK: - تفاصيل المهمة أو التنقل

struct BlockSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let block: PlannedBlock
    @State private var minutes: Int?
    @State private var start: Date
    @State private var localNotice: UserNotice?
    @State private var showingAlarm = false

    init(block: PlannedBlock) {
        self.block = block
        _minutes = State(initialValue: block.minutes)
        _start = State(initialValue: block.start)
    }

    /// الوقت المختار في نفس يوم المهمة (أو اليوم التالي إذا كانت الخطة تتجاوز منتصف الليل)
    private func resolvedStart() -> Date {
        guard let p = model.plan else { return block.start }
        let m = start.minuteOfDay
        for offset in 0...1 {
            let d = DayMath.at(minute: m, on: DayMath.addDays(offset, to: p.start))
            if d >= p.start && d < p.end { return d }
        }
        return block.start
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(block.title).font(.headline)
                    Text(Fmt.range(block.start, block.end)).foregroundStyle(.secondary)
                    if !block.isTravel && block.start > Date() {
                        Button { showingAlarm = true } label: {
                            Label("اضبط منبهًا لهذا الموعد", systemImage: "alarm")
                        }
                    }
                    if !block.isTravel, let t = model.state.task(block.taskID), !t.notes.isEmpty {
                        Text(t.notes).font(.callout)
                    }
                }
                Section("الوقت") {
                    DatePicker("يبدأ", selection: $start, displayedComponents: .hourAndMinute)
                    Text("هذا التعديل يخص اليوم فقط. يمكنك تداخل المهام يدويًا؛ قيود التداخل تطبق عند التوزيع التلقائي.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("المدة") {
                    DurationChips(minutes: $minutes, options: block.isTravel ? [10, 15, 20, 30, 45, 60, 90] : [15, 30, 45, 60, 90, 120])
                }
                Section {
                    Button {
                        model.duplicate(block.id)
                        dismiss()
                    } label: {
                        Label("تكرار بنفس الخصائص", systemImage: "plus.square.on.square")
                    }
                }
                if block.isTravel {
                    Section {
                        if block.linkedTo != nil {
                            Button {
                                model.detach(block.id)
                                dismiss()
                            } label: {
                                Label("افصله عن الموعد", systemImage: "link.badge.plus")
                            }
                        } else {
                            Text("منفصل عن الموعد: يتحرك وحده.").foregroundStyle(.secondary)
                        }
                        Button(role: .destructive) {
                            model.removeBlock(block.id)
                            dismiss()
                        } label: {
                            Label("احذف التنقل", systemImage: "trash")
                        }
                    } footer: {
                        Text("التنقل المرتبط يتحرك مع الموعد. إذا سحبته بنفسك ينفصل تلقائيًا.")
                    }
                } else {
                    Section {
                        Button {
                            model.pin(block.id)
                            dismiss()
                        } label: {
                            Label(block.isPinned ? "ألغ تثبيت الوقت" : "ثبّت وقتها عند إعادة التوزيع", systemImage: "pin")
                        }
                        Menu("أجّل المهمة") {
                            Button("بعد ربع ساعة") { model.delay(block, untilPrayer: false); dismiss() }
                            Button("بعد الصلاة القادمة") { model.delay(block, untilPrayer: true); dismiss() }
                            Button("غدًا") {
                                if let plan = model.plan {
                                    model.closeDay([block.taskID: .tomorrow], planID: plan.id, closing: false)
                                }
                                dismiss()
                            }
                        }
                        if let task = model.state.task(block.taskID) {
                            let total = model.plan?.blocks.filter { $0.taskID == task.id && !$0.isTravel }.reduce(0) { $0 + $1.minutes } ?? block.minutes
                            Button("احفظ \(Fmt.duration(total)) كمدة افتراضية") {
                                var edited = task
                                edited.duration = total
                                model.saveTask(edited)
                                dismiss()
                            }
                            if !task.duringTravel && model.state.personal.learning
                                && model.state.personal.signals.contains(where: { $0.task == task.id && $0.withTravel }) {
                                Button("تذكّر أنني أؤديها أثناء المشي أو التنقل") {
                                    var edited = task
                                    edited.duringTravel = true
                                    model.saveTask(edited)
                                    dismiss()
                                }
                            }
                        }
                        Button {
                            model.finishPart(block)
                            dismiss()
                        } label: {
                            Label(block.part == nil ? "أنجزتها" : "أنجزت هذا الجزء", systemImage: "checkmark.circle.fill")
                        }
                        if block.part == nil, model.state.task(block.taskID)?.isRecurring == true {
                            Button {
                                model.complete(block.taskID, usedMinimum: true)
                                dismiss()
                            } label: {
                                Label("أنجزت أقل القليل (يحفظ الاستمرارية)", systemImage: "flame.fill")
                            }
                        }
                        if model.state.settings.trackCompletionLevels && block.part == nil {
                            Menu("مستوى الإنجاز", systemImage: "chart.bar") {
                                ForEach(CompletionLevel.allCases) { level in
                                    Button(level.title) { model.complete(block.taskID, level: level); dismiss() }
                                }
                            }
                        }
                        Button {
                            model.unplace(block.id)
                            dismiss()
                        } label: {
                            Label("أعدها إلى الدرج", systemImage: "tray.and.arrow.down")
                        }
                        if model.state.task(block.taskID)?.isRecurring ?? false {
                            Button(role: .destructive) {
                                model.removeFromDay(block.taskID)
                                dismiss()
                            } label: {
                                Label("احذفها من اليوم", systemImage: "minus.circle")
                            }
                        }
                    }
                }
            }
            .navigationTitle(block.isTravel ? "التنقل" : "المهمة")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("تم") {
                        let m = minutes ?? block.minutes
                        let s = resolvedStart()
                        if start.minuteOfDay != s.minuteOfDay {
                            localNotice = UserNotice(message: "الوقت المختار خارج نافذة اليوم. عدّل الوقت أو نافذة اليوم.")
                            return
                        }
                        if m != block.minutes || s != block.start {
                            guard model.retime(block.id, start: s, minutes: m) else {
                                localNotice = model.notice
                                model.notice = nil
                                return
                            }
                        }
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .sheet(isPresented: $showingAlarm) {
            YawmiAlarmsSheet(appointment: block).yawmiEnvironment(model)
        }
        .alert(item: $localNotice) { notice in
            Alert(title: Text("تعذر تعديل الوقت"), message: Text(notice.message), dismissButton: .default(Text("حسنًا")))
        }
    }
}
