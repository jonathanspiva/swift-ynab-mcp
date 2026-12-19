# YNAB MCP Server

[![CI](https://github.com/jonathanspiva/swift-ynab-mcp/actions/workflows/ci.yml/badge.svg)](https://github.com/jonathanspiva/swift-ynab-mcp/actions/workflows/ci.yml)
[![Swift 6.4](https://img.shields.io/badge/Swift-6.4-orange.svg)](https://swift.org)
[![macOS 27+](https://img.shields.io/badge/macOS-27+-blue.svg)](https://developer.apple.com/macos/)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Built with Claude Code](https://img.shields.io/badge/Built%20with-Claude%20Code-cc785c)](https://claude.ai/code)

A [Model Context Protocol](https://modelcontextprotocol.io) (MCP) server for [YNAB](https://www.ynab.com) (You Need A Budget).

Gives AI assistants like Claude read and write access to your YNAB plans, transactions, categories, and payees.

## Tools

Every tool except `get_user` takes an optional `plan_id`. When it's omitted the server uses your last-used plan (or `YNAB_PLAN_ID`, if set), so most conversations never need to look up an ID.

### Read Tools (23)

| Tool | Description |
|------|-------------|
| `list_plans` | List all plans with names, IDs, and currency |
| `get_plan_summary` | Open account balances plus current-month category amounts |
| `list_accounts` | Accounts with balances, type, and reconciliation status |
| `get_account` | One account: type, balances, last reconciliation, bank import state |
| `list_categories` | Category groups and categories with IDs and amounts |
| `get_category` | One category for the current or a given month: amounts, note and target |
| `get_month_summary` | Income, assigned, activity, Ready to Assign, and per-category breakdown for a month |
| `list_transactions` | Transactions by date range, account, category, or `unapproved`/`uncategorized`, including the original bank payee string when it differs |
| `get_transaction` | Full transaction details, including split lines |
| `get_transactions_by_payee` | Transaction history for a payee |
| `get_transactions_by_category` | Transaction history for a category |
| `list_payees` | Payees with IDs, optionally filtered by name |
| `get_payee` | One payee by ID |
| `list_payee_locations` | GPS locations saved by the YNAB mobile app, for all payees, one payee, or one location |
| `list_scheduled_transactions` | Upcoming scheduled transactions |
| `get_scheduled_transaction` | One scheduled transaction, including split lines |
| `list_money_movements` | History of money assigned and moved between categories, with names (optionally by month, with movement groups) |
| `get_plan_settings` | The plan's date and currency formats |
| `get_plan_overview` | Date range and record counts for the whole plan (downloads the full export) |
| `get_user` | The ID of the YNAB user the token belongs to |
| `spending_report` | Spending over a date range by category, category group, payee, or month (splits broken out, transfers excluded, income shown separately) |
| `monthly_trends` | Month-by-month income, assigned, activity, Ready to Assign, and age of money, with averages |
| `recurring_charges` | Charges and deposits that repeat on a schedule (subscriptions, loan payments, payroll), with cadence, typical amount, next expected date and monthly equivalent |

### Write Tools (21)

| Tool | Description |
|------|-------------|
| `create_transaction` | Create a transaction, transfer (`transfer_account_id`), or split (`subtransactions`) |
| `create_transactions` | Create many transactions in one request, with optional `import_id`s so a row is never created twice |
| `import_transactions` | Pull new transactions from linked accounts now |
| `update_transaction` | Change any fields of one transaction, convert it to a transfer, or split it |
| `bulk_update_transactions` | Update many transactions in one request: shared changes, per-transaction changes (`updates`), or both |
| `delete_transaction` | Permanently delete a transaction (marked destructive) |
| `rename_payee` | Rename a payee everywhere it is used (does not merge duplicates) |
| `create_payee` | Create a payee with no transactions |
| `delete_payee` | Delete a payee; with `replacement_payee_id`, YNAB moves everything it has to that payee first (a server-side merge; 2 requests, 3 with a replacement) |
| `merge_payees` | Merge one or more payees into another: transactions, split lines, scheduled transactions, rename rules and locations move, and the old payees are deleted (`dry_run` to preview) |
| `set_category_assigned` | Set a category's assigned amount for a month |
| `move_category_assigned` | Move money between two categories for a month |
| `create_category_group` | Create a category group |
| `update_category_group` | Rename a category group |
| `create_category` | Create a category in a group, optionally with a note and a target |
| `update_category` | Rename a category, change its note, move it to another group, or set or remove its target |
| `create_account` | Create an unlinked on-budget or tracking account |
| `reconcile_account` | Reconcile to a statement balance: add a balance adjustment if needed and lock cleared transactions (`dry_run` to preview) |
| `create_scheduled_transaction` | Schedule a future or recurring transaction or transfer |
| `update_scheduled_transaction` | Change a scheduled transaction, keeping the fields you don't pass |
| `delete_scheduled_transaction` | Stop a scheduled transaction (marked destructive) |

YNAB doesn't allow editing the lines of a transaction that is already split. `update_transaction` can split an unsplit transaction, but to change an existing split, delete and recreate it. For the same reason, `update_scheduled_transaction` refuses scheduled splits. Payee merges are the exception: YNAB moves split lines itself when a payee is deleted with a replacement, which is what `merge_payees` and `delete_payee` do. The API also can't hide, reorder or delete categories and groups.

See [api-coverage.md](api-coverage.md) for which YNAB API endpoints each tool uses and what isn't covered yet.

Write tools are hidden entirely when `YNAB_READ_ONLY` is set.

## Requirements

- macOS 27+
- Swift 6.4+
- A [YNAB Personal Access Token](https://app.ynab.com/settings/developer)

## Build

```bash
swift build -c release
```

The binary will be at `.build/release/ynab-mcp`.

## Configure

| Variable | Required | Description |
|----------|----------|-------------|
| `YNAB_TOKEN` | yes | Your YNAB personal access token |
| `YNAB_PLAN_ID` | no | Plan used when a tool call omits `plan_id` (default: `last-used`; `default` also works) |
| `YNAB_READ_ONLY` | no | Set to `1` to expose only the read tools |

Add it to Claude Code for all projects:

```bash
claude mcp add ynab --scope user -e YNAB_TOKEN=your-token-here -- /path/to/ynab-mcp
```

Or check a `.mcp.json` into a project:

```json
{
  "mcpServers": {
    "ynab": {
      "command": "/path/to/ynab-mcp",
      "env": {
        "YNAB_TOKEN": "${YNAB_TOKEN}",
        "YNAB_READ_ONLY": "1"
      }
    }
  }
}
```

### 1Password integration

If you use 1Password, you can avoid storing the token in plaintext by using `op run`:

```bash
claude mcp add ynab --scope user \
  -e "YNAB_TOKEN=op://Your Vault/YNAB Token/credential" \
  -- op run --no-masking -- /path/to/ynab-mcp
```

**Limitation:** `op` requires an active biometric session. Claude Code spawns MCP servers non-interactively, so `op` can't prompt for authentication. If your session has expired, the MCP server will silently fail to connect, and `/mcp` reconnect won't help either.

To fix this, run any `op` command in a terminal first to establish a session, then restart Claude Code:

```bash
op read "op://Your Vault/YNAB Token/credential" > /dev/null
```

This is a [known limitation](https://github.com/anthropics/claude-code/issues/23642) of how Claude Code launches subprocesses.

### Local development

Put a 1Password reference (not the token itself) in a gitignored `.env`:

```bash
YNAB_TOKEN=op://<vault>/<item>/credential
```

Then run anything that needs the token through `op run`, for example a read-only session:

```bash
YNAB_READ_ONLY=1 op run --env-file .env -- .build/release/ynab-mcp
```

## Rate Limiting

YNAB allows 200 requests per hour per token. The server tracks this in memory (it resets on restart) and refuses calls past the limit with a clear message instead of letting YNAB return errors. Most tool calls cost one request. The exceptions: `get_plan_summary` costs two; `spending_report` two or three; `create_transaction` and `update_transaction` one more when they involve a transfer or (for an update) a split without a new amount; `reconcile_account` up to five; `create_transactions` one (two with transfers); `list_money_movements` two (three with `include_groups`); `list_payee_locations` two when listing every payee's locations; `merge_payees` two plus one per source payee for a preview, and one more per source to merge (it won't start a merge the rate limit would stop halfway); `delete_payee` two (three with a replacement), since it looks the payees up before asking; `update_scheduled_transaction` two (three with a transfer).

## Dependencies

- [swift-sdk](https://github.com/modelcontextprotocol/swift-sdk) - MCP protocol implementation for Swift
- [SwiftyNAB](https://github.com/andrebocchini/swiftynab) - YNAB API client for Swift

## Important: Back up your budget

This server includes write tools that modify your live YNAB data. **[Export your budget](https://support.ynab.com/en_us/how-to-export-plan-data-Sy_CouWA9) before using write tools for the first time.** In the YNAB web app, click your budget name in the top-left corner and choose "Export Budget."

## Notes

- Only tested with [Claude Code](https://docs.anthropic.com/en/docs/claude-code). It should work with any MCP client, but your mileage may vary.
- Write tools modify your actual YNAB data. Use with care.
- Destructive tools (`delete_transaction`, `delete_scheduled_transaction`, `delete_payee`, and `merge_payees` without `dry_run`, which deletes the merged payees) ask for confirmation through MCP elicitation when the client supports it. Claude Code does not show these prompts (checked 2026-12-17), so there they run without asking. Use `YNAB_READ_ONLY=1` if you want no write access, and review IDs before calling them.
- Amounts are in your plan's currency units (e.g. `-25.50`), not YNAB's native milliunits. Output uses YNAB's own currency formatting.
- YNAB renamed "budgets" to "plans" in 2026; this server follows the new API naming.
- IDs can be discovered with the read tools (`list_accounts`, `list_categories`, `list_payees`).

## Inspiration

Feature ideas and conventions borrowed from two other community YNAB servers worth a look:

- [calebl/ynab-mcp-server](https://github.com/calebl/ynab-mcp-server) (TypeScript): read-only mode, spending and cash-flow reports, remote deployment
- [oliverames/ynab-mcp-server](https://github.com/oliverames/ynab-mcp-server) (JavaScript): near-complete API coverage, write previews and undo, transfer and split handling

YNAB publishes an [official MCP server](https://support.ynab.com/en_us/mcp-S1wvNaXAMe) (hosted, OAuth sign-in), and most people, likely nearly everyone, should use that one. This project is an independent, local alternative for people who want a server on their own machine with their own API token. It is not affiliated with YNAB.

## License

MIT
