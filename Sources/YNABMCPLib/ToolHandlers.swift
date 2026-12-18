import Foundation
import MCP
import FoundationModels
import SwiftYNAB

/// Outcome of asking the user to confirm a risky action.
public enum Confirmation: Sendable, Equatable {
    case confirmed
    case declined
    /// The client can't ask (no elicitation support). The action proceeds, as the tool
    /// description already tells the model to confirm with the user first.
    case unavailable
}

/// Services every tool handler receives: the YNAB client and a way to confirm risky actions.
public struct ToolRuntime: Sendable {
    public let client: YNABClient
    private let confirmer: @Sendable (String) async -> Confirmation

    public init(
        client: YNABClient,
        confirm: @escaping @Sendable (String) async -> Confirmation = { _ in .unavailable }
    ) {
        self.client = client
        self.confirmer = confirm
    }

    /// Ask the user (via MCP elicitation) to approve an action before it runs.
    public func confirm(_ message: String) async -> Confirmation {
        await confirmer(message)
    }
}

/// What a typed handler returns: markdown for the model, and structured data matching the tool's `outputSchema`.
public struct ToolOutput<Data: Generable & Sendable>: Sendable {
    public let text: String
    public let data: Data

    public init(text: String, data: Data) {
        self.text = text
        self.data = data
    }
}

/// One MCP tool: its definition, whether it writes to YNAB, and how to run it.
///
/// Typed tools derive `inputSchema` and `outputSchema` from `@Generable` types, so the
/// schema, the argument decoding and the structured result all come from one Swift type.
public struct ToolSpec: Sendable {
    public typealias Invoke = @Sendable ([String: Value], ToolRuntime) async throws -> CallTool.Result

    public let tool: MCP.Tool
    let invoke: Invoke

    public var isWrite: Bool { tool.annotations.readOnlyHint != true }

    /// A typed tool: arguments decode into `Input`, the result is `ToolOutput<Output>`.
    init<Input: Generable & Sendable, Output: Generable & Sendable>(
        name: String,
        title: String,
        description: String,
        annotations: MCP.Tool.Annotations,
        input: Input.Type,
        output: Output.Type,
        handler: @escaping @Sendable (Input, ToolRuntime) async throws -> ToolOutput<Output>
    ) {
        var annotations = annotations
        annotations.title = title
        do {
            self.tool = try MCP.Tool(
                name: name,
                description: description,
                arguments: input,
                output: output,
                title: title,
                annotations: annotations
            )
        } catch {
            fatalError("Invalid schema for tool '\(name)': \(error)")
        }
        self.invoke = { arguments, runtime in
            let decoded: Input
            do {
                decoded = try CallTool.Parameters(name: name, arguments: arguments).arguments(as: Input.self)
            } catch {
                return ToolHandlers.errorResult(ErrorFormatter.argumentMessage(for: error, tool: name))
            }
            let result = try await handler(decoded, runtime)
            var call = try CallTool.Result(result.data)
            call.content = [.text(result.text)]
            return call
        }
    }

    /// Transitional: hand-written schema and untyped arguments. Being replaced by the typed initializer.
    init(
        name: String,
        title: String,
        description: String,
        inputSchema: Value,
        annotations: MCP.Tool.Annotations,
        handler: @escaping @Sendable ([String: Value], YNABClient) async throws -> CallTool.Result
    ) {
        var annotations = annotations
        annotations.title = title
        self.tool = MCP.Tool(
            name: name,
            description: description,
            inputSchema: inputSchema,
            title: title,
            annotations: annotations
        )
        self.invoke = { arguments, runtime in try await handler(arguments, runtime.client) }
    }

    /// Run the tool, turning thrown errors into `isError` results the model can act on.
    /// Cancellation propagates so the SDK can end the request without a response.
    func call(_ arguments: [String: Value], runtime: ToolRuntime) async throws -> CallTool.Result {
        do {
            return try await invoke(arguments, runtime)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return ToolHandlers.errorResult(ErrorFormatter.message(for: error))
        }
    }
}

public enum ToolHandlers {

    // MARK: - Registry

    public static let allSpecs: [ToolSpec] = readSpecs + writeSpecs

    public static var allTools: [MCP.Tool] { allSpecs.map(\.tool) }

    /// Specs to serve. In read-only mode write tools are not registered at all, so a client
    /// can neither list nor call them (a call gets the standard unknown-tool protocol error).
    public static func specs(readOnly: Bool) -> [ToolSpec] {
        allSpecs.filter { !readOnly || !$0.isWrite }
    }

    public static func tools(readOnly: Bool) -> [MCP.Tool] {
        specs(readOnly: readOnly).map(\.tool)
    }

    static let specsByName: [String: ToolSpec] = Dictionary(
        uniqueKeysWithValues: allSpecs.map { ($0.tool.name, $0) }
    )

    /// Register every served tool with the server's tool registry.
    static func register(on server: Server, client: YNABClient, readOnly: Bool) async {
        for spec in specs(readOnly: readOnly) {
            await server.addTool(spec.tool) { arguments, context in
                let runtime = ToolRuntime(client: client) { message in
                    await Confirmer.confirm(message, context: context)
                }
                return try await spec.call(arguments, runtime: runtime)
            }
        }
    }

    // MARK: - Call Routing (used by tests and the transitional shim)

