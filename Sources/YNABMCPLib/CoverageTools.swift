import Foundation
import FoundationModels
import MCP
import SwiftYNAB

private let planIdGuide = "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs."

// MARK: - Inputs

@Generable(description: "One transaction to create")
struct BatchTransactionArgs: Sendable {
    @Guide(description: "Account ID (see list_accounts)")
    var account_id: String
    @Guide(description: "Transaction date (YYYY-MM-DD)")
    var date: String
    @Guide(description: "Amount in currency units, e.g. -42.50. Negative is an outflow.")
    var amount: Double
    @Guide(description: "Payee name. YNAB matches an existing payee or creates one.")
    var payee_name: String?
    @Guide(description: "Make this a transfer to or from this account. Mutually exclusive with payee_name.")
    var transfer_account_id: String?
    @Guide(description: "Category ID (see list_categories)")
    var category_id: String?
    var memo: String?
    var cleared: ClearedInput?
    @Guide(description: "Approved status (default true)")
    var approved: Bool?
    var flag_color: FlagColorInput?
    @Guide(description: "Split lines; amounts must add up to the transaction amount", .minimumCount(2))
    var subtransactions: [SplitLineArgs]?
    @Guide(description: "Optional unique ID (36 characters or fewer) so the same row is never created twice. YNAB's own format is YNAB:<milliunits>:<YYYY-MM-DD>:<occurrence>, e.g. YNAB:-42500:2026-12-18:1. A repeat is skipped and listed in duplicate_import_ids. IDs stay taken after the transaction is deleted, so to recreate a deleted row use a new ID (bump the occurrence).")
    var import_id: String?
}

@Generable(description: "Create several transactions in one request")
struct CreateTransactionsArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Transactions to create", .minimumCount(1))
    var transactions: [BatchTransactionArgs]
}

@Generable(description: "Import new transactions from linked accounts")
struct ImportTransactionsArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
}

@Generable(description: "Read one payee")
struct GetPayeeArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Payee ID (see list_payees)")
    var payee_id: String
}

@Generable(description: "Create a payee")
struct CreatePayeeArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Payee name, 500 characters or fewer")
    var name: String
}

@Generable(description: "Delete a payee, optionally moving everything it has to another payee")
struct DeletePayeeArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Payee to delete (see list_payees)")
    var payee_id: String
    @Guide(description: "Payee to move the deleted payee's transactions, scheduled transactions, rename rules and locations to. Not a transfer payee. Omit to leave its transactions with no payee.")
    var replacement_payee_id: String?
}

@Generable(description: "The payee that was deleted")
struct DeletedPayeeOut: Sendable {
    var id: String
    var name: String
    @Guide(description: "Where its transactions went, if a replacement was given")
    var replacement_payee_id: String?
}

@Generable(description: "List the places a payee's transactions were entered from the YNAB mobile app")
struct ListPayeeLocationsArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Only this payee's locations (see list_payees)")
    var payee_id: String?
    @Guide(description: "Only this location")
    var payee_location_id: String?
}

@Generable(description: "List money moved between categories")
struct ListMoneyMovementsArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Only this month (YYYY-MM-01 or 'current'). Omit for all months.")
    var month: String?
    @Guide(description: "Also return movement groups (one per assign or move action, with its note). Costs one more request.")
    var include_groups: Bool?
    @Guide(description: "Maximum movements to return, newest first (default 100, max 1000)")
    var limit: Int?
}

@Generable(description: "Read one scheduled transaction")
struct GetScheduledTransactionArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Scheduled transaction ID (see list_scheduled_transactions)")
    var scheduled_transaction_id: String
}

@Generable(description: "A plan, optionally")
struct PlanOnlyArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
}

@Generable(description: "No arguments")
struct NoArgs: Sendable {}

// MARK: - Outputs

@Generable(description: "Result of creating transactions")
struct CreateTransactionsOut: Sendable {
    var created_count: Int
    @Guide(description: "import_id values that already existed, so those rows were not created")
    var duplicate_import_ids: [String]
    var transactions: [TransactionOut]
}

@Generable(description: "Result of a linked-account import")
struct ImportTransactionsOut: Sendable {
    var imported_count: Int
    var transaction_ids: [String]
}

