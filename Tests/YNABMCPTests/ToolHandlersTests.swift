import Foundation
import Testing
import MCP
import SwiftYNAB
@testable import YNABMCPLib

@Suite("ToolHandlers")
struct ToolHandlersTests {

    static let readToolNames: Set<String> = [
        "list_plans",
        "list_accounts",
        "get_account",
        "list_categories",
        "get_category",
        "get_payee",
        "list_payee_locations",
        "list_money_movements",
        "get_scheduled_transaction",
        "get_plan_settings",
        "get_plan_overview",
        "get_user",
        "get_plan_summary",
        "get_month_summary",
        "list_transactions",
        "get_transaction",
        "get_transactions_by_payee",
        "get_transactions_by_category",
        "list_payees",
        "list_scheduled_transactions",
        "spending_report",
        "monthly_trends",
        "recurring_charges",
    ]

    static let writeToolNames: Set<String> = [
        "create_transaction",
        "update_transaction",
        "bulk_update_transactions",
        "delete_transaction",
        "rename_payee",
        "merge_payees",
        "set_category_assigned",
        "move_category_assigned",
        "create_category_group",
        "update_category_group",
        "create_category",
        "update_category",
        "create_transactions",
        "import_transactions",
        "create_payee",
        "delete_payee",
        "create_account",
        "reconcile_account",
        "create_scheduled_transaction",
        "update_scheduled_transaction",
        "delete_scheduled_transaction",
    ]

    static let destructiveToolNames: Set<String> = ["delete_transaction", "delete_scheduled_transaction", "delete_payee", "merge_payees"]

    func makeClient() -> YNABClient {
        YNABClient(accessToken: "fake-token", rateLimiter: RateLimiter(maxRequests: 200, windowSeconds: 3600))
    }

    func text(of result: CallTool.Result) -> String {
        guard case .text(let text, _, _) = result.content.first else {
            Issue.record("Expected text content")
            return ""
        }
        return text
    }

    // MARK: - Registry

    @Test("Tool names match expected set")
    func toolNameSet() {
        let names = Set(ToolHandlers.allTools.map(\.name))
        #expect(names == Self.readToolNames.union(Self.writeToolNames))
        #expect(ToolHandlers.allTools.count == names.count, "Tool names must be unique")
    }

    @Test("Tool names are snake_case")
    func toolNamesSnakeCase() {
        for tool in ToolHandlers.allTools {
            #expect(tool.name.allSatisfy { $0.isLowercase || $0 == "_" }, "'\(tool.name)' should be snake_case")
        }
    }

    @Test("Every tool has a title and description")
    func toolsHaveTitlesAndDescriptions() {
        for tool in ToolHandlers.allTools {
            #expect(!(tool.description ?? "").isEmpty, "'\(tool.name)' needs a description")
            #expect(!(tool.title ?? "").isEmpty, "'\(tool.name)' needs a title")
            #expect(tool.annotations.title == tool.title, "'\(tool.name)' annotation title should match")
        }
    }

    @Test("Read tools are annotated read-only and idempotent")
    func readToolAnnotations() {
        for spec in ToolHandlers.allSpecs where Self.readToolNames.contains(spec.tool.name) {
            #expect(!spec.isWrite)
            #expect(spec.tool.annotations.readOnlyHint == true)
            #expect(spec.tool.annotations.idempotentHint == true)
        }
    }

    @Test("Write tools are annotated as writes; only deletes are destructive")
    func writeToolAnnotations() {
        for spec in ToolHandlers.allSpecs where Self.writeToolNames.contains(spec.tool.name) {
            #expect(spec.isWrite)
            #expect(spec.tool.annotations.readOnlyHint == false)
            let destructive = Self.destructiveToolNames.contains(spec.tool.name)
            #expect(spec.tool.annotations.destructiveHint == destructive, "'\(spec.tool.name)' destructiveHint")
        }
        #expect(ToolHandlers.createTransaction.tool.annotations.idempotentHint == false)
        #expect(ToolHandlers.updateTransaction.tool.annotations.idempotentHint == true)
    }

