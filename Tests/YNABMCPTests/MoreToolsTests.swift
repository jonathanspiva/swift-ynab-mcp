import Foundation
import Testing
import MCP
import SwiftYNAB
@testable import YNABMCPLib

@Suite("list_transactions filters, get_account, move_category_assigned")
struct MoreToolsTests {

    func runtime() -> ToolRuntime {
        ToolRuntime(client: YNABClient(accessToken: "fake-token", rateLimiter: RateLimiter(maxRequests: 200, windowSeconds: 3600)))
    }

    func schema(of name: String) -> [String: Value] {
        ToolHandlers.allTools.first { $0.name == name }?.inputSchema.objectValue ?? [:]
    }

    func errorText(_ name: String, _ arguments: [String: Value]) async throws -> String {
        let result = try await ToolHandlers.handleCall(name: name, arguments: arguments, runtime: runtime())
        #expect(result.isError == true, "'\(name)' should fail validation")
        guard case .text(let text, _, _) = result.content.first else { return "" }
        return text
    }

    // MARK: - Schemas

    @Test("list_transactions exposes the new filters and sort order")
    func listTransactionsSchema() {
        let properties = schema(of: "list_transactions")["properties"]?.objectValue ?? [:]
        for key in ["exclude_transfers", "exclude_reconciliation", "on_budget_only", "sort_by"] {
            #expect(properties[key] != nil, "missing \(key)")
        }
        let values = properties["sort_by"]?.objectValue?["enum"]?.arrayValue?.compactMap(\.stringValue)
        #expect(Set(values ?? []) == ["date", "amount"])
    }

    @Test("get_account requires an account_id and is read-only")
    func getAccountSchema() {
        let required = schema(of: "get_account")["required"]?.arrayValue?.compactMap(\.stringValue) ?? []
        #expect(required == ["account_id"])
        #expect(ToolHandlers.getAccount.tool.annotations.readOnlyHint == true)
        #expect(ToolHandlers.getAccount.tool.outputSchema != nil)
    }

