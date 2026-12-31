# What this fork does differently

Cashew Galaxy is a personal Android fork of [Cashew](https://github.com/jameskokoska/Cashew) by James Kokoska. It starts from the public code of version 5.4.3 (commit [`9cfbe50`](https://github.com/jameskokoska/Cashew/commit/9cfbe50), database schema 46).

Every difference is on this page. [Bank inbox](bank-inbox.md) explains how movements of ABANCA get into the app and how to set that up. [Development](development.md) is for building the app, working on the code and merging changes from the original.

If you change the app, add the change here in the same commit.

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

- The app is called Cashew Galaxy and has its own app ID, icon and signing key. It installs next to the official app, and neither touches the other's data.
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

The tables these features used are still in the database, so existing data and old backups still fit.

## Backups and importing

### Google Drive

- The fork has its own Google Cloud project. It only asks for your profile, your email address and the app's own hidden folder (`drive.appdata`).
- Backups go into that folder. You can't see them in Drive, and the official app and the fork can't see each other's backups.
- Automatic backups work as in the original. If you're signed in, opening the app makes one every 3 days by default, and the last 20 are kept.

### Importing

The app checks every backup before it replaces anything, whether it comes from a file or from Drive.

- Files of this fork are accepted, unless they come from a newer version of it.
- Official files up to schema 46 are accepted and migrated as usual.
- Official files with schema 47 and 48 (from the newer Play Store versions, which have no public code) are converted. The app makes a new database and copies the data into it table by table.
- Damaged files and anything else are refused with a message, and the current data stays as it was.

After converting, a report shows the rows per table and the settings that were skipped or reset. It also lists data that has no place here, because archiving, account emoji and tags don't exist in this version. Settings about login, sync, backup and purchases always start fresh.

## Transfers

In the original, a transfer is always in the "Balance Correction" category.

- A transfer can have a category, which both sides share. It's optional, and you can add one to old transfers too. Changing it on one side changes it on the other.
- Transfers can count as expense or income. There are two switches for this, "Count transfers as expense" and "Count transfers as income", both off by default. You find them on the page that opens from the Expense or Income card, and in the settings of the card (long press). A switch changes that page, the amount on the card, and the list and graph on the home page when Expense or Income is selected there.
- Only transfers with two sides can count. One-sided balance corrections and loan payments never do.
- Transfers stay out of category totals, budgets and the other charts. A budget with "include balance corrections" still includes them.
- Both sides always change the balances of their accounts. Together they never change the net worth.
- Lists show both sides as one entry, with one line per account and the outgoing one first. A long press on the title selects both, and a long press on a line selects only that side. They are only joined when both are on the same day of the list.
- The Transfer tab on the edit page turns a saved expense or income into a transfer.
- Older versions of Cashew didn't link the two sides. Updating or importing links them, if it's certain that they belong together.

## Home page

- The Expense and Income cards look like the ones in the newer official version. They have an arrow and a title, the amount on the right, and the count and period below.
- Net Worth and Net Total share one card. Tapping it opens the all spending page, and a long press on either half opens the settings of that half. Net Total uses the period of the all spending page.
- Account and net totals are green above zero, red below, and black (white in dark mode) at zero. In the original this is a hidden setting that is off by default. The fork turns it on once, and you can turn it off again in the hidden settings (About page, long press on the app name).
- A switch in the settings of the Income and Expenses cards hides the All / Expense / Income bar. Without it, the list and the graph show everything.
- The Incoming card shows how many bank movements are waiting. When there are none it's hidden, unless the bank needs a new login. You can turn it off in Edit Home.
- The box of the bank account has a check with the bank's name when the balance is right, and the balance of the bank when it isn't. This replaces the number of transactions, which comes back when there is no recent balance. See [Balance of the bank](bank-inbox.md#balance-of-the-bank).

## Transactions page

Under the months there is an account filter, with "All" and one chip per account in the colour of that account. Tapping an account shows only that one, and tapping it again shows all of them. The app remembers the choice. To see several accounts at once, use the filter menu as before.

## Bank inbox

There is a new page called Incoming. You open it from the More tab or from its card on the home page.

- The app fetches the movements of ABANCA when you open it or pull down. The access is read-only.
- A movement doesn't count until you approve it as an expense, income or transfer.
- The app suggests a category from the last time or from the titles you use.
- You can link a movement to an entry that is already there, including a subscription that was paid some days earlier.
- The app compares the balance of the bank with the account in the app.

[Bank inbox](bank-inbox.md) has the details.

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
| 29-31 Dec 2026 | `phase-3` | Bank inbox (schema 50), linking subscriptions, balance of the bank, these docs, web pages moved into this repo |

Each branch contains the ones before it, and `main` has all of them. `git log 9cfbe50..phase-3` shows every commit with its reason.

## Licence

GPL-3.0, like the original. See [LICENSE](../LICENSE).