    @Test("Schemas are closed objects whose required keys exist as properties")
    func schemasAreWellFormed() {
        for tool in ToolHandlers.allTools {
            guard let schema = tool.inputSchema.objectValue else {
                Issue.record("'\(tool.name)' inputSchema should be an object")
                continue
            }
            #expect(schema["type"]?.stringValue == "object")
            #expect(schema["additionalProperties"]?.boolValue == false)
            let properties = schema["properties"]?.objectValue ?? [:]
            for key in schema["required"]?.arrayValue?.compactMap(\.stringValue) ?? [] {
                #expect(properties[key] != nil, "'\(tool.name)' requires undeclared '\(key)'")
            }
        }
    }

    @Test("plan_id is optional on every tool")
    func planIdOptional() {
        for tool in ToolHandlers.allTools where !["list_plans", "get_user"].contains(tool.name) {
            let schema = tool.inputSchema.objectValue
            #expect(schema?["properties"]?.objectValue?["plan_id"] != nil, "'\(tool.name)' should accept plan_id")
            let required = schema?["required"]?.arrayValue?.compactMap(\.stringValue) ?? []
            #expect(!required.contains("plan_id"), "'\(tool.name)' should not require plan_id")
        }
    }

    // MARK: - Read-only mode

    @Test("Read-only mode hides write tools")
    func readOnlyHidesWrites() {
        let names = Set(ToolHandlers.tools(readOnly: true).map(\.name))
        #expect(names == Self.readToolNames)
        #expect(ToolHandlers.tools(readOnly: false).count == ToolHandlers.allTools.count)
    }

