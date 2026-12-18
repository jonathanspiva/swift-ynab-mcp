import Foundation
import FoundationModels
import MCP
import SwiftYNAB

/// Requested edits to a scheduled transaction. nil means "keep the current value".
public struct ScheduledChanges: Equatable, Sendable {
    public var accountId: String?
    public var date: String?
    public var amount: Int?
    public var frequency: ScheduledTransactionFrequency?
    public var payeeId: String?
    public var payeeName: String?
    public var categoryId: String?
    public var memo: String?
    public var flagColor: FlagColor?

    public var isEmpty: Bool { self == ScheduledChanges() }

    public init(
        accountId: String? = nil,
        date: String? = nil,
        amount: Int? = nil,
        frequency: ScheduledTransactionFrequency? = nil,
        payeeId: String? = nil,
        payeeName: String? = nil,
        categoryId: String? = nil,
        memo: String? = nil,
        flagColor: FlagColor? = nil
    ) {
        self.accountId = accountId
        self.date = date
        self.amount = amount
        self.frequency = frequency
        self.payeeId = payeeId
        self.payeeName = payeeName
        self.categoryId = categoryId
        self.memo = memo
        self.flagColor = flagColor
    }

    /// YNAB's update replaces the whole scheduled transaction, so start from the current values.
    /// A new payee (name or transfer) replaces the old payee entirely.
    public func applied(to current: ScheduledTransactionDetail) -> SaveScheduledTransaction {
        let newPayee = payeeId != nil || payeeName != nil
        return SaveScheduledTransaction(
            accountId: accountId ?? current.accountId,
            date: date ?? current.dateNext,
            amount: amount ?? current.amount,
            payeeId: newPayee ? payeeId : current.payeeId,
            payeeName: newPayee ? payeeName : nil,
            categoryId: categoryId ?? current.categoryId,
            memo: memo ?? current.memo,
            flagColor: flagColor ?? current.flagColor,
            frequency: frequency ?? current.frequency
        )
    }
}

@Generable(description: "How often a scheduled transaction repeats ('never' for a one-time future transaction)")
enum ScheduledFrequencyInput: String, Sendable, CaseIterable {
    case never, daily, weekly, everyOtherWeek, twiceAMonth, every4Weeks, monthly
    case everyOtherMonth, every3Months, every4Months, twiceAYear, yearly, everyOtherYear

    var ynab: ScheduledTransactionFrequency {
        // Raw values match YNAB's names exactly.
        ScheduledTransactionFrequency(rawValue: rawValue) ?? .never
    }
}

@Generable(description: "Schedule a future or recurring transaction")
struct CreateScheduledArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Account ID (see list_accounts)")
    var account_id: String
    @Guide(description: "First date it occurs (today or later, within 5 years) (YYYY-MM-DD)")
    var date: String
    @Guide(description: "Amount in the plan's currency units, e.g. -42.50. Negative is an outflow (spending), positive is an inflow.")
    var amount: Double
    @Guide(description: "How often it repeats ('never' for a one-time future transaction)")
    var frequency: ScheduledFrequencyInput
    @Guide(description: "Payee name")
    var payee_name: String?
    @Guide(description: "Make this a transfer to or from this account (the other side is created automatically). Mutually exclusive with payee_name.")
    var transfer_account_id: String?
    @Guide(description: "Category ID (see list_categories)")
    var category_id: String?
    @Guide(description: "Memo")
    var memo: String?
    @Guide(description: "Flag color, or 'none' to clear the flag")
    var flag_color: FlagColorInput?
}

@Generable(description: "Change a scheduled transaction; only the fields passed change")
struct UpdateScheduledArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Scheduled transaction ID (see list_scheduled_transactions)")
    var scheduled_transaction_id: String
    @Guide(description: "Move to this account")
    var account_id: String?
    @Guide(description: "Next date it occurs (today or later, within 5 years) (YYYY-MM-DD)")
    var date: String?
    @Guide(description: "Amount in the plan's currency units, e.g. -42.50. Negative is an outflow (spending), positive is an inflow.")
    var amount: Double?
    @Guide(description: "How often it repeats ('never' for a one-time future transaction)")
    var frequency: ScheduledFrequencyInput?
    @Guide(description: "Payee name")
    var payee_name: String?
    @Guide(description: "Make this a transfer to or from this account (the other side is created automatically). Mutually exclusive with payee_name.")
    var transfer_account_id: String?
    @Guide(description: "Category ID (see list_categories)")
    var category_id: String?
    @Guide(description: "Memo")
    var memo: String?
    @Guide(description: "Flag color, or 'none' to clear the flag")
    var flag_color: FlagColorInput?
}

@Generable(description: "Delete a scheduled transaction")
struct DeleteScheduledArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Scheduled transaction ID (see list_scheduled_transactions)")
    var scheduled_transaction_id: String
}

@Generable(description: "List scheduled transactions")
struct ListScheduledArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
}