@Generable(description: "A payee location")
struct PayeeLocationOut: Sendable {
    var id: String
    var payee_id: String
    var payee_name: String?
    var latitude: String
    var longitude: String
}

@Generable(description: "Payee locations")
struct PayeeLocationListOut: Sendable {
    var locations: [PayeeLocationOut]
}

@Generable(description: "Money moved from one category to another. A missing category is Ready to Assign.")
struct MoneyMovementOut: Sendable {
    var id: String
    var month: String?
    @Guide(description: "When it happened (ISO 8601)")
    var moved_at: String?
    var note: String?
    var from_category_id: String?
    var from_category_name: String?
    var to_category_id: String?
    var to_category_name: String?
    @Guide(description: "Amount moved, in currency units")
    var amount: Double
    var group_id: String?
}

@Generable(description: "One assign or move action, which can include several movements")
struct MoneyMovementGroupOut: Sendable {
    var id: String
    var created_at: String
    var month: String
    var note: String?
}

@Generable(description: "Money movements, newest first")
struct MoneyMovementListOut: Sendable {
    var movements: [MoneyMovementOut]
    @Guide(description: "Movements that matched, before the limit")
    var total: Int
    var truncated: Bool
    var groups: [MoneyMovementGroupOut]?
}

@Generable(description: "Plan date and currency formats")
struct PlanSettingsOut: Sendable {
    @Guide(description: "Date format, e.g. MM/DD/YYYY")
    var date_format: String
    var currency_iso_code: String
    var currency_symbol: String
    var currency_example: String
    var decimal_digits: Int
    var decimal_separator: String
    var group_separator: String
    var symbol_first: Bool
}

@Generable(description: "The YNAB user the token belongs to")
struct UserOut: Sendable {
    var id: String
}

@Generable(description: "Overview of a whole plan: date range and how many of each record it holds")
struct PlanOverviewOut: Sendable {
    var id: String
    var name: String
    var last_modified_on: String?
    var first_month: String?
    var last_month: String?
    var accounts: Int
    var category_groups: Int
    var categories: Int
    var payees: Int
    var payee_locations: Int
    var months: Int
    var transactions: Int
    var subtransactions: Int
    var scheduled_transactions: Int
}

// MARK: - Shared transaction builder

/// A validated new transaction, before transfer accounts are resolved to payee IDs.
struct PendingTransaction: Sendable {
    var accountId: String
    var date: String
    var amount: Int
    var payeeName: String?
    var transferAccountId: String?
    var categoryId: String?
    var memo: String?
    var cleared: ClearedStatus
    var approved: Bool
    var flagColor: FlagColor?
    var splitLines: [SplitLineInput]?
    var importId: String?

    /// Accounts whose transfer payee IDs are needed (the transfer itself and any transfer split lines).
    var transferAccountIds: [String] {
        [transferAccountId].compactMap { $0 } + (splitLines ?? []).compactMap(\.transferAccountId)
    }

    func build(transferPayees: [String: String]) -> NewTransaction {
        NewTransaction(
            accountId: accountId,
            date: date,
            amount: Int64(amount),
            payeeId: transferAccountId.flatMap { transferPayees[$0] },
            payeeName: payeeName,
            categoryId: categoryId,
            memo: memo,
            cleared: cleared,
            approved: approved,
            flagColor: flagColor,
            subtransactions: splitLines.map { ToolHandlers.saveSubtransactions($0, transferPayees: transferPayees) },
            importId: importId
        )
    }
}

extension ToolHandlers {

    static let maxImportIdLength = 36
    static let defaultMovementLimit = 100
    static let maxMovementLimit = 1000

    static let coverageReadSpecs: [ToolSpec] = [
        getPayee,
        listPayeeLocations,
        listMoneyMovements,
        getScheduledTransaction,
        getPlanSettings,
        getPlanOverview,
        getUser,
    ]

    static let coverageWriteSpecs: [ToolSpec] = [
        createTransactions,
        importTransactions,
        createPayee,
        deletePayee,
    ]

