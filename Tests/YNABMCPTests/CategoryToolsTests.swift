import Foundation
import Testing
import MCP
import SwiftYNAB
@testable import YNABMCPLib

@Suite("Category tools")
struct CategoryToolsTests {

    static let names = ["get_category", "create_category_group", "update_category_group", "create_category", "update_category"]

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

    func properties(_ name: String) throws -> Set<String> {
        let schema = try #require(tool(name).inputSchema.objectValue)
        return Set(try #require(schema["properties"]?.objectValue).keys)
    }

    // MARK: - Registration and schemas

    @Test("All category tools are registered with output schemas")
    func registered() throws {
        for name in Self.names {
            #expect(try tool(name).outputSchema != nil, "\(name) has no outputSchema")
        }
    }

    @Test("get_category is read-only and stays in read-only mode; writes do not")
    func readOnlyMode() throws {
        let served = Set(ToolHandlers.tools(readOnly: true).map(\.name))
        #expect(served.contains("get_category"))
        for name in Self.names.dropFirst() {
            #expect(!served.contains(name), "\(name) should not be served read-only")
            #expect(try tool(name).annotations.readOnlyHint == false)
            #expect(try tool(name).annotations.destructiveHint == false)
        }
        #expect(try tool("create_category").annotations.idempotentHint == false)
        #expect(try tool("update_category").annotations.idempotentHint == true)
    }

    @Test("Required arguments match the API")
    func requiredArguments() throws {
        #expect(try required("get_category") == ["category_id"])
        #expect(try required("create_category_group") == ["name"])
        #expect(try required("update_category_group") == ["category_group_id", "name"])
        #expect(try required("create_category") == ["category_group_id", "name"])
        #expect(try required("update_category") == ["category_id"])
        #expect(try properties("update_category") == [
            "plan_id", "category_id", "name", "note", "category_group_id", "goal_target",
            "remove_goal_target", "goal_target_date", "goal_needs_whole_amount", "goal_frequency",
        ])
    }

    // MARK: - Goal rules (from YNAB's API spec)

    @Test("A target amount converts to milliunits")
    func targetAmount() throws {
        let goal = try ToolHandlers.goalFields(target: 70, targetDate: nil, needsWholeAmount: nil, frequency: nil)
        #expect(goal.target == .set(70_000))
        #expect(goal.frequency == nil)
    }

    @Test("Negative and non-finite targets are rejected")
    func negativeTarget() {
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.goalFields(target: -1, targetDate: nil, needsWholeAmount: nil, frequency: nil)
        }
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.goalFields(target: .infinity, targetDate: nil, needsWholeAmount: nil, frequency: nil)
        }
    }

    @Test("A zero target (or one that rounds to zero) is refused: YNAB would treat it as removal")
    func zeroTarget() {
        for amount in [0, 0.0004] {
            #expect(throws: YNABMCPError.self) {
                try ToolHandlers.goalFields(target: amount, targetDate: nil, needsWholeAmount: nil, frequency: nil)
            }
            #expect(throws: YNABMCPError.self) {
                try ToolHandlers.goalFields(target: amount, targetDate: nil, needsWholeAmount: nil, frequency: .weekly)
            }
        }
    }

    @Test("A frequency needs a target")
    func frequencyNeedsTarget() {
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.goalFields(target: nil, targetDate: nil, needsWholeAmount: nil, frequency: .monthly)
        }
    }

    @Test("Yearly needs a date, weekly can't have one, monthly may")
    func frequencyDates() throws {
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.goalFields(target: 895, targetDate: nil, needsWholeAmount: nil, frequency: .yearly)
        }
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.goalFields(target: 20, targetDate: "2027-01-04", needsWholeAmount: nil, frequency: .weekly)
        }
        let yearly = try ToolHandlers.goalFields(target: 895, targetDate: "2027-09-23", needsWholeAmount: true, frequency: .yearly)
        #expect(yearly.frequency == .yearly && yearly.targetDate == "2027-09-23" && yearly.needsWholeAmount == true)
        let monthly = try ToolHandlers.goalFields(target: 112, targetDate: "2027-01-01", needsWholeAmount: nil, frequency: .monthly)
        #expect(monthly.frequency == .monthly)
    }

    @Test("Malformed target dates are rejected")
    func badDate() {
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.goalFields(target: 10, targetDate: "2027-13-01", needsWholeAmount: nil, frequency: nil)
        }
    }

    @Test("Removing a target can't be combined with other goal fields")
    func removeTarget() throws {
        let goal = try ToolHandlers.goalFields(target: nil, remove: true, targetDate: nil, needsWholeAmount: nil, frequency: nil)
        #expect(goal.target == .remove)
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.goalFields(target: 10, remove: true, targetDate: nil, needsWholeAmount: nil, frequency: nil)
        }
    }

    // MARK: - Request bodies

    @Test("update_category sends only the fields given, and null to remove a target")
    func saveCategoryBody() throws {
        let rename = try ToolHandlers.saveCategory(from: UpdateCategoryArgs(category_id: "c1", name: " Podcasts "))
        let renameJSON = try json(rename)
        #expect(renameJSON == ["name": "Podcasts"])

        let remove = try ToolHandlers.saveCategory(from: UpdateCategoryArgs(category_id: "c1", remove_goal_target: true))
        let removeJSON = try json(remove)
        #expect(removeJSON.keys.sorted() == ["goal_target"])
        #expect(removeJSON["goal_target"]?.base is NSNull)

        let move = try ToolHandlers.saveCategory(from: UpdateCategoryArgs(category_id: "c1", category_group_id: "g2"))
        #expect(try json(move) == ["category_group_id": "g2"])
    }

    @Test("update_category with nothing to change is rejected")
    func emptyUpdate() async throws {
        let result = try await call("update_category", ["category_id": "c1"])
        #expect(result.isError)
        #expect(result.text.contains("nothing to change"))
        #expect(throws: YNABMCPError.self) {
            try ToolHandlers.saveCategory(from: UpdateCategoryArgs(category_id: "c1", name: "  "))
        }
    }

    @Test("create_category builds a NewCategory with a target in milliunits")
    func newCategoryBody() throws {
        let category = try ToolHandlers.newCategory(from: CreateCategoryArgs(
            category_group_id: "g1", name: "Books & Magazines", note: "", goal_target: 25, goal_frequency: .monthly
        ))
        #expect(category.name == "Books & Magazines")
        #expect(category.categoryGroupId == "g1")
        #expect(category.note == nil)
        #expect(category.goalTarget == 25_000)
        #expect(category.goalFrequency == .monthly)
    }

    // MARK: - Validation before any API call

    @Test("Group names over 50 characters are rejected")
    func longGroupName() async throws {
        let name = String(repeating: "x", count: 51)
        let create = try await call("create_category_group", ["name": .string(name)])
        #expect(create.isError && create.text.contains("50"))
        let update = try await call("update_category_group", ["category_group_id": "g1", "name": .string(name)])
        #expect(update.isError && update.text.contains("50"))
    }

    @Test("get_category rejects a month that isn't the first of the month")
    func badMonth() async throws {
        let result = try await call("get_category", ["category_id": "c1", "month": "2026-12-18"])
        #expect(result.isError && result.text.contains("month"))
    }

    @Test("create_category rejects a weekly target with a date before calling YNAB")
    func weeklyWithDate() async throws {
        let result = try await call("create_category", [
            "category_group_id": "g1", "name": "Coffee", "goal_target": 20,
            "goal_frequency": "weekly", "goal_target_date": "2027-01-04",
        ])
        #expect(result.isError && result.text.contains("weekly"))
    }

    /// Encode a request body the way SwiftYNAB sends it (snake_case keys).
    private func json<T: Encodable>(_ value: T) throws -> [String: AnyHashable] {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let object = try JSONSerialization.jsonObject(with: encoder.encode(value))
        return try #require(object as? [String: AnyHashable])
    }
}
