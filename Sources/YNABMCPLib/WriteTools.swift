import Foundation
import MCP
import FoundationModels
import SwiftYNAB

extension ToolHandlers {

    /// Creates new data; calling twice creates two records.
    static let createAnnotations = MCP.Tool.Annotations(
        readOnlyHint: false,
        destructiveHint: false,
        idempotentHint: false,
        openWorldHint: false
    )

    /// Sets fields to given values; repeating the same call has no further effect.
    static let updateAnnotations = MCP.Tool.Annotations(
        readOnlyHint: false,
        destructiveHint: false,
        idempotentHint: true,
        openWorldHint: false
    )

    /// Removes data that can't be restored through the API.
    static let deleteAnnotations = MCP.Tool.Annotations(
        readOnlyHint: false,
        destructiveHint: true,
        idempotentHint: true,
        openWorldHint: false
    )

    static let writeSpecs: [ToolSpec] = [
        createTransaction,
        updateTransaction,
        bulkUpdateTransactions,
        deleteTransaction,
        renamePayee,
        mergePayees,
        setCategoryAssigned,
        createAccount,
        reconcileAccount,
    ] + scheduledSpecs

    static let deleteTransaction = ToolSpec(
        name: "delete_transaction",
        title: "Delete transaction",
        description: "Permanently delete one transaction (and its split lines). Deleting one side of a transfer deletes both sides. Confirm with the user first; this can't be undone through the API.",
        annotations: deleteAnnotations,
        input: TransactionIdArgs.self,
        output: DeletedOut.self
    ) { args, runtime in
        let client = runtime.client
        let transactionId = try required(args.transaction_id, "transaction_id")
        let planId = planId(args.plan_id, client: client)
        guard await runtime.confirm("Permanently delete transaction \(transactionId)? This can't be undone.") != .declined else {
            throw YNABMCPError.declinedByUser(action: "Deleting transaction \(transactionId)")
        }
        let deleted = try await client.deleteTransaction(planId: planId, transactionId: transactionId)
        let data = DeletedOut(id: transactionId)
        guard let deleted else {
            return ToolOutput(text: "# Transaction Deleted\n\n- **ID**: `\(transactionId)`", data: data)
        }
        return ToolOutput(text: Formatters.formatTransactionDetail(deleted, heading: "Transaction Deleted"), data: data)
    }

    // MARK: - Transactions

    static let createTransaction = ToolSpec(
        name: "create_transaction",
        title: "Create transaction",
        description: "Create a transaction. Amount is in currency units (negative for spending). New transactions are approved unless approved=false. For a transfer, pass transfer_account_id (amount is from account_id's side: negative moves money out of it). For a split, pass subtransactions.",
        annotations: createAnnotations,
        input: CreateTransactionArgs.self,
        output: TransactionOut.self
    ) { args, runtime in
        let client = runtime.client
        let planId = planId(args.plan_id, client: client)
        let amount = Formatters.milliunits(from: args.amount)
        let transferAccountId = try transferAccount(args.transfer_account_id, payeeName: args.payee_name)
        let splitLines = try splitLines(from: args.subtransactions)
        if let splitLines {
            try validateSplitTotal(splitLines, total: amount)
        }
        let accountId = try required(args.account_id, "account_id")
        let date = try requireDate(args.date, "date")
        let transferPayees = try await transferPayeeIds(
            for: [transferAccountId].compactMap { $0 } + (splitLines ?? []).compactMap(\.transferAccountId),
            planId: planId,
            client: client
        )

        let transaction = NewTransaction(
            accountId: accountId,
            date: date,
            amount: Int64(amount),
            payeeId: transferAccountId.flatMap { transferPayees[$0] },
            payeeName: args.payee_name,
            categoryId: args.category_id,
            memo: args.memo,
            cleared: args.cleared?.ynab ?? .uncleared,
            approved: args.approved ?? true,
            flagColor: args.flag_color?.ynab,
            subtransactions: splitLines.map { saveSubtransactions($0, transferPayees: transferPayees) },
            importId: nil
        )
        let created = try await client.createTransaction(planId: planId, transaction: transaction)
        return ToolOutput(
            text: Formatters.formatTransactionDetail(created, heading: "Transaction Created"),
            data: TransactionOut(created)
        )
    }

