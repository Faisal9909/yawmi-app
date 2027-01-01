import CoreLocation
import Foundation
import UserNotifications

// الموقع (مرة واحدة للصلاة) وتنبيهات التطبيق.

final class LocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation?, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func locate() async -> CLLocation? {
        finish(nil)
        return await withCheckedContinuation { (c: CheckedContinuation<CLLocation?, Never>) in
            continuation = c
            switch manager.authorizationStatus {
            case .notDetermined:
                manager.requestWhenInUseAuthorization()
            case .denied, .restricted:
                finish(nil)
            default:
                manager.requestLocation()
            }
        }
    }

    private func finish(_ location: CLLocation?) {
        let c = continuation
        continuation = nil
        c?.resume(returning: location)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard continuation != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            finish(nil)
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        finish(locations.last)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(nil)
    }

    static func placeName(for location: CLLocation) async -> String? {
        // مدينة معروفة قريبة (أقل من ٦٠ كم) أوضح من اسم الحي المحلي الذي قد يأتي بلغة البلد
        if let city = TravelCities.all.min(by: {
            location.distance(from: CLLocation(latitude: $0.lat, longitude: $0.lng))
                < location.distance(from: CLLocation(latitude: $1.lat, longitude: $1.lng))
        }), location.distance(from: CLLocation(latitude: city.lat, longitude: city.lng)) < 60_000 {
            return city.name
        }
        let marks = try? await CLGeocoder().reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "ar"))
        return marks?.first?.locality ?? marks?.first?.administrativeArea
    }
}

// MARK: - التنبيهات

enum Notifier {
    static let doneAction = "YAWMI_DONE"
    static let snoozeAction = "YAWMI_SNOOZE"
    static let taskCategory = "YAWMI_TASK"
    static let reminderCategory = "YAWMI_REMINDER"
    static let accountPrefix = "account-"
    static let readyAction = "YAWMI_READY"
    static let focusCategory = "YAWMI_FOCUS"
    static let focusSnoozePrefix = "YAWMI_FOCUS_SNOOZE_"
    static let focusSkipAction = "YAWMI_FOCUS_SKIP"