    @Test("Read-only mode rejects write calls as unknown tools, without touching YNAB")
    func readOnlyRejectsWrites() async {
        await #expect(throws: MCPError.self) {
            _ = try await ToolHandlers.handleCall(
                name: "create_transaction",
                arguments: ["account_id": "a", "date": "2026-01-01", "amount": .double(-1)],
                runtime: ToolRuntime(client: makeClient()),
                readOnly: true
            )
        }
    }

    @Test("Unknown tool is a protocol error, not a tool result")
    func unknownToolThrows() async {
        await #expect(throws: MCPError.self) {
            _ = try await ToolHandlers.handleCall(
                name: "nonexistent_tool", arguments: nil, runtime: ToolRuntime(client: makeClient())
            )
        }
    }

    // MARK: - Typed tool contract

    @Test("Every tool declares an output schema and a closed, typed input schema")
    func toolsAreFullyTyped() {
        for tool in ToolHandlers.allTools {
            #expect(tool.outputSchema != nil, "'\(tool.name)' needs an outputSchema")
            #expect(tool.outputSchema?.objectValue?["type"]?.stringValue == "object", "'\(tool.name)' output must be an object")
        }
    }

    @Test("Missing required arguments come back as a tool error naming the field")
    func missingArgumentIsToolError() async throws {
        let result = try await ToolHandlers.handleCall(
            name: "delete_transaction", arguments: [:], runtime: ToolRuntime(client: makeClient())
        )
        #expect(result.isError == true)
        #expect(text(of: result).contains("transaction_id"))
    }

    @Test("A declined confirmation stops a delete before any API call")
    func declinedDeleteShortCircuits() async throws {
        let runtime = ToolRuntime(client: makeClient()) { _ in .declined }
        let result = try await ToolHandlers.handleCall(
            name: "delete_transaction", arguments: ["transaction_id": "t1"], runtime: runtime
        )
        #expect(result.isError == true)
        #expect(text(of: result).contains("declined"))
    }

    @Test("Every list tool that can return unbounded rows exposes a limit")
    func listToolsHaveLimits() {
        for name in ["list_transactions", "get_transactions_by_payee", "get_transactions_by_category", "list_payees"] {
            let tool = ToolHandlers.allTools.first { $0.name == name }
            #expect(tool?.inputSchema.objectValue?["properties"]?.objectValue?["limit"] != nil, "'\(name)' needs limit")
        }
    }

    // MARK: - Splits

    @Test("validateSplitTotal accepts exact sums only")
    func validateSplitTotal() throws {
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
        #expect(saved[0].categoryId == nil)
        #expect(saved[1].payeeId == nil)
        #expect(saved[1].categoryId == "c")
    }

    // MARK: - Typed input helpers

    @Test("planId falls back to the client default")
    func planIdDefault() {
        let client = YNABClient(accessToken: "x", rateLimiter: RateLimiter(), defaultPlanId: "plan-123")
        #expect(ToolHandlers.planId(nil, client: client) == "plan-123")
        #expect(ToolHandlers.planId("", client: client) == "plan-123")
        #expect(ToolHandlers.planId("other", client: client) == "other")
        #expect(makeClient().defaultPlanId == "last-used")
    }

    @Test("required rejects nil and empty strings")
    func requiredString() throws {
        #expect(try ToolHandlers.required("v", "k") == "v")
        #expect(throws: YNABMCPError.missingParameter("k")) { try ToolHandlers.required(nil, "k") }
        #expect(throws: YNABMCPError.missingParameter("k")) { try ToolHandlers.required("", "k") }
    }

    @Test("parseDate accepts only strict YYYY-MM-DD")
    func parseDate() {
        #expect(ToolHandlers.parseDate("2025-06-15").map(Formatters.isoDay) == "2025-06-15")
        #expect(ToolHandlers.parseDate(nil) == nil)
        #expect(ToolHandlers.parseDate("not-a-date") == nil)
        #expect(ToolHandlers.parseDate("2025-6-15") == nil)
        #expect(ToolHandlers.parseDate("2025-02-30") == nil)
    }

    @Test("optionalDate and requireDate reject malformed dates")
    func dateHelpers() throws {
        #expect(try ToolHandlers.optionalDate(nil, "d") == nil)
        #expect(try ToolHandlers.requireDate("2026-01-02", "d") == "2026-01-02")
        #expect(throws: YNABMCPError.self) { try ToolHandlers.optionalDate("01/02/2026", "d") }
        #expect(throws: YNABMCPError.self) { try ToolHandlers.requireDate("2026-13-01", "d") }
    }

    @Test("requireMonth accepts 'current' and first-of-month dates only")
    func requireMonth() throws {
        #expect(try ToolHandlers.requireMonth("current") == "current")
        #expect(try ToolHandlers.requireMonth("Current") == "current")
        #expect(try ToolHandlers.requireMonth("2026-03-01") == "2026-03-01")
        #expect(throws: YNABMCPError.self) { try ToolHandlers.requireMonth("2026-03-15") }
        #expect(throws: YNABMCPError.self) { try ToolHandlers.requireMonth("March") }
    }

    @Test("boundedLimit defaults, accepts in-range, rejects out-of-range")
    func boundedLimit() throws {
        #expect(try ToolHandlers.boundedLimit(nil, default: 300, max: 1000) == 300)
        #expect(try ToolHandlers.boundedLimit(50, default: 300, max: 1000) == 50)
        #expect(throws: YNABMCPError.self) { try ToolHandlers.boundedLimit(1001, default: 300, max: 1000) }
        #expect(throws: YNABMCPError.self) { try ToolHandlers.boundedLimit(0, default: 300, max: 1000) }
    }

    @Test("applyLimit truncates and explains")
    func applyLimit() {
        let (rows, note) = ToolHandlers.applyLimit(Array(1...5), limit: 3)
        #expect(rows == [1, 2, 3])
        #expect(note.contains("3 of 5"))
        let (all, none) = ToolHandlers.applyLimit(Array(1...2), limit: 3)
        #expect(all == [1, 2])
        #expect(none.isEmpty)
    }
}

extension Formatters {
    static func isoDay(_ date: Date) -> String {
        ToolHandlers.isoDay(date)
    }
}