    static let updateTransaction = ToolSpec(
        name: "update_transaction",
        title: "Update transaction",
        description: "Update one transaction. Only the fields you pass are changed. Amount is in currency units (negative for spending). Pass transfer_account_id to turn it into a transfer (YNAB creates the other side; delete any duplicate already imported there). Pass subtransactions to split a transaction that isn't already split; YNAB does not allow editing the lines of an existing split.",
        annotations: updateAnnotations,
        input: UpdateTransactionArgs.self,
        output: TransactionOut.self
    ) { args, runtime in
        let client = runtime.client
        let planId = planId(args.plan_id, client: client)
        let transactionId = try required(args.transaction_id, "transaction_id")
        let date = try args.date.map { try requireDate($0, "date") }
        let amount = args.amount.map { Formatters.milliunits(from: $0) }
        let transferAccountId = try transferAccount(args.transfer_account_id, payeeName: args.payee_name)
        let splitLines = try splitLines(from: args.subtransactions)

        var changes = ExistingTransaction(
            accountId: args.account_id,
            date: date,
            amount: amount.map(Int64.init),
            payeeId: nil,
            payeeName: args.payee_name,
            categoryId: args.category_id,
            memo: args.memo,
            cleared: args.cleared?.ynab,
            approved: args.approved,
            flagColor: args.flag_color?.ynab,
            subtransactions: nil
        )
        guard changes.hasChanges || transferAccountId != nil || splitLines != nil else {
            throw YNABMCPError.invalidParameter("update_transaction", detail: "pass at least one field to change")
        }

        if let splitLines {
            // Validate against the new amount, or the current one if the amount isn't changing.
            let total: Int
            if let amount {
                total = amount
            } else {
                total = try await client.getTransaction(planId: planId, transactionId: transactionId).amount
            }
            try validateSplitTotal(splitLines, total: total)
        }
        let transferPayees = try await transferPayeeIds(
            for: [transferAccountId].compactMap { $0 } + (splitLines ?? []).compactMap(\.transferAccountId),
            planId: planId,
            client: client
        )
        changes = ExistingTransaction(
            accountId: changes.accountId,
            date: changes.date,
            amount: changes.amount,
            payeeId: transferAccountId.flatMap { transferPayees[$0] },
            payeeName: changes.payeeName,
            categoryId: changes.categoryId,
            memo: changes.memo,
            cleared: changes.cleared,
            approved: changes.approved,
            flagColor: changes.flagColor,
            subtransactions: splitLines.map { saveSubtransactions($0, transferPayees: transferPayees) }
        )
        let updated = try await client.updateTransaction(
            planId: planId,
            transactionId: transactionId,
            transaction: changes
        )
        return ToolOutput(
            text: Formatters.formatTransactionDetail(updated, heading: "Transaction Updated"),
            data: TransactionOut(updated)
        )
    }

    static let bulkUpdateTransactions = ToolSpec(
        name: "bulk_update_transactions",
        title: "Bulk update transactions",
        description: "Update many transactions in one API call. Fields at the top level apply to every ID in transaction_ids. To give each transaction its own changes (e.g. a cleaned-up payee_name and a location memo per transaction), pass updates: a list of {transaction_id, ...fields}; these override the top-level fields. The two can be combined.",
        annotations: updateAnnotations,
        input: BulkUpdateArgs.self,
        output: BulkUpdateOut.self
    ) { args, runtime in
        let client = runtime.client
        let transactions = try buildBulkUpdates(args)
        let ids = transactions.compactMap(\.id)
        let updated = try await client.updateTransactions(
            planId: planId(args.plan_id, client: client),
            transactions: transactions
        )
        var title = "# Bulk Update Complete\n\nUpdated \(updated.count) of \(ids.count) transactions.\n"
        let missing = Set(ids).subtracting(updated.map(\.id))
        if !missing.isEmpty {
            title += "Not updated: " + missing.sorted().map { "`\($0)`" }.joined(separator: ", ") + "\n"
        }
        return ToolOutput(
            text: Formatters.formatTransactionDetailTable(updated, title: title),
            data: BulkUpdateOut(
                updated_count: updated.count,
                requested_count: ids.count,
                not_updated: missing.sorted(),
                transactions: updated.map(TransactionOut.init)
            )
        )
    }

    // MARK: - Payees

    static let renamePayee = ToolSpec(
        name: "rename_payee",
        title: "Rename payee",
        description: "Rename a payee everywhere it is used. This does not merge duplicate payees; do that in the YNAB app.",
        annotations: updateAnnotations,
        input: RenamePayeeArgs.self,
        output: RenamedPayeeOut.self
    ) { args, runtime in
        let client = runtime.client
        let name = try required(args.name, "name")
        guard name.count <= 500 else {
            throw YNABMCPError.invalidParameter("name", detail: "must be 500 characters or fewer")
        }
        let payee = try await client.renamePayee(
            planId: planId(args.plan_id, client: client),
            payeeId: try required(args.payee_id, "payee_id"),
            name: name
        )
        return ToolOutput(
            text: "# Payee Renamed\n\n- **Name**: \(payee.name)\n- **ID**: `\(payee.id)`",
            data: RenamedPayeeOut(id: payee.id, name: payee.name)
        )
    }

    // MARK: - Categories

    static let setCategoryAssigned = ToolSpec(
        name: "set_category_assigned",
        title: "Set category assigned amount",
        description: "Set the amount assigned (budgeted) to a category for a month. This replaces the current assigned amount; it does not add to it.",
        annotations: updateAnnotations,
        input: SetCategoryAssignedArgs.self,
        output: CategoryAssignedOut.self
    ) { args, runtime in
        let client = runtime.client
        let month = try requireMonth(args.month)
        let category = try await client.updateCategoryAssigned(
            planId: planId(args.plan_id, client: client),
            month: month,
            categoryId: try required(args.category_id, "category_id"),
            budgeted: Formatters.milliunits(from: args.amount)
        )
        let money = Formatters.money
        let lines = [
            "# Category Assigned Amount Updated\n",
            "- **Category**: \(category.name)",
            "- **Month**: \(month)",
            "- **Assigned**: \(money(category.budgeted, category.budgetedFormatted))",
            "- **Activity**: \(money(category.activity, category.activityFormatted))",
            "- **Available**: \(money(category.balance, category.balanceFormatted))",
        ]
        return ToolOutput(
            text: lines.joined(separator: "\n"),
            data: CategoryAssignedOut(
                category_id: category.id,
                category_name: category.name,
                month: month,
                assigned: Formatters.units(category.budgeted),
                activity: Formatters.units(category.activity),
                available: Formatters.units(category.balance)
            )
        )
    }
}

extension ExistingTransaction {
    var hasChanges: Bool {
        accountId != nil || date != nil || amount != nil || payeeId != nil || payeeName != nil
            || categoryId != nil || memo != nil || cleared != nil || approved != nil
            || flagColor != nil || subtransactions != nil
    }
}
