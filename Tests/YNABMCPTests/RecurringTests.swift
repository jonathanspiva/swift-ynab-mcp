import Foundation
import Testing
@testable import YNABMCPLib

@Suite("Recurring charge detection")
struct RecurringTests {

    static func line(_ date: String, _ amount: Int, payee: String = "Netflix", category: String = "Subscriptions") -> ReportLine {
        ReportLine(date: date, amount: amount, categoryId: nil, categoryName: category, payeeName: payee)
    }

    static func today(_ iso: String) -> Date { Recurring.date(iso)! }

    static let monthly: [ReportLine] = [
        line("2026-07-15", -15_490), line("2026-08-15", -15_490), line("2026-09-15", -15_490),
        line("2026-10-15", -15_490), line("2026-11-15", -15_490), line("2026-12-15", -15_490),
    ]

    @Test("A steady monthly charge is found with its next date and monthly equivalent")
    func monthlyCharge() throws {
        let found = Recurring.detect(Self.monthly, today: Self.today("2026-12-17"))
        let charge = try #require(found.first)
        #expect(found.count == 1)
        #expect(charge.cadence == .monthly)
        #expect(charge.direction == .outflow)
        #expect(charge.typicalAmount == -15_490)
        #expect(charge.amountVaries == false)
        #expect(charge.occurrences == 6)
        #expect(charge.lastDate == "2026-12-15")
        #expect(charge.nextExpected == "2027-01-15")
        #expect(charge.active)
        #expect(charge.monthlyEquivalent == -15_490)
        #expect(charge.categoryName == "Subscriptions")
    }

    @Test("Month-end drift still reads as monthly and keeps the calendar day")
    func monthEndDrift() throws {
        let lines = [
            Self.line("2026-08-31", -50_000, payee: "Rent"), Self.line("2026-09-30", -50_000, payee: "Rent"),
            Self.line("2026-10-31", -50_000, payee: "Rent"), Self.line("2026-11-30", -50_000, payee: "Rent"),
        ]
        let charge = try #require(Recurring.detect(lines, today: Self.today("2026-12-05")).first)
        #expect(charge.cadence == .monthly)
        #expect(charge.nextExpected == "2026-12-30")
    }

    @Test("Weekly and every-two-weeks cadences")
    func shortCadences() throws {
        let weekly = (0..<5).map { Self.line(String(format: "2026-11-%02d", 3 + 7 * $0), -10_000, payee: "Gym") }
        let biweekly = [
            Self.line("2026-10-02", 2_000_000, payee: "Employer"), Self.line("2026-10-16", 2_000_000, payee: "Employer"),
            Self.line("2026-10-30", 2_000_000, payee: "Employer"), Self.line("2026-11-13", 2_000_000, payee: "Employer"),
        ]
        let found = Recurring.detect(weekly + biweekly, today: Self.today("2026-12-01"), includeInactive: true)
        #expect(found.first { $0.payee == "Gym" }?.cadence == .weekly)
        let pay = try #require(found.first { $0.payee == "Employer" })
        #expect(pay.cadence == .everyTwoWeeks)
        #expect(pay.direction == .inflow)
    }

    @Test("Quarterly and yearly charges")
    func longCadences() throws {
        let quarterly = [
            Self.line("2026-01-10", -120_000, payee: "Insurance"), Self.line("2026-04-10", -120_000, payee: "Insurance"),
            Self.line("2026-07-10", -120_000, payee: "Insurance"), Self.line("2026-10-10", -120_000, payee: "Insurance"),
        ]
        let yearly = [
            Self.line("2023-12-01", -99_000, payee: "Domain"), Self.line("2024-12-01", -99_000, payee: "Domain"),
            Self.line("2025-12-01", -99_000, payee: "Domain"),
        ]
        let found = Recurring.detect(quarterly + yearly, today: Self.today("2026-12-17"))
        #expect(found.first { $0.payee == "Insurance" }?.cadence == .quarterly)
        let domain = try #require(found.first { $0.payee == "Domain" })
        #expect(domain.cadence == .yearly)
        #expect(domain.monthlyEquivalent == -8_250)
    }

