import Foundation
import FoundationModels
import MCP
import SwiftYNAB

private let planIdGuide = "Plan (budget) ID. Optional: defaults to the last-used plan, or YNAB_PLAN_ID if set. Use list_plans to see IDs."

// MARK: - Inputs

@Generable(description: "How often a category's target repeats. yearly needs goal_target_date (the date it is next due); weekly can't have one; monthly may.")
enum GoalFrequencyInput: String, Sendable, CaseIterable {
    case monthly, weekly, yearly
}

@Generable(description: "Read one category, optionally for a specific month")
struct GetCategoryArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Category ID (see list_categories)")
    var category_id: String
    @Guide(description: "Month as YYYY-MM-01 or 'current'. Omit for the current month.")
    var month: String?
}

@Generable(description: "Create a category group")
struct CreateCategoryGroupArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Group name, 50 characters or fewer")
    var name: String
}

@Generable(description: "Rename a category group")
struct UpdateCategoryGroupArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Category group ID (see list_categories)")
    var category_group_id: String
    @Guide(description: "New group name, 50 characters or fewer")
    var name: String
}

@Generable(description: "Create a category, optionally with a target")
struct CreateCategoryArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "ID of the group to put the category in (see list_categories)")
    var category_group_id: String
    @Guide(description: "Category name")
    var name: String
    @Guide(description: "Category note")
    var note: String?
    @Guide(description: "Target amount in currency units, more than 0. Creates a monthly 'needed for spending' target unless goal_frequency says otherwise. (0 isn't accepted, so a credit card payment category's 0 target must be set in the YNAB app.)")
    var goal_target: Double?
    @Guide(description: "Target date (YYYY-MM-DD): the date a yearly or monthly target is next due, or the deadline of a one-time target")
    var goal_target_date: String?
    @Guide(description: "true: the full target is needed each period (YNAB's 'Set aside another'); false: refill up to the target")
    var goal_needs_whole_amount: Bool?
    @Guide(description: "Repeat the target monthly, weekly or yearly. Requires goal_target.")
    var goal_frequency: GoalFrequencyInput?
}

@Generable(description: "Change a category's name, note, group or target. Only the fields given change.")
struct UpdateCategoryArgs: Sendable {
    @Guide(description: planIdGuide)
    var plan_id: String?
    @Guide(description: "Category ID (see list_categories)")
    var category_id: String
    @Guide(description: "New name")
    var name: String?
    @Guide(description: "New note. An empty string clears it.")
    var note: String?
    @Guide(description: "Move the category to this group (see list_categories)")
    var category_group_id: String?
    @Guide(description: "Target amount in currency units, more than 0. Creates a monthly target if the category has none. To remove a target use remove_goal_target (YNAB also treats 0 as removal).")
    var goal_target: Double?
    @Guide(description: "true removes the category's target. Can't be combined with other goal fields.")
    var remove_goal_target: Bool?
    @Guide(description: "Target date (YYYY-MM-DD): the date a yearly or monthly target is next due, or the deadline of a one-time target")
    var goal_target_date: String?
    @Guide(description: "true: the full target is needed each period; false: refill up to the target")
    var goal_needs_whole_amount: Bool?
    @Guide(description: "Repeat the target monthly, weekly or yearly, replacing any existing target. Requires goal_target.")
    var goal_frequency: GoalFrequencyInput?
}

// MARK: - Outputs

@Generable(description: "A category with its month amounts and target. Amounts are in currency units.")
struct CategoryDetailOut: Sendable {
    var id: String
    var name: String
    var category_group_id: String
    var category_group_name: String?
    var hidden: Bool
    var note: String?
    @Guide(description: "Month the amounts are for (YYYY-MM-01), or nil for the current month")
    var month: String?
    var assigned: Double
    @Guide(description: "Spending this month (negative is an outflow)")
    var activity: Double
    var available: Double
    @Guide(description: "YNAB target type: TB (balance), TBD (balance by date), MF (monthly funding), NEED (needed for spending), DEBT")
    var goal_type: String?
    var goal_target: Double?
    var goal_target_date: String?
    var goal_needs_whole_amount: Bool?
    @Guide(description: "Percent of the target funded")
    var goal_percentage_complete: Int?
    @Guide(description: "Amount still needed this month to stay on track")
    var goal_under_funded: Double?
}

