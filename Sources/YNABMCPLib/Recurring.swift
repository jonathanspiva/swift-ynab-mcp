import Foundation

/// How often a charge repeats.
public enum Cadence: String, CaseIterable, Sendable {
    case weekly
    case everyTwoWeeks = "every_two_weeks"
    case monthly
    case everyTwoMonths = "every_two_months"
    case quarterly
    case everySixMonths = "every_six_months"
    case yearly

    /// Typical gap in days between occurrences.
    var days: Double {
        switch self {
        case .weekly: 7
        case .everyTwoWeeks: 14
        case .monthly: 30.4375
        case .everyTwoMonths: 60.875
        case .quarterly: 91.3125
        case .everySixMonths: 182.625
        case .yearly: 365.25
        }
    }

    /// How far a gap can stray from `days` and still count as this cadence.
    var tolerance: Double {
        switch self {
        case .weekly: 1.5
        case .everyTwoWeeks: 2.5
        case .monthly: 4
        case .everyTwoMonths: 6
        case .quarterly: 8
        case .everySixMonths: 12
        case .yearly: 20
        }
    }

    /// Occurrences needed by default. Patterns that could easily be coincidence (a few purchases a
    /// week apart, or three grocery runs two months apart) need one more than the rest.
    var defaultMinimumOccurrences: Int {
        switch self {
        case .weekly, .everyTwoWeeks, .everyTwoMonths: 4
        case .monthly, .quarterly, .everySixMonths, .yearly: 3
        }
    }

    /// Calendar months to add for month-based cadences, so a charge on the 15th stays on the 15th.
    var months: Int? {
        switch self {
        case .monthly: 1
        case .everyTwoMonths: 2
        case .quarterly: 3
        case .everySixMonths: 6
        case .yearly: 12
        case .weekly, .everyTwoWeeks: nil
        }
    }
}

public enum FlowDirection: String, Sendable {
    case outflow, inflow
}

public struct RecurringCharge: Equatable, Sendable {
    public var payee: String
    public var direction: FlowDirection
    public var cadence: Cadence
    /// Median amount in milliunits (negative for outflows).
    public var typicalAmount: Int
    /// True when some occurrence differs from the typical amount by more than 10%.
    public var amountVaries: Bool
    public var occurrences: Int
    public var firstDate: String
    public var lastDate: String
    public var nextExpected: String
    /// False once the next occurrence is more than half a cycle overdue.
    public var active: Bool
    public var categoryName: String
    /// Amount per month, in milliunits, for comparing charges of different cadences.
    public var monthlyEquivalent: Int
}

public enum Recurring {
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    static func date(_ iso: String) -> Date? {
        let parts = iso.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func iso(_ date: Date) -> String {
        let c = utc.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    static func dayNumber(_ date: Date) -> Double { (date.timeIntervalSince1970 / 86_400).rounded() }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }

    /// The cadence a list of gaps (in days) most plausibly follows, or nil when they are irregular.
    /// Needs the median gap to land on a cadence and at least 70% of gaps to sit within its tolerance.
    static func cadence(forGaps gaps: [Double]) -> Cadence? {
        guard !gaps.isEmpty else { return nil }
        let middle = median(gaps)
        guard let match = Cadence.allCases.first(where: { abs(middle - $0.days) <= $0.tolerance }) else { return nil }
        let regular = gaps.filter { abs($0 - match.days) <= match.tolerance }.count
        return Double(regular) / Double(gaps.count) >= 0.7 ? match : nil
    }

    /// Find charges that repeat on a regular schedule. `lines` should already exclude transfers and
    /// tracking accounts (see `Reports.lines`). Inflows and outflows from the same payee are kept apart.
    public static func detect(
        _ lines: [ReportLine],
        today: Date,
        minOccurrences: Int? = nil,
        includeInactive: Bool = false
    ) -> [RecurringCharge] {
        struct Key: Hashable { var payee: String; var direction: FlowDirection }
        var groups: [Key: [ReportLine]] = [:]
        for line in lines where line.amount != 0 {
            let name = line.payeeName.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            groups[Key(payee: name.lowercased(), direction: line.amount < 0 ? .outflow : .inflow), default: []].append(line)
        }

        var charges: [RecurringCharge] = []
        for (key, group) in groups {
            // Oldest first; drop repeats within 3 days of the previous one (a duplicate or a retry).
            let dated = group.compactMap { line in date(line.date).map { (line, $0) } }.sorted { $0.1 < $1.1 }
            var kept: [(ReportLine, Date)] = []
            for entry in dated {
                if let last = kept.last, dayNumber(entry.1) - dayNumber(last.1) < 3 { continue }
                kept.append(entry)
            }
            guard kept.count >= (minOccurrences ?? 3) else { continue }

            let days = kept.map { dayNumber($0.1) }
            let gaps = zip(days.dropFirst(), days).map { $0 - $1 }
            guard let cadence = cadence(forGaps: gaps) else { continue }
            // An explicit minimum applies to every cadence; otherwise each has its own default.
            guard kept.count >= (minOccurrences ?? cadence.defaultMinimumOccurrences) else { continue }

            let amounts = kept.map { Double($0.0.amount) }
            // The median of an even count can fall between cents; keep whole cents.
            let typical = Formatters.roundToCents(Int(median(amounts).rounded()))
            let varies = amounts.contains { abs($0 - Double(typical)) > abs(Double(typical)) * 0.10 }

            let lastDate = kept.last!.1
            let next: Date
            if let months = cadence.months {
                next = utc.date(byAdding: .month, value: months, to: lastDate)!
            } else {
                next = utc.date(byAdding: .day, value: Int(cadence.days), to: lastDate)!
            }
            let overdueDays = dayNumber(today) - dayNumber(next)
            let active = overdueDays <= cadence.days / 2

            let categories = Dictionary(grouping: kept.map { $0.0.categoryName }, by: { $0 })
            let category = categories.max { $0.value.count < $1.value.count }?.key ?? Reports.uncategorized
            let displayName = kept.last!.0.payeeName.trimmingCharacters(in: .whitespaces)

            charges.append(RecurringCharge(
                payee: displayName,
                direction: key.direction,
                cadence: cadence,
                typicalAmount: typical,
                amountVaries: varies,
                occurrences: kept.count,
                firstDate: iso(kept.first!.1),
                lastDate: iso(lastDate),
                nextExpected: iso(next),
                active: active,
                categoryName: category,
                monthlyEquivalent: Formatters.roundToCents(Int((Double(typical) * 30.4375 / cadence.days).rounded()))
            ))
        }

        return charges
            .filter { includeInactive || $0.active }
            .sorted { abs($0.monthlyEquivalent) != abs($1.monthlyEquivalent)
                ? abs($0.monthlyEquivalent) > abs($1.monthlyEquivalent)
                : $0.payee < $1.payee }
    }
}
