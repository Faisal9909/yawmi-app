import SwiftUI

// واجهات وضع السفر، القصر والجمع، ومفهوم «أقل القليل» والاستمرارية (قليل مستمر خير من كثير منقطع).

struct TravelBannerView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingHub = false

    private var travel: TravelSettings { model.state.settings.travel }
    private var dayKey: String { model.state.activeDayKey }

    var body: some View {
        if travel.isActive {
            let da = travel.prayer.dhuhrAsrMode(on: dayKey)
            let mi = travel.prayer.maghribIshaMode(on: dayKey)
            let hotel = travel.hotel(on: dayKey)
            VStack(alignment: .leading, spacing: 6) {
                // سطر واحد: المكان، ثم جمع اليوم لكل زوج (قابل للتغيير بلمسة)
                HStack(spacing: 6) {
                    Button { showingHub = true } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "airplane").foregroundStyle(.teal)
                            Text(shortPlace)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            if travel.prayer.qasrEnabled {
                                Text("قصر").font(.caption2).foregroundStyle(.teal)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 4)
                    combineMenu(title: "الظهر", current: da) { mode in
                        model.setDayPrayerCombine(dhuhrAsr: mode, maghribIsha: mi, dayKey: dayKey)
                    }
                    combineMenu(title: "المغرب", current: mi) { mode in
                        model.setDayPrayerCombine(dhuhrAsr: da, maghribIsha: mode, dayKey: dayKey)
                    }
                }
                .accessibilityHint(hotel ?? "")

                if travel.isPastReturnDate() {
                    HStack {
                        Text("انتهت مدة الرحلة. هل عدت إلى الإقامة؟")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("أعد الإقامة") { model.setTravelActive(false) }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.teal.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
            .padding(.vertical, 4)
            .sheet(isPresented: $showingHub) {
                TravelHubSheet().yawmiEnvironment(model)
            }
        }
    }

    /// اسم مختصر للمكان مع الأيام المتبقية
    private var shortPlace: String {
        let prayer = model.state.settings.prayer
        var raw = travel.destination.isEmpty ? prayer.placeName : travel.destination
        // اسم محفوظ بغير العربية (مثل اسم حي تايلندي): استبدله بأقرب مدينة معروفة
        if !raw.unicodeScalars.contains(where: { (0x0600...0x06FF).contains($0.value) }),
           let city = TravelCities.all.first(where: { abs($0.lat - prayer.latitude) < 0.6 && abs($0.lng - prayer.longitude) < 0.6 }) {
            raw = city.name
        }
        let place = raw.components(separatedBy: "،").first?.trimmingCharacters(in: .whitespaces) ?? raw
        if let days = travel.daysRemaining(), days >= 0 {
            return days == 0 ? "\(place) · يوم العودة" : "\(place) · \(Fmt.num(days)) أيام"
        }
        return place
    }

    private func combineMenu(title: String, current: PrayerCombineMode, onSelect: @escaping (PrayerCombineMode) -> Void) -> some View {
        Menu {
            ForEach(PrayerCombineMode.allCases) { mode in
                Button {
                    onSelect(mode)
                } label: {
                    if mode == current {
                        Label(mode.title, systemImage: "checkmark")
                    } else {
                        Text(mode.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text("\(title): \(current.shortTitle)")
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.background, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// شريط «قليل مستمر»: يتيح إنجاز أقل القليل من العادات اليومية بلمسة واحدة حتى في أيام السفر المزدحمة
struct ContinuityStripView: View {
    @EnvironmentObject private var model: AppModel
    @State private var editingTask: TaskItem?

    private var habits: [TaskItem] { model.state.travelContinuityTasks() }

    var body: some View {
        if model.state.settings.travel.isActive && !habits.isEmpty {
            let todayKey = model.state.activeDayKey
            let doneCount = habits.filter { model.state.wasCompleted($0.id, on: todayKey).completed }.count
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("قليل مستمر", systemImage: "flame.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.orange)
                    Text("قليل مستمر خير من كثير منقطع")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Fmt.num(doneCount)) / \(Fmt.num(habits.count))")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(doneCount == habits.count ? .green : .secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(habits) { task in
                            habitChip(task, todayKey: todayKey)
                        }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
            .sheet(item: $editingTask) { task in
                TaskEditor(task: task, isNew: false).yawmiEnvironment(model)
            }
        }
    }

    private func habitChip(_ task: TaskItem, todayKey: String) -> some View {
        let status = model.state.wasCompleted(task.id, on: todayKey)
        let stats = model.state.continuity(for: task.id)
        return Button {
            if !status.completed {
                model.complete(task.id, usedMinimum: true)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: status.completed ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(status.completed ? .green : .orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text(task.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Text(status.completed ? (status.usedMinimum ? "أنجزت أقل القليل" : "منجزة") : model.state.minimumSummary(of: task))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if stats.currentStreak > 0 {
                            Text("· \(Fmt.num(stats.currentStreak))ي")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(status.completed ? Color.green.opacity(0.12) : Color.orange.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !status.completed {
                Button {
                    model.complete(task.id, usedMinimum: true)
                } label: { Label("أنجزت أقل القليل", systemImage: "checkmark.circle") }
                Button {
                    model.complete(task.id, usedMinimum: false)
                } label: { Label("أنجزتها كاملة", systemImage: "checkmark.circle.fill") }
            }
            Button {
                editingTask = task
            } label: { Label("عدّل أقل القليل", systemImage: "pencil") }
        }
    }
}

/// ملخص صلوات السفر لليوم عند عدم بدء خطة تقويم بعد
struct TravelPrayerSummaryCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let travel = model.state.settings.travel
        if travel.isActive && model.state.settings.prayer.enabled {
            let slots = PrayerCalculator.today(settings: model.state.settings.prayer, travel: travel)
            VStack(alignment: .leading, spacing: 6) {
                Label("صلوات اليوم في السفر (\(model.state.settings.prayer.placeName))", systemImage: "moon.stars.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.teal)
                ForEach(slots) { slot in
                    HStack {
                        Text(slot.title).font(.subheadline.weight(.medium))
                        if let detail = slot.travelDetail {
                            Text(detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Fmt.time(slot.iqama))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                }
            }
            .padding(12)
            .background(Color.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
        }
    }
}

struct TravelHubSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TravelSettingsView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("تم") { dismiss() }
                    }
                }
        }
    }
}

struct TravelSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var locating = false
    @State private var locateFailed = false
    @State private var importNotice: String?

    private var st: AppSettings { model.state.settings }
    private var travel: TravelSettings { st.travel }
    private var todayKey: String { model.state.activeDayKey }

    private var returnDateBinding: Binding<Date> {
        Binding(
            get: {
                travel.endDayKey.flatMap(DayMath.date(forKey:))
                    ?? DayMath.addDays(7, to: Date())
            },
            set: { date in
                model.updateSettings { $0.travel.endDayKey = DayMath.dayKey(date) }
            }
        )
    }

    private func minuteBinding(get: @escaping () -> Int, set: @escaping (Int) -> Void) -> Binding<Date> {
        Binding(
            get: { DayMath.at(minute: get(), on: Date()) },
            set: { set($0.minuteOfDay) }
        )
    }

    var body: some View {
        Form {
            Section {
                Toggle("وضع السفر مفعّل", isOn: Binding(
                    get: { travel.isActive },
                    set: { model.setTravelActive($0) }
                ))
                if let home = travel.homeSnapshot, travel.isActive {
                    Text("محفوظة إعدادات الإقامة (\(home.placeName)) وستعود تلقائيًا عند إيقاف وضع السفر.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("حالة السفر")
            } footer: {
                Text("عند تفعيل وضع السفر يتكيف «يومي» مع أوقات السفر، والقصر والجمع في الصلوات والتنبيهات، ومفهوم «أقل القليل» للحفاظ على استمراريتك دون انقطاع.")
            }

            if travel.isActive {
                destinationSection
                qasrAndJamSection
                minimumHabitSection
                travelWindowSection
                tripStopsSection
            }
        }
        .navigationTitle("وضع السفر والقصر والجمع")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var destinationSection: some View {
        Section("الوجهة والتاريخ") {
            TextField("اسم الوجهة أو الرحلة", text: Binding(
                get: { travel.destination },
                set: { v in model.updateSettings { $0.travel.destination = v } }
            ))
            DatePicker("تاريخ العودة", selection: returnDateBinding, displayedComponents: .date)
            LabeledContent("الموقع الحالي للصلاة", value: st.prayer.placeName)
            Button {
                locating = true
                Task {
                    let ok = await model.locateMe()
                    locating = false
                    locateFailed = !ok
                }
            } label: {
                HStack {
                    Label("حدّد موقعي الحالي تلقائيًا", systemImage: "location")
                    if locating { Spacer(); ProgressView() }
                }
            }
            if locateFailed {
                Text("تعذّر تحديد الموقع. اختر مدينتك من القائمة أدناه.")
                    .font(.caption).foregroundStyle(.orange)
            }
            Picker("اختر مدينة سفر", selection: Binding(
                get: { TravelCities.all.first { $0.name == st.prayer.placeName }?.name ?? "" },
                set: { name in
                    guard let city = TravelCities.all.first(where: { $0.name == name }) else { return }
                    model.applyTravelCity(city)
                }
            )) {
                Text("—").tag("")
                ForEach(TravelCities.all) { city in
                    Text(city.name).tag(city.name)
                }
            }
            Picker("طريقة حساب الصلاة", selection: Binding(
                get: { st.prayer.method },
                set: { m in model.updateSettings { $0.prayer.method = m } }
            )) {
                ForEach(PrayerMethod.allCases) { m in Text(m.title).tag(m) }
            }
        }
    }

    private var qasrAndJamSection: some View {
        let todayDA = travel.prayer.dhuhrAsrMode(on: todayKey)
        let todayMI = travel.prayer.maghribIshaMode(on: todayKey)
        return Section {
            Toggle("قصر الصلاة الرباعية (ركعتان)", isOn: Binding(
                get: { travel.prayer.qasrEnabled },
                set: { v in model.updateSettings { $0.travel.prayer.qasrEnabled = v } }
            ))
            Picker("الظهر والعصر (الافتراضي)", selection: Binding(
                get: { travel.prayer.dhuhrAsr },
                set: { m in model.updateSettings { $0.travel.prayer.dhuhrAsr = m } }
            )) {
                ForEach(PrayerCombineMode.allCases) { Text($0.title).tag($0) }
            }
            Picker("المغرب والعشاء (الافتراضي)", selection: Binding(
                get: { travel.prayer.maghribIsha },
                set: { m in model.updateSettings { $0.travel.prayer.maghribIsha = m } }
            )) {
                ForEach(PrayerCombineMode.allCases) { Text($0.title).tag($0) }
            }
            Picker("اليوم فقط · الظهر والعصر", selection: Binding(
                get: { todayDA },
                set: { model.setDayPrayerCombine(dhuhrAsr: $0, maghribIsha: todayMI, dayKey: todayKey) }
            )) {
                ForEach(PrayerCombineMode.allCases) { Text($0.title).tag($0) }
            }
            Picker("اليوم فقط · المغرب والعشاء", selection: Binding(
                get: { todayMI },
                set: { model.setDayPrayerCombine(dhuhrAsr: todayDA, maghribIsha: $0, dayKey: todayKey) }
            )) {
                ForEach(PrayerCombineMode.allCases) { Text($0.title).tag($0) }
            }
            Toggle("أصلّي الجمعة في السفر", isOn: Binding(
                get: { travel.prayer.jumuahInTravel },
                set: { v in model.updateSettings { $0.travel.prayer.jumuahInTravel = v } }
            ))
            Stepper("مدة الصلاة في السفر: \(Fmt.duration(travel.prayer.travelPrayerMinutes))",
                    value: Binding(get: { travel.prayer.travelPrayerMinutes },
                                   set: { v in model.updateSettings { $0.travel.prayer.travelPrayerMinutes = v } }),
                    in: 5...30, step: 5)
            Stepper("الاستعداد قبل الوقت: \(Fmt.duration(travel.prayer.travelPrepMinutes))",
                    value: Binding(get: { travel.prayer.travelPrepMinutes },
                                   set: { v in model.updateSettings { $0.travel.prayer.travelPrepMinutes = v } }),
                    in: 0...15, step: 5)
            Stepper("تحديد الأدعية: \(Fmt.duration(travel.prayer.travelDuaMinutes))",
                    value: Binding(get: { travel.prayer.travelDuaMinutes },
                                   set: { v in model.updateSettings { $0.travel.prayer.travelDuaMinutes = v } }),
                    in: 0...15, step: 5)
            Toggle("تذكير خفيف عند دخول وقت الصلاة المؤخرة", isOn: Binding(
                get: { travel.prayer.remindDeferredEntry },
                set: { v in model.updateSettings { $0.travel.prayer.remindDeferredEntry = v } }
            ))
        } header: {
            Text("القصر والجمع والتنبيهات")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("تُحسب التنبيهات والجدول في السفر على دخول الوقت مباشرة دون انتظار إقامة مسجد، وتُدمج الصلوات المجموعة في تنبيه واحد واضح.")
                let preview = PrayerCalculator.today(settings: st.prayer, travel: travel)
                if !preview.isEmpty {
                    Text("صلوات اليوم: " + preview.map { slot in
                        let detail = slot.travelDetail.map { " (\($0))" } ?? ""
                        return "\(slot.title) \(Fmt.time(slot.iqama))\(detail)"
                    }.joined(separator: " · "))
                }
            }
        }
    }

    private var minimumHabitSection: some View {
        Section {
            Toggle("اعتماد «أقل القليل» تلقائيًا في السفر", isOn: Binding(
                get: { travel.preferMinimumHabits },
                set: { v in model.updateSettings { $0.travel.preferMinimumHabits = v } }
            ))
        } header: {
            Text("أقل القليل والاستمرارية")
        } footer: {
            Text("قليل مستمر خير من كثير منقطع: عند التفعيل تقترح شاشة «يوم جديد» وشريط اليوم نسخة أقل القليل لكل عادة يومية، ويُحسب إنجازها استمرارية كاملة في السلسلة.")
        }
    }

    private var travelWindowSection: some View {
        Section {
            Toggle("يبدأ يوم السفر من الآن", isOn: Binding(
                get: { travel.travelStartMinute == nil },
                set: { now in model.updateSettings { $0.travel.travelStartMinute = now ? nil : 9 * 60 } }
            ))
            if let m = travel.travelStartMinute {
                DatePicker("بداية يوم السفر",
                           selection: minuteBinding(get: { m }, set: { v in model.updateSettings { $0.travel.travelStartMinute = v } }),
                           displayedComponents: .hourAndMinute)
            }
            DatePicker("وقت النوم في السفر",
                       selection: minuteBinding(get: { travel.travelEndMinute }, set: { v in model.updateSettings { $0.travel.travelEndMinute = v } }),
                       displayedComponents: .hourAndMinute)
        } header: {
            Text("نافذة يوم السفر")
        } footer: {
            Text("نافذة منفصلة لا تغيّر أوقات يومك المعتاد في الإقامة.")
        }
    }

    @ViewBuilder
    private var tripStopsSection: some View {
        let todayStops = travel.stopsForDay(todayKey)
        if !travel.stops.isEmpty {
            Section {
                if todayStops.isEmpty {
                    Text("لا توجد محطات مسجلة لهذا اليوم (\(todayKey)).")
                        .foregroundStyle(.secondary)
                } else {
                    if let hotel = travel.hotel(on: todayKey) {
                        LabeledContent("السكن", value: hotel)
                    }
                    ForEach(todayStops) { stop in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(stop.title).font(.subheadline.weight(.medium))
                                Spacer()
                                Text(Fmt.time(DayMath.at(minute: stop.minute, on: Date())))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if !stop.detail.isEmpty {
                                Text(stop.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Button {
                        let count = model.importTripStops(for: todayKey)
                        importNotice = count > 0 ? "أُضيفت \(Fmt.num(count)) محطات إلى مهامك وخطتك." : "محطات اليوم مضافة بالفعل."
                    } label: {
                        Label("أضف محطات اليوم إلى خطتي", systemImage: "calendar.badge.plus")
                    }
                    if let importNotice {
                        Text(importNotice).font(.caption).foregroundStyle(.teal)
                    }
                }
                Button("امسح جدول محطات الرحلة", role: .destructive) {
                    model.updateSettings { $0.travel.stops.removeAll() }
                }
            } header: {
                Text("محطات الرحلة من تطبيق السفر")
            }
        }
    }
}