@Generable(description: "A category group after it was created or renamed")
struct CategoryGroupSavedOut: Sendable {
    var id: String
    var name: String
    var hidden: Bool
}

extension CategoryDetailOut {
    init(_ category: SwiftYNAB.Category, month: String?) {
        self.init(
            id: category.id,
            name: category.name,
            category_group_id: category.categoryGroupId,
            category_group_name: category.categoryGroupName,
            hidden: category.hidden,
            note: category.note,
            month: month,
            assigned: Formatters.units(category.budgeted),
            activity: Formatters.units(category.activity),
            available: Formatters.units(category.balance),
            goal_type: category.goalType,
            goal_target: category.goalTarget.map(Formatters.units),
            goal_target_date: category.goalTargetDate,
            goal_needs_whole_amount: category.goalNeedsWholeAmount,
            goal_percentage_complete: category.goalPercentageComplete,
            goal_under_funded: category.goalUnderFunded.map(Formatters.units)
        )
    }
}

// MARK: - Goal validation

/// Goal fields checked against YNAB's rules, ready for `NewCategory` / `SaveCategory`.
struct GoalFields: Equatable, Sendable {
    var target: CategoryGoalTargetUpdate = .unchanged
    var targetDate: String?
    var needsWholeAmount: Bool?
    var frequency: CategoryGoalFrequency?

    var isEmpty: Bool {
        target == .unchanged && targetDate == nil && needsWholeAmount == nil && frequency == nil
    }

    /// The new target amount in milliunits, when one is being set.
    var targetMilliunits: Int64? {
        if case .set(let value) = target { return value }
        return nil
    }
}

extension ToolHandlers {

    static let categorySpecs: [ToolSpec] = [
        createCategoryGroup,
        updateCategoryGroup,
        createCategory,
        updateCategory,
    ]

    /// YNAB's limit for category group names.
    static let maxCategoryGroupName = 50

    /// Validate goal arguments before any API call, using the rules in YNAB's API spec:
    /// targets are not negative, a frequency needs a target, yearly needs a date, weekly can't have one.
    static func goalFields(
        target: Double?,
        remove: Bool = false,
        targetDate: String?,
        needsWholeAmount: Bool?,
        frequency: GoalFrequencyInput?
    ) throws -> GoalFields {
        var fields = GoalFields()
        if remove {
            guard target == nil, targetDate == nil, needsWholeAmount == nil, frequency == nil else {
                throw YNABMCPError.invalidParameter(
                    "remove_goal_target", detail: "can't be combined with goal_target, goal_target_date, goal_needs_whole_amount or goal_frequency"
                )
            }
            fields.target = .remove
            return fields
        }
        if let target {
            guard target.isFinite, target >= 0, target < 1e12 else {
                throw YNABMCPError.invalidParameter("goal_target", detail: "must be a finite number of 0 or more")
            }
            let milliunits = Formatters.milliunits(from: target)
            // YNAB treats 0 as "remove the target", so a 0 (or an amount that rounds to 0) never sets one.
            guard milliunits > 0 else {
                throw YNABMCPError.invalidParameter(
                    "goal_target", detail: "must be more than 0; to remove a target use remove_goal_target"
                )
            }
            fields.target = .set(Int64(milliunits))
        }
        if let targetDate, !targetDate.isEmpty {
            fields.targetDate = try requireDate(targetDate, "goal_target_date")
        }
        fields.needsWholeAmount = needsWholeAmount
        if let frequency {
            guard target != nil else {
                throw YNABMCPError.invalidParameter("goal_frequency", detail: "requires goal_target")
            }
            switch frequency {
            case .yearly where fields.targetDate == nil:
                throw YNABMCPError.invalidParameter("goal_target_date", detail: "is required for a yearly target (the date it is next due)")
            case .weekly where fields.targetDate != nil:
                throw YNABMCPError.invalidParameter("goal_target_date", detail: "can't be used with a weekly target")
            default:
                break
            }
            fields.frequency = CategoryGoalFrequency(rawValue: frequency.rawValue)
        }
        return fields
    }