    static func registerCategories() {
        let done = UNNotificationAction(identifier: doneAction, title: "أنجزتها", options: [])
        // بلا خيارات: يعمل في الخلفية ولا يفتح التطبيق
        let snooze = UNNotificationAction(identifier: snoozeAction, title: "تأجيل \(Fmt.num(Snooze.minutes)) دقائق", options: [])
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: taskCategory, actions: [done, snooze], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: focusCategory, actions: [
                UNNotificationAction(identifier: readyAction, title: "قمت أستعد", options: [.foreground]),
                UNNotificationAction(identifier: focusSnoozePrefix + "5", title: "مشغول، بعد 5 دقائق", options: []),
                UNNotificationAction(identifier: focusSnoozePrefix + "10", title: "مشغول، بعد 10 دقائق", options: []),
                UNNotificationAction(identifier: focusSkipAction, title: "لا تنبّهني لهذه الصلاة", options: [])
            ], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: reminderCategory, actions: [snooze], intentIdentifiers: [], options: []),
        ])
    }

    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func isAuthorized() async -> Bool {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        return s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
    }

    private static func request(id: String, title: String, body: String, at date: Date, snooze: Snooze? = nil, silent: Bool = false, focus: String? = nil) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        if !body.isEmpty { content.body = body }
        content.sound = silent ? nil : .default
        if let snooze {
            content.categoryIdentifier = snooze.canComplete ? taskCategory : reminderCategory
            content.userInfo = ["snooze": snooze.payload]
            if snooze.canComplete, let taskID = snooze.taskID { content.userInfo["taskID"] = taskID.uuidString }
        }
        if let focus {
            content.userInfo["focus"] = focus
            if snooze == nil { content.categoryIdentifier = focusCategory }
        }
        let comps = DayMath.cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
    }

    /// يعيد جدولة كل التنبيهات من الحالة الحالية
    static func reschedule(_ state: AppState) async {
        guard await isAuthorized() else { return }
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        // تُقرأ المؤجّلات بعد الحذف، فلا يضيع تأجيل ضُغط أثناء إعادة الجدولة
        let snoozed = await Snoozer.refresh(state)
        let now = Date()
        var list = snoozed.filter { $0.alarmID == nil && $0.date > now }.map(request(for:))

        // بديل منبه النظام إن لم يكن متاحًا، ويسبق غيره حتى لا يسقط عند بلوغ حد النظام.
        // ومع منبه النظام يصل صامتًا: زر المنبه الوحيد صار للتأجيل، والضغط على الإشعار يفتح القائمة.
        let alarmed = await YawmiAccountReminder.usesSystemAlarm
        for date in state.accountability.reminderDates(after: now, days: alarmed ? 2 : 7, snoozedTo: Snooze.accountDate(in: snoozed)) {
            list.append(request(id: "\(accountPrefix)\(Int(date.timeIntervalSince1970))", title: "محاسبة اليوم",
                                body: "أجب عن كل بند: تم أو لم يتم.", at: date,
                                snooze: alarmed ? nil : .account(at: date), silent: alarmed))
        }

        if state.settings.prayerAlerts && state.settings.prayer.enabled {
            let horizon = now.addingTimeInterval(36 * 3600)
            let slots = PrayerCalculator.slots(from: now, to: horizon, settings: state.settings.prayer, travel: state.settings.travel)
            // الصلوات التي لها منبه استعداد: المنبه هو الذي يرن، والإشعار صامت يفتح الأدعية.
            // وبلا منبه النظام يعود الإشعار كل دقيقتين.
            for ring in state.focusRings(after: now, days: 2) where !alarmed || ring.isFirst {
                list.append(request(id: "focus-\(Int(ring.date.timeIntervalSince1970))", title: ring.title,
                                    body: "اضغط للاستعداد واختيار دعائك، أو اضغط مطولًا للتأجيل.", at: ring.date, silent: alarmed, focus: ring.key))
            }
            for p in slots {
                let focused = state.focus.covers(p)
                let duas = state.focus.chosenTexts(p.focusKey).joined(separator: "، ")
                func add(_ id: String, _ title: String, _ body: String, _ date: Date, _ moment: PrayerAlarmMoment) {
                    if focused && moment == .preparation { return }
                    if focused && moment == .supplications {
                        if state.focus.skipped.contains(p.focusKey) { return }
                        // اخترت دعاءك: تذكير به بلا صوت. لم تختر: تنبيه يفتح القائمة
                        list.append(request(id: id, title: duas.isEmpty ? title : "دعاؤك لصلاة \(p.title)", body: duas.isEmpty ? body : duas,
                                            at: date, silent: !duas.isEmpty || !state.isFocusReady(p), focus: p.focusKey))
                        return
                    }
                    list.append(request(id: id, title: title, body: body, at: date,
                                        snooze: .prayer(p, moment: moment, id: id, title: title, at: date, settings: state.settings.prayer)))
                }
                if p.isTravelMode {
                    for seg in p.segments where seg.start > now {
                        let left = Fmt.num(DayMath.minutes(from: seg.start, to: p.iqama))
                        if seg.title.hasPrefix("الاستعداد") {
                            let detail = p.travelDetail.map { "\($0) · " } ?? ""
                            add("prep-\(p.id)", "قرب وقت \(p.title)", "\(detail)بعد \(left) دقائق", seg.start, .preparation)
                        } else if seg.title.hasPrefix("تحديد") {
                            add("dua-\(p.id)", "تحديد الأدعية · \(p.title)", "يدخل الوقت بعد \(left) دقائق", seg.start, .supplications)
                        }
                    }
                    if p.iqama > now {
                        let baseDetail = p.travelDetail ?? "دخل الوقت"
                        let deadline = p.windowEnd.map { " · حتى \(Fmt.time($0))" } ?? ""
                        let title = p.secondaryName != nil ? "وقت صلاة \(p.title)" : "دخل وقت \(p.title)"
                        add("iqama-\(p.id)", title, "\(baseDetail)\(deadline)", p.iqama, .iqama)
                    }
                } else {
                    // ثلاثة تنبيهات لكل صلاة: الاستعداد، ثم تحديد الأدعية، ثم الإقامة
                    // نص التنبيهين الأولين لا يذكر «الإقامة» حتى لا يُظن أنه تنبيه الإقامة نفسه
                    for seg in p.segments where seg.start > now {
                        let left = Fmt.num(DayMath.minutes(from: seg.start, to: p.iqama))
                        if seg.title.hasPrefix("الاستعداد") {
                            add("prep-\(p.id)", "الاستعداد لصلاة \(p.title)", "تبقّى \(left) دقائق على الصلاة", seg.start, .preparation)
                        } else if seg.title.hasPrefix("تحديد") {
                            add("dua-\(p.id)", "تحديد الأدعية لصلاة \(p.title)", "تبقّى \(left) دقائق على الصلاة", seg.start, .supplications)
                        }
                    }
                    if p.iqama > now {
                        add("iqama-\(p.id)", "إقامة صلاة \(p.title)", "حان وقت الإقامة", p.iqama, .iqama)
                    }
                }
            }
            for reminder in PrayerCalculator.deferredEntryReminders(from: now, to: horizon, settings: state.settings.prayer, travel: state.settings.travel) {
                let name: PrayerName = reminder.id.hasPrefix("defer-dhuhr") ? .dhuhr : .maghrib
                let until = PrayerCalculator.windowEnd(of: name, after: reminder.at, settings: state.settings.prayer)
                list.append(request(id: reminder.id, title: reminder.title, body: reminder.body, at: reminder.at,
                                    snooze: Snooze(id: reminder.id, title: reminder.title, date: reminder.at, until: until)))
            }
        }

        let remembrance = state.sleepRemembranceTime
        if let remembrance, remembrance > now {
            list.append(request(id: "sleep-remembrance", title: "أذكار النوم", body: "", at: remembrance,
                                snooze: Snooze(id: "sleep-remembrance", title: "أذكار النوم", date: remembrance,
                                               routineIDs: state.plan.map { ["bedtime-\($0.dayKey)"] } ?? [])))
        }

        if state.settings.taskAlerts, let plan = state.plan {
            for b in plan.blocks.sorted(by: { $0.start < $1.start }) where b.start > now {
                if b.kind == .travel {
                    list.append(request(id: "travel-\(b.id)", title: b.title, body: "حتى \(Fmt.time(b.end))", at: b.start, snooze: .block(b, day: plan.dayKey)))
                } else if state.task(b.taskID)?.alertAtStart ?? true {
                    if let remembrance, remembrance > now,
                       b.title.trimmingCharacters(in: .whitespacesAndNewlines) == "أذكار النوم" { continue }
                    list.append(request(id: "task-\(b.id)", title: b.title, body: "حتى \(Fmt.time(b.end))", at: b.start, snooze: .block(b, day: plan.dayKey)))
                }
            }
        }

        for r in list.prefix(60) {
            try? await center.add(r)
        }

        // مراجعة الأسبوع: أول كل أسبوع
        let content = UNMutableNotificationContent()
        content.title = "راجع قوائمك"
        content.body = "حدّد ما ستعمل عليه هذا الأسبوع، وأجّل ما ليس وقته."
        content.sound = .default
        content.categoryIdentifier = reminderCategory
        content.userInfo = ["snooze": Snooze(id: "weekly-review", title: content.title, date: now, isReview: true).payload]
        var when = DateComponents()
        when.weekday = state.settings.weekStartDay
        when.hour = state.settings.reviewMinute / 60
        when.minute = state.settings.reviewMinute % 60
        try? await center.add(UNNotificationRequest(identifier: "weekly-review", content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: true)))
    }
}

