import Foundation
import FoundationModels
import MCP
import SwiftYNAB

/// Which of a payee's transactions can be moved to another payee.
public struct PayeeMergePlan: Equatable, Sendable {
    /// Whole transactions (not split lines), deduplicated, oldest first.
    public var movable: [HybridTransaction]
    /// Split lines carrying the payee. YNAB can't edit lines of an existing split, so these stay.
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
    @Guide(description: "Transactions (and split lines) found for this payee")
    var transaction_count: Int
}

@Generable(description: "Result of a payee merge (or a preview of it)")
struct MergePayeesOut: Sendable {
    var dry_run: Bool
    var target_payee_id: String
    var target_payee_name: String
    var sources: [MergeSourceOut]
    @Guide(description: "Whole transactions that will be (or were attempted to be) moved")
    var movable_count: Int
    @Guide(description: "Split lines left as is, since YNAB can't edit lines of an existing split")
    var split_lines_left: Int
    @Guide(description: "Transactions actually moved, when not a dry run")
    var moved_count: Int?
    @Guide(description: "IDs of transactions that were not moved")
    var not_moved_ids: [String]
    @Guide(description: "IDs of the transactions that move (or moved)")
    var movable_transaction_ids: [String]
}

extension ToolHandlers {

    static let maxMergeSources = 10

    static let mergePayees = ToolSpec(
        name: "merge_payees",
        title: "Merge payees",
        description: "Move every transaction from one or more payees to another existing payee (by ID, so duplicate names can't cause a mismatch). Unlike rename_payee, this actually combines them. Split lines and scheduled transactions are not moved and are reported instead. The emptied payees stay in the payee list. To merge and remove the old payee in one request, use delete_payee with replacement_payee_id instead; use merge_payees when you want a dry_run preview of what moves. Run with dry_run=true first. Costs 1 request per source payee plus 2.",
        annotations: updateAnnotations,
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
        if !dryRun {
            guard await runtime.confirm("Merge \(fromIds.count) payee(s) into payee \(toId)? Their transactions will be moved.") != .declined else {
                throw YNABMCPError.declinedByUser(action: "Merging payees")
            }
        }

        let payees = Dictionary(
            try await client.listPayees(planId: planId).filter { !$0.deleted }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        guard let target = payees[toId] else {
            throw YNABMCPError.invalidParameter("to_payee_id", detail: "payee `\(toId)` was not found (see list_payees)")
        }
        for id in [toId] + fromIds {
            guard let payee = payees[id] else {
                throw YNABMCPError.invalidParameter("from_payee_ids", detail: "payee `\(id)` was not found (see list_payees)")
            }
            if payee.transferAccountId != nil {
                throw YNABMCPError.invalidParameter("from_payee_ids", detail: "'\(payee.name)' is a transfer payee and can't be merged")
            }
        }

        var all: [HybridTransaction] = []
        var counts: [(id: String, name: String, count: Int)] = []
        for id in fromIds {
            let transactions = try await client.transactionsByPayee(planId: planId, payeeId: id, query: TransactionQuery())
            all += transactions
            counts.append((id, payees[id]?.name ?? id, transactions.filter { !$0.deleted }.count))
        }
        let plan = PayeeMergePlan(all)

        var lines = [dryRun ? "# Merge Preview into \(target.name)\n" : "# Merged into \(target.name)\n"]
        for (_, name, count) in counts {
            lines.append("- **\(name)**: \(count) transaction\(count == 1 ? "" : "s")")
        }
        lines.append("- **Transactions to move**: \(plan.movable.count)")
        if !plan.splitLines.isEmpty {
            lines.append("- **Split lines left as is**: \(plan.splitLines.count) (YNAB can't edit lines of an existing split)")
        }

        var data = MergePayeesOut(
            dry_run: dryRun,
            target_payee_id: toId,
            target_payee_name: target.name,
            sources: counts.map { MergeSourceOut(payee_id: $0.id, payee_name: $0.name, transaction_count: $0.count) },
            movable_count: plan.movable.count,
            split_lines_left: plan.splitLines.count,
            moved_count: nil,
            not_moved_ids: [],
            movable_transaction_ids: plan.movable.map(\.id)
        )

        if !dryRun && !plan.movable.isEmpty {
            let updates = plan.movable.map { TransactionChanges(payeeId: toId).save(id: $0.id) }
            let updated = try await client.updateTransactions(planId: planId, transactions: updates)
            lines.append("- **Moved**: \(updated.count) of \(plan.movable.count)")
            let missing = Set(plan.movable.map(\.id)).subtracting(updated.map(\.id))
            data.moved_count = updated.count
            data.not_moved_ids = missing.sorted()
            if !missing.isEmpty {
                lines.append("- **Not moved**: " + missing.sorted().map { "`\($0)`" }.joined(separator: ", "))
            }
        } else if dryRun {
            lines.append("\nDry run: nothing was changed.")
        }
        lines.append("\nScheduled transactions using the old payees are not changed; check list_scheduled_transactions.")
        lines.append("")
        lines.append(Formatters.formatHybridTransactionTable(
            plan.movable + plan.splitLines,
            title: dryRun ? "## Affected transactions\n" : "## Transactions\n"
        ))
        return ToolOutput(text: lines.joined(separator: "\n"), data: data)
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
