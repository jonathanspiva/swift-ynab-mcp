import Foundation
import Testing
import MCP
import SwiftYNAB
@testable import YNABMCPLib

@Suite("Write tools")
struct WriteToolTests {

    func makeRuntime() -> ToolRuntime {
        ToolRuntime(client: YNABClient(
            accessToken: "fake-token",
            rateLimiter: RateLimiter(maxRequests: 200, windowSeconds: 3600)
        ))
    }

    func call(_ name: String, _ arguments: [String: Value]) async throws -> (isError: Bool, text: String) {
        let result = try await ToolHandlers.handleCall(name: name, arguments: arguments, runtime: makeRuntime())
        var text = ""
        if case .text(let t, _, _) = result.content.first { text = t }
        return (result.isError == true, text)
    }

    func schema(_ name: String) throws -> [String: Value] {
        let tool = try #require(ToolHandlers.allTools.first { $0.name == name })
        return try #require(tool.inputSchema.objectValue)
    }

    func properties(_ name: String) throws -> [String: Value] {
        try #require(schema(name)["properties"]?.objectValue)
    }

    func required(_ name: String) throws -> Set<String> {
        Set(try schema(name)["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
    }

    /// The enum values of a property, looking through `$ref`-free schemas and `anyOf` wrappers.
    func enumValues(_ property: Value?) -> Set<String> {
        guard let object = property?.objectValue else { return [] }
        if let values = object["enum"]?.arrayValue { return Set(values.compactMap(\.stringValue)) }
        for key in ["anyOf", "oneOf"] {
            for branch in object[key]?.arrayValue ?? [] {
                let found = enumValues(branch)
                if !found.isEmpty { return found }
            }
        }
        return []
    }

    func minItems(_ property: Value?) -> Int? {
        guard let object = property?.objectValue else { return nil }
        if let n = object["minItems"]?.intValue { return n }
        for key in ["anyOf", "oneOf"] {
            for branch in object[key]?.arrayValue ?? [] {
                if let n = minItems(branch) { return n }
            }
        }
        return nil
    }

    // MARK: - Schemas

    @Test("create_transaction schema")
    func createSchema() throws {
        let props = try properties("create_transaction")
        #expect(try required("create_transaction") == ["account_id", "date", "amount"])
        #expect(Set(props.keys) == [
            "plan_id", "account_id", "date", "amount", "payee_name", "transfer_account_id", "category_id",
            "memo", "cleared", "approved", "flag_color", "subtransactions",
        ])
        #expect(enumValues(props["cleared"]) == ["cleared", "uncleared", "reconciled"])
        #expect(enumValues(props["flag_color"]) == ["red", "orange", "yellow", "green", "blue", "purple", "none"])
        #expect(minItems(props["subtransactions"]) == 2)
    }

    @Test("update_transaction schema")
    func updateSchema() throws {
        let props = try properties("update_transaction")
        #expect(try required("update_transaction") == ["transaction_id"])
        #expect(props["amount"] != nil && props["subtransactions"] != nil)
        #expect(enumValues(props["cleared"]) == ["cleared", "uncleared", "reconciled"])
        #expect(enumValues(props["flag_color"]).contains("none"))
        #expect(minItems(props["subtransactions"]) == 2)
    }

    @Test("bulk_update_transactions schema")
    func bulkSchema() throws {
        let props = try properties("bulk_update_transactions")
        #expect(try required("bulk_update_transactions").isEmpty)
        #expect(enumValues(props["cleared"]) == ["cleared", "uncleared", "reconciled"])
        #expect(enumValues(props["flag_color"]).contains("red"))
        #expect(minItems(props["transaction_ids"]) == 1)
        #expect(minItems(props["updates"]) == 1)
        #expect(props["updates"] != nil)
    }

    @Test("rename_payee and set_category_assigned schemas")
    func smallSchemas() throws {
        #expect(try required("rename_payee") == ["payee_id", "name"])
        #expect(try required("set_category_assigned") == ["month", "category_id", "amount"])
        #expect(try properties("rename_payee")["plan_id"] != nil)
        #expect(try properties("set_category_assigned")["plan_id"] != nil)
    }

    @Test("Converted write tools declare an output schema")
    func outputSchemas() throws {
        for name in ["create_transaction", "update_transaction", "bulk_update_transactions", "rename_payee", "set_category_assigned"] {
            let tool = try #require(ToolHandlers.allTools.first { $0.name == name })
            #expect(tool.outputSchema != nil, "'\(name)' outputSchema")
        }
    }

    // MARK: - Validation (no network)

