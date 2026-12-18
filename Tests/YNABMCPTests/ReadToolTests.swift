import Foundation
import Testing
import MCP
@testable import YNABMCPLib

@Suite("Read and report tools")
struct ReadToolTests {

    static let runtime = ToolRuntime(
        client: YNABClient(accessToken: "fake-token", rateLimiter: RateLimiter(maxRequests: 200, windowSeconds: 3600))
    )

    static func tool(_ name: String) throws -> MCP.Tool {
        try #require(ToolHandlers.allTools.first { $0.name == name })
    }

    static func properties(_ name: String) throws -> Set<String> {
        let schema = try tool(name).inputSchema.objectValue
        return Set(schema?["properties"]?.objectValue?.keys.map { $0 } ?? [])
    }

    static func required(_ name: String) throws -> Set<String> {
        let schema = try tool(name).inputSchema.objectValue
        return Set(schema?["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
    }

    static func call(_ name: String, _ args: [String: Value]) async throws -> CallTool.Result {
        try await ToolHandlers.handleCall(name: name, arguments: args, runtime: runtime)
    }

    // MARK: - Schemas

    static let schemaCases: [(name: String, properties: Set<String>, required: Set<String>)] = [
        ("get_plan_summary", ["plan_id"], []),
        ("list_categories", ["plan_id", "include_hidden"], []),
        ("get_month_summary", ["plan_id", "month"], ["month"]),
        ("list_transactions",
         ["plan_id", "account_id", "since_date", "until_date", "limit", "days", "type", "category_name",
          "exclude_transfers", "exclude_reconciliation", "on_budget_only", "sort_by"], []),
        ("get_transactions_by_payee", ["plan_id", "payee_id", "since_date", "until_date", "limit"], ["payee_id"]),
        ("get_transactions_by_category", ["plan_id", "category_id", "since_date", "until_date", "limit"], ["category_id"]),
        ("list_payees", ["plan_id", "name_contains", "limit"], []),
        ("spending_report", ["plan_id", "since_date", "until_date", "group_by", "account_id", "limit"], []),
        ("monthly_trends", ["plan_id", "since_month", "until_month"], []),
    ]

    @Test("input schemas expose the expected properties and required keys", arguments: schemaCases)
    func inputSchemas(_ testCase: (name: String, properties: Set<String>, required: Set<String>)) throws {
        #expect(try Self.properties(testCase.name) == testCase.properties)
        #expect(try Self.required(testCase.name) == testCase.required)
    }

    @Test("every converted tool declares an output schema and is read-only")
    func outputSchemas() throws {
        for testCase in Self.schemaCases {
            let tool = try Self.tool(testCase.name)
            #expect(tool.outputSchema != nil, "\(testCase.name) has no outputSchema")
            #expect(tool.annotations.readOnlyHint == true)
        }
    }

    // MARK: - Validation happens before any API call

    static let badInputs: [(tool: String, args: [String: Value])] = [
        ("get_month_summary", [:]),
        ("get_month_summary", ["month": "2025-03-15"]),
        ("get_month_summary", ["month": "not-a-month"]),
        ("list_transactions", ["since_date": "2025-13-45"]),
        ("list_transactions", ["until_date": "yesterday"]),
        ("list_transactions", ["limit": 0]),
        ("list_transactions", ["limit": 5000]),
        ("list_transactions", ["days": 0]),
        ("list_transactions", ["type": "bogus"]),
        ("list_transactions", ["sort_by": "payee"]),
        ("get_transactions_by_payee", [:]),
        ("get_transactions_by_payee", ["payee_id": "p", "since_date": "bad"]),
        ("get_transactions_by_payee", ["payee_id": "p", "limit": 1001]),
        ("get_transactions_by_category", [:]),
        ("get_transactions_by_category", ["category_id": "c", "until_date": "2025-02-30"]),
        ("list_payees", ["limit": 0]),
        ("list_payees", ["limit": 1001]),
        ("spending_report", ["since_date": "2025/01/01"]),
        ("spending_report", ["group_by": "weekday"]),
        ("spending_report", ["limit": 501]),
        ("monthly_trends", ["since_month": "2025-03-10"]),
        ("monthly_trends", ["until_month": "soon"]),
    ]

    @Test("bad input returns an error result", arguments: badInputs)
    func badInput(_ testCase: (tool: String, args: [String: Value])) async throws {
        let result = try await Self.call(testCase.tool, testCase.args)
        #expect(result.isError == true, "\(testCase.tool) accepted \(testCase.args)")
    }

    // MARK: - Helpers

    @Test("month validation accepts current and first-of-month")
    func months() throws {
        #expect(try ToolHandlers.requireMonth("current") == "current")
        #expect(try ToolHandlers.requireMonth("2025-03-01") == "2025-03-01")
        #expect(throws: YNABMCPError.self) { try ToolHandlers.requireMonth("2025-03-02") }
    }

    @Test("boundedLimit defaults, accepts in-range, rejects out-of-range")
    func limits() throws {
        #expect(try ToolHandlers.boundedLimit(nil, default: 300, max: 1000) == 300)
        #expect(try ToolHandlers.boundedLimit(50, default: 300, max: 1000) == 50)
        #expect(throws: YNABMCPError.self) { try ToolHandlers.boundedLimit(1001, default: 300, max: 1000) }
        #expect(throws: YNABMCPError.self) { try ToolHandlers.boundedLimit(0, default: 300, max: 1000) }
    }

    @Test("spending report data mirrors the text: limit roll-up and shares")
    func spendingData() {
        let lines = [
            ReportLine(date: "2025-01-02", amount: -30_000, categoryName: "Food", payeeName: "A"),
            ReportLine(date: "2025-01-03", amount: -10_000, categoryName: "Fun", payeeName: "B"),
            ReportLine(date: "2025-01-04", amount: -10_000, categoryName: "Gas", payeeName: "C"),
        ]
        let report = Reports.spending(lines, groupBy: .category)
        let out = ToolHandlers.spendingReportOut(
            report, groupBy: .category, since: Date(timeIntervalSince1970: 0), until: nil, limit: 1
        )
        #expect(out.rows.count == 2)
        #expect(out.rows[0].group == "Food")
        #expect(out.rows[0].outflow == -30)
        #expect(out.rows[0].share_percent == 60)
        #expect(out.rows[1].group == "(2 more)")
        #expect(out.rows[1].transactions == 2)
        #expect(out.truncated)
        #expect(out.total_net == -50)
        #expect(out.until_date == nil)
    }
}