    static func validGroupName(_ raw: String?) throws -> String {
        let name = try required(raw?.trimmingCharacters(in: .whitespaces), "name")
        guard name.count <= maxCategoryGroupName else {
            throw YNABMCPError.invalidParameter("name", detail: "must be \(maxCategoryGroupName) characters or fewer")
        }
        return name
    }

    /// Build the PATCH body for update_category, refusing a call that changes nothing.
    static func saveCategory(from args: UpdateCategoryArgs) throws -> SaveCategory {
        let goal = try goalFields(
            target: args.goal_target,
            remove: args.remove_goal_target ?? false,
            targetDate: args.goal_target_date,
            needsWholeAmount: args.goal_needs_whole_amount,
            frequency: args.goal_frequency
        )
        let name = args.name?.trimmingCharacters(in: .whitespaces)
        if let name, name.isEmpty {
            throw YNABMCPError.invalidParameter("name", detail: "can't be empty")
        }
        let groupId = args.category_group_id.flatMap { $0.isEmpty ? nil : $0 }
        guard name != nil || args.note != nil || groupId != nil || !goal.isEmpty else {
            throw YNABMCPError.invalidParameter(
                "category_id", detail: "nothing to change: give name, note, category_group_id or a goal field"
            )
        }
        return SaveCategory(
            name: name,
            note: args.note,
            categoryGroupId: groupId,
            goalTargetUpdate: goal.target,
            goalTargetDate: goal.targetDate,
            goalNeedsWholeAmount: goal.needsWholeAmount,
            goalFrequency: goal.frequency
        )
    }

    static func newCategory(from args: CreateCategoryArgs) throws -> NewCategory {
        let name = try required(args.name.trimmingCharacters(in: .whitespaces), "name")
        let goal = try goalFields(
            target: args.goal_target,
            targetDate: args.goal_target_date,
            needsWholeAmount: args.goal_needs_whole_amount,
            frequency: args.goal_frequency
        )
        return NewCategory(
            name: name,
            categoryGroupId: try required(args.category_group_id, "category_group_id"),
            note: args.note.flatMap { $0.isEmpty ? nil : $0 },
            goalTarget: goal.targetMilliunits,
            goalTargetDate: goal.targetDate,
            goalNeedsWholeAmount: goal.needsWholeAmount,
            goalFrequency: goal.frequency
        )
    }

    // MARK: - Markdown

    static func categoryLines(_ category: SwiftYNAB.Category, heading: String, month: String?) -> [String] {
        let money = Formatters.money
        var lines = [
            "# \(heading)\n",
            "- **Name**: \(category.name)\(category.hidden ? " (hidden)" : "")",
            "- **Group**: \(category.categoryGroupName ?? category.categoryGroupId)",
            "- **ID**: `\(category.id)`",
        ]
        if let month { lines.append("- **Month**: \(month)") }
        lines += [
            "- **Assigned**: \(money(category.budgeted, category.budgetedFormatted))",
            "- **Activity**: \(money(category.activity, category.activityFormatted))",
            "- **Available**: \(money(category.balance, category.balanceFormatted))",
        ]
        if let note = category.note, !note.isEmpty { lines.append("- **Note**: \(note)") }
        if let type = category.goalType {
            var target = "- **Target**: \(type)"
            if let amount = category.goalTarget { target += " \(money(amount, category.goalTargetFormatted))" }
            if let date = category.goalTargetDate { target += " by \(date)" }
            if let percent = category.goalPercentageComplete { target += ", \(percent)% funded" }
            lines.append(target)
        }
        return lines
    }

    // MARK: - Read

