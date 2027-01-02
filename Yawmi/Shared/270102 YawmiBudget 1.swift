import Foundation

// الميزانية: رصيد، وبنود ملتزم بها، وما دُفع منها. بلا تسجيل لكل مصروف.

struct BudgetItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var amount: Double
    var note = ""
    var isPaid = false
}

struct Budget: Codable, Equatable {
    var balance: Double = 0
    var items: [BudgetItem] = []

    var committed: [BudgetItem] { items.filter { !$0.isPaid } }
    var paid: [BudgetItem] { items.filter(\.isPaid) }
    var committedTotal: Double { committed.reduce(0) { $0 + $1.amount } }
    var remaining: Double { balance - committedTotal }
    var isEmpty: Bool { balance == 0 && items.isEmpty }

    /// الدفع يخصم من الرصيد والتراجع يعيده، فلا يتغير المتبقي
    mutating func setPaid(_ id: UUID, _ paid: Bool) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isPaid != paid else { return }
        items[i].isPaid = paid
        balance += paid ? -items[i].amount : items[i].amount
    }

    /// تعديل مبلغ بند مدفوع يعدّل الرصيد بالفرق
    mutating func save(_ item: BudgetItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { items.append(item); return }
        if items[i].isPaid { balance += items[i].amount - item.amount }
        items[i].title = item.title
        items[i].amount = item.amount
        items[i].note = item.note
    }
}

extension Fmt {
    /// مبلغ بفواصل الآلاف، وهللتين عند الحاجة
    static func money(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).grouping(.automatic).locale(locale))
    }

    /// «21,296» أو «٢١٬٢٩٦ ريال»
    static func parseMoney(_ text: String) -> Double? {
        var clean = latinDigits(text)
        for extra in [",", "٬", "،", "ريال", "ر.س", "\u{200E}", "\u{200F}", "\u{061C}"] { clean = clean.replacingOccurrences(of: extra, with: "") }
        return parseDouble(clean)
    }
}
