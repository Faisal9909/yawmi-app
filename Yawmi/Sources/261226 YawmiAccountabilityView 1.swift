import SwiftUI

/// قسم «محاسبة اليوم» في تبويب «المهم»: لكل بند تم أو لم يتم، وضغطة مطوّلة تعرض التفاصيل.
struct AccountabilitySection: View {
    @EnvironmentObject private var model: AppModel
    @State private var offset = 0
    @State private var editing = false
    @State private var detail: AccountItem?

    var body: some View {
        TimelineView(.everyMinute) { context in content(now: context.date) }
            .listRowInsets(EdgeInsets())
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let account = model.state.accountability
        let key = Accountability.key(offset, now: now)
        let open = account.unanswered(on: key)
        let openYesterday = account.unanswered(on: Accountability.key(-1, now: now))
        VStack(spacing: 0) {
            HStack {
                Text("محاسبة اليوم").font(.headline)
                Text(open == 0 ? "أجبت عن الكل" : "بقي \(Fmt.num(open)) بلا إجابة")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(open == 0 ? .green : .secondary)
                Spacer()
                Button { editing = true } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("تعديل عناصر المحاسبة")
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            Picker("اليوم المسجّل", selection: $offset) {
                Text("اليوم").tag(0)
                Text(openYesterday == 0 ? "أمس" : "أمس (بقي \(Fmt.num(openYesterday)))").tag(-1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            ForEach(account.active) { item in
                Divider().padding(.leading, 16)
                row(item, account: account, key: key, now: now)
            }
        }
        .padding(.bottom, 4)
        .sheet(isPresented: $editing) { AccountItemsEditor(items: account.active).yawmiEnvironment(model) }
        .sheet(item: $detail) { item in
            AccountItemDetail(item: item).yawmiEnvironment(model).presentationDetents([.medium])
        }
        .task { await YawmiAccountReminder.requestIfNeeded(); model.rescheduleNow() }
        .onChange(of: model.accountFocus) { _, _ in offset = 0; editing = false; detail = nil }
    }

    private func row(_ item: AccountItem, account: Accountability, key: String, now: Date) -> some View {
        let answer = account.answer(item.id, on: key)
        let streak = account.streak(item.id, now: now)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                HStack(spacing: 8) {
                    HStack(spacing: 3) {
                        Image(systemName: "flame.fill")
                        Text(Fmt.num(streak)).monospacedDigit()
                    }
                    .foregroundStyle(streak > 0 ? Color.orange : Color.secondary)
                    Text(answer == .done ? "تم" : answer == .missed ? "لم يتم" : "بلا إجابة")
                        .foregroundStyle(answer == .done ? Color.green : answer == .missed ? Color.red : Color.secondary)
                }
                .font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onLongPressGesture { detail = item }
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: "التفاصيل") { detail = item }
            choice(.done, item: item, answer: answer, key: key)
            choice(.missed, item: item, answer: answer, key: key)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    /// لمسة تختار الإجابة، ولمسة ثانية تلغيها
    private func choice(_ value: AccountAnswer, item: AccountItem, answer: AccountAnswer?, key: String) -> some View {
        let selected = answer == value
        let done = value == .done
        return Button { model.answerAccount(item.id, value, on: key) } label: {
            Image(systemName: done ? "checkmark" : "xmark")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .frame(width: 34, height: 34)
                .background(selected ? (done ? Color.green : Color.red) : Color.secondary.opacity(0.15), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("\(item.title)، \(done ? "تم" : "لم يتم")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// تظهر في «اليوم» من موعد المحاسبة، ولا تختفي حتى يُجاب عن البنود كلها
struct AccountTaskCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let item = model.state.accountTask(at: context.date), !item.done, let due = item.start, due <= context.date {
                let late = item.isOverdue(at: context.date)
                Button { model.openAccount() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: late ? "exclamationmark.circle.fill" : "checklist").font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).fontWeight(.semibold)
                            Text(late ? "فات موعدها \(Fmt.time(due))" : "حان موعدها").font(.caption)
                        }
                        Spacer(minLength: 8)
                        Text("حاسب نفسك").font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(late ? Color.red : Color.orange)
                    .padding(12)
                    .background((late ? Color.red : Color.orange).opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal)
                .padding(.vertical, 6)
            }
        }
    }
}

struct AccountItemDetail: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let item: AccountItem

    var body: some View {
        let account = model.state.accountability
        NavigationStack {
            List {
                if !item.note.isEmpty { Text(item.note) }
                LabeledContent("الستريك الحالي", value: Fmt.num(account.streak(item.id)))
                LabeledContent("أفضل ستريك", value: Fmt.num(account.bestStreak(item.id)))
                Section("آخر ٣٠ يومًا") {
                    let done = account.successes(item.id), missed = account.misses(item.id)
                    LabeledContent("تم", value: Fmt.num(done))
                    LabeledContent("لم يتم", value: Fmt.num(missed))
                    LabeledContent("بلا إجابة", value: Fmt.num(30 - done - missed))
                }
            }
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("تم") { dismiss() } }
        }
    }
}

struct AccountItemsEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var items: [AccountItem]
    @State private var newTitle = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($items) { $item in
                        VStack(alignment: .leading, spacing: 4) {
                            TextField("الاسم", text: $item.title)
                            TextField("متى أستحق العلامة؟ (اختياري)", text: $item.note, axis: .vertical)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onMove { items.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { items.remove(atOffsets: $0) }
                } footer: { Text("حذف العنصر يخفيه ويحفظ سجله.") }
                Section {
                    HStack {
                        TextField("عنصر جديد", text: $newTitle).onSubmit(add)
                        Button("أضف", action: add).buttonStyle(.borderless).disabled(clean(newTitle).isEmpty)
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("عناصر المحاسبة")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("احفظ") {
                        add()
                        let edited = items.map { var i = $0; i.title = clean(i.title); i.note = clean(i.note); return i }
                        model.update { $0.accountability.setActive(edited) }
                        dismiss()
                    }
                    .disabled(items.contains { clean($0.title).isEmpty })
                }
            }
        }
    }

    private func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func add() {
        let title = clean(newTitle)
        guard !title.isEmpty else { return }
        items.append(AccountItem(title: title))
        newTitle = ""
    }
}

extension AppModel {
    /// نقل محاسبة يوم الخطة بالسحب، ويتبعها المنبه والودجت
    func moveAccount(to date: Date) {
        guard let start = state.plan?.start else { return }
        // الموعد الجديد يلغي تأجيلًا سابقًا، فلا يرن المنبهان
        var silenced = state
        silenced.accountability.reminderEnabled = false
        Snoozer.refresh(silenced)
        update { $0.accountability.move(to: date, dayOf: start) }
        rescheduleNow()
    }

    func answerAccount(_ id: UUID, _ answer: AccountAnswer, on key: String) {
        update { $0.accountability.toggle(id, answer, on: key) }
        // نحدّث المنبه فورًا حتى لا يرن بعد اكتمال الإجابات
        rescheduleNow()
    }
}
