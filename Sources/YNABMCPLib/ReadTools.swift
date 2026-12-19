import Foundation
import MCP
import FoundationModels
import SwiftYNAB

extension ToolHandlers {

    static let readOnlyAnnotations = MCP.Tool.Annotations(
        readOnlyHint: true,
        destructiveHint: false,
        idempotentHint: true,
        openWorldHint: false
    )

    /// Default and maximum rows returned by transaction list tools, to keep results inside
    /// MCP client output limits. Narrow the date range to see more.
    static let defaultTransactionLimit = 200
    static let maxTransactionLimit = 1000
    static let defaultPayeeLimit = 300
    static let maxPayeeLimit = 1000

    static let readSpecs: [ToolSpec] = [
        listPlans,
        listAccounts,
        getAccount,
        listCategories,
        getCategory,
        getPlanSummary,
        getMonthSummary,
        listTransactions,
        getTransaction,
        getTransactionsByPayee,
        getTransactionsByCategory,
        listPayees,
        listScheduledTransactions,
    ] + reportSpecs + recurringSpecs + coverageReadSpecs

    // MARK: - Plans

    static let listPlans = ToolSpec(
        name: "list_plans",
        title: "List plans",
        description: "List all YNAB plans (budgets) with names, IDs, and currency. Most tools default to the last-used plan, so this is only needed when working with more than one.",
        annotations: readOnlyAnnotations,
        input: NoInput.self,
        output: PlanListOut.self
    ) { _, runtime in
        let client = runtime.client
        let plans = try await client.listPlans()
        var lines: [String] = ["# YNAB Plans\n"]
        for plan in plans {
            let currency = plan.currencyFormat?.isoCode ?? "unknown currency"
            lines.append("- **\(plan.name)** (\(currency))")
            lines.append("  ID: `\(plan.id)`")
            if let lastModified = plan.lastModifiedOn {
                lines.append("  Last modified: \(lastModified)")
            }
        }
        lines.append("\nDefault plan for tool calls: `\(client.defaultPlanId)`")
        let data = PlanListOut(
            plans: plans.map {
                PlanOut(
                    id: $0.id,
                    name: $0.name,
                    currency: $0.currencyFormat?.isoCode,
                    last_modified: $0.lastModifiedOn.map { "\($0)" }
                )
            },
            default_plan_id: client.defaultPlanId
        )
        return ToolOutput(text: lines.joined(separator: "\n"), data: data)
    }

    static let getPlanSummary = ToolSpec(
        name: "get_plan_summary",
        title: "Plan summary",
        description: "Overview of a plan: open account balances plus every visible category with assigned, activity, and available amounts for the current month.",
        annotations: readOnlyAnnotations,
        input: PlanIdArgs.self,
        output: PlanSummaryOut.self
    ) { args, runtime in
        let client = runtime.client
        let planId = planId(args.plan_id, client: client)
        async let accountsTask = client.listAccounts(planId: planId)
        async let groupsTask = client.listCategories(planId: planId)
        let (accounts, groups) = try await (accountsTask, groupsTask)

        var lines: [String] = ["# Plan Summary\n", "## Accounts\n"]
        var accountRows: [SummaryAccountOut] = []
        for account in accounts where !account.deleted && !account.closed {
            let budget = account.onBudget ? "" : " (tracking)"
            lines.append("- **\(account.name)**\(budget): \(Formatters.money(account.balance, formatted: account.balanceFormatted))")
            accountRows.append(SummaryAccountOut(
                id: account.id,
                name: account.name,
                on_budget: account.onBudget,
                balance: Formatters.units(account.balance)
            ))
        }
        lines.append("\n## Categories (current month)\n")
        appendCategoryGroups(groups, to: &lines)
        let data = PlanSummaryOut(accounts: accountRows, category_groups: categoryGroupRows(groups))
        return ToolOutput(text: lines.joined(separator: "\n"), data: data)
    }

    // MARK: - Accounts