    static let getCategory = ToolSpec(
        name: "get_category",
        title: "Get category",
        description: "Read one category: assigned, activity and available for the current month or a given month, plus its note and target. Use this instead of get_month_summary when you need only one category.",
        annotations: readOnlyAnnotations,
        input: GetCategoryArgs.self,
        output: CategoryDetailOut.self
    ) { args, runtime in
        let client = runtime.client
        let planId = planId(args.plan_id, client: client)
        let categoryId = try required(args.category_id, "category_id")
        let month = try args.month.flatMap { $0.isEmpty ? nil : try requireMonth($0) }
        let category = try await client.getCategory(planId: planId, categoryId: categoryId, month: month)
        return ToolOutput(
            text: categoryLines(category, heading: "Category", month: month).joined(separator: "\n"),
            data: CategoryDetailOut(category, month: month)
        )
    }

    // MARK: - Groups

    static let createCategoryGroup = ToolSpec(
        name: "create_category_group",
        title: "Create category group",
        description: "Create a category group. Add categories to it with create_category.",
        annotations: createAnnotations,
        input: CreateCategoryGroupArgs.self,
        output: CategoryGroupSavedOut.self
    ) { args, runtime in
        let client = runtime.client
        let group = try await client.createCategoryGroup(
            planId: planId(args.plan_id, client: client),
            name: try validGroupName(args.name)
        )
        return ToolOutput(
            text: "# Category Group Created\n\n- **Name**: \(group.name)\n- **ID**: `\(group.id)`",
            data: CategoryGroupSavedOut(id: group.id, name: group.name, hidden: group.hidden)
        )
    }

    static let updateCategoryGroup = ToolSpec(
        name: "update_category_group",
        title: "Rename category group",
        description: "Rename a category group. The API can't hide, reorder or delete groups; do that in the YNAB app.",
        annotations: updateAnnotations,
        input: UpdateCategoryGroupArgs.self,
        output: CategoryGroupSavedOut.self
    ) { args, runtime in
        let client = runtime.client
        let group = try await client.updateCategoryGroup(
            planId: planId(args.plan_id, client: client),
            groupId: try required(args.category_group_id, "category_group_id"),
            name: try validGroupName(args.name)
        )
        return ToolOutput(
            text: "# Category Group Renamed\n\n- **Name**: \(group.name)\n- **ID**: `\(group.id)`",
            data: CategoryGroupSavedOut(id: group.id, name: group.name, hidden: group.hidden)
        )
    }

    // MARK: - Categories

    static let createCategory = ToolSpec(
        name: "create_category",
        title: "Create category",
        description: "Create a category in a group, optionally with a note and a target. Get group IDs from list_categories, or make a group with create_category_group. Move transactions into it with bulk_update_transactions.",
        annotations: createAnnotations,
        input: CreateCategoryArgs.self,
        output: CategoryDetailOut.self
    ) { args, runtime in
        let client = runtime.client
        let category = try await client.createCategory(
            planId: planId(args.plan_id, client: client),
            category: try newCategory(from: args)
        )
        return ToolOutput(
            text: categoryLines(category, heading: "Category Created", month: nil).joined(separator: "\n"),
            data: CategoryDetailOut(category, month: nil)
        )
    }

    static let updateCategory = ToolSpec(
        name: "update_category",
        title: "Update category",
        description: "Rename a category, change its note, move it to another group, or set or remove its target. Only the fields given change. The API can't hide, reorder or delete categories; do that in the YNAB app. To change the assigned amount use set_category_assigned.",
        annotations: updateAnnotations,
        input: UpdateCategoryArgs.self,
        output: CategoryDetailOut.self
    ) { args, runtime in
        let client = runtime.client
        let category = try await client.updateCategory(
            planId: planId(args.plan_id, client: client),
            categoryId: try required(args.category_id, "category_id"),
            category: try saveCategory(from: args)
        )
        return ToolOutput(
            text: categoryLines(category, heading: "Category Updated", month: nil).joined(separator: "\n"),
            data: CategoryDetailOut(category, month: nil)
        )
    }
}
