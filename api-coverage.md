# YNAB API coverage

How each endpoint of the YNAB API maps to [SwiftYNAB](https://github.com/andrebocchini/swiftynab) and to this server's tools.

Every endpoint SwiftYNAB supports has a tool, except the month-scoped transaction list that `list_transactions` already covers. Checked 2026-12-18 against YNAB API spec **v1.95.0** (`https://api.ynab.com/papi/open_api_spec.yaml`) and SwiftYNAB **5.1.0** (the latest release).

**Status**
- **Tool**: a tool uses it.
- **Tool** rows marked "sent directly" use an endpoint SwiftYNAB doesn't have yet, through a direct request.

## Endpoints

### User and plans

| Endpoint | SwiftYNAB | Tool | Status |
|---|---|---|---|
| `GET /user` | `user.user()` | `get_user` | Tool |
| `GET /plans` | `plans.plans(includeAccounts:)` | `list_plans` | Tool |
| `GET /plans/{plan_id}` | `plans.plan(planId:)` | `get_plan_overview` (counts and date range only) | Tool |
| `GET /plans/{plan_id}/settings` | `plans.planSettings(planId:)` | `get_plan_settings` | Tool |

### Accounts

| Endpoint | SwiftYNAB | Tool | Status |
|---|---|---|---|
| `GET /plans/{plan_id}/accounts` | `accounts.accounts` | `list_accounts`, `get_plan_summary`, `reconcile_account` | Tool |
| `POST /plans/{plan_id}/accounts` | `accounts.newPlanAccount` | `create_account` | Tool |
| `GET /plans/{plan_id}/accounts/{account_id}` | `accounts.account` | `get_account`, `reconcile_account` | Tool |

### Categories

| Endpoint | SwiftYNAB | Tool | Status |
|---|---|---|---|
| `GET /plans/{plan_id}/categories` | `categories.categories` | `list_categories` | Tool |
| `POST /plans/{plan_id}/categories` | `categories.createCategory` | `create_category` | Tool |
| `GET /plans/{plan_id}/categories/{category_id}` | `categories.category(planId:categoryId:)` | `get_category` | Tool |
| `PATCH /plans/{plan_id}/categories/{category_id}` | `categories.updateCategory(planId:categoryId:category:)` | `update_category` | Tool |
| `GET /plans/{plan_id}/months/{month}/categories/{category_id}` | `categories.category(planId:month:categoryId:)` | `get_category` with `month` | Tool |
| `PATCH /plans/{plan_id}/months/{month}/categories/{category_id}` | `categories.updateCategory(planId:month:categoryId:budgeted:)` | `set_category_assigned`, `move_category_assigned` | Tool |
| `POST /plans/{plan_id}/category_groups` | `categories.createCategoryGroup` | `create_category_group` | Tool |
| `PATCH /plans/{plan_id}/category_groups/{category_group_id}` | `categories.updateCategoryGroup` | `update_category_group` | Tool |

### Payees

| Endpoint | SwiftYNAB | Tool | Status |
|---|---|---|---|
| `GET /plans/{plan_id}/payees` | `payees.payees` | `list_payees`, `merge_payees` (validation) | Tool |
| `POST /plans/{plan_id}/payees` | `payees.createPayee` | `create_payee` | Tool |
| `GET /plans/{plan_id}/payees/{payee_id}` | `payees.payee` | `get_payee` | Tool |
| `PATCH /plans/{plan_id}/payees/{payee_id}` | `payees.updatePayee` | `rename_payee` | Tool |
| `DELETE /plans/{plan_id}/payees/{payee_id}` | none (sent directly) | `delete_payee`, `merge_payees` | Tool |
| `GET /plans/{plan_id}/payee_locations` | `payeeLocations.payeeLocations` | `list_payee_locations` | Tool |
| `GET /plans/{plan_id}/payee_locations/{id}` | `payeeLocations.payeeLocation` | `list_payee_locations` with `payee_location_id` | Tool |
| `GET /plans/{plan_id}/payees/{payee_id}/payee_locations` | `payeeLocations.locationsForPayee` | `list_payee_locations` with `payee_id` | Tool |

### Months and money movements

| Endpoint | SwiftYNAB | Tool | Status |
|---|---|---|---|
| `GET /plans/{plan_id}/months` | `months.months` | `monthly_trends` | Tool |
| `GET /plans/{plan_id}/months/{month}` | `months.month` | `get_month_summary`, `get_plan_summary`, `move_category_assigned` | Tool |
| `GET /plans/{plan_id}/money_movements` | `moneyMovements.moneyMovements(planId:)` | `list_money_movements` | Tool |
| `GET /plans/{plan_id}/months/{month}/money_movements` | `moneyMovements.moneyMovements(planId:month:)` | `list_money_movements` with `month` | Tool |
| `GET /plans/{plan_id}/money_movement_groups` | `moneyMovements.moneyMovementGroups(planId:)` | `list_money_movements` with `include_groups` | Tool |
| `GET /plans/{plan_id}/months/{month}/money_movement_groups` | `moneyMovements.moneyMovementGroups(planId:month:)` | `list_money_movements` with `month` and `include_groups` | Tool |

### Transactions

| Endpoint | SwiftYNAB | Tool | Status |
|---|---|---|---|
| `GET /plans/{plan_id}/transactions` | `transactions.transactions(planId:query:)` | `list_transactions`, `spending_report`, `recurring_charges` | Tool |
| `POST /plans/{plan_id}/transactions` (one) | `transactions.createTransaction` | `create_transaction` | Tool |
| `POST /plans/{plan_id}/transactions` (many) | `transactions.createTransactions` | `create_transactions` | Tool |
| `PATCH /plans/{plan_id}/transactions` | `transactions.updateTransactions` | `bulk_update_transactions`, `reconcile_account` | Tool |
| `POST /plans/{plan_id}/transactions/import` | `transactions.importTransactions` | `import_transactions` | Tool |
| `GET /plans/{plan_id}/transactions/{id}` | `transactions.transaction` | `get_transaction` | Tool |
| `PUT /plans/{plan_id}/transactions/{id}` | `transactions.updateTransaction` | `update_transaction` | Tool |
| `DELETE /plans/{plan_id}/transactions/{id}` | `transactions.deleteTransaction` | `delete_transaction` | Tool |
| `GET /plans/{plan_id}/accounts/{account_id}/transactions` | `transactions.transactions(planId:accountId:query:)` | `list_transactions` with `account_id` | Tool |
| `GET /plans/{plan_id}/categories/{category_id}/transactions` | `transactions.transactions(planId:categoryId:query:)` | `get_transactions_by_category` | Tool |
| `GET /plans/{plan_id}/payees/{payee_id}/transactions` | `transactions.transactions(planId:payeeId:query:)` | `get_transactions_by_payee` | Tool |
| `GET /plans/{plan_id}/months/{month}/transactions` | `transactions.transactions(planId:month:query:)` | | Not planned: `list_transactions` with a date range does the same |

### Scheduled transactions

| Endpoint | SwiftYNAB | Tool | Status |
|---|---|---|---|
| `GET /plans/{plan_id}/scheduled_transactions` | `scheduledTransactions.scheduledTransactions` | `list_scheduled_transactions` | Tool |
| `POST /plans/{plan_id}/scheduled_transactions` | `scheduledTransactions.createScheduledTransaction` | `create_scheduled_transaction` | Tool |
| `GET /plans/{plan_id}/scheduled_transactions/{id}` | `scheduledTransactions.scheduledTransaction` | `get_scheduled_transaction`, `update_scheduled_transaction` | Tool |
| `PUT /plans/{plan_id}/scheduled_transactions/{id}` | `scheduledTransactions.updateScheduledTransaction` | `update_scheduled_transaction` | Tool |
| `DELETE /plans/{plan_id}/scheduled_transactions/{id}` | `scheduledTransactions.deleteScheduledTransaction` | `delete_scheduled_transaction` | Tool |

## In the API but not in SwiftYNAB

- **Deleting a payee** (`DELETE /payees/{payee_id}`, with an optional `replacement_payee_id` query parameter).
  - SwiftYNAB 5.1.0 doesn't have it, so `delete_payee` sends this one request directly (`YNABClient.deletePayee`), using the same token, rate limiter and error messages.
  - With a replacement payee, YNAB moves the payee's transactions, scheduled transactions, rename rules and locations to it first. That is a real server-side merge.
  - Without a replacement payee, the transactions are left with no payee.
  - Transfer, Starting Balance and balance adjustment payees can't be deleted.
  - When SwiftYNAB adds it, switch the client method over and drop the direct request.
- **Payee fields beyond the name.** The spec's `SavePayee` (PATCH payee) also takes `hidden`, `categorization` and `default_category_id`, and the `Payee` response returns them. SwiftYNAB 5.1.0's `SavePayee` and `Payee` have only the name (and transfer and deleted flags), so `rename_payee` can't set them and `get_payee` can't show them.

Every query parameter in the spec is supported by SwiftYNAB:
- `since_date`, `until_date` and `type` on transaction lists
- `include_accounts` on plans
- `last_knowledge_of_server` on the delta-capable lists

This server doesn't use `last_knowledge_of_server` yet; delta sync is a TODO.

## Not possible through the API

The YNAB app can do these, but the API can't. The tools say so, so the model can point you to the app.

- Hide, unhide, reorder or delete a category or category group.
- Edit the lines of a transaction that is already split. You have to delete it and recreate it.
- Change or remove an account, or link it to a bank.
- Create a plan.
