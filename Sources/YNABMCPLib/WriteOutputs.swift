import FoundationModels

// `@Generable` inputs and outputs for the write tools. Property names are snake_case: they are the wire keys.

private let planIdGuide = "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs."

@Generable(description: "Create a transaction")
struct CreateTransactionArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Account ID (see list_accounts)")
    var account_id: String
    @Guide(description: "Transaction date (YYYY-MM-DD)")
    var date: String
    @Guide(description: "Amount in the plan's currency units, e.g. -42.50. Negative is an outflow (spending), positive is an inflow.")
    var amount: Double
    @Guide(description: "Payee name. YNAB matches an existing payee or creates one.")
    var payee_name: String?
    @Guide(description: "Make this a transfer to or from this account (the other side is created automatically). Mutually exclusive with payee_name.")
    var transfer_account_id: String?
    @Guide(description: "Category ID (see list_categories). Omit for splits and for transfers between on-budget accounts.")
    var category_id: String?
    @Guide(description: "Memo")
    var memo: String?
    var cleared: ClearedInput?
    @Guide(description: "Approved status (default true)")
    var approved: Bool?
    var flag_color: FlagColorInput?
    @Guide(description: "Split lines. Amounts must add up to the transaction amount. Each line has its own category (or transfer_account_id), and optionally a payee_name and memo.", .minimumCount(2))
    var subtransactions: [SplitLineArgs]?
}

@Generable(description: "Update one transaction")
struct UpdateTransactionArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Transaction ID")
    var transaction_id: String
    @Guide(description: "Move the transaction to this account")
    var account_id: String?
    @Guide(description: "Transaction date (YYYY-MM-DD)")
    var date: String?
    @Guide(description: "Amount in the plan's currency units, e.g. -42.50. Negative is an outflow (spending), positive is an inflow.")
    var amount: Double?
    @Guide(description: "Payee name")
    var payee_name: String?
    @Guide(description: "Make this a transfer to or from this account (the other side is created automatically). Mutually exclusive with payee_name.")
    var transfer_account_id: String?
    @Guide(description: "Category ID (see list_categories)")
    var category_id: String?
    @Guide(description: "Memo")
    var memo: String?
    var cleared: ClearedInput?
    @Guide(description: "Approved status")
    var approved: Bool?
    var flag_color: FlagColorInput?
    @Guide(description: "Split lines. Amounts must add up to the transaction amount. Each line has its own category (or transfer_account_id), and optionally a payee_name and memo.", .minimumCount(2))
    var subtransactions: [SplitLineArgs]?
}

@Generable(description: "Result of a bulk update")
struct BulkUpdateOut: Sendable {
    @Guide(description: "Number of transactions YNAB updated")
    var updated_count: Int
    @Guide(description: "Number of transactions the call asked to update")
    var requested_count: Int
    @Guide(description: "IDs that were requested but not returned as updated")
    var not_updated: [String]
    var transactions: [TransactionOut]
}

@Generable(description: "Rename a payee")
struct RenamePayeeArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Payee ID (see list_payees)")
    var payee_id: String
    @Guide(description: "New payee name (max 500 characters)")
    var name: String
}

@Generable(description: "A renamed payee")
struct RenamedPayeeOut: Sendable {
    var id: String
    var name: String
}

@Generable(description: "Set a category's assigned amount for a month")
struct SetCategoryAssignedArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Month as YYYY-MM-01 (first day of the month) or 'current'")
    var month: String
    @Guide(description: "Category ID (see list_categories)")
    var category_id: String
    @Guide(description: "Total amount to assign for the month, in currency units (e.g. 500.00)")
    var amount: Double
}

@Generable(description: "A category after its assigned amount changed. Amounts are in currency units.")
struct CategoryAssignedOut: Sendable {
    var category_id: String
    var category_name: String
    var month: String
    var assigned: Double
    var activity: Double
    var available: Double
}

@Generable(description: "Move assigned money from one category to another for a month")
struct MoveCategoryAssignedArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Month as YYYY-MM-01 (first day of the month) or 'current'")
    var month: String
    @Guide(description: "Category ID to take money from (see list_categories)")
    var from_category_id: String
    @Guide(description: "Category ID to move money to (see list_categories)")
    var to_category_id: String
    @Guide(description: "Amount to move, in currency units. Must be greater than zero.")
    var amount: Double
}

@Generable(description: "Both categories after a move. Amounts are in currency units.")
struct MoveCategoryAssignedOut: Sendable {
    var month: String
    @Guide(description: "Amount moved")
    var amount: Double
    var from: CategoryAssignedOut
    var to: CategoryAssignedOut
}
