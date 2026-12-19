import Foundation
import Testing
import MCP
import SwiftYNAB
@testable import YNABMCPLib

@Suite("Coverage tools")
struct CoverageToolsTests {

    static let readNames = [
        "get_payee", "list_payee_locations", "list_money_movements", "get_scheduled_transaction",
        "get_plan_settings", "get_plan_overview", "get_user",
    ]
    static let writeNames = ["create_transactions", "import_transactions", "create_payee", "delete_payee"]

    func runtime() -> ToolRuntime {
        ToolRuntime(client: YNABClient(
            accessToken: "fake-token",
            rateLimiter: RateLimiter(maxRequests: 200, windowSeconds: 3600)
        ))
    }

    func call(_ name: String, _ arguments: [String: Value]) async throws -> (isError: Bool, text: String) {
        let result = try await ToolHandlers.handleCall(name: name, arguments: arguments, runtime: runtime())
        var text = ""
        if case .text(let t, _, _) = result.content.first { text = t }
        return (result.isError == true, text)
    }

    func tool(_ name: String) throws -> MCP.Tool {
        try #require(ToolHandlers.allTools.first { $0.name == name })
    }

    func required(_ name: String) throws -> Set<String> {
        let schema = try #require(tool(name).inputSchema.objectValue)
        return Set(schema["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
    }

    static func row(
        account: String = "a1", date: String = "2026-12-18", amount: Double = -10,
        payee: String? = "Cafe", transfer: String? = nil, importId: String? = nil,
        splits: [SplitLineArgs]? = nil
    ) -> BatchTransactionArgs {
        BatchTransactionArgs(
            account_id: account, date: date, amount: amount, payee_name: payee,
            transfer_account_id: transfer, subtransactions: splits, import_id: importId
        )
    }

    // MARK: - Registration

    @Test("Read tools are read-only and served in read-only mode; write tools are not")
    func registration() throws {
        let served = Set(ToolHandlers.tools(readOnly: true).map(\.name))
        for name in Self.readNames {
            #expect(served.contains(name), "\(name) missing in read-only mode")
            #expect(try tool(name).annotations.readOnlyHint == true)
            #expect(try tool(name).outputSchema != nil)
        }
        for name in Self.writeNames {
            #expect(!served.contains(name), "\(name) served in read-only mode")
            #expect(try tool(name).annotations.readOnlyHint == false)
            #expect(try tool(name).annotations.destructiveHint == (name == "delete_payee"))
        }
        #expect(try tool("import_transactions").annotations.openWorldHint == true)
    }

    @Test("Required arguments")
    func requiredArguments() throws {
        #expect(try required("create_transactions") == ["transactions"])
        #expect(try required("get_payee") == ["payee_id"])
        #expect(try required("create_payee") == ["name"])
        #expect(try required("get_scheduled_transaction") == ["scheduled_transaction_id"])
        for name in ["import_transactions", "list_payee_locations", "list_money_movements", "get_plan_settings", "get_plan_overview", "get_user"] {
            #expect(try required(name).isEmpty, "\(name) should need no arguments")
        }
    }

    // MARK: - create_transactions validation

    @Test("A valid batch builds NewTransactions with milliunits, defaults and import IDs")
    func validBatch() throws {
        let pending = try ToolHandlers.pendingTransactions([
            Self.row(amount: -42.5, importId: "YNAB:-42500:2026-12-18:1"),
            Self.row(account: "a2", amount: 100, payee: nil, transfer: "a1"),
        ])
        #expect(pending.count == 2)
        #expect(pending[0].amount == -42_500)
        #expect(pending[0].cleared == .uncleared && pending[0].approved)
        #expect(pending[0].importId == "YNAB:-42500:2026-12-18:1")
        #expect(pending.flatMap(\.transferAccountIds) == ["a1"])
        let built = pending[1].build(transferPayees: ["a1": "payee-a1"])
        #expect(built.payeeId == "payee-a1")
        #expect(built.amount == 100_000)
    }

    @Test("Errors name the row that failed")
    func rowErrors() {
        #expect(throws: YNABMCPError.invalidParameter("transactions[1].date", detail: "'12/18/2026' is not a valid YYYY-MM-DD date")) {
            try ToolHandlers.pendingTransactions([Self.row(), Self.row(date: "12/18/2026")])
        }
        #expect(throws: YNABMCPError.missingParameter("transactions[0].account_id")) {
            try ToolHandlers.pendingTransactions([Self.row(account: "")])
        }
    }

