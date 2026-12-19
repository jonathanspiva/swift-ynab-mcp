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
        moveCategoryAssigned,
        createAccount,
        reconcileAccount,
    ] + scheduledSpecs + categorySpecs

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

    static let moveCategoryAssigned = ToolSpec(
        name: "move_category_assigned",
        title: "Move assigned money between categories",
        description: "Move money between two categories for a month: subtracts the amount from one category's assigned amount and adds it to the other's. Use set_category_assigned to set an exact total instead.",
        annotations: createAnnotations,
        input: MoveCategoryAssignedArgs.self,
        output: MoveCategoryAssignedOut.self
    ) { args, runtime in
        let client = runtime.client
        let month = try requireMonth(args.month)
        let fromId = try required(args.from_category_id, "from_category_id")
        let toId = try required(args.to_category_id, "to_category_id")
        let move = try planCategoryMove(fromId: fromId, toId: toId, amount: args.amount)
        let planId = planId(args.plan_id, client: client)

        // One read gives both current assigned amounts; then one update per category.
        let detail = try await client.getMonth(planId: planId, month: month)
        let categories = Dictionary(
            detail.categories.filter { !$0.deleted }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        guard let from = categories[fromId] else {
            throw YNABMCPError.invalidParameter("from_category_id", detail: "category `\(fromId)` was not found (see list_categories)")
        }
        guard let to = categories[toId] else {
            throw YNABMCPError.invalidParameter("to_category_id", detail: "category `\(toId)` was not found (see list_categories)")
        }

        let newFrom = try await client.updateCategoryAssigned(
            planId: planId, month: month, categoryId: fromId, budgeted: from.budgeted - move
        )
        let newTo: SwiftYNAB.Category
        do {
            newTo = try await client.updateCategoryAssigned(
                planId: planId, month: month, categoryId: toId, budgeted: to.budgeted + move
            )
        } catch {
            // Put the first category back so money is not left unassigned.
            let restored = (try? await client.updateCategoryAssigned(
                planId: planId, month: month, categoryId: fromId, budgeted: from.budgeted
            )) != nil
            let status = restored
                ? "\(newFrom.name) was restored to its original amount."
                : "\(newFrom.name) could NOT be restored: it is now \(Formatters.money(newFrom.budgeted)) assigned (was \(Formatters.money(from.budgeted))). Fix it with set_category_assigned."
            throw YNABMCPError.unexpectedResponse(
                "Moving to \(to.name) failed (\(ErrorFormatter.message(for: error))). \(status)"
            )
        }

        func out(_ category: SwiftYNAB.Category) -> CategoryAssignedOut {
            CategoryAssignedOut(
                category_id: category.id,
                category_name: category.name,
                month: month,
                assigned: Formatters.units(category.budgeted),
                activity: Formatters.units(category.activity),
                available: Formatters.units(category.balance)
            )
        }
        let money = { (milliunits: Int, formatted: String?) in Formatters.money(milliunits, formatted: formatted) }
        let lines = [
            "# Moved \(money(move, nil)) in \(month)\n",
            "- **From**: \(newFrom.name): assigned \(money(from.budgeted, nil)) to \(money(newFrom.budgeted, nil)), available \(money(newFrom.balance, newFrom.balanceFormatted))",
            "- **To**: \(newTo.name): assigned \(money(to.budgeted, nil)) to \(money(newTo.budgeted, nil)), available \(money(newTo.balance, newTo.balanceFormatted))",
        ]
        return ToolOutput(
            text: lines.joined(separator: "\n"),
            data: MoveCategoryAssignedOut(
                month: month,
                amount: Formatters.units(move),
                from: out(newFrom),
                to: out(newTo)
            )
        )
    }

    /// Validate a category move before any API call.
    static func planCategoryMove(fromId: String, toId: String, amount: Double) throws -> Int {
        guard fromId != toId else {
            throw YNABMCPError.invalidParameter("to_category_id", detail: "must differ from from_category_id")
        }
        guard amount.isFinite, amount < 1e12 else {
            throw YNABMCPError.invalidParameter("amount", detail: "must be a finite number")
        }
        let milliunits = Formatters.milliunits(from: amount)
        guard milliunits > 0 else {
            throw YNABMCPError.invalidParameter("amount", detail: "must be greater than zero")
        }
        return milliunits
    }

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
