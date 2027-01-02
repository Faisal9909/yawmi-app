import XCTest
@testable import Yawmi

final class YawmiBudgetTests: XCTestCase {
    private func sample() -> AppState {
        var state = AppState.initial()
        state.budget = Budget(balance: 10000, items: [BudgetItem(title: "إيجار", amount: 4000), BudgetItem(title: "ملابس", amount: 750.5),
                                                      BudgetItem(title: "هدية", amount: 600, isPaid: true)])
        return state
    }
    private func apply(_ rows: String, to state: AppState) -> ReviewText.Result {
        ReviewText.apply("# يومي\n# الميزانية\n\(rows)\n# نهاية يومي", to: state)
    }

    func testPayingKeepsRemaining() {
        var budget = sample().budget
        XCTAssertEqual(budget.remaining, 5249.5)
        budget.setPaid(budget.items[0].id, true)
        XCTAssertEqual(budget.balance, 6000)
        XCTAssertEqual(budget.remaining, 5249.5)
        budget.setPaid(budget.items[0].id, true)
        XCTAssertEqual(budget.balance, 6000)
        var edited = budget.items[0]
        edited.amount = 4500
        budget.save(edited)
        XCTAssertEqual(budget.balance, 5500)
        budget.setPaid(edited.id, false)
        XCTAssertEqual(budget.balance, 10000)
    }

    func testExportRoundTripsWithoutChanges() throws {
        let state = sample()
        let result = ReviewText.apply(ReviewText.export(state), to: state)
        XCTAssertEqual(result.changes, [])
        XCTAssertEqual(result.problems, [])
        XCTAssertEqual(result.state.budget, state.budget)
        let decoded = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded.budget, state.budget)
    }

    func testTextEdits() {
        let state = sample(), codes = ReviewText.Codes(state), items = state.budget.items
        let paid = apply("- \(codes[items[0].id]) إيجار | مدفوع", to: state)
        XCTAssertEqual(paid.problems, [])
        XCTAssertEqual(paid.state.budget.balance, 6000)
        // الرصيد المكتوب يسبق الخصم
        let both = apply("- الرصيد 5,900\n- \(codes[items[0].id]) إيجار | مدفوع", to: state)
        XCTAssertEqual(both.problems, [])
        XCTAssertEqual(both.state.budget.balance, 5900)
        XCTAssertTrue(both.state.budget.items[0].isPaid)
        let mixed = apply("- لابتوب | المبلغ ٣٥٠٠ ريال | ملاحظات قبل 5 يناير\n- حذف \(codes[items[1].id]) ملابس\n- فرن | المبلغ 500 | مدفوع\n- بلا مبلغ", to: state)
        XCTAssertEqual(mixed.problems.count, 1)
        XCTAssertEqual(mixed.state.budget.items.map(\.title), ["إيجار", "هدية", "لابتوب", "فرن"])
        XCTAssertEqual(mixed.state.budget.balance, 10000)
        XCTAssertEqual(mixed.state.budget.committedTotal, 7500)
    }
}
