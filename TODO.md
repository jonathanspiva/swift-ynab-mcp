## Now
- [ ] Confirm the delete/merge confirmation prompt actually appeared in Claude Code (2026-12-17 live check: delete_transaction ran without a visible failure; unclear whether a prompt was shown)
- [ ] Clearing a flag fails: `flag_color: "none"` returns HTTP 400 on update_transaction and bulk_update_transactions, because SwiftYNAB encodes `FlagColor.none` as "" and YNAB wants null (same before the typed-tools refactor). Needs an upstream SwiftYNAB change or a custom encoding; until then stop advertising `none`
- [ ] Fix the pre-commit hook in worktrees (trufflehog resets the index when `GIT_INDEX_FILE` is set, so commits come out empty)

## Later
- [ ] Add filters to `list_transactions`: `exclude_transfers`, `exclude_reconciliation`, `on_budget_only` (reduces noise when triaging uncategorized transactions)
- [ ] Add `sort_by` parameter to `list_transactions` (e.g. sort by amount to find largest uncategorized transactions)
- [ ] Add `get_account` tool for single account details
- [ ] Move money between categories (`move_category_assigned`: one call, two category updates)
- [ ] Reports: recurring charge detection, scheduled balance forecast
- [ ] Delta sync / short-lived cache via `server_knowledge` to save rate-limit budget
- [ ] MCP prompts (e.g. payee cleanup with the naming conventions) and resources (accounts, categories)
- [ ] Add payee auto-rename rules (e.g., import payee matching patterns)
- [ ] Raise manifest floor to Swift 6.4 / macOS 27 once GitHub ships a macOS 27 runner

## Never
- [ ] Bulk delete transactions (too destructive for an MCP tool)

## Done
- [x] Live check of the typed-tools build (2026-12-17): all 13 read tools, create, update, bulk update (memo) and delete on a throwaway transaction
- [x] Transfers, splits, `delete_transaction`, scheduled transaction writes, `merge_payees` and `bulk_update_transactions` (replaces the payee-merge and `payee_id` items)
- [x] `spending_report` and `monthly_trends` (replace the spending summary and month-over-month items)
- [x] Typed tools: `@Generable` input and output types derive the schemas, arguments decode automatically, results carry `structuredContent` plus markdown
- [x] Register through the SDK's `addTool` registry (unknown tool is a -32602 protocol error; read-only mode never registers write tools)
- [x] Confirm destructive actions (delete, merge) via MCP elicitation when the client supports it
- [x] Server `Implementation` info (title, description)
- [x] Compile on Swift 6.4 (swift-sdk 1.0.0, SwiftyNAB 5.1)
- [x] Adopt YNAB "plans" API naming; `plan_id` optional with `last-used` default and `YNAB_PLAN_ID`
- [x] `YNAB_READ_ONLY` mode
- [x] Server instructions, tool titles, accurate annotations, strict schemas
- [x] Reject invalid enum, date, and month values instead of silently ignoring them
- [x] Improve error messages with actionable hints (e.g., "use list_categories to find category IDs")
- [x] Use YNAB's currency-formatted amounts instead of hard-coded USD
- [x] Server-side `until_date`, `type` filter, and `limit` on transaction lists
