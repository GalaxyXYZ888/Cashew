# Development

Back to [all differences](README.md). The app is in `budget/`, and all commands run from there.

## Building

| | |
|---|---|
| Flutter | 3.19.6 (newer versions don't build this code) |
| Java | 17 |
| Android | compile SDK 34, minimum SDK 23 |

```bash
flutter build apk --debug
flutter build apk --release
```

A release build reads its signing key from `signing/key.properties` in the folder that contains the repository, so the key can't be committed by accident. Google sign-in only works in builds signed with a key that is registered in the Google Cloud project, together with the app ID.

Update an installed app in place (`adb install -r`). Uninstalling deletes its data.

## Database

The fork and the original both use schema 47 and up for different changes, so the version number doesn't tell you whose file it is. The fork's files have a row `cashew-galaxy` in the table `fork_info`, and `struct/importedDatabase.dart` checks it.

| Schema | Change |
|---|---|
| 47 | Table `fork_info` with the marker |
| 48 | `transactions.is_transfer`, set for everything in category `"0"`. Also `count_in_totals`, removed again in 49 |
| 49 | `count_in_totals` removed, because counting became a setting of the cards. The two sides of old transfers are linked and share their category |
| 50 | Tables `bank_accounts` and `bank_movements` |

### Changing the database

1. Change the tables in `lib/database/tables.dart` and raise `schemaVersionGlobal` by one.
2. Generate the database code.
   ```bash
   dart run build_runner build
   ```
3. Save the new schema, with the new number in place of `51`, and generate the migration steps.
   ```bash
   dart run drift_dev schema dump lib/database/tables.dart drift_schemas/drift_schema_v51.json
   dart run drift_dev schema steps drift_schemas/ lib/database/schema_versions.dart
   ```
4. Add the migration to `stepByStep(...)` in `tables.dart`, and a test for it.

Drift's own guide explains [exporting schemas](https://drift.simonbinder.eu/docs/advanced-features/migrations/#exporting-the-schema).

### Category `"0"`

In the original, category `"0"` means both "this is a transfer" and "leave this out of the totals". The fork keeps the two apart.

- `isTransfer` says whether something is a transfer or balance correction.
- `countsInTotals()` says whether it counts. Transfers don't, unless the switch of the card is on.

New code should use these and never compare with `"0"`.

## Reading the code

These notes come from the original README and still apply.

- Accounts are called `wallets` in the code, and goals are called `objectives`.
- A long-term loan is stored as a goal, but the total of that goal isn't used. The first transaction sets the total. For 100 lent out, that is an expense of 100. Payments are the opposite type and count as paid back, so the difference is what remains.
- Open pages with `pushRoute(context, page)` and check the platform with `getPlatform()`. Both are in `functions.dart`.
- `packages/` has modified copies of two discontinued packages, `implicitly_animated_reorderable_list` and `sliding_sheet`.
- The app reads its translations from `assets/translations/generated/`. The script `generate-translations.py` only works on Windows and replaces `translations.csv` with the original's Google Sheet, so it would overwrite any changes made there. Texts added by this fork are only in English and are written directly in the code.

## Settings that were added

| Setting | Default | |
|---|---|---|
| `transfersCountAsExpense`, `transfersCountAsIncome` | off | The switches of the cards |
| `showHomePageSelector` | on | The All / Expense / Income bar |
| `showIncoming`, `showIncomingFullScreen` | on | The Incoming card |
| `accountColorfulAmountsWithArrows`, `netTotalsColorful` | on, was off | Coloured totals |
| `turnedOnColorfulTotals` | | Remembers that they were turned on once |

`backupSync` and `syncEveryChange` are always off, because sync was removed.

Settings are saved in the database, so they are in every backup. **Never put a secret in them.**

## Packages

- Added: `flutter_secure_storage`, `http`, `pointycastle` and `crypto` for the bank, `sqlite3` for the conversion, `flutter_test`.
- Removed: the Firebase packages, `recaptcha_enterprise_flutter`, `in_app_review`, `in_app_purchase`, `image_picker` and `notification_listener_service`.

## Tests

```bash
flutter test
dart analyze lib test
```

| File in `test/` | What it covers |
|---|---|
| `imported_database_test.dart` | Which files are accepted, the conversion, migrations |
| `transfers_test.dart` | Transfers in totals, categories, the switches, linking old ones |
| `transfer_entry_test.dart` | Two sides as one entry |
| `account_filter_test.dart`, `colorful_totals_test.dart` | The account filter and the coloured totals |
| `bank_inbox_test.dart` | Approving, linking, subscriptions, suggestions, comparing with the bank |
| `bank_sync_test.dart` | The whole connection with an invented bank |

`CASHEW_EXPORT=/path/to/copy.sqlite flutter test test/imported_database_test.dart` also converts a real file. Only use a copy.

All test data is invented. **This repository is public, so never commit exports, keys, or movements of a real bank.**

## Web pages

The branch [`gh-pages`](https://github.com/GalaxyXYZ888/Cashew/tree/gh-pages) holds the pages at `https://galaxyxyz888.github.io/Cashew/`. Those are the home page and privacy policy that Google sign-in needs, and the page that opens the app after a bank login. GitHub publishes them after every push.

The address of the login page (`bankCallbackPage` in `struct/bankApi.dart`) has to be registered at Enable Banking. If this repository is renamed or made private, the bank login and the pages for Google stop working.

## Merging the original code

`upstream` is [jameskokoska/Cashew](https://github.com/jameskokoska/Cashew). When a newer version is published:

- Its schemas 47 and 48 are different from the ones here. Give its changes new numbers, after the fork's last one.
- Leave out the features this fork removed, and check that `main.dart` doesn't start Firebase again.
- Check every new comparison with category `"0"`.
- Some of the display changes imitate the newer official version. Each has its own commit on `ui-tweaks`, so it can be dropped for the original one.
- The largest changes to existing files are in `database/tables.dart`, `pages/addTransactionPage.dart`, `widgets/transactionEntries.dart` and the files in `pages/homePage/`.
