import MCP

/// Human-in-the-loop confirmation for destructive actions, via MCP elicitation.
enum Confirmer {
    static func confirm(_ message: String, context: Server.HandlerContext) async -> Confirmation {
        guard context.clientCapabilities?.elicitation != nil else { return .unavailable }
        do {
            let result = try await context.requestElicitation(message: message)
            return result.action == .accept ? .confirmed : .declined
        } catch {
            // Elicitation not usable on this connection (for example a stateless request).
            return .unavailable
        }
    }
}