@Generable(description: "A scheduled (recurring or future) transaction. Amounts are in currency units; negative is an outflow.")
struct ScheduledOut: Sendable {
    var id: String
    @Guide(description: "Next date it occurs (YYYY-MM-DD)")
    var date_next: String
    @Guide(description: "never, daily, weekly, everyOtherWeek, twiceAMonth, every4Weeks, monthly, everyOtherMonth, every3Months, every4Months, twiceAYear, yearly or everyOtherYear")
    var frequency: String
    var amount: Double
    var account_id: String
    var account_name: String
    var payee_id: String?
    var payee_name: String?
    var category_id: String?
    var category_name: String?
    var memo: String?
    var flag_color: String?
    var transfer_account_id: String?
}

@Generable(description: "Scheduled transactions in a plan")
struct ScheduledListOut: Sendable {
    var scheduled_transactions: [ScheduledOut]
    @Guide(description: "Number of scheduled transactions returned")
    var count: Int
}

extension ScheduledOut {
    init(_ txn: ScheduledTransactionDetail) {
        self.init(
            id: txn.id,
            date_next: txn.dateNext,
            frequency: txn.frequency.rawValue,
            amount: Formatters.units(txn.amount),
            account_id: txn.accountId,
            account_name: txn.accountName,
            payee_id: txn.payeeId,
            payee_name: txn.payeeName,
            category_id: txn.categoryId,
            category_name: txn.categoryName,
            memo: txn.memo,
            flag_color: txn.flagColor.flatMap { $0 == FlagColor.none ? nil : $0.rawValue },
            transfer_account_id: txn.transferAccountId
        )
    }
}

extension ToolHandlers {

    static let scheduledSpecs: [ToolSpec] = [
        createScheduledTransaction,
        updateScheduledTransaction,
        deleteScheduledTransaction,
    ]

    /// A transfer sets the payee itself, so it can't be combined with payee_name.
    static func scheduledTransferAccount(id: String?, payeeName: String?) throws -> String? {
        guard let id, !id.isEmpty else { return nil }
        if payeeName != nil {
            throw YNABMCPError.invalidParameter(
                "transfer_account_id", detail: "a transfer sets the payee itself; don't also pass payee_name"
            )
        }
        return id
    }

    static let createScheduledTransaction = ToolSpec(
        name: "create_scheduled_transaction",
        title: "Create scheduled transaction",
        description: "Schedule a future or recurring transaction (a bill, paycheck, or transfer). Amount is negative for spending. Pass transfer_account_id for a recurring transfer. The date must be today or later and within 5 years.",
        annotations: createAnnotations,
        input: CreateScheduledArgs.self,
        output: ScheduledOut.self
    ) { args, runtime in
        let client = runtime.client
        let planId = planId(args.plan_id, client: client)
        let accountId = try required(args.account_id, "account_id")
        let date = try requireDate(args.date, "date")
        let transferAccountId = try scheduledTransferAccount(id: args.transfer_account_id, payeeName: args.payee_name)
        var payeeId: String?
        if let transferAccountId {
            payeeId = try await transferPayeeIds(for: [transferAccountId], planId: planId, client: client)[transferAccountId]
        }
        let created = try await client.createScheduledTransaction(
            planId: planId,
            transaction: SaveScheduledTransaction(
                accountId: accountId,
                date: date,
                amount: Formatters.milliunits(from: args.amount),
                payeeId: payeeId,
                payeeName: args.payee_name,
                categoryId: args.category_id,
                memo: args.memo,
                flagColor: args.flag_color?.ynab,
                frequency: args.frequency.ynab
            )
        )
        return ToolOutput(
            text: Formatters.formatScheduledDetail(created, heading: "Scheduled Transaction Created"),
            data: ScheduledOut(created)
        )
    }

    static let updateScheduledTransaction = ToolSpec(
        name: "update_scheduled_transaction",
        title: "Update scheduled transaction",
        description: "Change a scheduled transaction. Only the fields you pass change; the rest are kept (this reads the current version first, so it costs 2 requests, 3 with a transfer). Scheduled splits can't be edited through the API.",
        annotations: updateAnnotations,
        input: UpdateScheduledArgs.self,
        output: ScheduledOut.self
    ) { args, runtime in
        let client = runtime.client
        let planId = planId(args.plan_id, client: client)
        let id = try required(args.scheduled_transaction_id, "scheduled_transaction_id")
        var changes = ScheduledChanges(
            accountId: args.account_id,
            date: try args.date.map { try requireDate($0, "date") },
            amount: args.amount.map(Formatters.milliunits),
            frequency: args.frequency?.ynab,
            payeeName: args.payee_name,
            categoryId: args.category_id,
            memo: args.memo,
            flagColor: args.flag_color?.ynab
        )
        let transferAccountId = try scheduledTransferAccount(id: args.transfer_account_id, payeeName: args.payee_name)
        guard !changes.isEmpty || transferAccountId != nil else {
            throw YNABMCPError.invalidParameter("update_scheduled_transaction", detail: "pass at least one field to change")
        }

        let current = try await client.getScheduledTransaction(planId: planId, id: id)
        guard current.subtransactions.allSatisfy(\.deleted) else {
            throw YNABMCPError.invalidParameter(
                "scheduled_transaction_id",
                detail: "this is a scheduled split; the API would drop its lines. Edit it in the YNAB app, or delete and recreate it."
            )
        }
        if let transferAccountId {
            changes.payeeId = try await transferPayeeIds(for: [transferAccountId], planId: planId, client: client)[transferAccountId]
        }
        let updated = try await client.updateScheduledTransaction(
            planId: planId,
            id: id,
            transaction: changes.applied(to: current)
        )
        return ToolOutput(
            text: Formatters.formatScheduledDetail(updated, heading: "Scheduled Transaction Updated"),
            data: ScheduledOut(updated)
        )
    }