    @Test("move_category_assigned requires both categories, month and amount; it is not idempotent")
    func moveSchema() {
        let required = Set(schema(of: "move_category_assigned")["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
        #expect(required == ["month", "from_category_id", "to_category_id", "amount"])
        let annotations = ToolHandlers.moveCategoryAssigned.tool.annotations
        #expect(annotations.readOnlyHint == false)
        #expect(annotations.idempotentHint == false)
        #expect(annotations.destructiveHint == false)
    }

    // MARK: - Validation before any API call

    @Test("Category moves reject same category, zero, negative and non-finite amounts")
    func planMove() throws {
        #expect(try ToolHandlers.planCategoryMove(fromId: "a", toId: "b", amount: 12.5) == 12_500)
        #expect(throws: YNABMCPError.self) { try ToolHandlers.planCategoryMove(fromId: "a", toId: "a", amount: 5) }
        #expect(throws: YNABMCPError.self) { try ToolHandlers.planCategoryMove(fromId: "a", toId: "b", amount: 0) }
        #expect(throws: YNABMCPError.self) { try ToolHandlers.planCategoryMove(fromId: "a", toId: "b", amount: -5) }
        #expect(throws: YNABMCPError.self) { try ToolHandlers.planCategoryMove(fromId: "a", toId: "b", amount: .nan) }
        #expect(throws: YNABMCPError.self) { try ToolHandlers.planCategoryMove(fromId: "a", toId: "b", amount: 0.0004) }
    }

    @Test("move_category_assigned validates without touching YNAB")
    func moveValidation() async throws {
        let base: [String: Value] = ["month": "2026-12-01", "from_category_id": "a", "to_category_id": "b", "amount": 10]
        var bad = base; bad["amount"] = 0
        #expect(try await errorText("move_category_assigned", bad).contains("amount"))
        bad = base; bad["to_category_id"] = "a"
        #expect(try await errorText("move_category_assigned", bad).contains("to_category_id"))
        bad = base; bad["month"] = "2026-12-15"
        #expect(try await errorText("move_category_assigned", bad).contains("month"))
        bad = base; bad.removeValue(forKey: "from_category_id")
        #expect(try await errorText("move_category_assigned", bad).contains("from_category_id"))
    }

    @Test("get_account names the missing argument")
    func getAccountMissingId() async throws {
        #expect(try await errorText("get_account", [:]).contains("account_id"))
    }

    // MARK: - Filtering and sorting

    static let rows: [TransactionDetail] = [
        ReportsTests.txn(id: "groceries", date: "2026-12-01", amount: -50_000, account: "checking", payee: "Store"),
        ReportsTests.txn(id: "transfer", date: "2026-12-02", amount: -900_000, account: "checking", payee: "Transfer : Amex", transferAccountId: "amex"),
        ReportsTests.txn(id: "recon", date: "2026-12-03", amount: 1_000, account: "checking", payee: "Reconciliation Balance Adjustment"),
        ReportsTests.txn(id: "tracking", date: "2026-12-04", amount: -2_000_000, account: "bike", payee: "Dealer"),
        ReportsTests.txn(id: "refund", date: "2026-12-05", amount: 50_000, account: "checking", payee: "Store"),
    ]

    func ids(_ rows: [TransactionDetail]) -> [String] { rows.map(\.id) }

    @Test("No filters keeps everything")
    func noFilters() {
        let result = ToolHandlers.filterTransactions(
            Self.rows, excludeTransfers: false, excludeReconciliation: false, onBudgetAccountIds: nil
        )
        #expect(result.count == Self.rows.count)
    }

    @Test("exclude_transfers drops only transfers")
    func excludeTransfers() {
        let result = ToolHandlers.filterTransactions(
            Self.rows, excludeTransfers: true, excludeReconciliation: false, onBudgetAccountIds: nil
        )
        #expect(!ids(result).contains("transfer"))
        #expect(result.count == Self.rows.count - 1)
    }

    @Test("exclude_reconciliation drops reconciliation adjustments")
    func excludeReconciliation() {
        let result = ToolHandlers.filterTransactions(
            Self.rows, excludeTransfers: false, excludeReconciliation: true, onBudgetAccountIds: nil
        )
        #expect(!ids(result).contains("recon"))
        #expect(result.count == Self.rows.count - 1)
    }

    @Test("on_budget_only keeps only on-budget accounts")
    func onBudgetOnly() {
        let result = ToolHandlers.filterTransactions(
            Self.rows, excludeTransfers: false, excludeReconciliation: false, onBudgetAccountIds: ["checking"]
        )
        #expect(!ids(result).contains("tracking"))
        #expect(result.count == Self.rows.count - 1)
    }

    @Test("Filters combine")
    func combined() {
        let result = ToolHandlers.filterTransactions(
            Self.rows, excludeTransfers: true, excludeReconciliation: true, onBudgetAccountIds: ["checking"]
        )
        #expect(Set(ids(result)) == ["groceries", "refund"])
    }

    @Test("Sort by date is newest first")
    func sortByDate() {
        #expect(ids(ToolHandlers.sortTransactions(Self.rows, by: .date)) == ["refund", "tracking", "recon", "transfer", "groceries"])
    }

    @Test("Sort by amount is largest absolute amount first, newest first on ties")
    func sortByAmount() {
        #expect(ids(ToolHandlers.sortTransactions(Self.rows, by: .amount)) == ["tracking", "transfer", "refund", "groceries", "recon"])
    }

    @Test("The truncation note says largest when sorted by amount")
    func limitNote() {
        let (_, byAmount) = ToolHandlers.applyLimit(Array(1...5), limit: 2, order: .amount)
        let (_, byDate) = ToolHandlers.applyLimit(Array(1...5), limit: 2, order: .date)
        #expect(byAmount.contains("largest"))
        #expect(byDate.contains("newest"))
    }
}