    /// Validate one new transaction's fields (shared by create_transaction and create_transactions).
    static func pendingTransaction(
        accountId: String?,
        date: String?,
        amount: Double,
        payeeName: String?,
        transferAccountId: String?,
        categoryId: String?,
        memo: String?,
        cleared: ClearedInput?,
        approved: Bool?,
        flagColor: FlagColorInput?,
        subtransactions: [SplitLineArgs]?,
        importId: String? = nil
    ) throws -> PendingTransaction {
        guard amount.isFinite, abs(amount) < 1e12 else {
            throw YNABMCPError.invalidParameter("amount", detail: "must be a finite amount under 1,000,000,000,000")
        }
        let milliunits = Formatters.milliunits(from: amount)
        let transfer = try transferAccount(transferAccountId, payeeName: payeeName)
        let lines = try splitLines(from: subtransactions)
        if let lines { try validateSplitTotal(lines, total: milliunits) }
        let importId = importId.flatMap { $0.isEmpty ? nil : $0 }
        if let importId, importId.count > maxImportIdLength {
            throw YNABMCPError.invalidParameter("import_id", detail: "must be \(maxImportIdLength) characters or fewer")
        }
        return PendingTransaction(
            accountId: try required(accountId, "account_id"),
            date: try requireDate(date, "date"),
            amount: milliunits,
            payeeName: payeeName,
            transferAccountId: transfer,
            categoryId: categoryId,
            memo: memo,
            cleared: cleared?.ynab ?? .uncleared,
            approved: approved ?? true,
            flagColor: flagColor?.ynab,
            splitLines: lines,
            importId: importId
        )
    }

    /// Validate every row of a batch, naming the row in any error.
    static func pendingTransactions(_ rows: [BatchTransactionArgs]) throws -> [PendingTransaction] {
        guard !rows.isEmpty else {
            throw YNABMCPError.invalidParameter("transactions", detail: "must contain at least one transaction")
        }
        // YNAB scopes import_id uniqueness to one account, so the same ID on two accounts is fine.
        var seenImportIds = Set<String>()
        return try rows.enumerated().map { index, row in
            let pending: PendingTransaction
            do {
                pending = try pendingTransaction(
                    accountId: row.account_id, date: row.date, amount: row.amount,
                    payeeName: row.payee_name, transferAccountId: row.transfer_account_id,
                    categoryId: row.category_id, memo: row.memo, cleared: row.cleared,
                    approved: row.approved, flagColor: row.flag_color,
                    subtransactions: row.subtransactions, importId: row.import_id
                )
            } catch let YNABMCPError.invalidParameter(key, detail) {
                throw YNABMCPError.invalidParameter("transactions[\(index)].\(key)", detail: detail)
            } catch let YNABMCPError.missingParameter(key) {
                throw YNABMCPError.missingParameter("transactions[\(index)].\(key)")
            }
            if let id = pending.importId, !seenImportIds.insert("\(pending.accountId)\u{1F}\(id)").inserted {
                throw YNABMCPError.invalidParameter(
                    "transactions[\(index)].import_id", detail: "'\(id)' is used more than once for the same account in this call"
                )
            }
            return pending
        }
    }

    // MARK: - Transactions

    static let createTransactions = ToolSpec(
        name: "create_transactions",
        title: "Create transactions",
        description: "Create many transactions in one request (one API call, plus one if any are transfers). Each row takes the same fields as create_transaction, plus an optional import_id that makes the row safe to send twice. Every row is checked before anything is sent.",
        annotations: createAnnotations,
        input: CreateTransactionsArgs.self,
        output: CreateTransactionsOut.self
    ) { args, runtime in
        let client = runtime.client
        let planId = planId(args.plan_id, client: client)
        let pending = try pendingTransactions(args.transactions)
        let transferPayees = try await transferPayeeIds(
            for: pending.flatMap(\.transferAccountIds), planId: planId, client: client
        )
        let result = try await client.createTransactions(
            planId: planId, transactions: pending.map { $0.build(transferPayees: transferPayees) }
        )
        var text = Formatters.formatTransactionDetailTable(
            result.created, title: "Created \(result.created.count) of \(pending.count) Transactions"
        )
        if !result.duplicateImportIds.isEmpty {
            text += "\n\nSkipped (import_id already exists): " + result.duplicateImportIds.map { "`\($0)`" }.joined(separator: ", ")
        }
        return ToolOutput(
            text: text,
            data: CreateTransactionsOut(
                created_count: result.created.count,
                duplicate_import_ids: result.duplicateImportIds,
                transactions: result.created.map(TransactionOut.init)
            )
        )
    }

