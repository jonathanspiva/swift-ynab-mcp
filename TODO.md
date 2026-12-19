## Now
- [ ] Confirm whether Claude Code shows the elicitation prompt for `delete_transaction`, `delete_scheduled_transaction`, `delete_payee` and `merge_payees`

## Later
- [ ] Set payee `hidden`, `categorization` and `default_category_id` once SwiftYNAB supports them (or send PATCH payee directly)
- [ ] Handler-level tests for the `merge_payees` delete loop (partial failure, rate limit, cancellation): needs a protocol or `URLProtocol` stub in front of `YNABClient`
- [ ] Full plan export to a JSON file (a backup before big write sessions); `get_plan_overview` only returns counts
- [ ] Send SwiftYNAB a PR for `DELETE /payees/{id}` (`replacement_payee_id`), then switch `YNABClient.deletePayee` off its direct request
- [ ] Balance forecast: project account balances forward from scheduled transactions plus `recurring_charges` results (for plans with few scheduled transactions, detection has to feed it)
- [ ] Delta sync / short-lived cache via `server_knowledge` to save rate-limit budget
- [ ] MCP prompts (e.g. payee cleanup with naming conventions) and resources (accounts, categories)
- [ ] Payee auto-rename rules (e.g. import payee matching patterns)

## Never
- [ ] Bulk delete transactions (too destructive for an MCP tool)

## Done

### 4.3.0
- [x] Every SwiftYNAB endpoint has a tool; api-coverage.md maps every endpoint in YNAB API spec v1.95.0
- [x] Category tools: `get_category`, `create_category_group`, `update_category_group`, `create_category`, `update_category` (goal rules checked against the spec)
- [x] `create_transactions` (batch, per-account `import_id`), `import_transactions`, `create_payee`, `get_payee`, `delete_payee` (direct request, since SwiftYNAB lacks it), `list_payee_locations`, `list_money_movements`, `get_scheduled_transaction`, `get_plan_settings`, `get_plan_overview`, `get_user`
- [x] `merge_payees` rebuilt on `delete_payee`: split lines, scheduled transactions, rules and locations move, and the old payees are deleted
- [x] `recurring_charges` needs 4 occurrences for weekly, every-two-weeks and every-two-months patterns
- [x] Two pre-release reviews: destructive tools confirm after looking payees up, merges check the rate limit first and report partial results, direct requests accept only UUIDs and refuse redirects, zero targets are refused
- [x] Every new tool checked live against a real plan

### 4.1.0 and earlier
- [x] `recurring_charges` tool: regular charges and deposits from history (cadence, typical amount, next expected, monthly equivalent)
- [x] Clearing a flag (`flag_color: "none"`) works on update, bulk update and create; HTTP errors include YNAB's response body
- [x] Swift 6.4 / macOS 27 floor; CI on the Xcode 27 runner
- [x] `list_transactions` filters (`exclude_transfers`, `exclude_reconciliation`, `on_budget_only`) and `sort_by`; `get_account`; `move_category_assigned`
- [x] Transfers, splits, `delete_transaction`, scheduled transaction writes, `merge_payees` and `bulk_update_transactions`
- [x] `spending_report` and `monthly_trends`
- [x] Typed tools: `@Generable` input and output types derive the schemas; results carry `structuredContent` plus markdown
- [x] SDK `addTool` registry (unknown tool is a -32602 protocol error; read-only mode never registers write tools)
- [x] Destructive actions confirmed via MCP elicitation when the client supports it
- [x] YNAB "plans" naming; `plan_id` optional with `last-used` default and `YNAB_PLAN_ID`
- [x] `YNAB_READ_ONLY` mode
- [x] Server instructions, tool titles, accurate annotations, strict schemas
- [x] Invalid enum, date and month values rejected; actionable error hints
- [x] Currency-formatted amounts instead of hard-coded USD
- [x] Server-side `until_date`, `type` filter and `limit` on transaction lists
