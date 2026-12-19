import Foundation
import FoundationModels
import MCP
import SwiftYNAB

/// Which of a payee's transactions can be moved to another payee.
public struct PayeeMergePlan: Equatable, Sendable {
    /// Whole transactions (not split lines), deduplicated, oldest first.
    public var movable: [HybridTransaction]
    /// Split lines carrying the payee. They move too: deleting a payee with a replacement moves its split lines.
    public var splitLines: [HybridTransaction]

    public init(_ transactions: [HybridTransaction]) {
        var seen = Set<String>()
        var movable: [HybridTransaction] = []
        var splitLines: [HybridTransaction] = []
        for txn in transactions.sorted(by: { $0.date < $1.date }) where !txn.deleted {
            if txn.parentTransactionId != nil {
                splitLines.append(txn)
            } else if seen.insert(txn.id).inserted {
                movable.append(txn)
            }
        }
        self.movable = movable
        self.splitLines = splitLines
    }
}

@Generable(description: "Merge payees into one existing payee")
struct MergePayeesArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Payee IDs to merge away (up to 10; see list_payees)")
    var from_payee_ids: [String]
    @Guide(description: "Payee ID to keep")
    var to_payee_id: String
    @Guide(description: "Only report what would move (default false)")
    var dry_run: Bool?
}

@Generable(description: "One payee being merged away")
struct MergeSourceOut: Sendable {
    var payee_id: String
    var payee_name: String
    @Guide(description: "Whole transactions that move")
    var transaction_count: Int
    @Guide(description: "Split lines that move")
    var split_line_count: Int
    @Guide(description: "Scheduled transactions that move")
    var scheduled_count: Int
    @Guide(description: "True once the payee was merged and deleted; nil in a dry run")
    var merged: Bool?
    @Guide(description: "Why it was not merged, if it failed")
    var error: String?
}

@Generable(description: "Result of a payee merge (or a preview of it)")
struct MergePayeesOut: Sendable {
    var dry_run: Bool
    var target_payee_id: String
    var target_payee_name: String
    var sources: [MergeSourceOut]
    @Guide(description: "Whole transactions that move, across all sources")
    var transaction_count: Int
    var split_line_count: Int
    var scheduled_count: Int
    @Guide(description: "Source payees merged and deleted (empty in a dry run)")
    var merged_payee_ids: [String]
    @Guide(description: "IDs of the transactions that move (or moved)")
    var transaction_ids: [String]
}

extension ToolHandlers {

    static let maxMergeSources = 10