    /// Changes data by pulling from the bank, but repeating it only imports what is new.
    static let importAnnotations = MCP.Tool.Annotations(
        readOnlyHint: false,
        destructiveHint: false,
        idempotentHint: true,
        openWorldHint: true
    )

    static let importTransactions = ToolSpec(
        name: "import_transactions",
        title: "Import from linked accounts",
        description: "Ask YNAB to import new transactions from every linked (direct import) account now, instead of waiting for its regular sync. Returns the IDs of new transactions; review them with list_transactions type=unapproved.",
        annotations: importAnnotations,
        input: ImportTransactionsArgs.self,
        output: ImportTransactionsOut.self
    ) { args, runtime in
        let client = runtime.client
        let ids = try await client.importTransactions(planId: planId(args.plan_id, client: client))
        let text = ids.isEmpty
            ? "# Import\n\nNo new transactions."
            : "# Import\n\n\(ids.count) new transaction\(ids.count == 1 ? "" : "s"). Review them with list_transactions type=unapproved."
        return ToolOutput(text: text, data: ImportTransactionsOut(imported_count: ids.count, transaction_ids: ids))
    }

    // MARK: - Payees

    static let getPayee = ToolSpec(
        name: "get_payee",
        title: "Get payee",
        description: "Read one payee by ID: its name and whether it is a transfer payee.",
        annotations: readOnlyAnnotations,
        input: GetPayeeArgs.self,
        output: PayeeOut.self
    ) { args, runtime in
        let client = runtime.client
        let payee = try await client.getPayee(
            planId: planId(args.plan_id, client: client),
            payeeId: try required(args.payee_id, "payee_id")
        )
        let kind = payee.transferAccountId == nil ? "" : " (transfer)"
        let deleted = payee.deleted ? " (deleted)" : ""
        return ToolOutput(
            text: "# Payee\n\n- **Name**: \(payee.name)\(kind)\(deleted)\n- **ID**: `\(payee.id)`",
            data: PayeeOut(id: payee.id, name: payee.name, is_transfer: payee.transferAccountId != nil)
        )
    }

    static let createPayee = ToolSpec(
        name: "create_payee",
        title: "Create payee",
        description: "Create a payee with no transactions. Usually not needed: create_transaction and bulk_update_transactions create payees from payee_name.",
        annotations: createAnnotations,
        input: CreatePayeeArgs.self,
        output: PayeeOut.self
    ) { args, runtime in
        let client = runtime.client
        let name = try required(args.name.trimmingCharacters(in: .whitespaces), "name")
        guard name.count <= 500 else {
            throw YNABMCPError.invalidParameter("name", detail: "must be 500 characters or fewer")
        }
        let payee = try await client.createPayee(planId: planId(args.plan_id, client: client), name: name)
        return ToolOutput(
            text: "# Payee Created\n\n- **Name**: \(payee.name)\n- **ID**: `\(payee.id)`",
            data: PayeeOut(id: payee.id, name: payee.name, is_transfer: false)
        )
    }

