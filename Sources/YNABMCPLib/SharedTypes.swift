import FoundationModels
import MCP
import SwiftYNAB

// Shared `@Generable` input and output types. Each tool derives its `inputSchema` and `outputSchema`
// from these, so the schema, the argument decoding and the structured result are one Swift type.
// Property names are snake_case on purpose: they are the JSON keys on the wire.

/// Input for tools that take no arguments.
@Generable
struct NoInput: Sendable {}

// MARK: - Shared input types

@Generable(description: "Cleared status")
enum ClearedInput: String, Sendable {
    case cleared, uncleared, reconciled

    var ynab: ClearedStatus {
        switch self {
        case .cleared: .cleared
        case .uncleared: .uncleared
        case .reconciled: .reconciled
        }
    }
}

@Generable(description: "Flag color")
enum FlagColorInput: String, Sendable {
    case red, orange, yellow, green, blue, purple, none

    var ynab: FlagColor {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .blue: .blue
        case .purple: .purple
        case .none: FlagColor.none
        }
    }
}

@Generable(description: "One line of a split transaction")
struct SplitLineArgs: Sendable {
    @Guide(description: "Line amount in currency units (negative is an outflow)")
    var amount: Double
    @Guide(description: "Category ID for this line")
    var category_id: String?
    @Guide(description: "Payee for this line (defaults to the parent payee)")
    var payee_name: String?
    @Guide(description: "Memo for this line")
    var memo: String?
    @Guide(description: "Make this line a transfer to or from this account")
    var transfer_account_id: String?
}

// MARK: - Shared output types

@Generable(description: "One split line of a transaction")
struct SplitLineOut: Sendable {
    var amount: Double
    var category_id: String?
    var category_name: String?
    var payee_id: String?
    var payee_name: String?
    var memo: String?
    var transfer_account_id: String?
}

@Generable(description: "A transaction. Amounts are in currency units; negative is an outflow.")
struct TransactionOut: Sendable {
    var id: String
    var date: String
    var amount: Double
    var account_id: String
    var account_name: String
    var payee_id: String?
    var payee_name: String?
    var category_id: String?
    var category_name: String?
    var memo: String?
    @Guide(description: "cleared, uncleared or reconciled")
    var cleared: String
    var approved: Bool
    var flag_color: String?
    var transfer_account_id: String?
    @Guide(description: "Payee string as imported from the bank, before any cleanup")
    var imported_payee: String?
    @Guide(description: "Set on split parts returned by payee or category history: the ID of the parent transaction")
    var parent_transaction_id: String?
    var subtransactions: [SplitLineOut]
}

@Generable(description: "A list of transactions")
struct TransactionListOut: Sendable {
    var transactions: [TransactionOut]
    @Guide(description: "Number of transactions returned")
    var count: Int
    @Guide(description: "True when more matched than were returned; narrow the date range to see the rest")
    var truncated: Bool
}

extension Formatters {
    /// Milliunits to currency units (1500 -> 1.5).
    public static func units(_ milliunits: Int) -> Double {
        Double(milliunits) / 1000
    }
}

extension TransactionOut {
    init(_ txn: TransactionDetail) {
        self.init(
            id: txn.id,
            date: txn.date,
            amount: Formatters.units(txn.amount),
            account_id: txn.accountId,
            account_name: txn.accountName,
            payee_id: txn.payeeId,
            payee_name: txn.payeeName,
            category_id: txn.categoryId,
            category_name: txn.categoryName,
            memo: txn.memo,
            cleared: txn.cleared.rawValue,
            approved: txn.approved,
            flag_color: txn.flagColor.flatMap { $0 == FlagColor.none ? nil : $0.rawValue },
            transfer_account_id: txn.transferAccountId,
            imported_payee: txn.importPayeeNameOriginal,
            parent_transaction_id: nil,
            subtransactions: txn.subtransactions.filter { !$0.deleted }.map(SplitLineOut.init)
        )
    }

    init(_ txn: HybridTransaction) {
        self.init(
            id: txn.id,
            date: txn.date,
            amount: Formatters.units(txn.amount),
            account_id: txn.accountId,
            account_name: txn.accountName,
            payee_id: txn.payeeId,
            payee_name: txn.payeeName,
            category_id: txn.categoryId,
            category_name: txn.categoryName,
            memo: txn.memo,
            cleared: txn.cleared.rawValue,
            approved: txn.approved,
            flag_color: txn.flagColor.flatMap { $0 == FlagColor.none ? nil : $0.rawValue },
            transfer_account_id: txn.transferAccountId,
            imported_payee: txn.importPayeeNameOriginal,
            parent_transaction_id: txn.parentTransactionId,
            subtransactions: []
        )
    }
}

extension SplitLineOut {
    init(_ sub: SubTransaction) {
        self.init(
            amount: Formatters.units(sub.amount),
            category_id: sub.categoryId,
            category_name: sub.categoryName,
            payee_id: sub.payeeId,
            payee_name: sub.payeeName,
            memo: sub.memo,
            transfer_account_id: sub.transferAccountId
        )
    }
}

extension TransactionListOut {
    init(_ rows: [TransactionDetail], truncated: Bool) {
        self.init(transactions: rows.map(TransactionOut.init), count: rows.count, truncated: truncated)
    }

    init(_ rows: [HybridTransaction], truncated: Bool) {
        self.init(transactions: rows.map(TransactionOut.init), count: rows.count, truncated: truncated)
    }
}

// MARK: - Shared args used by several tools

@Generable(description: "Identify one transaction")
struct TransactionIdArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Transaction ID")
    var transaction_id: String
}

@Generable(description: "Result of a delete")
struct DeletedOut: Sendable {
    @Guide(description: "ID of the deleted record")
    var id: String
}

// MARK: - Plans and accounts

@Generable(description: "A YNAB plan (budget)")
struct PlanOut: Sendable {
    var id: String
    var name: String
    var currency: String?
    var last_modified: String?
}

@Generable(description: "All plans")
struct PlanListOut: Sendable {
    var plans: [PlanOut]
    @Guide(description: "Plan used when a tool call omits plan_id")
    var default_plan_id: String
}

@Generable(description: "List accounts in a plan")
struct ListAccountsArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Include closed accounts (default false)")
    var include_closed: Bool?
}

@Generable(description: "An account. Balances are in currency units.")
struct AccountOut: Sendable {
    var id: String
    var name: String
    var type: String
    var on_budget: Bool
    var closed: Bool
    var balance: Double
    var cleared_balance: Double
    var uncleared_balance: Double
    var last_reconciled_at: String?
    @Guide(description: "True when the bank import connection is in an error state")
    var import_error: Bool
}

@Generable(description: "Accounts in a plan")
struct AccountListOut: Sendable {
    var accounts: [AccountOut]
}

extension AccountOut {
    init(_ account: Account) {
        self.init(
            id: account.id,
            name: account.name,
            type: account.type.rawValue,
            on_budget: account.onBudget,
            closed: account.closed,
            balance: Formatters.units(account.balance),
            cleared_balance: Formatters.units(account.clearedBalance),
            uncleared_balance: Formatters.units(account.unclearedBalance),
            last_reconciled_at: account.lastReconciledAt.map { "\($0)" },
            import_error: account.directImportInError == true
        )
    }
}