    static let listAccounts = ToolSpec(
        name: "list_accounts",
        title: "List accounts",
        description: "List accounts in a plan with IDs, type, balances, and on-budget status. Closed accounts are hidden unless include_closed is true.",
        annotations: readOnlyAnnotations,
        input: ListAccountsArgs.self,
        output: AccountListOut.self
    ) { args, runtime in
        let client = runtime.client
        let includeClosed = args.include_closed ?? false
        let accounts = try await client.listAccounts(planId: planId(args.plan_id, client: client))
            .filter { !$0.deleted && (includeClosed || !$0.closed) }

        var lines: [String] = ["# Accounts\n"]
        for account in accounts {
            let status = account.closed ? " (CLOSED)" : ""
            let balance = Formatters.money(account.balance, formatted: account.balanceFormatted)
            lines.append("- **\(account.name)**\(status): \(balance)")
            lines.append("  Type: \(account.type.rawValue) | On budget: \(account.onBudget ? "Yes" : "No")")
            let cleared = Formatters.money(account.clearedBalance, formatted: account.clearedBalanceFormatted)
            let uncleared = Formatters.money(account.unclearedBalance, formatted: account.unclearedBalanceFormatted)
            lines.append("  Cleared: \(cleared) | Uncleared: \(uncleared)")
            if let reconciled = account.lastReconciledAt {
                lines.append("  Last reconciled: \(reconciled)")
            }
            if account.directImportInError == true {
                lines.append("  Warning: bank import connection is in an error state")
            }
            lines.append("  ID: `\(account.id)`")
        }
        let data = AccountListOut(accounts: accounts.map(AccountOut.init))
        return ToolOutput(text: lines.joined(separator: "\n"), data: data)
    }

    static let getAccount = ToolSpec(
        name: "get_account",
        title: "Get account",
        description: "Details for one account: type, balances, on-budget status, last reconciliation and bank import state.",
        annotations: readOnlyAnnotations,
        input: AccountIdArgs.self,
        output: AccountOut.self
    ) { args, runtime in
        let client = runtime.client
        let account = try await client.getAccount(
            planId: planId(args.plan_id, client: client),
            accountId: try required(args.account_id, "account_id")
        )
        var lines: [String] = ["# \(account.name)\n"]
        lines.append("- **Type**: \(account.type.rawValue)")
        lines.append("- **On budget**: \(account.onBudget ? "Yes" : "No")\(account.closed ? " (CLOSED)" : "")")
        lines.append("- **Balance**: \(Formatters.money(account.balance, formatted: account.balanceFormatted))")
        lines.append("- **Cleared**: \(Formatters.money(account.clearedBalance, formatted: account.clearedBalanceFormatted))")
        lines.append("- **Uncleared**: \(Formatters.money(account.unclearedBalance, formatted: account.unclearedBalanceFormatted))")
        if let reconciled = account.lastReconciledAt {
            lines.append("- **Last reconciled**: \(reconciled)")
        }
        if account.directImportInError == true {
            lines.append("- **Warning**: bank import connection is in an error state")
        }
        lines.append("- **ID**: `\(account.id)`")
        return ToolOutput(text: lines.joined(separator: "\n"), data: AccountOut(account))
    }

    // MARK: - Categories

    static let listCategories = ToolSpec(
        name: "list_categories",
        title: "List categories",
        description: "List category groups and categories with IDs and current-month amounts. Use these IDs when creating or updating transactions.",
        annotations: readOnlyAnnotations,
        input: ListCategoriesArgs.self,
        output: CategoryListOut.self
    ) { args, runtime in
        let client = runtime.client
        let includeHidden = args.include_hidden ?? false
        let groups = try await client.listCategories(planId: planId(args.plan_id, client: client))

        var lines: [String] = ["# Categories\n"]
        appendCategoryGroups(groups, to: &lines, includeHidden: includeHidden, includeIds: true)
        let data = CategoryListOut(category_groups: categoryGroupRows(groups, includeHidden: includeHidden))
        return ToolOutput(text: lines.joined(separator: "\n"), data: data)
    }

    /// Structured twin of `appendCategoryGroups`: same visibility rules.
    static func categoryGroupRows(
        _ groups: [CategoryGroupWithCategories],
        includeHidden: Bool = false
    ) -> [CategoryGroupOut] {
        groups
            .filter { !$0.deleted && !$0.internal && (includeHidden || !$0.hidden) }
            .map { group in
                CategoryGroupOut(
                    id: group.id,
                    name: group.name,
                    hidden: group.hidden,
                    categories: group.categories
                        .filter { !$0.deleted && (includeHidden || !$0.hidden) }
                        .map(CategoryOut.init)
                )
            }
    }