    static let deletePayee = ToolSpec(
        name: "delete_payee",
        title: "Delete payee",
        description: "Delete a payee. With replacement_payee_id, YNAB first moves its transactions (split lines too), scheduled transactions, rename rules and locations to that payee, so this is a server-side merge that leaves no empty payee behind. Costs 2 requests (3 with a replacement), since it looks the payees up before asking. To merge several payees with a dry_run preview, use merge_payees. Without one, its transactions are left with no payee. Transfer, Starting Balance and balance adjustment payees can't be deleted. Confirm with the user first; this can't be undone.",
        annotations: deleteAnnotations,
        input: DeletePayeeArgs.self,
        output: DeletedPayeeOut.self
    ) { args, runtime in
        let client = runtime.client
        let payeeId = try required(args.payee_id, "payee_id")
        let replacement = args.replacement_payee_id.flatMap { $0.isEmpty ? nil : $0 }
        // Check the IDs before any request, so a bad one never costs a lookup.
        guard UUID(uuidString: payeeId) != nil else {
            throw YNABMCPError.invalidParameter("payee_id", detail: "must be a payee UUID (see list_payees)")
        }
        if let replacement {
            guard UUID(uuidString: replacement) != nil else {
                throw YNABMCPError.invalidParameter("replacement_payee_id", detail: "must be a payee UUID (see list_payees)")
            }
            if replacement.lowercased() == payeeId.lowercased() {
                throw YNABMCPError.invalidParameter("replacement_payee_id", detail: "must differ from payee_id")
            }
        }
        let planId = planId(args.plan_id, client: client)
        // Look the payees up first, so a bad ID fails before asking and the question names them.
        let source = try await client.getPayee(planId: planId, payeeId: payeeId)
        if source.transferAccountId != nil {
            throw YNABMCPError.invalidParameter("payee_id", detail: "'\(source.name)' is a transfer payee and can't be deleted")
        }
        let target = try await replacement.asyncMap { try await client.getPayee(planId: planId, payeeId: $0) }
        if let target, target.transferAccountId != nil {
            throw YNABMCPError.invalidParameter("replacement_payee_id", detail: "'\(target.name)' is a transfer payee and can't be a replacement")
        }
        let question = target.map { "Delete payee '\(source.name)' and move all of its transactions, split lines and scheduled transactions to '\($0.name)'?" }
            ?? "Delete payee '\(source.name)'? Its transactions will be left with no payee."
        guard await runtime.confirm(question) != .declined else {
            throw YNABMCPError.declinedByUser(action: "Deleting payee '\(source.name)'")
        }
        let payee = try await client.deletePayee(planId: planId, payeeId: payeeId, replacementPayeeId: replacement)
        var lines = ["# Payee Deleted\n", "- **Name**: \(payee.name)", "- **ID**: `\(payee.id)`"]
        if let target { lines.append("- **Moved to**: \(target.name) `\(target.id)`") }
        return ToolOutput(
            text: lines.joined(separator: "\n"),
            data: DeletedPayeeOut(id: payee.id, name: payee.name, replacement_payee_id: replacement)
        )
    }

    static let listPayeeLocations = ToolSpec(
        name: "list_payee_locations",
        title: "List payee locations",
        description: "GPS locations saved when transactions were entered in the YNAB mobile app. Filter by payee_id, or read one by payee_location_id. Without a filter, payee names are added (one more request).",
        annotations: readOnlyAnnotations,
        input: ListPayeeLocationsArgs.self,
        output: PayeeLocationListOut.self
    ) { args, runtime in
        let client = runtime.client
        let planId = planId(args.plan_id, client: client)
        let locationId = args.payee_location_id.flatMap { $0.isEmpty ? nil : $0 }
        let payeeId = args.payee_id.flatMap { $0.isEmpty ? nil : $0 }
        if locationId != nil && payeeId != nil {
            throw YNABMCPError.invalidParameter("payee_location_id", detail: "pass payee_id or payee_location_id, not both")
        }
        let locations: [PayeeLocation]
        if let locationId {
            locations = [try await client.payeeLocation(planId: planId, locationId: locationId)]
        } else {
            locations = try await client.payeeLocations(planId: planId, payeeId: payeeId)
        }
        let live = locations.filter { !$0.deleted }
        var names: [String: String] = [:]
        if payeeId == nil && locationId == nil && !live.isEmpty {
            names = Dictionary(
                try await client.listPayees(planId: planId).map { ($0.id, $0.name) },
                uniquingKeysWith: { first, _ in first }
            )
        }
        let rows = live.map {
            PayeeLocationOut(id: $0.id, payee_id: $0.payeeId, payee_name: names[$0.payeeId], latitude: $0.latitude, longitude: $0.longitude)
        }
        var lines = ["# Payee Locations\n"]
        if rows.isEmpty {
            lines.append("No locations.")
        } else {
            lines += ["| Payee | Latitude | Longitude | ID |", "|---|---|---|---|"]
            for row in rows {
                lines.append("| \(row.payee_name ?? "`\(row.payee_id)`") | \(row.latitude) | \(row.longitude) | `\(row.id)` |")
            }
        }
        return ToolOutput(text: lines.joined(separator: "\n"), data: PayeeLocationListOut(locations: rows))
    }

    // MARK: - Money movements

