import SwiftUI

/// تبويب «الميزانية»: المتبقي أولًا، ثم ما عليك، ثم ما دُفع
struct BudgetView: View {
    @EnvironmentObject private var model: AppModel
    @State private var editing: BudgetItem?
    @State private var editingBalance = false
    @State private var balanceText = ""

    var body: some View {
        let budget = model.state.budget
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("المتبقي لك").font(.subheadline).foregroundStyle(.secondary)
                        Text("\(Fmt.money(budget.remaining)) ريال")
                            .font(.system(.largeTitle, design: .rounded).bold())
                            .foregroundStyle(budget.remaining < 0 ? Color.red : Color.primary)
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                    Button {
                        balanceText = budget.balance == 0 ? "" : ReviewText.money(budget.balance)
                        editingBalance = true
                    } label: {
                        LabeledContent("الرصيد", value: Fmt.money(budget.balance))
                    }
                    .foregroundStyle(Color.primary)
                    .accessibilityHint("اضغط لتعديله")
                }
                if budget.items.isEmpty {
                    Button("أضف أول بند", systemImage: "plus") { editing = BudgetItem(title: "", amount: 0) }
                }
                if !budget.committed.isEmpty { section("ملتزم به", budget.committed, total: budget.committedTotal) }
                if !budget.paid.isEmpty { section("مدفوع", budget.paid, total: budget.paid.reduce(0) { $0 + $1.amount }) }
            }
            .navigationTitle("الميزانية")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editing = BudgetItem(title: "", amount: 0) } label: { Image(systemName: "plus") }
                        .accessibilityLabel("بند جديد")
                }
            }
            .sheet(item: $editing) { item in
                BudgetItemEditor(item: item, isNew: !budget.items.contains { $0.id == item.id }).yawmiEnvironment(model)
            }
            .alert("الرصيد", isPresented: $editingBalance) {
                TextField("المبلغ", text: $balanceText).keyboardType(.decimalPad)
                Button("احفظ") {
                    if let value = Fmt.parseMoney(balanceText) { model.update { $0.budget.balance = value } }
                }
                Button("إلغاء", role: .cancel) {}
            }
        }
    }

    private func section(_ title: String, _ items: [BudgetItem], total: Double) -> some View {
        Section {
            ForEach(items) { row($0) }
        } header: {
            HStack {
                Text(title)
                Spacer()
                Text(Fmt.money(total)).monospacedDigit()
            }
        }
    }

    private func row(_ item: BudgetItem) -> some View {
        HStack(spacing: 12) {
            Button { model.update { $0.budget.setPaid(item.id, !item.isPaid) } } label: {
                Image(systemName: item.isPaid ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isPaid ? Color.green : Color.accentColor)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(item.isPaid ? "ألغ دفع \(item.title)" : "دفعت \(item.title)")
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                    if !item.note.isEmpty { Text(item.note).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 8)
                Text(Fmt.money(item.amount)).monospacedDigit()
            }
            .foregroundStyle(item.isPaid ? .secondary : .primary)
            .contentShape(Rectangle())
            .onTapGesture { editing = item }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
        }
        .swipeActions {
            Button("حذف", role: .destructive) { model.update { $0.budget.items.removeAll { $0.id == item.id } } }
        }
    }
}

private struct BudgetItemEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var item: BudgetItem
    @State private var amount: String
    let isNew: Bool

    init(item: BudgetItem, isNew: Bool) {
        _item = State(initialValue: item)
        _amount = State(initialValue: isNew ? "" : ReviewText.money(item.amount))
        self.isNew = isNew
    }

    private var result: BudgetItem? {
        var edited = item
        edited.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.note = item.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !edited.title.isEmpty, let value = Fmt.parseMoney(amount), value > 0 else { return nil }
        edited.amount = value
        return edited
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("البند", text: $item.title)
                TextField("المبلغ", text: $amount).keyboardType(.decimalPad)
                TextField("ملاحظة (اختياري)", text: $item.note, axis: .vertical)
            }
            .navigationTitle(isNew ? "بند جديد" : "تعديل البند")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("احفظ") {
                        guard let result else { return }
                        model.update { $0.budget.save(result) }
                        dismiss()
                    }
                    .disabled(result == nil)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
