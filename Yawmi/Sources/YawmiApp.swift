import Combine
import SwiftUI
import UIKit
import UserNotifications

@main
struct YawmiApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    init() {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        Notifier.registerCategories()
        YawmiAppHooks.stateChanged = {
            await Snoozer.refresh(Store.load())
            NotificationCenter.default.post(name: YawmiShared.stateChangedNotification, object: nil)
        }
        // اختيار الوقت بخطوات ٥ دقائق في كل مكان
        UIDatePicker.appearance().minuteInterval = 5
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .yawmiEnvironment(model)
                .onOpenURL { model.handle(url: $0) }
                .onChange(of: phase) { _, newPhase in
                    if newPhase == .active { model.becameActive() }
                    if newPhase == .background { model.sync.flushInBackground() }
                }
                .onReceive(NotificationCenter.default.publisher(for: YawmiShared.quickAddNotification).receive(on: RunLoop.main)) { _ in
                    model.quickAddRequested()
                }
        }
    }
}

extension View {
    /// اتجاه عربي من اليمين + نفس النموذج في كل الشاشات والنوافذ
    func yawmiEnvironment(_ model: AppModel) -> some View {
        self
            .environmentObject(model)
            .environment(\.layoutDirection, .rightToLeft)
            .environment(\.locale, Locale(identifier: "ar"))
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TabView(selection: $model.tab) {
            TodayView()
                .tabItem { Label("اليوم", systemImage: "calendar.day.timeline.left") }
                .tag(0)
            ImportantChecklistView()
                .tabItem { Label("المهم", systemImage: "checkmark.circle") }
                .tag(3)
            GoalsView()
                .tabItem { Label("أهدافي", systemImage: "target") }
                .tag(4)
            ListsView()
                .tabItem { Label("القوائم", systemImage: "checklist") }
                .tag(1)
            AssistantView(chat: model.assistant)
                .tabItem { Label("Claude", systemImage: "sparkles") }
                .tag(2)
        }
        .sheet(isPresented: $model.showQuickAdd) {
            QuickAddView().yawmiEnvironment(model)
        }
        .sheet(item: $model.focusTarget) { target in
            DuaPickerView(key: target.id).yawmiEnvironment(model)
        }
        .sheet(item: $model.goalUpdateText) { update in
            GoalUpdateView(text: update.text).yawmiEnvironment(model)
        }
        .sheet(item: $model.openProposal) { proposal in
            ReviewPasteView(text: proposal.block, proposal: proposal).yawmiEnvironment(model)
        }
        .sheet(isPresented: $model.showReviewPaste) {
            ReviewPasteView().yawmiEnvironment(model)
        }
        .confirmationDialog("التراجع عن آخر لصق؟", isPresented: $model.confirmReviewUndo, titleVisibility: .visible) {
            Button("تراجع", role: .destructive) { model.undoReview() }
        } message: {
            Text("تعود بياناتك كما كانت قبل اللصق، ويضيع كل ما سجّلته بعده.")
        }
        .fullScreenCover(isPresented: $model.showNewDay) {
            NewDaySession(parent: model)
        }
        .sheet(isPresented: $model.showReview) {
            WeeklyReviewView().yawmiEnvironment(model)
        }
        .alert(item: $model.notice) { notice in
            Alert(title: Text("يومي"), message: Text(notice.message), dismissButton: .default(Text("حسنًا")))
        }
    }
}

// MARK: - قطع صغيرة مشتركة

struct DurationChips: View {
    @Binding var minutes: Int?
    var options: [Int] = [15, 30, 45, 60, 90, 120]
    var allowNone = false

    @State private var custom = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if allowNone {
                        chip("بلا مدة", selected: minutes == nil) { minutes = nil }
                    }
                    ForEach(options, id: \.self) { m in
                        chip(Fmt.duration(m), selected: minutes == m) { minutes = m }
                    }
                }
            }
            HStack {
                TextField("مدة أخرى بالدقائق", text: $custom)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 170)
                    .onSubmit(applyCustom)
                Button("تم", action: applyCustom)
                    .disabled((Fmt.parseInt(custom) ?? 0) <= 0)
                if let m = minutes, !options.contains(m) {
                    Text(Fmt.duration(m)).font(.footnote.bold()).foregroundStyle(.tint)
                }
            }
        }
    }

    private func applyCustom() {
        if let m = Fmt.parseInt(custom), m > 0 {
            minutes = min(m, 24 * 60)
            custom = ""
        }
    }

    private func chip(_ text: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.subheadline.weight(selected ? .bold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selected ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

struct ListDot: View {
    var colorIndex: Int
    var body: some View {
        Circle().fill(Palette.color(colorIndex)).frame(width: 10, height: 10)
    }
}

struct UndoToast: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let u = model.undo {
            HStack {
                Text(u.message).lineLimit(1)
                Spacer()
                Button("تراجع") { model.performUndo() }
                    .bold()
            }
            .padding()
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

extension Date {
    /// يحوّل الوقت المختار من DatePicker إلى دقائق من نص الليل
    var minuteOfDay: Int { DayMath.minuteOfDay(self) }
}