    @Test("Invalid flag color fails to decode")
    func invalidFlagColor() async throws {
        let result = try await call("update_transaction", ["transaction_id": "t1", "flag_color": "magenta"])
        #expect(result.isError)
        #expect(result.text.contains("magenta") && result.text.contains("FlagColorInput"))
    }

    @Test("Invalid cleared status fails to decode")
    func invalidCleared() async throws {
        let result = try await call("create_transaction", [
            "account_id": "a", "date": "2026-01-01", "amount": 1, "cleared": "maybe",
        ])
        #expect(result.isError)
        #expect(result.text.contains("maybe") && result.text.contains("ClearedInput"))
    }

    @Test("Missing required arguments are reported")
    func missingRequired() async throws {
        let result = try await call("create_transaction", ["account_id": "a"])
        #expect(result.isError)
        #expect(result.text.contains("date") || result.text.contains("amount"))
    }

    @Test("update_transaction with no fields is rejected")
    func updateWithoutFields() async throws {
        let result = try await call("update_transaction", ["transaction_id": "t1"])
        #expect(result.isError)
        #expect(result.text.contains("at least one field"))
    }

    @Test("Malformed dates are rejected on create and update")
    func malformedDates() async throws {
        let create = try await call("create_transaction", ["account_id": "a", "date": "01/02/2026", "amount": 1])
        #expect(create.isError)
        #expect(create.text.contains("date"))
        let update = try await call("update_transaction", ["transaction_id": "t1", "date": "2026-1-2"])
        #expect(update.isError)
        #expect(update.text.contains("date"))
    }

    @Test("Split lines that don't add up are rejected before calling YNAB")
    func splitTotalMismatch() async throws {
        let result = try await call("create_transaction", [
            "account_id": "a", "date": "2026-01-01", "amount": .double(-2700),
            "subtransactions": .array([
                .object(["amount": .double(-2400), "category_id": "c1"]),
                .object(["amount": .double(-200), "category_id": "c2"]),
            ]),
        ])
        #expect(result.isError)
        #expect(result.text.contains("add up"))
    }

    @Test("A single split line is rejected")
    func singleSplitLine() async throws {
        let result = try await call("update_transaction", [
            "transaction_id": "t1", "subtransactions": .array([.object(["amount": .double(-1)])]),
        ])
        #expect(result.isError)
        #expect(result.text.contains("at least 2"))
    }

    @Test("A split line with both payee_name and transfer_account_id is rejected")
    func splitLinePayeeAndTransfer() async throws {
        let result = try await call("create_transaction", [
            "account_id": "a", "date": "2026-01-01", "amount": 2,
            "subtransactions": .array([
                .object(["amount": 1, "payee_name": "p", "transfer_account_id": "x"]),
                .object(["amount": 1]),
            ]),
        ])
        #expect(result.isError)
        #expect(result.text.contains("line 1"))
    }

    @Test("transfer_account_id with payee_name is rejected")
    func transferWithPayee() async throws {
        let result = try await call("create_transaction", [
            "account_id": "a", "date": "2026-01-01", "amount": .double(-500),
            "transfer_account_id": "b", "payee_name": "ATM",
        ])
        #expect(result.isError)
        #expect(result.text.contains("transfer_account_id"))
    }

    @Test("bulk_update_transactions rejects missing fields, empty and duplicate ids, and bad dates")
    func bulkValidation() async throws {
        let noFields = try await call("bulk_update_transactions", ["transaction_ids": .array(["a", "b"])])
        #expect(noFields.isError)
        let nothing = try await call("bulk_update_transactions", [:])
        #expect(nothing.isError)
        let emptyIds = try await call("bulk_update_transactions", ["transaction_ids": .array([]), "approved": true])
        #expect(emptyIds.isError)
        #expect(emptyIds.text.contains("transaction_ids"))
        let duplicates = try await call("bulk_update_transactions", ["transaction_ids": .array(["a", "a"]), "approved": true])
        #expect(duplicates.isError)
        #expect(duplicates.text.contains("duplicates"))
        let badDate = try await call("bulk_update_transactions", [
            "updates": .array([.object(["transaction_id": "a", "date": "11/01/2026"])]),
        ])
        #expect(badDate.isError)
        #expect(badDate.text.contains("date"))
        let badFlag = try await call("bulk_update_transactions", [
            "transaction_ids": .array(["a"]), "flag_color": "pink",
        ])
        #expect(badFlag.isError)
    }

    @Test("rename_payee rejects over-long names and set_category_assigned rejects mid-month dates")
    func smallValidation() async throws {
        let long = try await call("rename_payee", ["payee_id": "p", "name": .string(String(repeating: "x", count: 501))])
        #expect(long.isError)
        #expect(long.text.contains("500"))
        let month = try await call("set_category_assigned", ["month": "2026-01-15", "category_id": "c", "amount": 1])
        #expect(month.isError)
        #expect(month.text.contains("month"))
    }

