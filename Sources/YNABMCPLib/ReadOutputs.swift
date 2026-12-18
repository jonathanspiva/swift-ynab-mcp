import FoundationModels
import SwiftYNAB

// `@Generable` inputs and outputs for the read and report tools (except the ones in SharedTypes.swift).
// Property names are snake_case on purpose: they are the JSON keys on the wire.

// MARK: - Inputs

@Generable(description: "Identify a plan")
struct PlanIdArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
}

@Generable(description: "List categories")
struct ListCategoriesArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Include hidden categories (default false)")
    var include_hidden: Bool?
}

@Generable(description: "Get one month")
struct MonthArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Month as YYYY-MM-01, or 'current'", .pattern(#/^(current|\d{4}-\d{2}-01)$/#))
    var month: String
}

@Generable(description: "Server-side transaction filter")
enum TransactionTypeInput: String, Sendable {
    case unapproved, uncategorized

    var ynab: TransactionType {
        switch self {
        case .unapproved: .unapproved
        case .uncategorized: .uncategorized
        }
    }
}

@Generable(description: "List transactions")
struct ListTransactionsArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Only this account")
    var account_id: String?
    @Guide(description: "Only include transactions on or after this date (YYYY-MM-DD)")
    var since_date: String?
    @Guide(description: "Only include transactions on or before this date (YYYY-MM-DD)")
    var until_date: String?
    @Guide(description: "Maximum rows to return, newest first (default 200)", .range(1...1000))
    var limit: Int?
    @Guide(description: "Days to look back when since_date is omitted (default 30)", .minimum(1))
    var days: Int?
    @Guide(description: "Server-side filter")
    var type: TransactionTypeInput?
    @Guide(description: "Only this category name (case-insensitive exact match)")
    var category_name: String?
    @Guide(description: "Leave out transfers between accounts (default false)")
    var exclude_transfers: Bool?
    @Guide(description: "Leave out YNAB's reconciliation balance adjustments (default false)")
    var exclude_reconciliation: Bool?
    @Guide(description: "Only transactions in on-budget accounts, leaving out tracking accounts (default false)")
    var on_budget_only: Bool?
    @Guide(description: "Order of the rows: date (newest first, the default) or amount (largest absolute amount first, to find the biggest transactions)")
    var sort_by: TransactionSortInput?
}

@Generable(description: "Order for transaction lists")
enum TransactionSortInput: String, Sendable {
    case date, amount
}

@Generable(description: "Identify one account")
struct AccountIdArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Account ID (see list_accounts)")
    var account_id: String
}

@Generable(description: "Transactions for one payee")
struct TransactionsByPayeeArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Payee ID (see list_payees)")
    var payee_id: String
    @Guide(description: "Only include transactions on or after this date (YYYY-MM-DD)")
    var since_date: String?
    @Guide(description: "Only include transactions on or before this date (YYYY-MM-DD)")
    var until_date: String?
    @Guide(description: "Maximum rows to return, newest first (default 200)", .range(1...1000))
    var limit: Int?
}

@Generable(description: "Transactions for one category")
struct TransactionsByCategoryArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Category ID (see list_categories)")
    var category_id: String
    @Guide(description: "Only include transactions on or after this date (YYYY-MM-DD)")
    var since_date: String?
    @Guide(description: "Only include transactions on or before this date (YYYY-MM-DD)")
    var until_date: String?
    @Guide(description: "Maximum rows to return, newest first (default 200)", .range(1...1000))
    var limit: Int?
}

@Generable(description: "List payees")
struct ListPayeesArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Only payees whose name contains this text (case-insensitive)")
    var name_contains: String?
    @Guide(description: "Maximum rows to return (default 300)", .range(1...1000))
    var limit: Int?
}

@Generable(description: "How to group a spending report")
enum SpendingGroupByInput: String, Sendable {
    case category
    case category_group
    case payee
    case month

    var grouping: ReportGrouping {
        switch self {
        case .category: .category
        case .category_group: .categoryGroup
        case .payee: .payee
        case .month: .month
        }
    }
}

@Generable(description: "Spending report options")
struct SpendingReportArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Start of the range, YYYY-MM-DD (default: first day of the current month)")
    var since_date: String?
    @Guide(description: "End of the range, YYYY-MM-DD (default: today)")
    var until_date: String?
    @Guide(description: "How to group (default category)")
    var group_by: SpendingGroupByInput?
    @Guide(description: "Only this account")
    var account_id: String?
    @Guide(description: "Maximum rows (default 50); the rest are summed into one line", .range(1...500))
    var limit: Int?
}