    @Test("Too few occurrences, irregular gaps and one-off payees are not recurring")
    func notRecurring() {
        let two = [Self.line("2026-10-01", -5_000, payee: "A"), Self.line("2026-11-01", -5_000, payee: "A")]
        let irregular = [
            Self.line("2026-09-01", -5_000, payee: "B"), Self.line("2026-09-09", -5_000, payee: "B"),
            Self.line("2026-11-20", -5_000, payee: "B"), Self.line("2026-12-02", -5_000, payee: "B"),
        ]
        let groceries = [
            Self.line("2026-12-01", -8_000, payee: "Store"), Self.line("2026-12-02", -8_000, payee: "Store"),
            Self.line("2026-12-05", -8_000, payee: "Store"),
        ]
        #expect(Recurring.detect(two + irregular + groceries, today: Self.today("2026-12-17"), includeInactive: true).isEmpty)
    }

    @Test("Three purchases two months apart are not enough by default, but four are, and a minimum of 3 allows them")
    func everyTwoMonthsNeedsFour() {
        let three = [
            Self.line("2026-08-01", -24_202, payee: "Meal Kit Co", category: "Groceries"),
            Self.line("2026-10-01", -24_202, payee: "Meal Kit Co", category: "Groceries"),
            Self.line("2026-12-01", -24_202, payee: "Meal Kit Co", category: "Groceries"),
        ]
        let four = [Self.line("2026-06-01", -24_202, payee: "Meal Kit Co", category: "Groceries")] + three
        let today = Self.today("2026-12-17")
        #expect(Recurring.detect(three, today: today).isEmpty)
        #expect(Recurring.detect(three, today: today, minOccurrences: 3).count == 1)
        #expect(Recurring.detect(four, today: today).first?.cadence == .everyTwoMonths)
    }

    @Test("Three weekly purchases are not enough by default")
    func weeklyNeedsFour() {
        let three = (0..<3).map { Self.line(String(format: "2026-12-%02d", 1 + 7 * $0), -4_000, payee: "Cafe") }
        #expect(Recurring.detect(three, today: Self.today("2026-12-16")).isEmpty)
        #expect(Recurring.detect(three, today: Self.today("2026-12-16"), minOccurrences: 3).count == 1)
    }

    @Test("Three monthly charges are still enough by default")
    func monthlyNeedsThree() {
        let three = (0..<3).map { Self.line(String(format: "2026-%02d-10", 10 + $0), -9_990, payee: "Service") }
        #expect(Recurring.detect(three, today: Self.today("2026-12-15")).count == 1)
    }

    @Test("min_occurrences changes what counts")
    func minOccurrences() {
        let two = [Self.line("2026-10-01", -5_000, payee: "A"), Self.line("2026-11-01", -5_000, payee: "A")]
        #expect(Recurring.detect(two, today: Self.today("2026-11-20"), minOccurrences: 3).isEmpty)
        #expect(Recurring.detect(two, today: Self.today("2026-11-20"), minOccurrences: 2).count == 1)
    }

    @Test("A varying amount is flagged and the median is used")
    func varyingAmount() throws {
        let lines = [
            Self.line("2026-09-05", -60_000, payee: "Electric"), Self.line("2026-10-05", -90_000, payee: "Electric"),
            Self.line("2026-11-05", -75_000, payee: "Electric"), Self.line("2026-12-05", -70_000, payee: "Electric"),
        ]
        let charge = try #require(Recurring.detect(lines, today: Self.today("2026-12-17")).first)
        #expect(charge.amountVaries)
        #expect(charge.typicalAmount == -72_500)
    }

    @Test("Amounts are whole cents even when the median falls between two")
    func wholeCents() throws {
        let lines = [
            Self.line("2026-09-01", -138_680, payee: "Phone"), Self.line("2026-10-01", -138_690, payee: "Phone"),
            Self.line("2026-11-01", -138_680, payee: "Phone"), Self.line("2026-12-01", -138_690, payee: "Phone"),
        ]
        let charge = try #require(Recurring.detect(lines, today: Self.today("2026-12-10")).first)
        #expect(charge.typicalAmount % 10 == 0)
        #expect(charge.monthlyEquivalent % 10 == 0)
    }

