import SwiftUI

/// شاشة ترتيب مهام قائمة بالسحب، ولا يُحفظ شيء قبل «احفظ».
struct ListOrderView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let list: TaskList
    @State private var items: [TaskItem]

    init(list: TaskList, tasks: [TaskItem]) {
        self.list = list
        _items = State(initialValue: tasks)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        withAnimation { items = AppState.logicallySorted(items) }
                    } label: {
                        Label("رتّبها منطقيًا", systemImage: "wand.and.stars")
                    }
                } footer: {
                    Text("من العناية بالجسم والعبادة، إلى التعلّم والعمل، ثم الحركة والأسرة والنوم.")
                }
                Section {
                    ForEach(items) { Text($0.title) }
                        .onMove { items.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("اسحب المقبض بجانب المهمة لتغيير مكانها.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("ترتيب «\(list.name)»")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("احفظ") {
                        let ids = items.map(\.id)
                        model.update { $0.reorderTasks(in: list.id, to: ids) }
                        dismiss()
                    }
                }
            }
        }
    }
}