@Generable(description: "Monthly trends options")
struct MonthlyTrendsArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "First month as YYYY-MM-01 (default: 11 months before the current month)")
    var since_month: String?
    @Guide(description: "Last month as YYYY-MM-01 (default: the current month)")
    var until_month: String?
}

// MARK: - Outputs

@Generable(description: "A category with current-month amounts in currency units")
struct CategoryOut: Sendable {
    var id: String
    var name: String
    var hidden: Bool
    @Guide(description: "Amount assigned this month")
    var assigned: Double
    @Guide(description: "Spending this month (negative is an outflow)")
    var activity: Double
    @Guide(description: "Amount available")
    var available: Double
}

extension CategoryOut {
    init(_ cat: Category) {
        self.init(
            id: cat.id,
            name: cat.name,
            hidden: cat.hidden,
            assigned: Formatters.units(cat.budgeted),
            activity: Formatters.units(cat.activity),
            available: Formatters.units(cat.balance)
        )
    }
}

@Generable(description: "A category group and its categories")
struct CategoryGroupOut: Sendable {
    var id: String
    var name: String
    var hidden: Bool
    var categories: [CategoryOut]
}

@Generable(description: "Category groups")
struct CategoryListOut: Sendable {
    var category_groups: [CategoryGroupOut]
}

@Generable(description: "An open account in the plan summary")
struct SummaryAccountOut: Sendable {
    var id: String
    var name: String
    var on_budget: Bool
    @Guide(description: "Balance in currency units")
    var balance: Double
}

@Generable(description: "Plan overview")
struct PlanSummaryOut: Sendable {
    var accounts: [SummaryAccountOut]
    var category_groups: [CategoryGroupOut]
}

@Generable(description: "One month of the plan. Amounts are in currency units.")
struct MonthSummaryOut: Sendable {
    var month: String
    var income: Double
    var assigned: Double
    @Guide(description: "Spending in the month (negative is an outflow)")
    var activity: Double
    var ready_to_assign: Double
    @Guide(description: "Age of money in days")
    var age_of_money: Int?
    var note: String?
    var categories: [CategoryOut]
}

@Generable(description: "A payee")
struct PayeeOut: Sendable {
    var id: String
    var name: String
    @Guide(description: "True for transfer payees, which move money between accounts")
    var is_transfer: Bool
}

@Generable(description: "Payees, alphabetically")
struct PayeeListOut: Sendable {
    var payees: [PayeeOut]
    @Guide(description: "Number of payees that matched, before the limit")
    var total: Int
    @Guide(description: "True when more matched than were returned")
    var truncated: Bool
}

@Generable(description: "One row of a spending report. Amounts are in currency units.")
struct SpendingRowOut: Sendable {
    @Guide(description: "The group: category, category group, payee or YYYY-MM month")
    var group: String
    @Guide(description: "Total outflow (negative)")
    var outflow: Double
    @Guide(description: "Total inflow, such as refunds (positive)")
    var inflow: Double
    var net: Double
    @Guide(description: "Share of total spending, in percent. Absent for rows with net inflow.")
    var share_percent: Double?
    @Guide(description: "Number of transactions or split lines")
    var transactions: Int
}

@Generable(description: "Spending over a date range. Amounts are in currency units.")
struct SpendingReportOut: Sendable {
    var group_by: String
    var since_date: String
    var until_date: String?
    var total_outflow: Double
    var total_inflow: Double
    var total_net: Double
    @Guide(description: "Income to Ready to Assign in the range, reported separately from spending")
    var income: Double
    var rows: [SpendingRowOut]
    @Guide(description: "True when rows beyond the limit were summed into a final '(N more)' row")
    var truncated: Bool
}

@Generable(description: "One month of the trends report. Amounts are in currency units.")
struct TrendMonthOut: Sendable {
    @Guide(description: "YYYY-MM")
    var month: String
    var income: Double
    var assigned: Double
    @Guide(description: "Spending in the month (negative is an outflow)")
    var activity: Double
    @Guide(description: "Income plus activity")
    var net: Double
    var ready_to_assign: Double
    @Guide(description: "Age of money in days")
    var age_of_money: Int?
}

@Generable(description: "Month-by-month trends with averages")
struct MonthlyTrendsOut: Sendable {
    var since_month: String
    var until_month: String
    var months: [TrendMonthOut]
    var average_income: Double
    var average_activity: Double
    var average_net: Double
}