    @Test("A stopped charge is hidden unless inactive ones are requested")
    func inactive() throws {
        let old = [
            Self.line("2026-01-15", -9_000, payee: "Old"), Self.line("2026-02-15", -9_000, payee: "Old"),
            Self.line("2026-03-15", -9_000, payee: "Old"), Self.line("2026-04-15", -9_000, payee: "Old"),
        ]
        let today = Self.today("2026-12-17")
        #expect(Recurring.detect(old, today: today).isEmpty)
        let all = Recurring.detect(old, today: today, includeInactive: true)
        #expect(all.count == 1)
        #expect(all.first?.active == false)
    }

    @Test("A charge a few days late is still active")
    func slightlyLate() throws {
        let charge = try #require(Recurring.detect(Self.monthly, today: Self.today("2027-01-25")).first)
        #expect(charge.active)
    }

    @Test("Inflows and outflows from one payee are separate series")
    func directionsSeparate() {
        let out = (1...4).map { Self.line(String(format: "2026-%02d-01", 8 + $0), -10_000, payee: "Venmo") }
        let inn = (1...4).map { Self.line(String(format: "2026-%02d-20", 8 + $0), 5_000, payee: "Venmo") }
        let found = Recurring.detect(out + inn, today: Self.today("2026-12-22"), includeInactive: true)
        #expect(found.count == 2)
        #expect(Set(found.map(\.direction)) == [.outflow, .inflow])
    }

    @Test("Payee names match regardless of case and same-week repeats count once")
    func normalizing() throws {
        let lines = [
            Self.line("2026-09-01", -1_000, payee: "Spotify"), Self.line("2026-09-02", -1_000, payee: "Spotify"),
            Self.line("2026-10-01", -1_000, payee: "SPOTIFY"), Self.line("2026-11-01", -1_000, payee: "spotify"),
            Self.line("2026-12-01", -1_000, payee: "Spotify"),
        ]
        let charge = try #require(Recurring.detect(lines, today: Self.today("2026-12-10")).first)
        #expect(charge.occurrences == 4)
    }

    @Test("Results are ordered by monthly size")
    func ordering() {
        let big = (0..<4).map { Self.line(String(format: "2026-%02d-01", 9 + $0), -500_000, payee: "Mortgage") }
        let small = (0..<4).map { Self.line(String(format: "2026-%02d-01", 9 + $0), -5_000, payee: "App") }
        let found = Recurring.detect(small + big, today: Self.today("2026-12-10"))
        #expect(found.map(\.payee) == ["Mortgage", "App"])
    }

    @Test("Tool schema: optional options only, read-only, structured output")
    func schema() {
        let tool = ToolHandlers.recurringCharges.tool
        #expect(tool.annotations.readOnlyHint == true)
        #expect(tool.outputSchema != nil)
        let properties = tool.inputSchema.objectValue?["properties"]?.objectValue ?? [:]
        for key in ["plan_id", "since_date", "min_occurrences", "direction", "include_inactive", "limit"] {
            #expect(properties[key] != nil, "missing \(key)")
        }
        #expect((tool.inputSchema.objectValue?["required"]?.arrayValue ?? []).isEmpty)
    }

    @Test("The table shows overdue and varying markers")
    func formatting() {
        let charge = RecurringCharge(
            payee: "Electric", direction: .outflow, cadence: .monthly, typicalAmount: -72_500, amountVaries: true,
            occurrences: 4, firstDate: "2026-09-05", lastDate: "2026-12-05", nextExpected: "2027-01-05",
            active: false, categoryName: "Utilities", monthlyEquivalent: -72_500
        )
        let text = ToolHandlers.formatRecurring([charge], since: "2025-11-17", monthlyOutflow: 0, monthlyInflow: 0, total: 1)
        #expect(text.contains("Electric"))
        #expect(text.contains("(varies)"))
        #expect(text.contains("(overdue)"))
        #expect(ToolHandlers.formatRecurring([], since: "2025-11-17", monthlyOutflow: 0, monthlyInflow: 0, total: 0)
            .contains("No recurring charges found"))
    }
}