    @Test("Transfers can't also have a payee name, and split totals must match")
    func transferAndSplits() {
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.pendingTransactions([Self.row(payee: "Cafe", transfer: "a2")])
        }
        let lines = [
            SplitLineArgs(amount: -5, category_id: "c1"),
            SplitLineArgs(amount: -4, category_id: "c2"),
        ]
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.pendingTransactions([Self.row(amount: -10, splits: lines)])
        }
        #expect(throws: Never.self) {
            try ToolHandlers.pendingTransactions([Self.row(amount: -9, splits: lines)])
        }
    }

    @Test("Import IDs must be short and unique within the call")
    func importIds() {
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.pendingTransactions([Self.row(importId: String(repeating: "x", count: 37))])
        }
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.pendingTransactions([Self.row(importId: "dup"), Self.row(importId: "dup")])
        }
        // YNAB scopes import_id to one account, so the same ID on two accounts is allowed.
        #expect(throws: Never.self) {
            try ToolHandlers.pendingTransactions([
                Self.row(account: "checking", importId: "YNAB:-42500:2026-12-18:1"),
                Self.row(account: "card", importId: "YNAB:-42500:2026-12-18:1"),
            ])
        }
    }

    @Test("An empty batch is rejected before calling YNAB")
    func emptyBatch() async throws {
        let result = try await call("create_transactions", ["transactions": []])
        #expect(result.isError)
        #expect(result.text.contains("transactions"))
    }

    // MARK: - Other validation before any API call

    @Test("create_payee rejects blank and overlong names")
    func payeeNames() async throws {
        #expect(try await call("create_payee", ["name": "  "]).isError)
        let long = try await call("create_payee", ["name": .string(String(repeating: "x", count: 501))])
        #expect(long.isError && long.text.contains("500"))
    }

    @Test("list_payee_locations takes payee_id or payee_location_id, not both")
    func locationFilters() async throws {
        let result = try await call("list_payee_locations", ["payee_id": "p1", "payee_location_id": "l1"])
        #expect(result.isError && result.text.contains("not both"))
    }

    @Test("list_money_movements checks month and limit")
    func movementArgs() async throws {
        #expect(try await call("list_money_movements", ["month": "2026-12-18"]).isError)
        #expect(try await call("list_money_movements", ["limit": 0]).isError)
    }

    // MARK: - Pure helpers

    @Test("Money movements sort newest first and get category names; nil is Ready to Assign")
    func movementRows() {
        func movement(_ id: String, _ at: String, from: String?, to: String?, _ amount: Int) -> MoneyMovement {
            MoneyMovement(
                id: id, month: "2026-12-01", movedAt: at, note: nil, moneyMovementGroupId: "g",
                performedByUserId: nil, fromCategoryId: from, toCategoryId: to,
                amount: amount, amountFormatted: nil, amountCurrency: nil
            )
        }
        let rows = ToolHandlers.moneyMovementRows(
            [
                movement("old", "2026-12-01T10:00:00Z", from: nil, to: "c1", 50_000),
                movement("new", "2026-12-18T10:00:00Z", from: "c1", to: "c2", 12_340),
            ],
            names: ["c1": "Groceries", "c2": "Dining"]
        )
        #expect(rows.map(\.id) == ["new", "old"])
        #expect(rows[0].from_category_name == "Groceries" && rows[0].to_category_name == "Dining")
        #expect(rows[0].amount == 12.34)
        #expect(rows[1].from_category_id == nil && rows[1].from_category_name == nil)
    }

    // MARK: - delete_payee (sent directly; not in SwiftYNAB 5.1.0)

    static let p1 = "11111111-1111-4111-8111-111111111111"
    static let p2 = "22222222-2222-4222-8222-222222222222"

    @Test("The DELETE request has the path, query, method and auth header the API expects")
    func deletePayeeRequest() throws {
        let request = try YNABClient.deletePayeeRequest(
            accessToken: "tok", planId: "last-used", payeeId: Self.p1, replacementPayeeId: Self.p2
        )
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.absoluteString == "https://api.ynab.com/v1/plans/last-used/payees/\(Self.p1)?replacement_payee_id=\(Self.p2)")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
        let bare = try YNABClient.deletePayeeRequest(accessToken: "tok", planId: "default", payeeId: Self.p1, replacementPayeeId: nil)
        #expect(bare.url?.query == nil)
        let byUUID = try YNABClient.deletePayeeRequest(accessToken: "tok", planId: Self.p2, payeeId: Self.p1, replacementPayeeId: nil)
        #expect(byUUID.url?.path == "/v1/plans/\(Self.p2)/payees/\(Self.p1)")
    }

    @Test("IDs that aren't UUIDs (or a plan alias) are rejected, so they can't change the path or query",
          arguments: ["..", ".", "../accounts?x=1", "p-1", "", "\(p1)/x"])
    func deletePayeeRejectsBadIds(bad: String) {
        #expect(throws: YNABMCPError.self) {
            try YNABClient.deletePayeeRequest(accessToken: "tok", planId: "last-used", payeeId: bad, replacementPayeeId: nil)
        }
        #expect(throws: YNABMCPError.self) {
            try YNABClient.deletePayeeRequest(accessToken: "tok", planId: "last-used", payeeId: Self.p1, replacementPayeeId: bad)
        }
        #expect(throws: YNABMCPError.self) {
            try YNABClient.deletePayeeRequest(accessToken: "tok", planId: bad, payeeId: Self.p1, replacementPayeeId: nil)
        }
    }

    @Test("Direct requests refuse redirects")
    func noRedirects() async {
        let url = URL(string: "https://api.ynab.com/v1/x")!
        let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: nil)!
        let next = URLRequest(url: URL(string: "https://example.com/")!)
        let task = URLSession.shared.dataTask(with: url)
        let result = await NoRedirects().urlSession(.shared, task: task, willPerformHTTPRedirection: response, newRequest: next)
        #expect(result == nil)
    }

    @Test("A success body decodes to the payee; an API error keeps YNAB's id and detail; an unreadable 2xx still counts as deleted")
    func deletePayeeDecoding() throws {
        let ok = Data(#"{"data":{"payee":{"id":"p-1","name":"Old Cafe","transfer_account_id":null,"deleted":true},"server_knowledge":5}}"#.utf8)
        let payee = try YNABClient.decodeDeletePayee(data: ok, status: 200, payeeId: "p-1")
        #expect(payee.id == "p-1" && payee.name == "Old Cafe" && payee.deleted)

        let bad = Data(#"{"error":{"id":"400","name":"bad_request","detail":"Transfer payees cannot be deleted"}}"#.utf8)
        #expect {
            try YNABClient.decodeDeletePayee(data: bad, status: 400, payeeId: "p-1")
        } throws: { error in
            guard case SwiftYNABError.apiError(let detail) = error else { return false }
            return detail.detail == "Transfer payees cannot be deleted"
        }
        #expect(throws: SwiftYNABError.self) {
            try YNABClient.decodeDeletePayee(data: Data("<html>".utf8), status: 502, payeeId: "p-1")
        }
        let odd = try YNABClient.decodeDeletePayee(data: Data("{}".utf8), status: 200, payeeId: "p-9")
        #expect(odd.id == "p-9" && odd.deleted)
    }

    @Test("delete_payee refuses to replace a payee with itself, before asking or calling YNAB")
    func deletePayeeSelf() async throws {
        let result = try await call("delete_payee", ["payee_id": .string(Self.p1), "replacement_payee_id": .string(Self.p1.lowercased())])
        #expect(result.isError && result.text.contains("must differ"))
    }

    actor AskLog {
        var messages: [String] = []
        func record(_ message: String) { messages.append(message) }
    }

    @Test("delete_payee asks only after the lookup: a failed lookup never reaches the question")
    func deletePayeeLookupFirst() async throws {
        let log = AskLog()
        let runtime = ToolRuntime(
            client: YNABClient(accessToken: "fake", rateLimiter: RateLimiter(maxRequests: 200, windowSeconds: 3600)),
            confirm: { message in await log.record(message); return .confirmed }
        )
        // A well-formed ID passes validation; the fake token makes the lookup fail.
        let result = try await ToolHandlers.handleCall(name: "delete_payee", arguments: ["payee_id": .string(Self.p1)], runtime: runtime)
        #expect(result.isError == true)
        #expect(await log.messages.isEmpty)
    }

    @Test("delete_payee rejects bad IDs and self-replacement in any letter case before any request",
          arguments: [
            ["payee_id": "p1"],
            ["payee_id": .string(p1), "replacement_payee_id": "../x"],
            ["payee_id": .string(p1.uppercased()), "replacement_payee_id": .string(p1)],
          ] as [[String: Value]])
    func deletePayeeValidation(args: [String: Value]) async throws {
        let limiter = RateLimiter(maxRequests: 200, windowSeconds: 3600)
        let runtime = ToolRuntime(client: YNABClient(accessToken: "fake", rateLimiter: limiter), confirm: { _ in .confirmed })
        let result = try await ToolHandlers.handleCall(name: "delete_payee", arguments: args, runtime: runtime)
        #expect(result.isError == true)
        #expect(await limiter.remaining == 200)
    }

    @Test("merge_payees is destructive but not idempotent")
    func mergeAnnotations() {
        #expect(ToolHandlers.mergeAnnotations.destructiveHint == true)
        #expect(ToolHandlers.mergeAnnotations.idempotentHint == false)
    }
}
