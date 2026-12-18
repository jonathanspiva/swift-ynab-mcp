import Foundation
import FoundationModels
import MCP
import SwiftYNAB

/// What reconciling an account will do, computed before any write.
public struct ReconcilePlan: Equatable, Sendable {
    public var clearedBalance: Int
    public var statementBalance: Int
    /// IDs of cleared (not yet reconciled) transactions that will be locked.
    public var transactionIds: [String]

    /// Amount of the balance adjustment needed so the cleared balance matches the statement.
    public var adjustment: Int { statementBalance - clearedBalance }

    public init(clearedBalance: Int, statementBalance: Int, transactions: [TransactionDetail]) {
        self.clearedBalance = clearedBalance
        self.statementBalance = statementBalance
        self.transactionIds = transactions
            .filter { !$0.deleted && $0.cleared == .cleared }
            .map(\.id)
    }
}

@Generable(description: "Account type. checking, savings, cash and creditCard are on budget; otherAsset and otherLiability are tracking accounts.")
enum AccountTypeInput: String, Sendable, CaseIterable {
    case checking, savings, cash, creditCard, otherAsset, otherLiability
}

@Generable(description: "Create an unlinked account")
struct CreateAccountArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Account name")
    var name: String
    @Guide(description: "Account type")
    var type: AccountTypeInput
    @Guide(description: "Starting balance in currency units (negative for credit cards and liabilities)")
    var balance: Double
}

@Generable(description: "The account that was created")
struct AccountCreatedOut: Sendable {
    var id: String
    var name: String
    var type: String
    var on_budget: Bool
    @Guide(description: "Starting balance in currency units")
    var balance: Double
}

@Generable(description: "Reconcile an account against a statement balance")
struct ReconcileAccountArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Account ID (see list_accounts)")
    var account_id: String
    @Guide(description: "The account's actual balance per the bank statement or current value, in currency units (negative for debt)")
    var statement_balance: Double
    @Guide(description: "Date for the adjustment transaction (default today) (YYYY-MM-DD)")
    var date: String?
    @Guide(description: "Category for the adjustment. Defaults to Inflow: Ready to Assign on budget accounts and none on tracking accounts.")
    var adjustment_category_id: String?
    @Guide(description: "Only report what would change (default false)")
    var dry_run: Bool?
}

@Generable(description: "Result of reconciling an account (or a preview of it). Balances are in currency units.")
struct ReconcileOut: Sendable {
    var account_id: String
    var account_name: String
    var dry_run: Bool
    var cleared_balance: Double
    var statement_balance: Double
    @Guide(description: "Statement balance minus cleared balance; 0 when nothing is needed")
    var adjustment: Double
    @Guide(description: "Uncleared balance, which is left alone")
    var uncleared_balance: Double
    @Guide(description: "Number of cleared transactions that will be (or were) locked")
    var transactions_to_lock: Int
    @Guide(description: "ID of the adjustment transaction, when one was created")
    var adjustment_transaction_id: String?
    @Guide(description: "Number of transactions actually locked, when not a dry run")
    var locked_count: Int?
}

extension ToolHandlers {

    static let reconciliationPayee = "Reconciliation Balance Adjustment"

