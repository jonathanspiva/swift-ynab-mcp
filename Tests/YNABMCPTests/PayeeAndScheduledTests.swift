import Foundation
import Testing
import MCP
import SwiftYNAB
@testable import YNABMCPLib

@Suite("Bulk updates, payee merge, scheduled transactions")
struct PayeeAndScheduledTests {

    func makeClient() -> YNABClient {
        YNABClient(accessToken: "fake-token", rateLimiter: RateLimiter(maxRequests: 200, windowSeconds: 3600))
    }

    func makeRuntime(confirm: @escaping @Sendable (String) async -> YNABMCPLib.Confirmation = { _ in .unavailable }) -> ToolRuntime {
        ToolRuntime(client: makeClient(), confirm: confirm)
    }

    func errorText(_ name: String, _ args: [String: Value], runtime: ToolRuntime? = nil) async throws -> String? {
        let result = try await ToolHandlers.handleCall(name: name, arguments: args, runtime: runtime ?? makeRuntime())
        guard result.isError == true, case .text(let text, _, _) = result.content.first else { return nil }
        return text
    }

    actor Asked {
        private(set) var messages: [String] = []
        func record(_ message: String) { messages.append(message) }
    }

    func schemaProperties(_ schema: Value?) -> [String: Value] {
        schema?.objectValue?["properties"]?.objectValue ?? [:]
    }

