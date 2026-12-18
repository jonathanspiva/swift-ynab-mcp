import Foundation
import MCP
import FoundationModels
import SwiftYNAB

@Generable(description: "Which recurring charges to look for")
enum RecurringDirectionInput: String, Sendable {
    case outflow, inflow, both
}

@Generable(description: "Recurring charge detection options")
struct RecurringChargesArgs: Sendable {
    @Guide(description: "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs.")
    var plan_id: String?
    @Guide(description: "Start of the history to examine, YYYY-MM-DD (default: 13 months ago)")
    var since_date: String?
    @Guide(description: "Fewest occurrences before a payee counts as recurring. Default: 3, or 4 for weekly, every-two-weeks and every-two-months patterns, which are easier to match by coincidence.", .range(2...12))
    var min_occurrences: Int?
    @Guide(description: "Spending (outflow), income (inflow) or both (default both)")
    var direction: RecurringDirectionInput?
    @Guide(description: "Also include charges that look stopped: the next occurrence is more than half a cycle overdue (default false)")
    var include_inactive: Bool?
    @Guide(description: "Maximum rows (default 50), largest monthly amount first", .range(1...500))
    var limit: Int?
}

@Generable(description: "One recurring charge or deposit. Amounts are in currency units.")
struct RecurringChargeOut: Sendable {
    var payee: String
    @Guide(description: "outflow (spending) or inflow (income)")
    var direction: String
    @Guide(description: "weekly, every_two_weeks, monthly, every_two_months, quarterly, every_six_months or yearly")
    var cadence: String
    @Guide(description: "Median amount per occurrence (negative is an outflow)")
    var typical_amount: Double
    @Guide(description: "True when some occurrence differs from the typical amount by more than 10%")
    var amount_varies: Bool
    var occurrences: Int
    var first_date: String
    var last_date: String
    @Guide(description: "Date of the next expected occurrence")
    var next_expected: String
    @Guide(description: "False when the next occurrence is more than half a cycle overdue")
    var active: Bool
    @Guide(description: "Most common category across the occurrences")
    var category: String
    @Guide(description: "Amount per month, to compare charges of different cadences")
    var monthly_equivalent: Double
}

@Generable(description: "Recurring charges found in the history")
struct RecurringChargesOut: Sendable {
    var since_date: String
    var charges: [RecurringChargeOut]
    @Guide(description: "Monthly total of the active spending listed (negative)")
    var monthly_outflow: Double
    @Guide(description: "Monthly total of the active income listed")
    var monthly_inflow: Double
    @Guide(description: "True when more charges were found than limit allowed")
    var truncated: Bool
}

extension ToolHandlers {

    static let recurringSpecs: [ToolSpec] = [recurringCharges]

    static let recurringCharges = ToolSpec(
        name: "recurring_charges",
        title: "Recurring charges",
        description: "Find charges and deposits that repeat on a schedule (subscriptions, loan payments, rent, payroll) by looking for payees with regular gaps between transactions. Reports cadence, typical amount, next expected date and a monthly equivalent, largest first. Transfers and tracking accounts are excluded. These are estimates from history, not scheduled transactions. Uses 2 API requests.",
        annotations: readOnlyAnnotations,
        input: RecurringChargesArgs.self,
        output: RecurringChargesOut.self
    ) { args, runtime in
        let client = runtime.client
        let planId = planId(args.plan_id, client: client)
        let today = Date()
        let since = try optionalDate(args.since_date, "since_date")
            ?? Calendar.current.date(byAdding: .month, value: -13, to: today)!
        let limit = try boundedLimit(args.limit, default: defaultReportRows, max: 500)
        let minOccurrences = args.min_occurrences
        if let minOccurrences, !(2...12).contains(minOccurrences) {
            throw YNABMCPError.invalidParameter("min_occurrences", detail: "must be between 2 and 12")
        }
        let direction = args.direction ?? .both

        async let transactionsTask = client.listTransactions(
            planId: planId, accountId: nil, query: TransactionQuery(sinceDate: since, untilDate: nil)
        )
        async let accountsTask = client.listAccounts(planId: planId)
        let (transactions, accounts) = try await (transactionsTask, accountsTask)

        let onBudget = Set(accounts.filter(\.onBudget).map(\.id))
        let lines = Reports.lines(from: transactions, onBudgetAccountIds: onBudget)
        let found = Recurring.detect(
            lines, today: today, minOccurrences: minOccurrences, includeInactive: args.include_inactive ?? false
        ).filter { charge in
            switch direction {
            case .both: true
            case .outflow: charge.direction == .outflow
            case .inflow: charge.direction == .inflow
            }
        }
        let shown = Array(found.prefix(limit))
        let active = found.filter(\.active)
        let outflow = active.filter { $0.direction == .outflow }.reduce(0) { $0 + $1.monthlyEquivalent }
        let inflow = active.filter { $0.direction == .inflow }.reduce(0) { $0 + $1.monthlyEquivalent }

        let since8601 = isoDay(since)
        return ToolOutput(
            text: formatRecurring(shown, since: since8601, monthlyOutflow: outflow, monthlyInflow: inflow, total: found.count),
            data: RecurringChargesOut(
                since_date: since8601,
                charges: shown.map(recurringOut),
                monthly_outflow: Formatters.units(outflow),
                monthly_inflow: Formatters.units(inflow),
                truncated: found.count > shown.count
            )
        )
    }

    static func recurringOut(_ charge: RecurringCharge) -> RecurringChargeOut {
        RecurringChargeOut(
            payee: charge.payee,
            direction: charge.direction.rawValue,
            cadence: charge.cadence.rawValue,
            typical_amount: Formatters.units(charge.typicalAmount),
            amount_varies: charge.amountVaries,
            occurrences: charge.occurrences,
            first_date: charge.firstDate,
            last_date: charge.lastDate,
            next_expected: charge.nextExpected,
            active: charge.active,
            category: charge.categoryName,
            monthly_equivalent: Formatters.units(charge.monthlyEquivalent)
        )
    }

    static func formatRecurring(
        _ charges: [RecurringCharge], since: String, monthlyOutflow: Int, monthlyInflow: Int, total: Int
    ) -> String {
        var lines = ["# Recurring charges (history since \(since))\n"]
        guard !charges.isEmpty else {
            lines.append("No recurring charges found. Try a longer history with since_date or fewer min_occurrences.")
            return lines.joined(separator: "\n")
        }
        lines.append("| Payee | Cadence | Typical | Per month | Next expected | Seen | Category |")
        lines.append("|-------|---------|---------|-----------|---------------|------|----------|")
        for charge in charges {
            let amount = Formatters.money(charge.typicalAmount) + (charge.amountVaries ? " (varies)" : "")
            let next = charge.nextExpected + (charge.active ? "" : " (overdue)")
            let cells = [
                charge.payee,
                charge.cadence.rawValue.replacingOccurrences(of: "_", with: " "),
                amount,
                Formatters.money(charge.monthlyEquivalent),
                next,
                "\(charge.occurrences)x",
                charge.categoryName,
            ]
            lines.append("| " + cells.joined(separator: " | ") + " |")
        }
        lines.append("")
        lines.append("Active per month: spending \(Formatters.money(monthlyOutflow)), income \(Formatters.money(monthlyInflow))")
        if total > charges.count {
            lines.append("Showing \(charges.count) of \(total). Raise `limit` to see more.")
        }
        return lines.joined(separator: "\n")
    }
}
