import Foundation

/// Validation helpers for typed (`@Generable`) tool inputs.
///
/// The SDK decodes arguments but does not enforce `@Guide` constraints (patterns, ranges, counts),
/// so every handler re-checks what the schema promises.
extension ToolHandlers {

    /// The plan to use: the caller's `plan_id`, or the configured default.
    static func planId(_ id: String?, client: YNABClient) -> String {
        if let id, !id.isEmpty { return id }
        return client.defaultPlanId
    }

    /// A required, non-empty string.
    static func required(_ value: String?, _ key: String) throws -> String {
        guard let value, !value.isEmpty else { throw YNABMCPError.missingParameter(key) }
        return value
    }

    /// Parse an optional YYYY-MM-DD string, throwing if it is present but malformed.
    static func optionalDate(_ raw: String?, _ key: String) throws -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        guard let date = parseDate(raw) else {
            throw YNABMCPError.invalidParameter(key, detail: "'\(raw)' is not a valid YYYY-MM-DD date")
        }
        return date
    }

    /// Validate a YYYY-MM-DD string and return it as YNAB expects it.
    static func requireDate(_ raw: String?, _ key: String) throws -> String {
        let raw = try required(raw, key)
        guard parseDate(raw) != nil else {
            throw YNABMCPError.invalidParameter(key, detail: "'\(raw)' is not a valid YYYY-MM-DD date")
        }
        return raw
    }

    /// Accept 'current' or a YYYY-MM-01 month.
    static func requireMonth(_ raw: String?, _ key: String = "month") throws -> String {
        let raw = try required(raw, key)
        if raw.lowercased() == "current" { return "current" }
        guard parseDate(raw) != nil, raw.hasSuffix("-01") else {
            throw YNABMCPError.invalidParameter(key, detail: "'\(raw)' must be 'current' or YYYY-MM-01")
        }
        return raw
    }

    /// A row limit within 1...max, or the default when absent.
    static func boundedLimit(_ value: Int?, default defaultValue: Int, max: Int) throws -> Int {
        guard let value else { return defaultValue }
        guard (1...max).contains(value) else {
            throw YNABMCPError.invalidParameter("limit", detail: "must be an integer from 1 to \(max)")
        }
        return value
    }
}
