# What this fork does differently

Cashew Galaxy is a personal Android fork of [Cashew](https://github.com/jameskokoska/Cashew) by James Kokoska. It starts from the public code of version **5.4.3** (commit [`9cfbe50`](https://github.com/jameskokoska/Cashew/commit/9cfbe50), database schema 46).

This page lists every difference. Two more pages go deeper:

- [Bank inbox](bank-inbox.md): how movements of ABANCA get into the app, and how to set it up.
- [Development](development.md): building, the database, tests, and what to keep in mind when merging the original code.

Whoever changes the app should add the change here, in the same commit.

## At a glance

| | Original 5.4.3 | This fork |
|---|---|---|
| App ID | `com.budget.tracker_app` | `com.galaxyxyz888.cashewgalaxy`, so both can be installed |
| Platforms | Android, iOS, web | Only Android is built and tested |
| Transfers | Never have a category | Can have one, and can count as expense or income |
| Bank movements | Entered by hand | Fetched from ABANCA, approved one by one |
| Device sync, shared budgets | Yes | Removed |
| Google Drive | Backup, sync and attachments | Backup only |
| Purchases | Cashew Pro | Removed, nothing is locked |
| Database schema | 46 | 50, with a marker that this is a fork file |

## The app itself

- Named **Cashew Galaxy**, with its own app ID, icon and signing key. It installs next to the official app and neither touches the other's data.
- The code package is still `com.budget.tracker_app`, to keep the difference with the original small.

## Removed

| What | Why |
|---|---|
| Firebase and Firestore | They belong to the original developer's project |
| Shared budgets | Needs Firestore |
| Feedback form and store rating | They went to the original developer |
| Sync between devices | Drive is only used for backups |
| Reading transactions from Gmail | Not used, and needs broad access to the mailbox |
| Reading transactions from notifications | Not used, and needs access to all notifications |
| In-app purchases and premium prompts | Nothing to buy in a personal build |
| Attachments on Drive | Needs an extra Drive permission |
| `cashewapp.web.app` links that open the app | They belong to the official app |

The tables these features used are still in the database, so existing data and old backups keep fitting.

## Backups and importing

**Google Drive**
- Uses the fork's own Google Cloud project. It only asks for the profile, the email address and the app's own hidden folder (`drive.appdata`).
- Backups are in that hidden folder. They are not visible in Drive, and the official app and the fork can't see each other's backups.
- Automatic backups work as in the original: every 3 days by default, when the app is opened while signed in, keeping the last 20.

**Every imported file is checked first**, from a file or from Drive, before anything is replaced:
- Files of this fork are accepted, unless they come from a newer version of it.
- Official files up to schema 46 are accepted and migrated as usual.
- Official files with schema 47 and 48 (from the newer Play Store versions, which have no public code) are **converted**: a new database is made and the data is copied table by table.
- Anything else, and damaged files, are refused with a message. The current data stays as it was.

The conversion shows a report: rows per table, data that has no place here (archiving, account emoji and tags don't exist in this version), and settings that were skipped or reset. Settings about login, sync, backup and purchases always start fresh.

## Transfers

In the original, a transfer is always in the "Balance Correction" category.

- **A transfer can have a category**, shared by both sides. It's optional, and old transfers can get one too. Changing it on one side changes it on the other.
- **Transfers can count as expense or income.** There are two switches, "Count transfers as expense" and "Count transfers as income", both off by default. They are on the page that opens from the Expense or Income card, and in the settings of the card (long press). A switch changes that page, the amount on the card, and the list and graph on the home page when Expense or Income is selected there.
- Only transfers with two sides can count. One-sided balance corrections and loan payments never do.
- Transfers stay out of category totals, budgets and the other charts. A budget with "include balance corrections" still includes them.
- Both sides always change the balances of their accounts, and never the net worth together.
- **Both sides are shown as one entry in lists**, with one line per account and the outgoing one first. The title selects both, a line selects one. They are only joined when both are on the same day of the list.
- **A saved expense or income can be turned into a transfer** with the Transfer tab on its edit page.
- Older versions of Cashew didn't link the two sides. They are linked when updating or importing, if it's certain that they belong together.

## Home page

- **Expense and Income cards** have the look of the newer official version: arrow and title, the amount on the right, and the count and period below.
- **Net Worth and Net Total share one card.** Tapping opens the all spending page, and a long press on either half opens the settings of that half. Net Total uses the period of the all spending page.
- **Coloured amounts:** account and net totals are green above zero, red below, and black (white in dark mode) at zero. The original had this as a hidden setting that was off. Here it's turned on once, and can be turned off in the hidden settings (About page, long press on the app name).
- **The All / Expense / Income bar can be hidden**, with a switch in the settings of the Income and Expenses cards. Without it, the list and the graph show everything.
- **Incoming card** with the number of bank movements that are waiting. It's hidden when there are none, and it also shows when the bank needs a new login. It can be turned off in Edit Home.
- **The box of the bank account** shows a check with the bank's name when the balance is right, or the balance of the bank when it isn't, instead of the number of transactions. See [Balance of the bank](bank-inbox.md#balance-of-the-bank).

## Transactions page

- **Account filter** under the months: "All" and one chip per account, outlined in the colour of the account. Tapping an account shows only that one, tapping it again shows all of them. The choice is remembered. Several accounts at once can still be chosen in the filter menu.

## Bank inbox

New page **Incoming**, in the More tab and on the home page card. In short:

- Movements of ABANCA are fetched when the app opens or is pulled down. The access is read-only.
- **Nothing counts until it's approved**, as an expense, income or transfer.
- A category is suggested from the last time or from the titles in the app.
- A movement can be linked to an entry that is already there, also to a subscription that was paid some days earlier.
- The balance of the bank is compared with the account in the app.

Everything about it is in [Bank inbox](bank-inbox.md).

## Not in this fork

- Archiving, account emoji and tags, which only exist in the newer official versions.
- Fetching from the bank while the app is closed, notifications about movements, other banks, splitting one movement, and automatic approval.
- iOS and web.

## History

| When | Branch | What |
|---|---|---|
| 28 Dec 2026 | `phase-1` | Own app, removals, import check and conversion, fork marker (schema 47) |
| 28-29 Dec 2026 | `phase-2` | Transfers with a category (schema 48), switches on the cards and old transfers linked (schema 49) |
| 29 Dec 2026 | `ui-tweaks` | Coloured totals, Net Total, account filter, transfers as one entry, new cards, switch for the bar |
| 29 Dec 2026 | `phase-3` | Bank inbox (schema 50), linking subscriptions, balance of the bank, these docs |

Each branch contains the ones before it. `git log 9cfbe50..phase-3` shows every commit with its reason.

## Licence

GPL-3.0, like the original. See [LICENSE](../LICENSE).
