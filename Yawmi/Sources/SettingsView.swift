import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var locating = false
    @State private var locateFailed = false
    @State private var editingList: TaskList?
    @State private var alertsAllowed = true
    @State private var upcomingAlerts: [(String, Date)] = []
    @State private var confirmClearPatterns = false

    private var st: AppSettings { model.state.settings }

    var body: some View {
        Form {
            travelSection
            daySection
            familySection
            durationSection
            personalSection
            prayerTimesSection
            PrayerFocusSection()
            prayerSection
            accountSection
            SyncSection(sync: model.sync)
            AssistantKeySection()
            alertsSection
            colorsSection
            weekSection
            Section {
                LabeledContent("الإصدار", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                LabeledContent("البناء", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
            }
        }
        .navigationTitle("الإعدادات")
        .confirmationDialog("مسح الأنماط المتعلّمة؟", isPresented: $confirmClearPatterns, titleVisibility: .visible) {
            Button("امسح سجل التعلّم", role: .destructive) {
                model.update { $0.personal.signals.removeAll() }
            }
        }
        .sheet(item: $editingList) { l in
            ListEditor(list: l, isNew: false).yawmiEnvironment(model)
        }
        .task {
            alertsAllowed = await Notifier.isAuthorized()
            upcomingAlerts = await Notifier.upcoming()
        }
    }

    private var personalSection: some View {
        Section("أنماطي وقوالبي") {
            Toggle("تقييم مستوى الإنجاز", isOn: Binding(
                get: { st.trackCompletionLevels },
                set: { enabled in model.updateSettings { $0.trackCompletionLevels = enabled } }
            ))
            NavigationLink("إنجاز الأسبوع") { WeeklyProgressView().yawmiEnvironment(model) }
            Toggle("تعلّم من استخدامي", isOn: Binding(
                get: { model.state.personal.learning },
                set: { enabled in model.update { $0.personal.learning = enabled } }
            ))
            Text("يحفظ «يومي» سجلًا محليًا لاختيارات الوقت والمدة والإنجاز والتأجيل ليعرض اقتراحات لك.")
                .font(.caption).foregroundStyle(.secondary)
            if !model.state.personal.signals.isEmpty {
                Button("امسح سجل التعلّم", role: .destructive) { confirmClearPatterns = true }
            }
            if !model.state.personal.templates.isEmpty {
                ForEach(model.state.personal.templates) { template in
                    Text(template.name)
                        .swipeActions {
                            Button("حذف القالب", role: .destructive) {
                                model.update { $0.personal.templates.removeAll { $0.id == template.id } }
                            }
                        }
                }
            }
        }
    }

    private func minuteBinding(get: @escaping () -> Int, set: @escaping (Int) -> Void) -> Binding<Date> {
        Binding(
            get: { DayMath.at(minute: get(), on: Date()) },
            set: { set($0.minuteOfDay) }
        )
    }

    // MARK: السفر

    private var travelSection: some View {
        Section {
            NavigationLink {
                TravelSettingsView().yawmiEnvironment(model)
            } label: {
                HStack {
                    Label("وضع السفر والقصر والجمع", systemImage: "airplane")
                    Spacer()
                    Text(st.travel.isActive
                         ? (st.travel.destination.isEmpty ? "مفعّل" : st.travel.destination)
                         : "متوقف")
                        .foregroundStyle(st.travel.isActive ? .teal : .secondary)
                }
            }
            if st.travel.isActive {
                Button("أوقف وضع السفر وأعد إعدادات الإقامة") {
                    model.setTravelActive(false)
                }
                .foregroundStyle(.orange)
            }
        } header: {
            Text("السفر")
        } footer: {
            if st.travel.isActive {
                let da = st.travel.prayer.dhuhrAsrMode(on: model.state.activeDayKey).title
                let mi = st.travel.prayer.maghribIshaMode(on: model.state.activeDayKey).title
                Text("مفعّل حاليًا: الظهر والعصر (\(da)) · المغرب والعشاء (\(mi)) · أقل القليل \(st.travel.preferMinimumHabits ? "مفعّل" : "يدوي").")
            } else {
                Text("يضبط أوقات السفر، والقصر والجمع في الصلوات والتنبيهات، ومفهوم «أقل القليل» للاستمرارية.")
            }
        }
    }

    // MARK: يومك

    private var daySection: some View {
        Section {
            Toggle("يبدأ اليوم من الآن", isOn: Binding(
                get: { st.defaultStartMinute == nil },
                set: { now in model.updateSettings { $0.defaultStartMinute = now ? nil : 17 * 60 } }
            ))
            if let m = st.defaultStartMinute {
                DatePicker("يبدأ يومك", selection: minuteBinding(get: { m }, set: { v in model.updateSettings { $0.defaultStartMinute = v } }), displayedComponents: .hourAndMinute)
            }
            DatePicker("وقت النوم", selection: minuteBinding(get: { st.defaultEndMinute }, set: { v in model.updateSettings { $0.defaultEndMinute = v } }), displayedComponents: .hourAndMinute)
            Picker("أذكار النوم", selection: Binding(
                get: { st.sleepRemembranceTiming },
                set: { timing in model.updateSettings { $0.sleepRemembranceTiming = timing } }
            )) {
                ForEach(SleepRemembranceTiming.allCases) { timing in Text(timing.title).tag(timing) }
            }
            Text("يتبع التذكير موعد النوم في خطة اليوم.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Stepper(
                "أقل نوم قبل إقامة الفجر: \(Fmt.num(st.minSleepHours)) ساعات",
                value: Binding(get: { st.minSleepHours }, set: { v in model.updateSettings { $0.minSleepHours = v } }),
                in: 3...9
            )
        } header: {
            Text("يومك")
        }
    }

    // MARK: وقت الأهل

    private var familySection: some View {
        Section {
            Toggle("وقت ثابت لأهلي", isOn: Binding(
                get: { st.familyTime != nil },
                set: { on in model.updateSettings { $0.familyTime = on ? FamilyTime(startMinute: 20 * 60, endMinute: 22 * 60) : nil } }
            ))
            if let family = st.familyTime {
                DatePicker("من", selection: minuteBinding(get: { family.startMinute }, set: { v in model.updateSettings { $0.familyTime?.startMinute = v } }), displayedComponents: .hourAndMinute)
                DatePicker("إلى", selection: minuteBinding(get: { family.endMinute }, set: { v in model.updateSettings { $0.familyTime?.endMinute = v } }), displayedComponents: .hourAndMinute)
                WeekdayPicker(selection: Binding(
                    get: { family.weekdays.isEmpty ? Array(1...7) : family.weekdays },
                    set: { days in
                        // لا يبقى بلا أيام: إيقافه من المفتاح أعلاه
                        guard !days.isEmpty else { return }
                        model.updateSettings { $0.familyTime?.weekdays = days.count == 7 ? [] : days.sorted() }
                    }
                ), firstWeekday: st.weekStartDay)
            }
        } header: {
            Text("وقتي ووقت أهلي")
        } footer: {
            Text("ما يقع من فراغك في هذا الوقت يظهر لأهلك، والباقي لك. اضغط أي فراغ في الجدول لتغييره ذلك اليوم.")
        }
    }

    // MARK: المدد

    private var durationSection: some View {
        Section {
            ForEach(model.state.sortedLists) { l in
                Button {
                    editingList = l
                } label: {
                    HStack {
                        Text(l.name).foregroundStyle(Color.primary)
                        Spacer()
                        Text(l.defaultDuration.map { Fmt.duration($0) } ?? "بلا مدة").foregroundStyle(.secondary)
                    }
                }
            }
            Toggle("اسألني عن مدة كل مهمة دائمًا", isOn: Binding(
                get: { st.askDurationAlways },
                set: { v in model.updateSettings { $0.askDurationAlways = v } }
            ))
            Picker("فاصل بين المهام", selection: Binding(
                get: { st.gapMinutes },
                set: { v in model.updateSettings { $0.gapMinutes = v } }
            )) {
                Text("بلا فاصل").tag(0)
                Text("٥ دقائق").tag(5)
                Text("١٠ دقائق").tag(10)
            }
        } header: {
            Text("المدد")
        } footer: {
            Text("المهمة التي ليس لها مدة تأخذ مدة قائمتها، وإن لم يكن للقائمة مدة يسألك عنها في «يوم جديد».")
        }
    }

    // MARK: الصلاة

    private func prayerBinding(_ p: PrayerName) -> Binding<Int> {
        Binding(
            get: { st.prayer.iqamaOffset(p) },
            set: { v in model.updateSettings { $0.prayer.iqama[p.rawValue] = v } }
        )
    }

    private func intBinding(_ get: @escaping (PrayerSettings) -> Int, _ set: @escaping (inout PrayerSettings, Int) -> Void) -> Binding<Int> {
        Binding(
            get: { get(st.prayer) },
            set: { v in model.updateSettings { set(&$0.prayer, v) } }
        )
    }

    private var prayerTimesSection: some View {
        Section {
            ForEach(PrayerName.allCases) { p in
                Stepper(
                    "\(p.title): الإقامة بعد \(Fmt.num(st.prayer.iqamaOffset(p))) دقيقة",
                    value: prayerBinding(p),
                    in: 0...60,
                    step: 5
                )
            }
            Stepper("الاستعداد للصلاة: \(Fmt.duration(st.prayer.prepMinutes))", value: intBinding({ $0.prepMinutes }, { $0.prepMinutes = $1 }), in: 0...30, step: 5)
            Stepper("تحديد الأدعية: \(Fmt.duration(st.prayer.duaMinutes))", value: intBinding({ $0.duaMinutes }, { $0.duaMinutes = $1 }), in: 0...30, step: 5)
            Stepper("الصلاة من الإقامة: \(Fmt.duration(st.prayer.prayerMinutes))", value: intBinding({ $0.prayerMinutes }, { $0.prayerMinutes = $1 }), in: 5...60, step: 5)
            Stepper("الوتر بعد العشاء: \(Fmt.duration(st.prayer.witrMinutes))", value: intBinding({ $0.witrMinutes }, { $0.witrMinutes = $1 }), in: 0...60, step: 5)
            Stepper("صلاة الجمعة: \(Fmt.duration(st.prayer.jumuahMinutes))", value: intBinding({ $0.jumuahMinutes }, { $0.jumuahMinutes = $1 }), in: 15...180, step: 5)
        } header: {
            Text("الإقامة والأوقات")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if st.travel.isActive {
                    Text("وضع السفر مفعّل: تُستخدم أوقات دخول الصلاة والقصر والجمع من قسم «السفر» بدل أوقات إقامة المسجد.")
                    if st.prayer.enabled {
                        Text("اليوم (سفر): " + PrayerCalculator.today(settings: st.prayer, travel: st.travel)
                            .map { "\($0.title) \(Fmt.time($0.iqama))" }
                            .joined(separator: " · "))
                    }
                } else {
                    Text("الترتيب: الاستعداد للصلاة، ثم تحديد الأدعية، ثم الصلاة من الإقامة، والوتر بعد العشاء. الإقامة تُقرّب إلى مضاعفات ٥.")
                    if st.prayer.enabled {
                        Text("اليوم: " + PrayerCalculator.today(settings: st.prayer)
                            .map { "\($0.title) \(Fmt.time($0.adhan)) والإقامة \(Fmt.time($0.iqama))" }
                            .joined(separator: " · "))
                    }
                }
            }
        }
    }

    private var prayerSection: some View {
        Section {
            Toggle("أظهر الصلوات في اليوم", isOn: Binding(
                get: { st.prayer.enabled },
                set: { v in model.updateSettings { $0.prayer.enabled = v } }
            ))
            Picker("طريقة الحساب", selection: Binding(
                get: { st.prayer.method },
                set: { v in model.updateSettings { $0.prayer.method = v } }
            )) {
                ForEach(PrayerMethod.allCases) { m in Text(m.title).tag(m) }
            }
            Toggle("العصر على المذهب الحنفي", isOn: Binding(
                get: { st.prayer.hanafiAsr },
                set: { v in model.updateSettings { $0.prayer.hanafiAsr = v } }
            ))
            LabeledContent("الموقع", value: st.prayer.placeName)
            Button {
                locating = true
                Task {
                    let ok = await model.locateMe()
                    locating = false
                    locateFailed = !ok
                }
            } label: {
                HStack {
                    Label("حدّد موقعي", systemImage: "location")
                    if locating { Spacer(); ProgressView() }
                }
            }
            if locateFailed {
                Text("تعذّر تحديد موقعك. اختر مدينتك من القائمة، أو اسمح بالموقع من إعدادات الجوال.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Picker("أو اختر مدينتك", selection: Binding(
                get: { SaudiCities.all.first { $0.name == st.prayer.placeName }?.name ?? "" },
                set: { name in
                    guard let c = SaudiCities.all.first(where: { $0.name == name }) else { return }
                    model.updateSettings {
                        $0.prayer.latitude = c.lat
                        $0.prayer.longitude = c.lng
                        $0.prayer.placeName = c.name
                    }
                }
            )) {
                Text("—").tag("")
                ForEach(SaudiCities.all) { c in Text(c.name).tag(c.name) }
            }
            Picker("أو مدينة سفر", selection: Binding(
                get: { TravelCities.all.first { $0.name == st.prayer.placeName }?.name ?? "" },
                set: { name in
                    guard let c = TravelCities.all.first(where: { $0.name == name }) else { return }
                    model.applyTravelCity(c)
                }
            )) {
                Text("—").tag("")
                ForEach(TravelCities.all) { c in Text(c.name).tag(c.name) }
            }
        } header: {
            Text("حساب الأوقات")
        }
    }

    // MARK: التنبيهات

    private var accountSection: some View {
        Section {
            Toggle("تنبيه محاسبة اليوم", isOn: Binding(
                get: { model.state.accountability.reminderEnabled },
                set: { v in model.update { $0.accountability.reminderEnabled = v } }
            ))
            DatePicker("موعد المحاسبة", selection: minuteBinding(
                get: { model.state.accountability.reminderMinute },
                set: { v in model.update { $0.accountability.dailyMinute = v } }
            ), displayedComponents: .hourAndMinute)
        } header: {
            Text("محاسبة اليوم")
        } footer: {
            Text("هذا موعدها كل يوم، ولنقلها في يوم واحد اسحبها في جدول «اليوم». تبقى حتى تجيب عن بنودها كلها. " + (YawmiAccountReminder.usesSystemAlarm
                 ? "منبه فيه زر تأجيل، ويتكرر مرة بعد ١٥ دقيقة إن لم تكمل الإجابات. اضغط إشعاره لفتح القائمة."
                 : "يصل إشعارًا عاديًا. للمنبه القوي اسمح لـ«يومي» بالمنبهات من إعدادات الآيفون (iOS 26 أو أحدث)."))
        }
    }

    private var alertsSection: some View {
        Section {
            if !alertsAllowed {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Label("التنبيهات متوقفة، فعّلها من الإعدادات", systemImage: "bell.slash")
                }
            }
            Toggle("الاستعداد وتحديد الأدعية والإقامة", isOn: Binding(
                get: { st.prayerAlerts },
                set: { v in model.updateSettings { $0.prayerAlerts = v } }
            ))
            Toggle("بداية كل مهمة وتنقل", isOn: Binding(
                get: { st.taskAlerts },
                set: { v in model.updateSettings { $0.taskAlerts = v } }
            ))
            Button {
                Task {
                    await Notifier.test()
                    upcomingAlerts = await Notifier.upcoming()
                }
            } label: {
                Label("أرسل تنبيهًا تجريبيًا بعد ٥ ثوانٍ", systemImage: "bell.badge")
            }
            if upcomingAlerts.isEmpty {
                Text("لا توجد تنبيهات مجدولة الآن.").foregroundStyle(.secondary)
            } else {
                ForEach(Array(upcomingAlerts.enumerated()), id: \.offset) { item in
                    LabeledContent(item.element.0, value: "\(Fmt.day(item.element.1)) \(Fmt.time(item.element.1))")
                        .font(.footnote)
                }
            }
        } header: {
            Text("التنبيهات")
        } footer: {
            Text(st.travel.isActive
                 ? "تنبيهات الصلاة في السفر تتبع إعدادات القصر والجمع ودخول الوقت دون انتظار إقامة مسجد. القائمة أعلاه هي التنبيهات القادمة كما سجّلها الجوال."
                 : "ثلاثة تنبيهات لكل صلاة: الاستعداد للصلاة، ثم تحديد الأدعية، ثم الإقامة. وتنبيه المهمة فيه زر «أنجزتها». القائمة أعلاه هي التنبيهات القادمة كما سجّلها الجوال.")
        }
    }

    // MARK: الألوان

    private var colorsSection: some View {
        Section {
            colorRow(.blue, "كل يوم")
            colorRow(.orange, "هذا الأسبوع")
            colorRow(.purple, "موعد ثابت")
            colorRow(.gray, "التنقل والمشي: أوقات يمكن أداء غيرها معها")
            colorRow(.green, "الصلاة")
        } header: {
            Text("الألوان في التقويم")
        } footer: {
            Text("المهمة الباهتة انتهى وقتها.")
        }
    }

    private func colorRow(_ c: Color, _ title: String) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 4).fill(c.opacity(0.88)).frame(width: 22, height: 14)
            Text(title)
        }
    }

    // MARK: الأسبوع

    private var weekSection: some View {
        Section {
            Picker("بداية الأسبوع", selection: Binding(
                get: { st.weekStartDay },
                set: { v in model.updateSettings { $0.weekStartDay = v } }
            )) {
                Text("السبت").tag(7)
                Text("الأحد").tag(1)
                Text("الاثنين").tag(2)
            }
            DatePicker("تنبيه «راجع قوائمك»", selection: minuteBinding(get: { st.reviewMinute }, set: { v in
                model.updateSettings { $0.reviewMinute = v }
            }), displayedComponents: .hourAndMinute)
        } header: {
            Text("الأسبوع")
        } footer: {
            Text("في أول الأسبوع يصلك تنبيه لتراجع ما ستعمل عليه هذا الأسبوع وما تؤجله.")
        }
    }
}