extension Notifier {
    static func snoozedID(_ snooze: Snooze) -> String { "snooze-\(snooze.id)" }

    private static func request(for snooze: Snooze) -> UNNotificationRequest {
        request(id: snoozedID(snooze), title: snooze.title, body: snooze.body, at: snooze.date, snooze: snooze)
    }

    /// زر «تأجيل» في الإشعار: يُسجَّل أولًا ثم يُضاف، حتى تعيده أي جدولة لاحقة
    @MainActor static func snooze(_ original: Snooze) async {
        let state = Store.load()
        guard let next = original.again(from: Date()), next.isWanted(in: state) else { return }
        SnoozeBook.put(next)
        if next.isAccount {
            // ليُرفع تكرارها التلقائي الملاصق
            await reschedule(state)
        } else {
            try? await UNUserNotificationCenter.current().add(request(for: next))
        }
    }

    /// التنبيهات القادمة كما سجّلها الجوال فعلًا (للتأكد من الإعدادات)
    static func upcoming(limit: Int = 8) async -> [(String, Date)] {
        let reqs = await UNUserNotificationCenter.current().pendingNotificationRequests()
        let items: [(String, Date)] = reqs.compactMap { r in
            guard let t = r.trigger as? UNCalendarNotificationTrigger, let d = t.nextTriggerDate() else { return nil }
            return (r.content.title, d)
        }
        return Array(items.sorted { $0.1 < $1.1 }.prefix(limit))
    }

