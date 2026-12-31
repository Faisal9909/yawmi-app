import AlarmKit
import AppIntents
import Foundation
import UserNotifications

// تنفيذ التأجيل: سجل المؤجّلات، وإلغاء ما سقط سببه، ومنبه النظام المؤجَّل.

/// سجل المؤجّلات داخل التطبيق فقط، ومستقل عن بيانات المهام
enum SnoozeBook {
    private static let key = "yawmiSnoozes"

    static func all(_ defaults: UserDefaults = .standard) -> [Snooze] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Snooze].self, from: $0) } ?? []
    }

    static func save(_ all: [Snooze], _ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(all), forKey: key)
    }

    /// تأجيل التنبيه نفسه مرة أخرى يستبدل السابق
    static func put(_ snooze: Snooze, _ defaults: UserDefaults = .standard) {
        save(all(defaults).filter { $0.id != snooze.id } + [snooze], defaults)
    }
}

@MainActor
enum Snoozer {
    /// يُسقط ما أُنجز صاحبه أو انتهى، ويلغيه من النظام، ويرجع الباقي
    @discardableResult
    static func refresh(_ state: AppState, now: Date = Date()) -> [Snooze] {
        let all = SnoozeBook.all()
        guard !all.isEmpty else { return [] }
        let kept = Snooze.active(all, state: state, now: now)
        if kept != all { SnoozeBook.save(kept) }
        let dropped = all.filter { !kept.contains($0) && $0.date > now }
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: dropped.filter { $0.alarmID == nil }.map(Notifier.snoozedID))
        if #available(iOS 26.0, *) {
            for id in dropped.compactMap(\.alarmID) { try? AlarmManager.shared.cancel(id: id) }
        }
        return kept
    }
}

/// زر «تأجيل» في منبه النظام. يعمل في الخلفية ولا يفتح التطبيق.
@available(iOS 26.0, *)
struct SnoozeYawmiAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "أجّل منبه يومي"
    static var isDiscoverable = false

    @Parameter(title: "المنبه") var alarmID: String
    @Parameter(title: "التأجيل") var payload: String

    init() {}
    init(alarmID: UUID, snooze: Snooze) {
        self.alarmID = alarmID.uuidString
        payload = snooze.payload
    }

    func perform() async throws -> some IntentResult {
        // إيقاف الرنة الحالية وحدها؛ المنبه المتكرر يبقى لأيامه التالية
        if let id = UUID(uuidString: alarmID) { try? AlarmManager.shared.stop(id: id) }
        if let snooze = Snooze(payload: payload) { await Self.schedule(snooze) }
        await YawmiDailyAlarms.refresh()
        await YawmiAccountAlarms.refresh()
        return .result()
    }

    @MainActor private static func schedule(_ original: Snooze) async {
        guard var next = original.again(from: Date()), next.isWanted(in: Store.load()) else { return }
        let id = UUID()
        next.alarmID = id
        SnoozeBook.put(next)
        do {
            _ = try await AlarmManager.shared.schedule(id: id, configuration: YawmiDailyAlarms.configuration(
                id: id, title: next.title, schedule: .fixed(next.date), snooze: next, replenishes: true))
        } catch {
            // تعذر المنبه: يعود إشعارًا عاديًا بدل أن يضيع
            await Notifier.snooze(original)
        }
    }
}