    static let mergePayees = ToolSpec(
        name: "merge_payees",
        title: "Merge payees",
        description: "Merge one or more payees into another existing payee (by ID, so duplicate names can't cause a mismatch). YNAB moves each source payee's transactions, split lines, scheduled transactions, rename rules and locations to the target, then deletes the source payee. Unlike rename_payee, this actually combines them. Run with dry_run=true first to see what moves. Confirm with the user first; this can't be undone. Costs 2 requests plus 1 per source payee for a dry run, and 1 more per source to merge.",
        annotations: mergeAnnotations,
        input: MergePayeesArgs.self,
        output: MergePayeesOut.self
    ) { args, runtime in
        let client = runtime.client
        let planId = planId(args.plan_id, client: client)
        guard !args.from_payee_ids.isEmpty, !args.from_payee_ids.contains(where: \.isEmpty) else {
            throw YNABMCPError.invalidParameter("from_payee_ids", detail: "must be a non-empty array of strings")
        }
        let fromIds = args.from_payee_ids
        let toId = try required(args.to_payee_id, "to_payee_id")
        let dryRun = args.dry_run ?? false
        try validateMergeIds(from: fromIds, to: toId)

        let payees = Dictionary(
            try await client.listPayees(planId: planId).filter { !$0.deleted }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        guard let target = payees[toId] else {
            throw YNABMCPError.invalidParameter("to_payee_id", detail: "payee `\(toId)` was not found (see list_payees)")
        }
        if target.transferAccountId != nil {
            throw YNABMCPError.invalidParameter("to_payee_id", detail: "'\(target.name)' is a transfer payee and can't be a merge target")
        }
        for id in fromIds {
            guard let payee = payees[id] else {
                throw YNABMCPError.invalidParameter("from_payee_ids", detail: "payee `\(id)` was not found (see list_payees)")
            }
            if payee.transferAccountId != nil {
                throw YNABMCPError.invalidParameter("from_payee_ids", detail: "'\(payee.name)' is a transfer payee and can't be merged")
            }
        }

        let scheduled = try await client.listScheduledTransactions(planId: planId).filter { !$0.deleted }
        var sources: [MergeSourceOut] = []
        var affectedBySource: [String: [HybridTransaction]] = [:]
        for id in fromIds {
            let plan = PayeeMergePlan(try await client.transactionsByPayee(planId: planId, payeeId: id, query: TransactionQuery()))
            affectedBySource[id] = plan.movable + plan.splitLines
            sources.append(MergeSourceOut(
                payee_id: id,
                payee_name: payees[id]?.name ?? id,
                transaction_count: plan.movable.count,
                split_line_count: plan.splitLines.count,
                scheduled_count: scheduled.filter { $0.payeeId == id }.count,
                merged: nil,
                error: nil
            ))
        }

        var merged: [String] = []
        if !dryRun {
            // Never start (or ask about) a merge that the rate limit would stop halfway.
            let remaining = await client.remainingRequests()
            guard remaining >= sources.count else {
                throw YNABMCPError.rateLimited(remaining: remaining)
            }
            // Ask only now, so the question names the payees and says what moves.
            guard await runtime.confirm(mergeQuestion(sources, targetName: target.name)) != .declined else {
                throw YNABMCPError.declinedByUser(action: "Merging payees")
            }
            for index in sources.indices {
                try Task.checkCancellation()
                do {
                    _ = try await client.deletePayee(planId: planId, payeeId: sources[index].payee_id, replacementPayeeId: toId)
                    sources[index].merged = true
                    merged.append(sources[index].payee_id)
                } catch is CancellationError {
                    throw CancellationError()
                } catch let error as URLError {
                    // No reply: YNAB may still have done the delete.
                    sources[index].merged = false
                    sources[index].error = "no reply from YNAB (\(error.localizedDescription)); it may have merged, check list_payees"
                } catch {
                    sources[index].merged = false
                    sources[index].error = ErrorFormatter.message(for: error)
                }
            }
        }

        // In a real run, report only what actually moved.
        let reported = dryRun ? fromIds : merged
        let affected = reported.flatMap { affectedBySource[$0] ?? [] }
        let counted = sources.filter { dryRun || $0.merged == true }
        let data = MergePayeesOut(
            dry_run: dryRun,
            target_payee_id: toId,
            target_payee_name: target.name,
            sources: sources,
            transaction_count: counted.reduce(0) { $0 + $1.transaction_count },
            split_line_count: counted.reduce(0) { $0 + $1.split_line_count },
            scheduled_count: counted.reduce(0) { $0 + $1.scheduled_count },
            merged_payee_ids: merged,
            transaction_ids: affected.filter { $0.parentTransactionId == nil }.map(\.id)
        )
        if !dryRun && merged.isEmpty {
            throw YNABMCPError.unexpectedResponse(
                "No payees were merged. " + sources.map { "\($0.payee_name): \($0.error ?? "unknown error")" }.joined(separator: "; ")
            )
        }
        return ToolOutput(text: mergeSummary(data, affected: affected), data: data)
    }

    /// The confirmation question: names and what moves, not bare IDs.
    static func mergeQuestion(_ sources: [MergeSourceOut], targetName: String) -> String {
        let names = sources.map { "'\($0.payee_name)'" }.joined(separator: ", ")
        let transactions = sources.reduce(0) { $0 + $1.transaction_count }
        let splits = sources.reduce(0) { $0 + $1.split_line_count }
        let scheduled = sources.reduce(0) { $0 + $1.scheduled_count }
        return "Merge \(names) into '\(targetName)'? This moves \(transactions) transaction(s), \(splits) split line(s) and \(scheduled) scheduled transaction(s), then deletes \(sources.count == 1 ? "that payee" : "those \(sources.count) payees"). It can't be undone."
    }

    static func mergeSummary(_ data: MergePayeesOut, affected: [HybridTransaction]) -> String {
        let failed = data.sources.filter { $0.merged == false }.count
        let heading = data.dry_run ? "# Merge Preview into \(data.target_payee_name)\n"
            : failed > 0 ? "# Partly Merged into \(data.target_payee_name) (\(failed) failed)\n"
            : "# Merged into \(data.target_payee_name)\n"
        var lines = [heading]
        for source in data.sources {
            var line = "- **\(source.payee_name)**: \(source.transaction_count) transaction\(source.transaction_count == 1 ? "" : "s")"
            if source.split_line_count > 0 { line += ", \(source.split_line_count) split line\(source.split_line_count == 1 ? "" : "s")" }
            if source.scheduled_count > 0 { line += ", \(source.scheduled_count) scheduled" }
            switch source.merged {
            case true?: line += " (merged and deleted)"
            case false?: line += " (NOT merged: \(source.error ?? "unknown error"))"
            case nil: break
            }
            lines.append(line)
        }
        if data.dry_run {
            lines.append("\nDry run: nothing was changed. Merging deletes the source payees after moving everything to \(data.target_payee_name).")
        } else if data.merged_payee_ids.count < data.sources.count {
            lines.append("\n\(data.sources.count - data.merged_payee_ids.count) payee(s) were not merged; see above.")
        }
        if !affected.isEmpty {
            lines.append("")
            lines.append(Formatters.formatHybridTransactionTable(
                affected, title: data.dry_run ? "## Transactions that move\n" : "## Transactions moved\n"
            ))
        }
        return lines.joined(separator: "\n")
    }

    /// Checks that need no network: no duplicates, at most `maxMergeSources`, target not a source.
    static func validateMergeIds(from fromIds: [String], to toId: String) throws {
        guard fromIds.count <= maxMergeSources else {
            throw YNABMCPError.invalidParameter("from_payee_ids", detail: "merge at most \(maxMergeSources) payees per call")
        }
        guard Set(fromIds).count == fromIds.count else {
            throw YNABMCPError.invalidParameter("from_payee_ids", detail: "contains duplicates")
        }
        guard !fromIds.contains(toId) else {
            throw YNABMCPError.invalidParameter("from_payee_ids", detail: "must not include to_payee_id")
        }
    }
}

extension ToolHandlers {
    /// Destructive, and not idempotent: a repeat call fails because the source payees are gone.
    static let mergeAnnotations = MCP.Tool.Annotations(
        readOnlyHint: false,
        destructiveHint: true,
        idempotentHint: false,
        openWorldHint: false
    )
}
