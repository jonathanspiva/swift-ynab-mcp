import Foundation
import SwiftYNAB

/// Thin, rate-limited wrapper around SwiftYNAB. Every method costs one YNAB API request.
public actor YNABClient {
    private let ynab: YNAB
    private let rateLimiter: RateLimiter
    /// Kept for the few endpoints SwiftYNAB doesn't wrap yet (see `deletePayee`).
    private let accessToken: String

    /// Plan used when a tool call omits `plan_id`. YNAB accepts "last-used" and "default" as aliases.
    public nonisolated let defaultPlanId: String

    public init(accessToken: String, rateLimiter: RateLimiter, defaultPlanId: String = "last-used") {
        self.ynab = YNAB(accessToken: accessToken, urlSession: FlagClearing.makeSession())
        self.accessToken = accessToken
        self.rateLimiter = rateLimiter
        self.defaultPlanId = defaultPlanId
    }

    private func checkRate() async throws {
        guard await rateLimiter.allowRequest() else {
            throw YNABMCPError.rateLimited(remaining: await rateLimiter.remaining)
        }
    }

    // MARK: - Plans

    public func listPlans() async throws -> [PlanSummary] {
        try await checkRate()
        return try await ynab.plans.plans(includeAccounts: false)
    }

    public func getPlan(planId: String) async throws -> PlanDetail {
        try await checkRate()
        return try await ynab.plans.plan(planId: planId, lastKnowledgeOfServer: nil).plan
    }

    public func getPlanSettings(planId: String) async throws -> PlanSettings {
        try await checkRate()
        return try await ynab.plans.planSettings(planId: planId)
    }

    public func getUser() async throws -> User {
        try await checkRate()
        return try await ynab.users.user()
    }

    // MARK: - Accounts

    public func listAccounts(planId: String) async throws -> [Account] {
        try await checkRate()
        return try await ynab.accounts.accounts(planId: planId, lastKnowledgeOfServer: nil).accounts
    }

    public func getAccount(planId: String, accountId: String) async throws -> Account {
        try await checkRate()
        return try await ynab.accounts.account(planId: planId, accountId: accountId)
    }

    public func createAccount(
        planId: String,
        name: String,
        type: SaveAccountType,
        balance: Int
    ) async throws -> Account {
        try await checkRate()
        return try await ynab.accounts.newPlanAccount(planId: planId, name: name, type: type, balance: balance)
    }

    // MARK: - Categories

    public func listCategories(planId: String) async throws -> [CategoryGroupWithCategories] {
        try await checkRate()
        return try await ynab.categories.categories(planId: planId, lastKnowledgeOfServer: nil).categoryGroups
    }

    public func updateCategoryAssigned(
        planId: String,
        month: String,
        categoryId: String,
        budgeted: Int
    ) async throws -> SwiftYNAB.Category {
        try await checkRate()
        return try await ynab.categories.updateCategory(
            planId: planId,
            month: month,
            categoryId: categoryId,
            budgeted: budgeted
        )
    }

    /// One category: the current month's amounts, or a given month's when `month` is set.
    public func getCategory(planId: String, categoryId: String, month: String?) async throws -> SwiftYNAB.Category {
        try await checkRate()
        if let month {
            return try await ynab.categories.category(planId: planId, month: month, categoryId: categoryId)
        }
        return try await ynab.categories.category(planId: planId, categoryId: categoryId)
    }

    public func createCategory(planId: String, category: NewCategory) async throws -> SwiftYNAB.Category {
        try await checkRate()
        return try await ynab.categories.createCategory(planId: planId, category: category).category
    }

    public func updateCategory(
        planId: String,
        categoryId: String,
        category: SaveCategory
    ) async throws -> SwiftYNAB.Category {
        try await checkRate()
        return try await ynab.categories.updateCategory(
            planId: planId, categoryId: categoryId, category: category
        ).category
    }

    public func createCategoryGroup(planId: String, name: String) async throws -> CategoryGroup {
        try await checkRate()
        return try await ynab.categories.createCategoryGroup(
            planId: planId, categoryGroup: SaveCategoryGroup(name: name)
        ).categoryGroup
    }

    public func updateCategoryGroup(planId: String, groupId: String, name: String) async throws -> CategoryGroup {
        try await checkRate()
        return try await ynab.categories.updateCategoryGroup(
            planId: planId, categoryGroupId: groupId, categoryGroup: SaveCategoryGroup(name: name)
        ).categoryGroup
    }

    // MARK: - Months

    public func getMonth(planId: String, month: String) async throws -> MonthDetail {
        try await checkRate()
        return try await ynab.months.month(planId: planId, month: month)
    }

    public func listMonths(planId: String) async throws -> [MonthSummary] {
        try await checkRate()
        return try await ynab.months.months(planId: planId, lastKnowledgeOfServer: nil).months
    }

    // MARK: - Transactions

    public func listTransactions(
        planId: String,
        accountId: String?,
        query: TransactionQuery
    ) async throws -> [TransactionDetail] {
        try await checkRate()
        if let accountId {
            return try await ynab.transactions.transactions(
                planId: planId, accountId: accountId, query: query
            ).transactions
        }
        return try await ynab.transactions.transactions(planId: planId, query: query).transactions
    }

    public func transactionsByPayee(
        planId: String,
        payeeId: String,
        query: TransactionQuery
    ) async throws -> [HybridTransaction] {
        try await checkRate()
        return try await ynab.transactions.transactions(
            planId: planId, payeeId: payeeId, query: query
        ).transactions
    }

    public func transactionsByCategory(
        planId: String,
        categoryId: String,
        query: TransactionQuery
    ) async throws -> [HybridTransaction] {
        try await checkRate()
        return try await ynab.transactions.transactions(
            planId: planId, categoryId: categoryId, query: query
        ).transactions
    }

    public func getTransaction(planId: String, transactionId: String) async throws -> TransactionDetail {
        try await checkRate()
        return try await ynab.transactions.transaction(planId: planId, transactionId: transactionId).transaction
    }

    public func createTransaction(planId: String, transaction: NewTransaction) async throws -> TransactionDetail {
        try await checkRate()
        let response = try await ynab.transactions.createTransaction(planId: planId, transaction: transaction)
        guard let created = response.transaction else {
            throw YNABMCPError.unexpectedResponse("YNAB did not return the created transaction")
        }
        return created
    }

    public func updateTransaction(
        planId: String,
        transactionId: String,
        transaction: ExistingTransaction
    ) async throws -> TransactionDetail {
        try await checkRate()
        return try await ynab.transactions.updateTransaction(
            planId: planId, transactionId: transactionId, transaction: transaction
        ).transaction
    }

    public func createTransactions(
        planId: String,
        transactions: [NewTransaction]
    ) async throws -> (created: [TransactionDetail], duplicateImportIds: [String]) {
        try await checkRate()
        let response = try await ynab.transactions.createTransactions(planId: planId, transactions: transactions)
        return (response.transactions ?? [], response.duplicateImportIds ?? [])
    }

    /// Ask YNAB to import new transactions from linked accounts. Returns the new transaction IDs.
    public func importTransactions(planId: String) async throws -> [String] {
        try await checkRate()
        return try await ynab.transactions.importTransactions(planId: planId)
    }

    public func updateTransactions(
        planId: String,
        transactions: [SaveTransactionWithIdOrImportId]
    ) async throws -> [TransactionDetail] {
        try await checkRate()
        return try await ynab.transactions.updateTransactions(
            planId: planId, transactions: transactions
        ).transactions ?? []
    }

    public func deleteTransaction(planId: String, transactionId: String) async throws -> TransactionDetail? {
        try await checkRate()
        return try await ynab.transactions.deleteTransaction(
            planId: planId, transactionId: transactionId
        ).transaction
    }

    // MARK: - Scheduled Transactions

    public func listScheduledTransactions(planId: String) async throws -> [ScheduledTransactionDetail] {
        try await checkRate()
        return try await ynab.scheduledTransactions.scheduledTransactions(
            planId: planId, lastKnowledgeOfServer: nil
        ).scheduledTransactions
    }

    public func getScheduledTransaction(planId: String, id: String) async throws -> ScheduledTransactionDetail {
        try await checkRate()
        return try await ynab.scheduledTransactions.scheduledTransaction(planId: planId, transactionId: id)
    }

    public func createScheduledTransaction(
        planId: String,
        transaction: SaveScheduledTransaction
    ) async throws -> ScheduledTransactionDetail {
        try await checkRate()
        return try await ynab.scheduledTransactions.createScheduledTransaction(planId: planId, transaction: transaction)
    }

    public func updateScheduledTransaction(
        planId: String,
        id: String,
        transaction: SaveScheduledTransaction
    ) async throws -> ScheduledTransactionDetail {
        try await checkRate()
        return try await ynab.scheduledTransactions.updateScheduledTransaction(
            planId: planId, transactionId: id, transaction: transaction
        )
    }

    public func deleteScheduledTransaction(planId: String, id: String) async throws -> ScheduledTransactionDetail {
        try await checkRate()
        return try await ynab.scheduledTransactions.deleteScheduledTransaction(planId: planId, transactionId: id)
    }

    // MARK: - Payees

    public func listPayees(planId: String) async throws -> [Payee] {
        try await checkRate()
        return try await ynab.payees.payees(planId: planId, lastKnowledgeOfServer: nil).payees
    }

    public func renamePayee(planId: String, payeeId: String, name: String) async throws -> Payee {
        try await checkRate()
        return try await ynab.payees.updatePayee(
            planId: planId, payeeId: payeeId, payee: SavePayee(name: name)
        ).payee
    }

    public func getPayee(planId: String, payeeId: String) async throws -> Payee {
        try await checkRate()
        return try await ynab.payees.payee(planId: planId, payeeId: payeeId)
    }

    public func createPayee(planId: String, name: String) async throws -> Payee {
        try await checkRate()
        return try await ynab.payees.createPayee(planId: planId, payee: SavePayee(name: name)).payee
    }

    // MARK: - Payee locations

    public func payeeLocations(planId: String, payeeId: String?) async throws -> [PayeeLocation] {
        try await checkRate()
        if let payeeId {
            return try await ynab.payeeLocations.locationsForPayee(planId: planId, payeeId: payeeId)
        }
        return try await ynab.payeeLocations.payeeLocations(planId: planId)
    }

    public func payeeLocation(planId: String, locationId: String) async throws -> PayeeLocation {
        try await checkRate()
        return try await ynab.payeeLocations.payeeLocation(planId: planId, payeeLocationId: locationId)
    }

    // MARK: - Money movements

    public func moneyMovements(planId: String, month: String?) async throws -> [MoneyMovement] {
        try await checkRate()
        if let month {
            return try await ynab.moneyMovements.moneyMovements(planId: planId, month: month).moneyMovements
        }
        return try await ynab.moneyMovements.moneyMovements(planId: planId).moneyMovements
    }

    public func moneyMovementGroups(planId: String, month: String?) async throws -> [MoneyMovementGroup] {
        try await checkRate()
        if let month {
            return try await ynab.moneyMovements.moneyMovementGroups(planId: planId, month: month).moneyMovementGroups
        }
        return try await ynab.moneyMovements.moneyMovementGroups(planId: planId).moneyMovementGroups
    }

    // MARK: - Direct requests (not in SwiftYNAB 5.1.0)

    static let apiBase = "https://api.ynab.com/v1"

    /// `DELETE /plans/{plan_id}/payees/{payee_id}`, with an optional `replacement_payee_id` that YNAB
    /// moves the payee's transactions, scheduled transactions, rename rules and locations to.
    static func deletePayeeRequest(
        accessToken: String,
        planId: String,
        payeeId: String,
        replacementPayeeId: String?
    ) throws -> URLRequest {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))
        guard let plan = planId.addingPercentEncoding(withAllowedCharacters: allowed),
              let payee = payeeId.addingPercentEncoding(withAllowedCharacters: allowed),
              var components = URLComponents(string: "\(apiBase)/plans/\(plan)/payees/\(payee)") else {
            throw YNABMCPError.invalidParameter("payee_id", detail: "is not a valid ID")
        }
        if let replacementPayeeId {
            components.queryItems = [URLQueryItem(name: "replacement_payee_id", value: replacementPayeeId)]
        }
        guard let url = components.url else {
            throw YNABMCPError.invalidParameter("replacement_payee_id", detail: "is not a valid ID")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// Decode `{"data":{"payee":{...}}}`, or turn an error body into the same errors SwiftYNAB throws.
    static func decodeDeletePayee(data: Data, status: Int) throws -> Payee {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard (200..<300).contains(status) else {
            struct ErrorBody: Decodable {
                struct Detail: Decodable { let id: String; let name: String; let detail: String }
                let error: Detail
            }
            if let body = try? decoder.decode(ErrorBody.self, from: data) {
                throw SwiftYNABError.apiError(detail: ErrorDetail(id: body.error.id, name: body.error.name, detail: body.error.detail))
            }
            FlagClearing.recordFailure(status: status, body: data)
            throw SwiftYNABError.httpError(statusCode: status)
        }
        struct Envelope: Decodable {
            struct Body: Decodable { let payee: Payee }
            let data: Body
        }
        do {
            return try decoder.decode(Envelope.self, from: data).data.payee
        } catch {
            throw YNABMCPError.unexpectedResponse("could not read YNAB's reply to deleting the payee: \(error)")
        }
    }

    public func deletePayee(planId: String, payeeId: String, replacementPayeeId: String?) async throws -> Payee {
        try await checkRate()
        let request = try Self.deletePayeeRequest(
            accessToken: accessToken, planId: planId, payeeId: payeeId, replacementPayeeId: replacementPayeeId
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return try Self.decodeDeletePayee(data: data, status: status)
    }
}
