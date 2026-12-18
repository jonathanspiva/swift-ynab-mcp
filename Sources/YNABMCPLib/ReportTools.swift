import Foundation
import MCP
import FoundationModels
import SwiftYNAB

extension ToolHandlers {

    static let defaultReportRows = 50

    static let reportSpecs: [ToolSpec] = [spendingReport, monthlyTrends]

    static let spendingReport = ToolSpec(
        name: "spending_report",
        title: "Spending report",
        description: "Spending over a date range grouped by category, category_group, payee, or month, with outflow, inflow (refunds), net, and share of spending. Splits are broken out by line; transfers between budget accounts and tracking-account activity are excluded; income to Ready to Assign is shown separately. Defaults to the current month by category. Uses 2-3 API requests.",
        annotations: readOnlyAnnotations,
        input: SpendingReportArgs.self,
        output: SpendingReportOut.self
    ) { args, runtime in
        let client = runtime.client
        let planId = planId(args.plan_id, client: client)
        let since = try optionalDate(args.since_date, "since_date") ?? parseDate(Reports.monthStart(Date()))!
        let until = try optionalDate(args.until_date, "until_date")
        let limit = try boundedLimit(args.limit, default: defaultReportRows, max: 500)
        let groupBy = (args.group_by ?? .category).grouping

        async let transactionsTask = client.listTransactions(
            planId: planId,
            accountId: args.account_id,
            query: TransactionQuery(sinceDate: since, untilDate: until)
        )
        async let accountsTask = client.listAccounts(planId: planId)
        let (transactions, accounts) = try await (transactionsTask, accountsTask)

        var groupNames: [String: String] = [:]
        if groupBy == .categoryGroup {
            for group in try await client.listCategories(planId: planId) {
                for category in group.categories { groupNames[category.id] = group.name }
            }
        }

        let onBudget = Set(accounts.filter(\.onBudget).map(\.id))
        let report = Reports.spending(
            Reports.lines(from: transactions, onBudgetAccountIds: onBudget),
            groupBy: groupBy,
            groupNames: groupNames
        )
        let title = "# Spending by \(groupBy.rawValue.replacingOccurrences(of: "_", with: " ")) \(describeRange(since: since, until: until))\n"
        let data = spendingReportOut(report, groupBy: groupBy, since: since, until: until, limit: limit)
        return ToolOutput(text: formatSpendingReport(report, title: title, limit: limit), data: data)
    }

    /// Structured twin of `formatSpendingReport`: same limit, same "(N more)" roll-up and share rule.
    static func spendingReportOut(
        _ report: SpendingReport,
        groupBy: ReportGrouping,
        since: Date,
        until: Date?,
        limit: Int
    ) -> SpendingReportOut {
        let spent = report.rows.reduce(0) { $0 + max(0, -$1.net) }
        func out(_ row: ReportRow) -> SpendingRowOut {
            SpendingRowOut(
                group: row.key,
                outflow: Formatters.units(row.outflow),
                inflow: Formatters.units(row.inflow),
                net: Formatters.units(row.net),
                share_percent: spent > 0 && row.net < 0 ? Double(-row.net) / Double(spent) * 100 : nil,
                transactions: row.count
            )
        }
        var shown = report.rows.prefix(limit).map(out)
        let rest = report.rows.dropFirst(limit)
        if !rest.isEmpty {
            var other = ReportRow(key: "(\(rest.count) more)")
            for row in rest {
                other.outflow += row.outflow
                other.inflow += row.inflow
                other.count += row.count
            }
            shown.append(out(other))
        }
        return SpendingReportOut(
            group_by: groupBy.rawValue,
            since_date: isoDay(since),
            until_date: until.map(isoDay),
            total_outflow: Formatters.units(report.totalOutflow),
            total_inflow: Formatters.units(report.totalInflow),
            total_net: Formatters.units(report.totalNet),
            income: Formatters.units(report.income),
            rows: shown,
            truncated: !rest.isEmpty
        )
    }