    /// تنبيه تجريبي بعد ٥ ثوانٍ
    static func test() async {
        let content = UNMutableNotificationContent()
        content.title = "تنبيه تجريبي من يومي"
        content.body = "إذا وصلك هذا فالتنبيهات تعمل."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "test-\(UUID().uuidString)", content: content, trigger: trigger))
    }
}

/// يعرض التنبيه والتطبيق مفتوح، وينفّذ زر «أنجزتها»
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        let snooze = Snooze(payload: info["snooze"] as? String)
        if response.actionIdentifier == Notifier.snoozeAction {
            Task { @MainActor in
                if let snooze { await Notifier.snooze(snooze) }
                completionHandler()
            }
            return
        }
        if let key = info["focus"] as? String, response.actionIdentifier != UNNotificationDismissActionIdentifier {
            let action = response.actionIdentifier
            let minutes = action.hasPrefix(Notifier.focusSnoozePrefix) ? Int(action.dropFirst(Notifier.focusSnoozePrefix.count)) : nil
            if minutes != nil || action == Notifier.focusSkipAction {
                Store.mutate { state in
                    if let minutes { state.snoozeFocus(key, minutes: minutes) } else { state.skipFocus(key) }
                }
                Task { @MainActor in
                    await Notifier.reschedule(Store.load())
                    if #available(iOS 26.0, *) { await YawmiFocusAlarms.refresh() }
                    NotificationCenter.default.post(name: YawmiShared.stateChangedNotification, object: nil)
                    completionHandler()
                }
                return
            }
            let ready = action == Notifier.readyAction
            Task { @MainActor in
                PrayerFocusLink.open(key, ready: ready)
                completionHandler()
            }
            return
        }
        if response.actionIdentifier == Notifier.doneAction,
           let s = info["taskID"] as? String,
           let id = UUID(uuidString: s) {
            // المؤجّل قد يعود بعد نهاية اليوم، فيُسجَّل في يومه الأصلي
            Store.mutate { $0.complete(taskID: id, dayKey: snooze?.day) }
            Task { @MainActor in
                await YawmiAppHooks.stateChanged?()
                completionHandler()
            }
            return
        } else if response.notification.request.identifier.hasPrefix(Notifier.accountPrefix) || snooze?.isAccount == true {
            UserDefaults.standard.set(true, forKey: YawmiAccountReminder.openKey)
            NotificationCenter.default.post(name: YawmiShared.stateChangedNotification, object: nil)
        } else if response.notification.request.identifier == "weekly-review" || snooze?.isReview == true {
            UserDefaults.standard.set(true, forKey: "openReview")
            NotificationCenter.default.post(name: YawmiShared.stateChangedNotification, object: nil)
        }
        completionHandler()
    }
}