    static let createAccount = ToolSpec(
        name: "create_account",
        title: "Create account",
        description: "Create an unlinked account. checking, savings, cash, and creditCard are on budget; otherAsset and otherLiability are tracking accounts (vehicles, investments, loans). Balance is the starting balance (negative for debt).",
        annotations: createAnnotations,
        input: CreateAccountArgs.self,
        output: AccountCreatedOut.self
    ) { args, runtime in
        let client = runtime.client
        let name = try required(args.name, "name")
        guard let type = SaveAccountType(rawValue: args.type.rawValue) else {
            throw YNABMCPError.invalidParameter("type", detail: "'\(args.type.rawValue)' is not one of \(AccountTypeInput.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        let account = try await client.createAccount(
            planId: planId(args.plan_id, client: client),
            name: name,
            type: type,
            balance: Formatters.milliunits(from: args.balance)
        )
        let lines = [
            "# Account Created\n",
            "- **Name**: \(account.name)",
            "- **Type**: \(account.type.rawValue) (\(account.onBudget ? "on budget" : "tracking"))",
            "- **Balance**: \(Formatters.money(account.balance, formatted: account.balanceFormatted))",
            "- **ID**: `\(account.id)`",
        ]
        let data = AccountCreatedOut(
            id: account.id, name: account.name, type: account.type.rawValue,
            on_budget: account.onBudget, balance: Formatters.units(account.balance)
        )
        return ToolOutput(text: lines.joined(separator: "\n"), data: data)
    }

    static let reconcileAccount = ToolSpec(
        name: "reconcile_account",
        title: "Reconcile account",
        description: "Reconcile an account against a statement balance, like YNAB's Reconcile button: if the cleared balance differs, add a cleared '\(reconciliationPayee)' for the difference, then mark every cleared transaction reconciled. Also the way to update a tracking account's value (e.g. an HSA or a vehicle). Run with dry_run=true first and confirm with the user. Uses up to 5 API requests.",
        annotations: createAnnotations,
        input: ReconcileAccountArgs.self,
        output: ReconcileOut.self
    ) { args, runtime in
        let client = runtime.client
        let planId = planId(args.plan_id, client: client)
        let accountId = try required(args.account_id, "account_id")
        let statement = Formatters.milliunits(from: args.statement_balance)
        let date = args.date == nil ? isoDay(Date()) : try requireDate(args.date, "date")
        let dryRun = args.dry_run ?? false

        let account = try await client.getAccount(planId: planId, accountId: accountId)
        let transactions = try await client.listTransactions(planId: planId, accountId: accountId, query: TransactionQuery())
        let plan = ReconcilePlan(clearedBalance: account.clearedBalance, statementBalance: statement, transactions: transactions)

        let money = { (value: Int) in Formatters.money(value) }
        var lines = [
            dryRun ? "# Reconcile Preview: \(account.name)\n" : "# Reconciled: \(account.name)\n",
            "- **Cleared balance in YNAB**: \(money(plan.clearedBalance))",
            "- **Statement balance**: \(money(plan.statementBalance))",
            "- **Adjustment**: \(plan.adjustment == 0 ? "none needed" : money(plan.adjustment))",
            "- **Cleared transactions to lock**: \(plan.transactionIds.count)",
        ]
        if account.unclearedBalance != 0 {
            lines.append("- **Uncleared (left alone)**: \(money(account.unclearedBalance))")
        }
        var data = ReconcileOut(
            account_id: accountId,
            account_name: account.name,
            dry_run: dryRun,
            cleared_balance: Formatters.units(plan.clearedBalance),
            statement_balance: Formatters.units(plan.statementBalance),
            adjustment: Formatters.units(plan.adjustment),
            uncleared_balance: Formatters.units(account.unclearedBalance),
            transactions_to_lock: plan.transactionIds.count,
            adjustment_transaction_id: nil,
            locked_count: nil
        )
        if dryRun {
            lines.append("\nDry run: nothing was changed.")
            return ToolOutput(text: lines.joined(separator: "\n"), data: data)
        }

        if plan.adjustment != 0 {
            var categoryId = args.adjustment_category_id
            if categoryId == nil && account.onBudget {
                categoryId = try await readyToAssignCategoryId(planId: planId, client: client)
            }
            let adjustment = NewTransaction(
                accountId: accountId,
                date: date,
                amount: Int64(plan.adjustment),
                payeeId: nil,
                payeeName: reconciliationPayee,
                categoryId: categoryId,
                memo: "Entered automatically by reconcile_account",
                cleared: .reconciled,
                approved: true,
                flagColor: nil,
                subtransactions: nil,
                importId: nil
            )
            let created = try await client.createTransaction(planId: planId, transaction: adjustment)
            lines.append("- **Adjustment transaction**: `\(created.id)`")
            data.adjustment_transaction_id = created.id
        }
        if !plan.transactionIds.isEmpty {
            let updates = plan.transactionIds.map { id in
                SaveTransactionWithIdOrImportId(
                    id: id, importId: nil, accountId: nil, date: nil, amount: nil,
                    payeeId: nil, payeeName: nil, categoryId: nil, memo: nil,
                    cleared: .reconciled, approved: nil, flagColor: nil, subtransactions: nil
                )
            }
            let updated = try await client.updateTransactions(planId: planId, transactions: updates)
            lines.append("- **Locked**: \(updated.count) of \(plan.transactionIds.count) transactions")
            data.locked_count = updated.count
        }
        return ToolOutput(text: lines.joined(separator: "\n"), data: data)
    }

    /// The internal "Inflow: Ready to Assign" category, where YNAB books income and adjustments.
    static func readyToAssignCategoryId(planId: String, client: YNABClient) async throws -> String {
        let groups = try await client.listCategories(planId: planId)
        let category = groups
            .filter { $0.internal && !$0.deleted }
            .flatMap(\.categories)
            .first { $0.name.lowercased().hasPrefix("inflow") && !$0.deleted }
        guard let category else {
            throw YNABMCPError.unexpectedResponse("could not find the Inflow: Ready to Assign category; pass adjustment_category_id")
        }
        return category.id
    }
}