    static func appendCategoryGroups(
        _ groups: [CategoryGroupWithCategories],
        to lines: inout [String],
        includeHidden: Bool = false,
        includeIds: Bool = false
    ) {
        for group in groups where !group.deleted && !group.internal && (includeHidden || !group.hidden) {
            lines.append("### \(group.name)")
            for cat in group.categories where !cat.deleted && (includeHidden || !cat.hidden) {
                let assigned = Formatters.money(cat.budgeted, formatted: cat.budgetedFormatted)
                let activity = Formatters.money(cat.activity, formatted: cat.activityFormatted)
                let available = Formatters.money(cat.balance, formatted: cat.balanceFormatted)
                let id = includeIds ? " `\(cat.id)`" : ""
                let hidden = cat.hidden ? " (hidden)" : ""
                lines.append("- **\(cat.name)**\(hidden)\(id): Assigned \(assigned) | Activity \(activity) | Available \(available)")
            }
            lines.append("")
        }
    }

    // MARK: - Months

    static let getMonthSummary = ToolSpec(
        name: "get_month_summary",
        title: "Month summary",
        description: "Income, assigned, activity, Ready to Assign, age of money, and a per-category breakdown for one month.",
        annotations: readOnlyAnnotations,
        input: MonthArgs.self,
        output: MonthSummaryOut.self
    ) { args, runtime in
        let client = runtime.client
        let month = try requireMonth(args.month)
        let detail = try await client.getMonth(planId: planId(args.plan_id, client: client), month: month)
        let esc = Formatters.escapeTableCell
        let money = Formatters.money

        var lines: [String] = ["# Month: \(detail.month)\n"]
        lines.append("- Income: \(money(detail.income, detail.incomeFormatted))")
        lines.append("- Assigned: \(money(detail.budgeted, detail.budgetedFormatted))")
        lines.append("- Activity: \(money(detail.activity, detail.activityFormatted))")
        lines.append("- Ready to Assign: \(money(detail.toBeBudgeted, detail.toBeBudgetedFormatted))")
        if let age = detail.ageOfMoney {
            lines.append("- Age of Money: \(age) days")
        }
        if let note = detail.note, !note.isEmpty {
            lines.append("- Note: \(note)")
        }
        lines.append("\n## Categories\n")
        lines.append("| Category | ID | Assigned | Activity | Available |")
        lines.append("|----------|----|----------|----------|-----------|")
        let visible = detail.categories.filter { !$0.deleted && !$0.hidden && !$0.internal }
        for cat in visible {
            let cells = [
                esc(cat.name),
                "`\(cat.id)`",
                money(cat.budgeted, cat.budgetedFormatted),
                money(cat.activity, cat.activityFormatted),
                money(cat.balance, cat.balanceFormatted),
            ]
            lines.append("| " + cells.joined(separator: " | ") + " |")
        }
        let data = MonthSummaryOut(
            month: detail.month,
            income: Formatters.units(detail.income),
            assigned: Formatters.units(detail.budgeted),
            activity: Formatters.units(detail.activity),
            ready_to_assign: Formatters.units(detail.toBeBudgeted),
            age_of_money: detail.ageOfMoney,
            note: detail.note.flatMap { $0.isEmpty ? nil : $0 },
            categories: visible.map(CategoryOut.init)
        )
        return ToolOutput(text: lines.joined(separator: "\n"), data: data)
    }

    // MARK: - Transactions