    static let deleteScheduledTransaction = ToolSpec(
        name: "delete_scheduled_transaction",
        title: "Delete scheduled transaction",
        description: "Delete a scheduled transaction so it stops recurring. Transactions it already entered are not affected. Confirm with the user first.",
        annotations: deleteAnnotations,
        input: DeleteScheduledArgs.self,
        output: DeletedOut.self
    ) { args, runtime in
        let client = runtime.client
        let id = try required(args.scheduled_transaction_id, "scheduled_transaction_id")
        let planId = planId(args.plan_id, client: client)
        guard await runtime.confirm("Delete scheduled transaction \(id)? It will stop recurring.") != .declined else {
            throw YNABMCPError.declinedByUser(action: "Deleting scheduled transaction \(id)")
        }
        let deleted = try await client.deleteScheduledTransaction(planId: planId, id: id)
        return ToolOutput(
            text: Formatters.formatScheduledDetail(deleted, heading: "Scheduled Transaction Deleted"),
            data: DeletedOut(id: id)
        )
    }

    static let listScheduledTransactions = ToolSpec(
        name: "list_scheduled_transactions",
        title: "List scheduled transactions",
        description: "List scheduled (recurring and future) transactions with payee, amount, frequency, next date, account, and category.",
        annotations: readOnlyAnnotations,
        input: ListScheduledArgs.self,
        output: ScheduledListOut.self
    ) { args, runtime in
        let client = runtime.client
        let scheduled = try await client.listScheduledTransactions(planId: planId(args.plan_id, client: client))
            .filter { !$0.deleted }
            .sorted { $0.dateNext < $1.dateNext }
        let esc = Formatters.escapeTableCell

        var lines: [String] = ["# Scheduled Transactions\n"]
        if scheduled.isEmpty {
            lines.append("No scheduled transactions found.")
        } else {
            lines.append("| ID | Next Date | Frequency | Payee | Amount | Account | Category |")
            lines.append("|----|-----------|-----------|-------|--------|---------|----------|")
            for txn in scheduled {
                let cells = [
                    "`\(txn.id)`",
                    txn.dateNext,
                    txn.frequency.rawValue,
                    esc(txn.payeeName ?? "-"),
                    Formatters.money(txn.amount, formatted: txn.amountFormatted),
                    esc(txn.accountName),
                    esc(txn.categoryName ?? "-"),
                ]
                lines.append("| " + cells.joined(separator: " | ") + " |")
            }
        }
        lines.append("\nTotal: \(scheduled.count) scheduled transactions")
        return ToolOutput(
            text: lines.joined(separator: "\n"),
            data: ScheduledListOut(scheduled_transactions: scheduled.map(ScheduledOut.init), count: scheduled.count)
        )
    }
}

extension Formatters {
    public static func formatScheduledDetail(_ txn: ScheduledTransactionDetail, heading: String) -> String {
        var lines = ["# \(heading)\n"]
        lines.append("- **ID**: `\(txn.id)`")
        lines.append("- **Amount**: \(money(txn.amount, formatted: txn.amountFormatted))")
        lines.append("- **Frequency**: \(txn.frequency.rawValue)")
        lines.append("- **Next date**: \(txn.dateNext)")
        lines.append("- **Account**: \(txn.accountName)")
        if let payee = txn.payeeName {
            lines.append("- **Payee**: \(payee)")
        }
        if let category = txn.categoryName {
            lines.append("- **Category**: \(category)")
        }
        if let memo = txn.memo, !memo.isEmpty {
            lines.append("- **Memo**: \(memo)")
        }
        if let flagColor = txn.flagColor, flagColor != .none {
            lines.append("- **Flag**: \(flagColor.rawValue)")
        }
        let parts = txn.subtransactions.filter { !$0.deleted }
        if !parts.isEmpty {
            lines.append("\n## Split\n")
            for sub in parts {
                lines.append("- \(money(sub.amount, formatted: sub.amountFormatted)): \(sub.categoryName ?? "-")")
            }
        }
        return lines.joined(separator: "\n")
    }
}
