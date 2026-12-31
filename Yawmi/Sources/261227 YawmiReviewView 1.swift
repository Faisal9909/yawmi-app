import SwiftUI
import UIKit

/// أزرار النسخ واللصق نفسها في «القوائم» و«أهدافي» و«المهم»
struct ReviewMenuItems: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Button("انسخ الكل للمراجعة", systemImage: "doc.on.doc") {
            UIPasteboard.general.string = ReviewText.export(model.state)
            model.notice = UserNotice(message: "نُسخت القوائم والأهداف والمحاسبة وجدول اليوم والإعدادات مع تعليماتها. الصقها في أي محادثة، ثم انسخ الرد والصقه هنا.")
        }
        Button("الصق التعديلات", systemImage: "doc.on.clipboard") { model.showReviewPaste = true }
        if model.reviewBackup != nil {
            Button("تراجع عن آخر لصق", systemImage: "arrow.uturn.backward") { model.confirmReviewUndo = true }
        }
    }
}

/// لصق النص المعدّل ومعاينة أثره. لا يتغير شيء قبل الضغط على «طبّق».
struct ReviewPasteView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var text = ""
    /// تعديلات وصلت من المزامنة، وتبقى معلّقة حتى تُطبَّق أو تُتجاهل
    var proposal: SyncProposal? = nil
    @State private var result: ReviewText.Result?

    var body: some View {
        NavigationStack {
            Form {
                if let proposal {
                    if !proposal.note.isEmpty { Section("من Claude") { Text(proposal.note) } }
                } else {
                Section {
                    PasteButton(payloadType: String.self) { values in
                        let pasted = values.joined(separator: "\n")
                        Task { @MainActor in text = pasted }
                    }
                    TextField("النص المعدّل", text: $text, axis: .vertical).lineLimit(2...6)
                } footer: {
                    Text("ما لم يُذكر في النص يبقى كما هو، ولا يتغير شيء قبل «طبّق».")
                }
                }
                if let result {
                    if !result.problems.isEmpty {
                        Section("أسطر لن تُطبَّق") {
                            ForEach(result.problems) { problem in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(problem.line).lineLimit(2)
                                    Text(problem.reason).font(.caption).foregroundStyle(.red)
                                }
                            }
                        }
                    }
                    if result.changes.isEmpty {
                        Section { Text("لا تغييرات في هذا النص.").foregroundStyle(.secondary) }
                    }
                    ForEach(ReviewText.Kind.allCases, id: \.self) { kind in
                        let rows = result.changes.filter { $0.kind == kind }
                        if !rows.isEmpty {
                            Section("\(kind.title) (\(Fmt.num(rows.count)))") {
                                ForEach(rows) { row in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(row.title).foregroundStyle(kind == .delete ? Color.red : Color.primary)
                                        if !row.detail.isEmpty {
                                            Text(row.detail).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(proposal == nil ? "لصق التعديلات" : "تعديلات Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("طبّق") {
                        model.applyReview(text)
                        if let proposal { model.sync.settle(proposal) }
                        dismiss()
                    }
                    .disabled(result?.changes.isEmpty ?? true)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let proposal {
                    Button("تجاهل هذه التعديلات", role: .destructive) {
                        model.sync.settle(proposal)
                        dismiss()
                    }
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
                }
            }
            .onChange(of: text, initial: true) { _, value in
                let empty = value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                result = empty ? nil : ReviewText.apply(value, to: model.state)
            }
        }
    }
}