    static let listTransactions = ToolSpec(
        name: "list_transactions",
        title: "List transactions",
        description: "List transactions (newest first) with IDs, account, payee, category, amount, and status. Defaults to the last 30 days. Use type=unapproved or type=uncategorized to triage.",
        annotations: readOnlyAnnotations,
        input: ListTransactionsArgs.self,
        output: TransactionListOut.self
    ) { args, runtime in
        let client = runtime.client
        let days = args.days ?? 30
        guard days >= 1 else {
            throw YNABMCPError.invalidParameter("days", detail: "must be an integer of at least 1")
        }
        let since = try optionalDate(args.since_date, "since_date")
            ?? Calendar.current.date(byAdding: .day, value: -days, to: Date())
        let until = try optionalDate(args.until_date, "until_date")
        let limit = try boundedLimit(args.limit, default: defaultTransactionLimit, max: maxTransactionLimit)
        let categoryFilter = args.category_name?.lowercased()
        let planId = planId(args.plan_id, client: client)

        // Only look up accounts when the on-budget filter needs them.
        var onBudgetAccountIds: Set<String>?
        if args.on_budget_only == true {
            let accounts = try await client.listAccounts(planId: planId)
            onBudgetAccountIds = Set(accounts.filter { $0.onBudget && !$0.deleted }.map(\.id))
        }

        var transactions = try await client.listTransactions(
            planId: planId,
            accountId: args.account_id,
            query: TransactionQuery(sinceDate: since, untilDate: until, type: args.type?.ynab)
        ).filter { !$0.deleted }
        if let categoryFilter {
            transactions = transactions.filter { ($0.categoryName ?? "").lowercased() == categoryFilter }
        }
        transactions = filterTransactions(
            transactions,
            excludeTransfers: args.exclude_transfers ?? false,
            excludeReconciliation: args.exclude_reconciliation ?? false,
            onBudgetAccountIds: onBudgetAccountIds
        )

        let sortBy = args.sort_by ?? .date
        let range = describeRange(since: since, until: until)
        let (rows, note) = applyLimit(sortTransactions(transactions, by: sortBy), limit: limit, order: sortBy)
        let title = "# Transactions \(range)\n" + note
        return ToolOutput(
            text: Formatters.formatTransactionDetailTable(rows, title: title),
            data: TransactionListOut(rows, truncated: !note.isEmpty)
        )
    }

    /// Name YNAB gives the entries it creates when an account is reconciled.
    static let reconciliationPayeeName = "Reconciliation Balance Adjustment"

    static func filterTransactions(
        _ rows: [TransactionDetail],
        excludeTransfers: Bool,
        excludeReconciliation: Bool,
        onBudgetAccountIds: Set<String>?
    ) -> [TransactionDetail] {
        rows.filter { txn in
            if excludeTransfers && txn.transferAccountId != nil { return false }
            if excludeReconciliation && txn.payeeName == reconciliationPayeeName { return false }
            if let onBudgetAccountIds, !onBudgetAccountIds.contains(txn.accountId) { return false }
            return true
        }
    }

    static func sortTransactions(_ rows: [TransactionDetail], by order: TransactionSortInput) -> [TransactionDetail] {
        switch order {
        case .date:
            return rows.sorted { $0.date > $1.date }
        case .amount:
            // Largest absolute amount first; newest first among equal amounts.
            return rows.sorted { abs($0.amount) != abs($1.amount) ? abs($0.amount) > abs($1.amount) : $0.date > $1.date }
        }
    }

    static let getTransaction = ToolSpec(
        name: "get_transaction",
        title: "Get transaction",
        description: "Full details for one transaction, including account, payee and category IDs, flag, memo, and split lines.",
        annotations: readOnlyAnnotations,
        input: TransactionIdArgs.self,
        output: TransactionOut.self
    ) { args, runtime in
        let client = runtime.client
        let txn = try await client.getTransaction(
            planId: planId(args.plan_id, client: client),
            transactionId: try required(args.transaction_id, "transaction_id")
        )
        return ToolOutput(text: Formatters.formatTransactionDetail(txn), data: TransactionOut(txn))
    }

    static let getTransactionsByPayee = ToolSpec(
        name: "get_transactions_by_payee",
        title: "Transactions by payee",
        description: "Transaction history for one payee (newest first), optionally limited to a date range.",
        annotations: readOnlyAnnotations,
        input: TransactionsByPayeeArgs.self,
        output: TransactionListOut.self
    ) { args, runtime in
        let client = runtime.client
        let payeeId = try required(args.payee_id, "payee_id")
        let query = try hybridQuery(since: args.since_date, until: args.until_date)
        let limit = try boundedLimit(args.limit, default: defaultTransactionLimit, max: maxTransactionLimit)
        let transactions = try await client.transactionsByPayee(
            planId: planId(args.plan_id, client: client),
            payeeId: payeeId,
            query: query
        )
        return hybridResult(transactions, title: "Transactions for payee", query: query, limit: limit)
    }

