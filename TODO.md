## Now
- [ ] Confirm the delete/merge confirmation prompt actually appeared in Claude Code (2026-12-17 live check: delete_transaction ran without a visible failure; unclear whether a prompt was shown)

## Later
- [ ] Set payee `hidden`, `categorization` and `default_category_id` once SwiftYNAB supports them (or send PATCH payee directly)
- [ ] Handler-level tests for the `merge_payees` delete loop (partial failure, rate limit, cancellation): needs a protocol or `URLProtocol` stub in front of `YNABClient`
- [ ] Full plan export to a JSON file (a backup before big write sessions); `get_plan_overview` only returns counts
- [ ] Send SwiftYNAB a PR for `DELETE /payees/{id}` (`replacement_payee_id`), then switch `YNABClient.deletePayee` off its direct request
- [ ] Balance forecast: project account balances forward from scheduled transactions plus `recurring_charges` results (YNAB currently has no scheduled transactions, so detection has to feed it)
- [ ] Delta sync / short-lived cache via `server_knowledge` to save rate-limit budget
- [ ] MCP prompts (e.g. payee cleanup with the naming conventions) and resources (accounts, categories)
- [ ] Add payee auto-rename rules (e.g., import payee matching patterns)

## Never
- [ ] Bulk delete transactions (too destructive for an MCP tool)

## Done
- [x] Second Fable review of main (2026-12-18), fixes: request cost in the `delete_payee` description; payee fields SwiftYNAB lacks noted in api-coverage.md; `delete_payee` checks UUIDs (any letter case) before any request and refuses transfer payees; `merge_payees` checks the rate limit before asking, reports a missing reply as "may have merged", and is no longer marked idempotent; `get_user` exception in the plan_id note
- [x] Fable review of v4.1.0..main (2026-12-18), all findings fixed: per-account `import_id` check in a batch; `goal_target` 0 refused (YNAB treats it as removal); `merge_payees` and `delete_payee` confirm after the lookup with names and counts; merges check the rate-limit budget first, error when nothing merged, flag partial merges and report only what moved; cancellation stops the loop; direct requests take only UUIDs and refuse redirects; an unreadable 2xx counts as deleted; smaller message and count fixes
- [x] Live check of the category group tools (2026-12-18): `create_category_group`, `update_category_group`, and in that group `create_category` with a yearly target, `update_category` to a weekly target, a move to another group and back with `remove_goal_target`. The test group "ynab-mcp test group (delete me)" has to be deleted in the YNAB app (the API can't)
- [x] Live check of the rebuilt `merge_payees` (2026-12-18): two sources into one target; the dry run counted 1 transaction, 2 split lines and 1 scheduled transaction correctly; the merge moved all of them and both sources then 404. Also the first live run of `get_scheduled_transaction`. Test data deleted
- [x] Live check of `create_payee` and `delete_payee` (2026-12-18): deleting with a replacement moved a plain transaction and a split line; deleting without one worked; a deleted payee then 404s; a bad ID gives the lookup hint. `merge_payees` rebuilt on it: split lines, scheduled transactions, rules and locations now move and the old payees are deleted (now marked destructive)
- [x] `delete_payee` (direct request, since SwiftYNAB lacks it); `import_id` docs warn that deleted transactions keep their IDs (found in live check) (2026-12-18)
- [x] Live check of `create_transactions` (2026-12-18): a payee row plus a transfer row, the repeat import_id skipped, a bad row rejected before sending, and a deleted transaction's import_id still blocks reuse. `import_transactions`: ran, nothing new
- [x] Live check of the new read tools (2026-12-18): `get_user`, `get_plan_settings`, `get_payee`, `list_payee_locations` (filtered and all 41 with names), `list_money_movements` with `month` and `include_groups`, `get_plan_overview` (7,242 transactions, 3,555 payees). `get_scheduled_transaction` not run: the plan has no scheduled transactions
- [x] Every SwiftYNAB endpoint has a tool (2026-12-18): `create_transactions`, `import_transactions`, `create_payee`, `get_payee`, `list_payee_locations`, `list_money_movements`, `get_scheduled_transaction`, `get_plan_settings`, `get_plan_overview`, `get_user`; `create_transaction` shares the batch validator
- [x] Live check of the category tools (2026-12-18): `get_category` with and without `month`, `update_category` note, monthly target (becomes NEED), `remove_goal_target` and clearing the note with "". Group tools not run live: a test group can't be deleted through the API
- [x] Category tools: `get_category`, `create_category_group`, `update_category_group`, `create_category`, `update_category` (goal rules checked against API spec v1.95.0); api-coverage.md maps every endpoint (2026-12-18)
- [x] `recurring_charges` tool: detects regular charges and deposits from history (cadence, typical amount, next expected, monthly equivalent) (2026-12-17)
- [x] Clearing a flag (`flag_color: "none"`) works on update, bulk update and create: a request interceptor rewrites SwiftYNAB's `"flag_color" : ""` to null, which YNAB accepts. HTTP error messages now include YNAB's response body (2026-12-17)
- [x] Raised the manifest floor to Swift 6.4 / macOS 27; CI runs on the xcode-27 runner only (2026-12-17)
- [x] Dependency audit (2026-12-17): swift-sdk 1.0.0, swiftynab 5.1.0 and all transitive packages at latest; actions/checkout v5 to v7; local toolchain Swift 6.4.4
- [x] Pre-commit hook no longer produces empty commits: trufflehog runs with GIT_INDEX_FILE, GIT_DIR and GIT_WORK_TREE unset (the hook lives in .git/hooks, not tracked) (2026-12-17)
- [x] `list_transactions` filters (`exclude_transfers`, `exclude_reconciliation`, `on_budget_only`) and `sort_by`; `get_account`; `move_category_assigned` (2026-12-17)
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