    static func formatSpendingReport(_ report: SpendingReport, title: String, limit: Int) -> String {
        let money = { (value: Int) in Formatters.money(value) }
        let esc = Formatters.escapeTableCell
        // Share of spending among rows that net to spending; rows with net inflow (e.g. reimbursements) show "-".
        let spent = report.rows.reduce(0) { $0 + max(0, -$1.net) }
        let share = { (row: ReportRow) -> String in
            guard spent > 0, row.net < 0 else { return "-" }
            return String(format: "%.1f%%", Double(-row.net) / Double(spent) * 100)
        }

        var lines = [title]
        lines.append("- **Spent**: \(money(report.totalOutflow))")
        lines.append("- **Refunds and other inflows**: \(money(report.totalInflow))")
        lines.append("- **Net spending**: \(money(report.totalNet))")
        lines.append("- **Income (Ready to Assign)**: \(money(report.income))")
        lines.append("")
        if report.rows.isEmpty {
            lines.append("No spending found.")
            return lines.joined(separator: "\n")
        }
        lines.append("| Group | Outflow | Inflow | Net | Share | Txns |")
        lines.append("|-------|---------|--------|-----|-------|------|")
        var shown = Array(report.rows.prefix(limit))
        let rest = report.rows.dropFirst(limit)
        if !rest.isEmpty {
            var other = ReportRow(key: "(\(rest.count) more)")
            for row in rest {
                other.outflow += row.outflow
                other.inflow += row.inflow
                other.count += row.count
            }
            shown.append(other)
        }
        for row in shown {
            let cells = [esc(row.key), money(row.outflow), money(row.inflow), money(row.net), share(row), String(row.count)]
            lines.append("| " + cells.joined(separator: " | ") + " |")
        }
        return lines.joined(separator: "\n")
    }

    static let monthlyTrends = ToolSpec(
        name: "monthly_trends",
        title: "Monthly trends",
        description: "Month-by-month income, assigned, activity (spending), Ready to Assign, and age of money, with averages. One API request covers any range. Defaults to the last 12 months.",
        annotations: readOnlyAnnotations,
        input: MonthlyTrendsArgs.self,
        output: MonthlyTrendsOut.self
    ) { args, runtime in
        let client = runtime.client
        let now = Date()
        let since = try args.since_month.map { try requireMonth($0, "since_month") } ?? Reports.monthStart(now, offset: -11)
        let until = try args.until_month.map { try requireMonth($0, "until_month") } ?? Reports.monthStart(now)
        let resolve = { (value: String) in value == "current" ? Reports.monthStart(now) : value }

        let months = Reports.months(
            try await client.listMonths(planId: planId(args.plan_id, client: client)),
            since: resolve(since),
            until: resolve(until)
        )
        let text = formatMonthlyTrends(months, title: "# Monthly Trends \(resolve(since)) to \(resolve(until))\n")
        let count = max(months.count, 1)
        let income = months.reduce(0) { $0 + $1.income }
        let activity = months.reduce(0) { $0 + $1.activity }
        let average = { (total: Int) in Formatters.units(Formatters.roundToCents(total / count)) }
        let data = MonthlyTrendsOut(
            since_month: resolve(since),
            until_month: resolve(until),
            months: months.map {
                TrendMonthOut(
                    month: String($0.month.prefix(7)),
                    income: Formatters.units($0.income),
                    assigned: Formatters.units($0.budgeted),
                    activity: Formatters.units($0.activity),
                    net: Formatters.units($0.income + $0.activity),
                    ready_to_assign: Formatters.units($0.toBeBudgeted),
                    age_of_money: $0.ageOfMoney
                )
            },
            average_income: months.isEmpty ? 0 : average(income),
            average_activity: months.isEmpty ? 0 : average(activity),
            average_net: months.isEmpty ? 0 : average(income + activity)
        )
        return ToolOutput(text: text, data: data)
    }

    /// Uses plain numbers throughout (not YNAB's formatted strings) so computed columns and averages match.
    static func formatMonthlyTrends(_ months: [MonthSummary], title: String) -> String {
        let money = { (value: Int) in Formatters.money(value) }
        var lines = [title]
        guard !months.isEmpty else {
            lines.append("No months found in that range.")
            return lines.joined(separator: "\n")
        }
        lines.append("| Month | Income | Assigned | Activity | Net | Ready to Assign | Age of Money |")
        lines.append("|-------|--------|----------|----------|-----|-----------------|--------------|")
        for month in months {
            let cells = [
                String(month.month.prefix(7)),
                money(month.income),
                money(month.budgeted),
                money(month.activity),
                money(month.income + month.activity),
                money(month.toBeBudgeted),
                month.ageOfMoney.map { "\($0) days" } ?? "-",
            ]
            lines.append("| " + cells.joined(separator: " | ") + " |")
        }
        let average = { (total: Int) in money(Formatters.roundToCents(total / months.count)) }
        let income = months.reduce(0) { $0 + $1.income }
        let activity = months.reduce(0) { $0 + $1.activity }
        lines.append("")
        lines.append("- **Average income**: \(average(income))")
        lines.append("- **Average activity**: \(average(activity))")
        lines.append("- **Average net**: \(average(income + activity))")
        return lines.joined(separator: "\n")
    }
}