    static let listMoneyMovements = ToolSpec(
        name: "list_money_movements",
        title: "List money movements",
        description: "History of money assigned to and moved between categories, newest first, with category names. A missing from or to category means Ready to Assign. Costs two requests (three with include_groups).",
        annotations: readOnlyAnnotations,
        input: ListMoneyMovementsArgs.self,
        output: MoneyMovementListOut.self
    ) { args, runtime in
        let client = runtime.client
        let planId = planId(args.plan_id, client: client)
        let month = try args.month.flatMap { $0.isEmpty ? nil : try requireMonth($0) }
        let limit = try boundedLimit(args.limit, default: defaultMovementLimit, max: maxMovementLimit)
        let movements = try await client.moneyMovements(planId: planId, month: month)
        let groups = (args.include_groups ?? false)
            ? try await client.moneyMovementGroups(planId: planId, month: month)
            : nil
        var names: [String: String] = [:]
        for group in try await client.listCategories(planId: planId) {
            for category in group.categories { names[category.id] = category.name }
        }
        let rows = moneyMovementRows(movements, names: names)
        let shown = Array(rows.prefix(limit))

        let money = { (units: Double) in Formatters.money(Formatters.milliunits(from: units)) }
        var lines = ["# Money Movements\(month.map { " (\($0))" } ?? "")\n"]
        if rows.count > limit {
            lines.append("Showing the newest \(limit) of \(rows.count). Pass month or a higher limit.\n")
        }
        if shown.isEmpty {
            lines.append("No money movements.")
        } else {
            lines += ["| When | From | To | Amount | Note |", "|---|---|---|---|---|"]
            for row in shown {
                let when = row.moved_at.map { String($0.prefix(10)) } ?? row.month ?? ""
                lines.append("| \(when) | \(row.from_category_name ?? "Ready to Assign") | \(row.to_category_name ?? "Ready to Assign") | \(money(row.amount)) | \(row.note ?? "") |")
            }
        }
        let groupRows = groups?.map {
            MoneyMovementGroupOut(id: $0.id, created_at: $0.groupCreatedAt, month: $0.month, note: $0.note)
        }
        return ToolOutput(
            text: lines.joined(separator: "\n"),
            data: MoneyMovementListOut(movements: shown, total: rows.count, truncated: rows.count > limit, groups: groupRows)
        )
    }

    /// Movements newest first, with category names filled in.
    static func moneyMovementRows(_ movements: [MoneyMovement], names: [String: String]) -> [MoneyMovementOut] {
        movements
            .sorted { ($0.movedAt ?? $0.month ?? "") > ($1.movedAt ?? $1.month ?? "") }
            .map {
                MoneyMovementOut(
                    id: $0.id,
                    month: $0.month,
                    moved_at: $0.movedAt,
                    note: $0.note,
                    from_category_id: $0.fromCategoryId,
                    from_category_name: $0.fromCategoryId.flatMap { names[$0] },
                    to_category_id: $0.toCategoryId,
                    to_category_name: $0.toCategoryId.flatMap { names[$0] },
                    amount: Formatters.units($0.amount),
                    group_id: $0.moneyMovementGroupId
                )
            }
    }

    // MARK: - Scheduled

    static let getScheduledTransaction = ToolSpec(
        name: "get_scheduled_transaction",
        title: "Get scheduled transaction",
        description: "Read one scheduled transaction, including its split lines.",
        annotations: readOnlyAnnotations,
        input: GetScheduledTransactionArgs.self,
        output: ScheduledOut.self
    ) { args, runtime in
        let client = runtime.client
        let txn = try await client.getScheduledTransaction(
            planId: planId(args.plan_id, client: client),
            id: try required(args.scheduled_transaction_id, "scheduled_transaction_id")
        )
        return ToolOutput(text: Formatters.formatScheduledDetail(txn, heading: "Scheduled Transaction"), data: ScheduledOut(txn))
    }

    // MARK: - Plan and user

