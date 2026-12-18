import Foundation
import FoundationModels
import SwiftYNAB

/// Field changes for one transaction in a bulk update. nil means "leave as is".
public struct TransactionChanges: Equatable, Sendable {
    public var payeeId: String?
    public var payeeName: String?
    public var categoryId: String?
    public var memo: String?
    public var date: String?
    public var cleared: ClearedStatus?
    public var approved: Bool?
    public var flagColor: FlagColor?

    public init(
        payeeId: String? = nil,
        payeeName: String? = nil,
        categoryId: String? = nil,
        memo: String? = nil,
        date: String? = nil,
        cleared: ClearedStatus? = nil,
        approved: Bool? = nil,
        flagColor: FlagColor? = nil
    ) {
        self.payeeId = payeeId
        self.payeeName = payeeName
        self.categoryId = categoryId
        self.memo = memo
        self.date = date
        self.cleared = cleared
        self.approved = approved
        self.flagColor = flagColor
    }

    public var isEmpty: Bool { self == TransactionChanges() }

    /// Fields set here win; unset fields fall back to `base`. Setting either payee field
    /// replaces both, so a per-item payee_name isn't combined with a shared payee_id.
    public func merged(over base: TransactionChanges) -> TransactionChanges {
        let hasPayee = payeeId != nil || payeeName != nil
        return TransactionChanges(
            payeeId: hasPayee ? payeeId : base.payeeId,
            payeeName: hasPayee ? payeeName : base.payeeName,
            categoryId: categoryId ?? base.categoryId,
            memo: memo ?? base.memo,
            date: date ?? base.date,
            cleared: cleared ?? base.cleared,
            approved: approved ?? base.approved,
            flagColor: flagColor ?? base.flagColor
        )
    }

    func save(id: String) -> SaveTransactionWithIdOrImportId {
        SaveTransactionWithIdOrImportId(
            id: id,
            importId: nil,
            accountId: nil,
            date: date,
            amount: nil,
            payeeId: payeeId,
            payeeName: payeeName,
            categoryId: categoryId,
            memo: memo,
            cleared: cleared,
            approved: approved,
            flagColor: flagColor,
            subtransactions: nil
        )
    }
}

@Generable(description: "Changes for one transaction. Overrides the top-level fields for this transaction.")
struct BulkUpdateItem: Sendable {
    @Guide(description: "Transaction ID")
    var transaction_id: String
    @Guide(description: "Category ID")
    var category_id: String?
    @Guide(description: "Payee name")
    var payee_name: String?
    @Guide(description: "Memo")
    var memo: String?
    @Guide(description: "Date (YYYY-MM-DD)")
    var date: String?
    @Guide(description: "Approved status")
    var approved: Bool?
    var flag_color: FlagColorInput?
    var cleared: ClearedInput?
}

@Generable(description: "Update many transactions")
struct BulkUpdateArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Transaction IDs that get the top-level fields", .minimumCount(1))
    var transaction_ids: [String]?
    @Guide(description: "Category ID to set")
    var category_id: String?
    @Guide(description: "Payee name to set")
    var payee_name: String?
    @Guide(description: "Memo to set")
    var memo: String?
    @Guide(description: "Date to set (YYYY-MM-DD)")
    var date: String?
    @Guide(description: "Approved status to set")
    var approved: Bool?
    var flag_color: FlagColorInput?
    var cleared: ClearedInput?
    @Guide(description: "Per-transaction changes", .minimumCount(1))
    var updates: [BulkUpdateItem]?
}

extension ToolHandlers {

    static let changeFieldNames = "payee_name, category_id, memo, date, cleared, approved, flag_color"

    /// Build the changes shared by bulk_update_transactions and its per-item `updates`, validating the date.
    static func changes(
        payeeName: String?,
        categoryId: String?,
        memo: String?,
        date: String?,
        cleared: ClearedInput?,
        approved: Bool?,
        flagColor: FlagColorInput?
    ) throws -> TransactionChanges {
        TransactionChanges(
            payeeName: payeeName,
            categoryId: categoryId,
            memo: memo,
            date: try date.map { try requireDate($0, "date") },
            cleared: cleared?.ynab,
            approved: approved,
            flagColor: flagColor?.ynab
        )
    }

    /// Build the YNAB payload for bulk_update_transactions. Shared fields apply to every listed
    /// transaction; each entry in `updates` can override them for its own transaction.
    /// Order follows `transaction_ids`, then any IDs that appear only in `updates`.
    static func buildBulkUpdates(_ args: BulkUpdateArgs) throws -> [SaveTransactionWithIdOrImportId] {
        let shared = try changes(
            payeeName: args.payee_name, categoryId: args.category_id, memo: args.memo, date: args.date,
            cleared: args.cleared, approved: args.approved, flagColor: args.flag_color
        )
        let sharedIds = args.transaction_ids ?? []
        if let ids = args.transaction_ids, ids.isEmpty || ids.contains(where: \.isEmpty) {
            throw YNABMCPError.invalidParameter("transaction_ids", detail: "must be a non-empty array of strings")
        }

        var perItem: [String: TransactionChanges] = [:]
        var order = sharedIds
        if let items = args.updates {
            guard !items.isEmpty else {
                throw YNABMCPError.invalidParameter("updates", detail: "must be a non-empty array")
            }
            for (index, item) in items.enumerated() {
                guard !item.transaction_id.isEmpty else {
                    throw YNABMCPError.invalidParameter("updates", detail: "item \(index + 1) needs a transaction_id")
                }
                let id = item.transaction_id
                guard perItem[id] == nil else {
                    throw YNABMCPError.invalidParameter("updates", detail: "transaction `\(id)` is listed twice")
                }
                perItem[id] = try changes(
                    payeeName: item.payee_name, categoryId: item.category_id, memo: item.memo, date: item.date,
                    cleared: item.cleared, approved: item.approved, flagColor: item.flag_color
                )
                if !sharedIds.contains(id) { order.append(id) }
            }
        }
        guard !order.isEmpty else {
            throw YNABMCPError.invalidParameter("bulk_update_transactions", detail: "pass transaction_ids, updates, or both")
        }
        guard Set(sharedIds).count == sharedIds.count else {
            throw YNABMCPError.invalidParameter("transaction_ids", detail: "contains duplicates")
        }

        return try order.map { id in
            let changes = (perItem[id] ?? TransactionChanges()).merged(over: shared)
            guard !changes.isEmpty else {
                throw YNABMCPError.invalidParameter(
                    "bulk_update_transactions", detail: "no changes for `\(id)`; set at least one of \(changeFieldNames)"
                )
            }
            return changes.save(id: id)
        }
    }
}