    static let getTransactionsByCategory = ToolSpec(
        name: "get_transactions_by_category",
        title: "Transactions by category",
        description: "Transaction history for one category (newest first), optionally limited to a date range. Split lines in the category are included.",
        annotations: readOnlyAnnotations,
        input: TransactionsByCategoryArgs.self,
        output: TransactionListOut.self
    ) { args, runtime in
        let client = runtime.client
        let categoryId = try required(args.category_id, "category_id")
        let query = try hybridQuery(since: args.since_date, until: args.until_date)
        let limit = try boundedLimit(args.limit, default: defaultTransactionLimit, max: maxTransactionLimit)
        let transactions = try await client.transactionsByCategory(
            planId: planId(args.plan_id, client: client),
            categoryId: categoryId,
            query: query
        )
        return hybridResult(transactions, title: "Transactions for category", query: query, limit: limit)
    }

    static func hybridQuery(since: String?, until: String?) throws -> TransactionQuery {
        TransactionQuery(
            sinceDate: try optionalDate(since, "since_date"),
            untilDate: try optionalDate(until, "until_date")
        )
    }

    static func hybridResult(
        _ transactions: [HybridTransaction],
        title: String,
        query: TransactionQuery,
        limit: Int
    ) -> ToolOutput<TransactionListOut> {
        let active = transactions.filter { !$0.deleted }.sorted { $0.date > $1.date }
        let range = describeRange(since: query.sinceDate, until: query.untilDate)
        let (rows, note) = applyLimit(active, limit: limit)
        return ToolOutput(
            text: Formatters.formatHybridTransactionTable(rows, title: "# \(title) \(range)\n" + note),
            data: TransactionListOut(rows, truncated: !note.isEmpty)
        )
    }

    static func applyLimit<T>(_ rows: [T], limit: Int, order: TransactionSortInput = .date) -> ([T], String) {
        guard rows.count > limit else { return (rows, "") }
        let which = order == .amount ? "largest" : "newest"
        let note = "Showing the \(which) \(limit) of \(rows.count) transactions. Narrow the date range or raise `limit` to see more.\n"
        return (Array(rows.prefix(limit)), note)
    }

    static func describeRange(since: Date?, until: Date?) -> String {
        let format: (Date) -> String = isoDay
        switch (since, until) {
        case let (since?, until?): return "from \(format(since)) to \(format(until))"
        case let (since?, nil): return "since \(format(since))"
        case let (nil, until?): return "through \(format(until))"
        case (nil, nil): return "(all dates)"
        }
    }

    // MARK: - Payees

    static let listPayees = ToolSpec(
        name: "list_payees",
        title: "List payees",
        description: "List payees with IDs, alphabetically. Plans often have thousands of payees, so pass name_contains to find specific ones. Transfer payees (which move money between accounts) are marked.",
        annotations: readOnlyAnnotations,
        input: ListPayeesArgs.self,
        output: PayeeListOut.self
    ) { args, runtime in
        let client = runtime.client
        let filter = args.name_contains?.lowercased()
        let limit = try boundedLimit(args.limit, default: defaultPayeeLimit, max: maxPayeeLimit)
        let payees = try await client.listPayees(planId: planId(args.plan_id, client: client))
            .filter { !$0.deleted }
            .filter { filter == nil || $0.name.lowercased().contains(filter!) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let esc = Formatters.escapeTableCell

        var lines: [String] = ["# Payees\n"]
        if payees.count > limit {
            lines.append("Showing the first \(limit) of \(payees.count) payees. Use name_contains to narrow the list.\n")
        }
        lines += ["| Name | ID |", "|------|----|"]
        for payee in payees.prefix(limit) {
            let suffix = payee.transferAccountId != nil ? " (transfer)" : ""
            lines.append("| \(esc(payee.name))\(suffix) | `\(payee.id)` |")
        }
        lines.append("\nTotal: \(payees.count) payees")
        let data = PayeeListOut(
            payees: payees.prefix(limit).map {
                PayeeOut(id: $0.id, name: $0.name, is_transfer: $0.transferAccountId != nil)
            },
            total: payees.count,
            truncated: payees.count > limit
        )
        return ToolOutput(text: lines.joined(separator: "\n"), data: data)
    }
}