    public static func handleCall(
        name: String,
        arguments: [String: Value]?,
        runtime: ToolRuntime,
        readOnly: Bool = false
    ) async throws -> CallTool.Result {
        guard let spec = specsByName[name], !(readOnly && spec.isWrite) else {
            throw MCPError.invalidParams("Unknown tool: \(name)")
        }
        return try await spec.call(arguments ?? [:], runtime: runtime)
    }

    // MARK: - Results

    static func textResult(_ text: String) -> CallTool.Result {
        .text(text)
    }

    static func errorResult(_ text: String) -> CallTool.Result {
        .error(text)
    }

    // MARK: - Parameter Helpers

    static func planId(_ args: [String: Value], client: YNABClient) -> String {
        if let id = args["plan_id"]?.stringValue, !id.isEmpty {
            return id
        }
        return client.defaultPlanId
    }

    public static func requireString(_ args: [String: Value], key: String) throws -> String {
        guard let value = args[key]?.stringValue, !value.isEmpty else {
            throw YNABMCPError.missingParameter(key)
        }
        return value
    }

    public static func optionalDouble(_ args: [String: Value], key: String) throws -> Double? {
        guard let value = args[key], !value.isNull else { return nil }
        if let d = value.doubleValue { return d }
        if let i = value.intValue { return Double(i) }
        throw YNABMCPError.invalidParameter(key, detail: "must be a number")
    }

    public static func requireDouble(_ args: [String: Value], key: String) throws -> Double {
        guard let value = try optionalDouble(args, key: key) else {
            throw YNABMCPError.missingParameter(key)
        }
        return value
    }

    public static func optionalBool(_ args: [String: Value], key: String) throws -> Bool? {
        guard let value = args[key], !value.isNull else { return nil }
        guard let bool = value.boolValue else {
            throw YNABMCPError.invalidParameter(key, detail: "must be true or false")
        }
        return bool
    }

    public static func requireStringArray(_ args: [String: Value], key: String) throws -> [String] {
        guard let arrayValue = args[key]?.arrayValue else {
            throw YNABMCPError.missingParameter(key)
        }
        let strings = arrayValue.compactMap(\.stringValue)
        guard !strings.isEmpty, strings.count == arrayValue.count else {
            throw YNABMCPError.invalidParameter(key, detail: "must be a non-empty array of strings")
        }
        return strings
    }

    /// Returns nil when absent; throws on an unrecognized value instead of silently ignoring it.
    public static func parseFlagColor(_ string: String?) throws -> FlagColor? {
        guard let string else { return nil }
        switch string.lowercased() {
        case "red": return .red
        case "orange": return .orange
        case "yellow": return .yellow
        case "green": return .green
        case "blue": return .blue
        case "purple": return .purple
        case "none", "": return FlagColor.none
        default:
            throw YNABMCPError.invalidParameter(
                "flag_color", detail: "'\(string)' is not one of red, orange, yellow, green, blue, purple, none"
            )
        }
    }

    /// Returns nil when absent; throws on an unrecognized value instead of silently ignoring it.
    public static func parseClearedStatus(_ string: String?) throws -> ClearedStatus? {
        guard let string else { return nil }
        switch string.lowercased() {
        case "cleared": return .cleared
        case "reconciled": return .reconciled
        case "uncleared": return .uncleared
        default:
            throw YNABMCPError.invalidParameter(
                "cleared", detail: "'\(string)' is not one of cleared, uncleared, reconciled"
            )
        }
    }

    /// Local time zone on purpose: SwiftYNAB formats `since_date`/`until_date` in the current time zone,
    /// so parsing in UTC would shift every date one day earlier west of UTC.
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current
        formatter.isLenient = false
        return formatter
    }()

    public static func parseDate(_ string: String?) -> Date? {
        guard let string, string.count == 10 else { return nil }
        return dateFormatter.date(from: string)
    }

    /// Format a date as YYYY-MM-DD in the local time zone (the inverse of `parseDate`).
    public static func isoDay(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }

    /// Parse an optional YYYY-MM-DD argument, throwing if it is present but malformed.
    public static func optionalDate(_ args: [String: Value], key: String) throws -> Date? {
        guard let raw = args[key]?.stringValue else { return nil }
        guard let date = parseDate(raw) else {
            throw YNABMCPError.invalidParameter(key, detail: "'\(raw)' is not a valid YYYY-MM-DD date")
        }
        return date
    }

    /// Validate a required YYYY-MM-DD argument and return it as the string YNAB expects.
    public static func requireDateString(_ args: [String: Value], key: String) throws -> String {
        let raw = try requireString(args, key: key)
        guard parseDate(raw) != nil else {
            throw YNABMCPError.invalidParameter(key, detail: "'\(raw)' is not a valid YYYY-MM-DD date")
        }
        return raw
    }

    /// Accept 'current' or a YYYY-MM-01 month.
    public static func requireMonth(_ args: [String: Value], key: String = "month") throws -> String {
        let raw = try requireString(args, key: key)
        if raw.lowercased() == "current" { return "current" }
        guard parseDate(raw) != nil, raw.hasSuffix("-01") else {
            throw YNABMCPError.invalidParameter(key, detail: "'\(raw)' must be 'current' or YYYY-MM-01")
        }
        return raw
    }
}