    func required(_ schema: Value?) -> Set<String> {
        Set(schema?.objectValue?["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
    }

    // MARK: - Imported payee column

    @Test("importedPayee shows the raw bank string only when it adds information")
    func importedPayee() {
        #expect(Formatters.importedPayee("AplPay CORNER MARKET SPRINGFIELD IL", payee: "Corner Market") == "AplPay CORNER MARKET SPRINGFIELD IL")
        #expect(Formatters.importedPayee("Starbucks", payee: "Starbucks") == "")
        #expect(Formatters.importedPayee(nil, payee: "Starbucks") == "")
        #expect(Formatters.importedPayee("", payee: nil) == "")
    }

    @Test("Transaction tables include the Imported Payee column")
    func tableColumn() {
        let txn = ReportsTests.txn(amount: -1, payee: "Corner Market")
        let table = Formatters.formatTransactionDetailTable([txn], title: "")
        #expect(table.contains("| Memo | Imported Payee |"))
    }

    // MARK: - Payee merge

    static func hybrid(
        id: String,
        date: String = "2026-11-01",
        parent: String? = nil,
        deleted: Bool = false
    ) -> HybridTransaction {
        HybridTransaction(
            type: parent == nil ? "transaction" : "subtransaction", parentTransactionId: parent, id: id,
            date: date, amount: -1000, amountFormatted: nil, amountCurrency: nil, memo: nil,
            cleared: .cleared, approved: true, flagColor: nil, flagName: nil,
            accountId: "acct", accountName: "Checking", payeeId: "p", payeeName: "Payee",
            categoryId: nil, categoryName: nil, transferAccountId: nil, transferTransactionId: nil,
            matchedTransactionId: nil, importId: nil, importPayeeName: nil, importPayeeNameOriginal: nil,
            debtTransactionType: nil, deleted: deleted
        )
    }

    @Test("Merge plan moves whole transactions once, oldest first, and sets split lines aside")
    func mergePlan() {
        let plan = PayeeMergePlan([
            Self.hybrid(id: "b", date: "2026-10-02"),
            Self.hybrid(id: "a", date: "2026-10-01"),
            Self.hybrid(id: "a", date: "2026-10-01"),
            Self.hybrid(id: "s1", parent: "parent"),
            Self.hybrid(id: "gone", deleted: true),
        ])
        #expect(plan.movable.map(\.id) == ["a", "b"])
        #expect(plan.splitLines.map(\.id) == ["s1"])
    }

    @Test("Merge rejects duplicates, too many sources, and merging a payee into itself")
    func mergeValidation() async throws {
        try ToolHandlers.validateMergeIds(from: ["a", "b"], to: "c")
        #expect(throws: YNABMCPError.self) { try ToolHandlers.validateMergeIds(from: ["a", "a"], to: "c") }
        #expect(throws: YNABMCPError.self) { try ToolHandlers.validateMergeIds(from: ["a", "c"], to: "c") }
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.validateMergeIds(from: (0...10).map(String.init), to: "x")
        }
        let text = try await errorText("merge_payees", ["from_payee_ids": .array(["c"]), "to_payee_id": "c"])
        #expect(text?.contains("to_payee_id") == true)
    }

    // MARK: - Scheduled transactions

    static func scheduled(subtransactions: [ScheduledSubTransaction] = []) -> ScheduledTransactionDetail {
        ScheduledTransactionDetail(
            id: "s", dateFirst: "2026-01-29", dateNext: "2026-11-29", frequency: .monthly,
            amount: -50_680, amountFormatted: nil, amountCurrency: nil, memo: "Policy premium",
            flagColor: .blue, flagName: nil, accountId: "checking", accountName: "Checking",
            payeeId: "acme", payeeName: "Acme Insurance", categoryId: "insurance",
            categoryName: "Insurance", transferAccountId: nil, deleted: false,
            subtransactions: subtransactions
        )
    }

    @Test("Scheduled edits keep every field that isn't changed")
    func scheduledKeepsFields() {
        let save = ScheduledChanges(amount: -55_000).applied(to: Self.scheduled())
        #expect(save == SaveScheduledTransaction(
            accountId: "checking", date: "2026-11-29", amount: -55_000, payeeId: "acme", payeeName: nil,
            categoryId: "insurance", memo: "Policy premium", flagColor: .blue, frequency: .monthly
        ))
    }

    @Test("A new scheduled payee replaces the old payee ID")
    func scheduledNewPayee() {
        let byName = ScheduledChanges(payeeName: "Acme Life").applied(to: Self.scheduled())
        #expect(byName.payeeId == nil && byName.payeeName == "Acme Life")
        let transfer = ScheduledChanges(payeeId: "transfer-payee").applied(to: Self.scheduled())
        #expect(transfer.payeeId == "transfer-payee" && transfer.payeeName == nil)
    }

    @Test("Frequency enum covers YNAB's names exactly")
    func frequency() {
        #expect(ScheduledFrequencyInput.allCases.count == 13)
        #expect(ScheduledFrequencyInput.allCases.allSatisfy { $0.ynab.rawValue == $0.rawValue })
        #expect(Set(ScheduledFrequencyInput.allCases.map(\.rawValue)).count == 13)
        #expect(ScheduledFrequencyInput.everyOtherWeek.ynab == .everyOtherWeek)
    }

    @Test("Account type enum values match SaveAccountType")
    func accountTypes() {
        #expect(AccountTypeInput.allCases.map(\.rawValue) == ["checking", "savings", "cash", "creditCard", "otherAsset", "otherLiability"])
        #expect(AccountTypeInput.allCases.allSatisfy { SaveAccountType(rawValue: $0.rawValue) != nil })
    }

    @Test("Scheduled tools validate input before calling YNAB")
    func scheduledValidation() async throws {
        let badFrequency = try await errorText("create_scheduled_transaction", [
            "account_id": "a", "date": "2026-12-01", "amount": .double(-50), "frequency": "fortnightly",
        ])
        #expect(badFrequency?.contains("fortnightly") == true)
        let missing = try await errorText("create_scheduled_transaction", ["account_id": "a", "date": "2026-12-01", "amount": .double(-50)])
        #expect(missing?.contains("frequency") == true)
        let badDate = try await errorText("create_scheduled_transaction", [
            "account_id": "a", "date": "12/01/2026", "amount": .double(-50), "frequency": "monthly",
        ])
        #expect(badDate?.contains("date") == true)
        let both = try await errorText("create_scheduled_transaction", [
            "account_id": "a", "date": "2026-12-01", "amount": .double(-50), "frequency": "monthly",
            "payee_name": "X", "transfer_account_id": "t",
        ])
        #expect(both?.contains("transfer_account_id") == true)
        let noChanges = try await errorText("update_scheduled_transaction", ["scheduled_transaction_id": "s"])
        #expect(noChanges?.contains("at least one field") == true)
        let badAccountType = try await errorText("create_account", ["name": "A", "type": "bogus", "balance": .double(1)])
        #expect(badAccountType?.contains("bogus") == true)
        let badReconcileDate = try await errorText("reconcile_account", [
            "account_id": "a", "statement_balance": .double(1), "date": "nope",
        ])
        #expect(badReconcileDate?.contains("date") == true)
    }

    // MARK: - Schemas

    @Test("Converted tools expose derived input and output schemas")
    func schemas() throws {
        let expectations: [(String, Set<String>, [String])] = [
            ("create_account", ["name", "type", "balance"], ["plan_id", "name", "type", "balance"]),
            ("reconcile_account", ["account_id", "statement_balance"],
             ["plan_id", "account_id", "statement_balance", "date", "adjustment_category_id", "dry_run"]),
            ("merge_payees", ["from_payee_ids", "to_payee_id"], ["plan_id", "from_payee_ids", "to_payee_id", "dry_run"]),
            ("create_scheduled_transaction", ["account_id", "date", "amount", "frequency"],
             ["plan_id", "account_id", "date", "amount", "frequency", "payee_name", "transfer_account_id", "category_id", "memo", "flag_color"]),
            ("update_scheduled_transaction", ["scheduled_transaction_id"],
             ["plan_id", "scheduled_transaction_id", "account_id", "date", "amount", "frequency", "payee_name", "transfer_account_id", "category_id", "memo", "flag_color"]),
            ("delete_scheduled_transaction", ["scheduled_transaction_id"], ["plan_id", "scheduled_transaction_id"]),
            ("list_scheduled_transactions", [], ["plan_id"]),
        ]
        for (name, requiredKeys, keys) in expectations {
            let tool = try #require(ToolHandlers.allTools.first { $0.name == name }, "missing \(name)")
            #expect(required(tool.inputSchema) == requiredKeys, "\(name) required")
            #expect(Set(schemaProperties(tool.inputSchema).keys) == Set(keys), "\(name) properties")
            #expect(tool.outputSchema != nil, "\(name) outputSchema")
            for (key, property) in schemaProperties(tool.inputSchema) {
                #expect(property.objectValue?["description"]?.stringValue?.isEmpty == false, "\(name).\(key) description")
            }
        }
    }

    @Test("Enum properties list their allowed values")
    func enumSchemas() throws {
        func values(_ tool: String, _ property: String) throws -> [String] {
            let t = try #require(ToolHandlers.allTools.first { $0.name == tool })
            let schema = try #require(schemaProperties(t.inputSchema)[property])
            // Generable may inline the enum or reference it; look for an "enum" anywhere in the property.
            func find(_ v: Value) -> [String]? {
                if let o = v.objectValue {
                    if let e = o["enum"]?.arrayValue { return e.compactMap(\.stringValue) }
                    for child in o.values { if let f = find(child) { return f } }
                } else if let a = v.arrayValue {
                    for child in a { if let f = find(child) { return f } }
                }
                return nil
            }
            return try #require(find(schema), "\(tool).\(property) has no enum")
        }
        #expect(Set(try values("create_account", "type")) == Set(AccountTypeInput.allCases.map(\.rawValue)))
        #expect(Set(try values("create_scheduled_transaction", "frequency")) == Set(ScheduledFrequencyInput.allCases.map(\.rawValue)))
        #expect(Set(try values("update_scheduled_transaction", "frequency")) == Set(ScheduledFrequencyInput.allCases.map(\.rawValue)))
    }

    @Test("Annotations are unchanged")
    func annotations() throws {
        func ann(_ name: String) throws -> MCP.Tool.Annotations {
            try #require(ToolHandlers.allTools.first { $0.name == name }).annotations
        }
        #expect(try ann("delete_scheduled_transaction").destructiveHint == true)
        #expect(try ann("merge_payees").idempotentHint == false)
        #expect(try ann("merge_payees").destructiveHint == true)
        #expect(try ann("create_account").idempotentHint == false)
        #expect(try ann("list_scheduled_transactions").readOnlyHint == true)
    }

    @Test("Merge summary: dry run says nothing changed; a failed source is called out")
    func mergeSummary() {
        func source(_ id: String, merged: Bool?, error: String? = nil) -> MergeSourceOut {
            MergeSourceOut(payee_id: id, payee_name: "Name \(id)", transaction_count: 2, split_line_count: 1,
                           scheduled_count: 0, merged: merged, error: error)
        }
        func out(dryRun: Bool, sources: [MergeSourceOut]) -> MergePayeesOut {
            MergePayeesOut(dry_run: dryRun, target_payee_id: "t", target_payee_name: "Target", sources: sources,
                           transaction_count: 4, split_line_count: 2, scheduled_count: 0,
                           merged_payee_ids: sources.filter { $0.merged == true }.map(\.payee_id), transaction_ids: [])
        }
        let preview = ToolHandlers.mergeSummary(out(dryRun: true, sources: [source("a", merged: nil)]), affected: [])
        #expect(preview.contains("Merge Preview into Target"))
        #expect(preview.contains("2 transactions, 1 split line"))
        #expect(preview.contains("nothing was changed"))

        let partialText = ToolHandlers.mergeSummary(
            out(dryRun: false, sources: [source("a", merged: true), source("b", merged: false, error: "HTTP 400")]),
            affected: []
        )
        #expect(partialText.contains("Partly Merged into Target (1 failed)"))
        #expect(partialText.contains("Name a**: 2 transactions, 1 split line (merged and deleted)"))
        #expect(partialText.contains("NOT merged: HTTP 400"))
        #expect(partialText.contains("1 payee(s) were not merged"))
    }

    // MARK: - Confirmation

    @Test("Declined delete_scheduled_transaction short-circuits before any API call")
    func deleteScheduledDeclined() async throws {
        let asked = Asked()
        let runtime = makeRuntime { message in
            await asked.record(message)
            return .declined
        }
        let text = try await errorText("delete_scheduled_transaction", ["scheduled_transaction_id": "s1"], runtime: runtime)
        #expect(text?.contains("declined by the user") == true)
        #expect(await asked.messages.count == 1)
    }

    @Test("merge_payees asks only after the lookup, so a failed lookup never reaches the question")
    func mergeAsksAfterLookup() async throws {
        let asked = Asked()
        let runtime = makeRuntime { message in
            await asked.record(message)
            return .declined
        }
        // The fake token makes the payee lookup fail.
        let text = try await errorText("merge_payees", ["from_payee_ids": .array(["a"]), "to_payee_id": "b"], runtime: runtime)
        #expect(text != nil)
        #expect(await asked.messages.isEmpty)
    }

    @Test("The merge question names the payees and says what moves")
    func mergeQuestion() {
        let sources = [
            MergeSourceOut(payee_id: "a", payee_name: "Cafe A", transaction_count: 3, split_line_count: 1,
                           scheduled_count: 1, merged: nil, error: nil),
            MergeSourceOut(payee_id: "b", payee_name: "Cafe B", transaction_count: 2, split_line_count: 0,
                           scheduled_count: 0, merged: nil, error: nil),
        ]
        let question = ToolHandlers.mergeQuestion(sources, targetName: "Cafe")
        #expect(question.contains("'Cafe A', 'Cafe B' into 'Cafe'"))
        #expect(question.contains("5 transaction(s), 1 split line(s) and 1 scheduled"))
        #expect(question.contains("those 2 payees"))
    }

    @Test("Invalid merge input fails before asking for confirmation")
    func mergeValidationBeforeConfirm() async throws {
        let asked = Asked()
        let runtime = makeRuntime { message in
            await asked.record(message)
            return .confirmed
        }
        let text = try await errorText("merge_payees", ["from_payee_ids": .array(["c"]), "to_payee_id": "c"], runtime: runtime)
        #expect(text?.contains("to_payee_id") == true)
        #expect(await asked.messages.isEmpty)
    }

    @Test("A dry run never asks for confirmation")
    func dryRunDoesNotAsk() async throws {
        let asked = Asked()
        let runtime = makeRuntime { message in
            await asked.record(message)
            return .declined
        }
        // The fake token makes the payee lookup fail, but the point is that nobody was asked.
        let text = try await errorText(
            "merge_payees",
            ["from_payee_ids": .array(["a"]), "to_payee_id": "b", "dry_run": true],
            runtime: runtime
        )
        #expect(text?.contains("declined by the user") != true)
        #expect(await asked.messages.isEmpty)
    }

    @Test("Unavailable confirmation lets the action proceed")
    func unavailableProceeds() async throws {
        let asked = Asked()
        let runtime = makeRuntime { message in
            await asked.record(message)
            return .unavailable
        }
        let text = try await errorText("delete_scheduled_transaction", ["scheduled_transaction_id": "s1"], runtime: runtime)
        // It got past confirmation and failed at the (fake) API instead.
        #expect(text?.contains("declined by the user") != true)
        #expect(await asked.messages.count == 1)
    }
}