    static let getPlanSettings = ToolSpec(
        name: "get_plan_settings",
        title: "Get plan settings",
        description: "The plan's date format and currency format (ISO code, symbol, separators, decimal digits).",
        annotations: readOnlyAnnotations,
        input: PlanOnlyArgs.self,
        output: PlanSettingsOut.self
    ) { args, runtime in
        let client = runtime.client
        let settings = try await client.getPlanSettings(planId: planId(args.plan_id, client: client))
        let currency = settings.currencyFormat
        let lines = [
            "# Plan Settings\n",
            "- **Date format**: \(settings.dateFormat.format)",
            "- **Currency**: \(currency.isoCode) (\(currency.currencySymbol)), e.g. \(currency.exampleFormat)",
        ]
        return ToolOutput(
            text: lines.joined(separator: "\n"),
            data: PlanSettingsOut(
                date_format: settings.dateFormat.format,
                currency_iso_code: currency.isoCode,
                currency_symbol: currency.currencySymbol,
                currency_example: currency.exampleFormat,
                decimal_digits: currency.decimalDigits,
                decimal_separator: currency.decimalSeparator,
                group_separator: currency.groupSeparator,
                symbol_first: currency.symbolFirst
            )
        )
    }

    static let getPlanOverview = ToolSpec(
        name: "get_plan_overview",
        title: "Get plan overview",
        description: "Size and date range of the whole plan: first and last month, last modified, and how many accounts, categories, payees, transactions and scheduled transactions it holds. Downloads the full plan export, so use it sparingly; read the records themselves with the list tools.",
        annotations: readOnlyAnnotations,
        input: PlanOnlyArgs.self,
        output: PlanOverviewOut.self
    ) { args, runtime in
        let client = runtime.client
        let plan = try await client.getPlan(planId: planId(args.plan_id, client: client))
        let out = planOverview(plan)
        let lines = [
            "# \(out.name)\n",
            "- **Months**: \(out.first_month ?? "?") to \(out.last_month ?? "?") (\(out.months))",
            "- **Last modified**: \(out.last_modified_on ?? "unknown")",
            "- **Accounts**: \(out.accounts)",
            "- **Category groups / categories**: \(out.category_groups) / \(out.categories)",
            "- **Payees**: \(out.payees) (\(out.payee_locations) locations)",
            "- **Transactions**: \(out.transactions) (\(out.subtransactions) split lines)",
            "- **Scheduled transactions**: \(out.scheduled_transactions)",
            "- **ID**: `\(out.id)`",
        ]
        return ToolOutput(text: lines.joined(separator: "\n"), data: out)
    }

    /// Counts of the records that are not deleted.
    static func planOverview(_ plan: PlanDetail) -> PlanOverviewOut {
        let internalGroups = Set((plan.categoryGroups ?? []).filter(\.internal).map(\.id))
        return PlanOverviewOut(
            id: plan.id,
            name: plan.name,
            last_modified_on: plan.lastModifiedOn,
            first_month: plan.firstMonth,
            last_month: plan.lastMonth,
            accounts: (plan.accounts ?? []).filter { !$0.deleted }.count,
            category_groups: (plan.categoryGroups ?? []).filter { !$0.deleted && !$0.internal }.count,
            categories: (plan.categories ?? []).filter { !$0.deleted && !internalGroups.contains($0.categoryGroupId) }.count,
            payees: (plan.payees ?? []).filter { !$0.deleted }.count,
            payee_locations: (plan.payeeLocations ?? []).filter { !$0.deleted }.count,
            months: (plan.months ?? []).filter { !$0.deleted }.count,
            transactions: (plan.transactions ?? []).filter { !$0.deleted }.count,
            subtransactions: (plan.subtransactions ?? []).filter { !$0.deleted }.count,
            scheduled_transactions: (plan.scheduledTransactions ?? []).filter { !$0.deleted }.count
        )
    }

    static let getUser = ToolSpec(
        name: "get_user",
        title: "Get user",
        description: "The ID of the YNAB user the access token belongs to.",
        annotations: readOnlyAnnotations,
        input: NoArgs.self,
        output: UserOut.self
    ) { _, runtime in
        let user = try await runtime.client.getUser()
        return ToolOutput(text: "# YNAB User\n\n- **ID**: `\(user.id)`", data: UserOut(id: user.id))
    }
}

extension Optional {
    /// `map` for an async transform.
    func asyncMap<T>(_ transform: (Wrapped) async throws -> T) async rethrows -> T? {
        guard let value = self else { return nil }
        return try await transform(value)
    }
}