    // MARK: - Helpers

    @Test("Split lines convert amounts to milliunits and keep fields")
    func splitLineConversion() throws {
        let lines = try ToolHandlers.splitLines(from: [
            SplitLineArgs(amount: -2400, category_id: nil, payee_name: nil, memo: nil, transfer_account_id: "acct-loan"),
            SplitLineArgs(amount: -300, category_id: "cash", payee_name: nil, memo: "kept", transfer_account_id: nil),
        ])
        #expect(lines == [
            SplitLineInput(amount: -2_400_000, transferAccountId: "acct-loan"),
            SplitLineInput(amount: -300_000, categoryId: "cash", memo: "kept"),
        ])
        #expect(try ToolHandlers.splitLines(from: nil) == nil)
    }

    @Test("validateSplitTotal accepts exact sums only")
    func splitTotal() throws {
        let lines = [SplitLineInput(amount: -2_400_000), SplitLineInput(amount: -300_000)]
        try ToolHandlers.validateSplitTotal(lines, total: -2_700_000)
        #expect(throws: YNABMCPError.self) { try ToolHandlers.validateSplitTotal(lines, total: -2_600_000) }
    }

    @Test("saveSubtransactions maps transfer accounts to transfer payees")
    func saveSubtransactions() {
        let saved = ToolHandlers.saveSubtransactions(
            [SplitLineInput(amount: -1000, transferAccountId: "acct"), SplitLineInput(amount: -500, categoryId: "c")],
            transferPayees: ["acct": "payee-transfer"]
        )
        #expect(saved[0].payeeId == "payee-transfer")
        #expect(saved[1].categoryId == "c")
    }

    @Test("Shared bulk fields apply to every transaction_id")
    func bulkShared() throws {
        let saves = try ToolHandlers.buildBulkUpdates(BulkUpdateArgs(
            transaction_ids: ["a", "b"], category_id: "c", approved: true
        ))
        #expect(saves.map(\.id) == ["a", "b"])
        #expect(saves.allSatisfy { $0.approved == true && $0.categoryId == "c" && $0.payeeName == nil })
    }

    @Test("Per-item updates override shared fields and may add ids")
    func bulkPerItem() throws {
        let saves = try ToolHandlers.buildBulkUpdates(BulkUpdateArgs(
            transaction_ids: ["a", "b"],
            memo: "shared",
            approved: true,
            flag_color: .red,
            cleared: .cleared,
            updates: [
                BulkUpdateItem(transaction_id: "b", payee_name: "Corner Market", memo: "Springfield, IL"),
                BulkUpdateItem(transaction_id: "c", payee_name: "Starbucks", date: "2026-11-01"),
            ]
        ))
        #expect(saves.map(\.id) == ["a", "b", "c"])
        #expect(saves[0].memo == "shared" && saves[0].payeeName == nil && saves[0].approved == true)
        #expect(saves[0].flagColor == .red && saves[0].cleared == .cleared)
        #expect(saves[1].payeeName == "Corner Market" && saves[1].memo == "Springfield, IL")
        #expect(saves[2].payeeName == "Starbucks" && saves[2].date == "2026-11-01" && saves[2].memo == "shared")
    }

    @Test("buildBulkUpdates rejects empty, duplicate and change-less input")
    func buildValidation() {
        #expect(throws: YNABMCPError.self) { try ToolHandlers.buildBulkUpdates(BulkUpdateArgs()) }
        #expect(throws: YNABMCPError.self) { try ToolHandlers.buildBulkUpdates(BulkUpdateArgs(transaction_ids: ["a"])) }
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.buildBulkUpdates(BulkUpdateArgs(transaction_ids: ["a", "a"], approved: true))
        }
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.buildBulkUpdates(BulkUpdateArgs(updates: [
                BulkUpdateItem(transaction_id: "a", memo: "x"), BulkUpdateItem(transaction_id: "a", memo: "y"),
            ]))
        }
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.buildBulkUpdates(BulkUpdateArgs(updates: [BulkUpdateItem(transaction_id: "", memo: "no id")]))
        }
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.buildBulkUpdates(BulkUpdateArgs(updates: []))
        }
    }

    @Test("A per-item payee replaces a shared payee rather than mixing payee_id and payee_name")
    func mergedPayee() {
        let shared = TransactionChanges(payeeId: "p1", memo: "m")
        let merged = TransactionChanges(payeeName: "New").merged(over: shared)
        #expect(merged.payeeId == nil && merged.payeeName == "New" && merged.memo == "m")
        #expect(TransactionChanges().merged(over: shared) == shared)
    }
}
