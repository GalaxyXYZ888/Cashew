# Bank inbox

Fetches the movements of an ABANCA account (Portugal) through [Enable Banking](https://enablebanking.com/docs/) and keeps them on a page called **Incoming** until they are approved. Back to [all differences](README.md).

There is no server: the app talks to Enable Banking directly, with a key of your own. The access is read-only. It can see movements and balances, and can't make payments.

## Setting it up

You need an application at Enable Banking in its restricted mode, which gives free access to your own accounts, with the ABANCA account linked in the control panel. Its redirect address has to be `https://galaxyxyz888.github.io/Cashew/callback/`.

1. In the app: More → Incoming → **Connect ABANCA**.
2. Choose the key file (`.pem`). Its file name is the application ID, so don't rename it. Delete the file from the phone afterwards, the app keeps its own encrypted copy.
3. Log in at ABANCA in the browser. The app opens again by itself.
4. Choose the account of the bank, the account in the app it belongs to, and the start date. Use the day after the last entry you added by hand.

The access lasts 180 days. From 7 days before the end, the app asks to log in again. Nothing gets lost or doubled.

**Disconnect** on the ABANCA page ends the access and removes the key and the login from the phone. Everything in Incoming stays.

## Using it

**Waiting** has the new movements. Opening one shows a sheet with the name, date and category filled in where possible. The amount, the direction and the account come from the bank and can't be changed.

| Choice | What happens |
|---|---|
| **Approve** | Makes an expense or income |
| **Transfer**, then the other account | Makes a linked transfer, with an optional category. Works in both directions. The app never decides by itself that something is a transfer |
| **All details** | Opens the normal page for a new transaction, filled in |
| **Already added** | Links the movement to an entry that is already there. Nothing new is made |
| **Link** | The same, for a subscription. See below |
| **Ignore** | Puts it away without an entry |

**Handled** has everything that was approved, linked or ignored. "Restore" brings a movement back when it was ignored or linked, or when its entry was deleted. An approved one with its entry still there can't go back, because it would count twice.

**Suggestions**
- Category: the one used last time for the same shop, otherwise from the titles in the app.
- "Possible duplicate": there is an entry in the same account with the same amount, within 5 days.

### Subscriptions

A subscription can reach the bank days after the day it was paid. Cashew makes its entry on the right day, so the movement of the bank has to be linked to that entry, not approved as a new one.

- **"Subscription?"** with a Link button: the amount is the same as a paid subscription or repeating entry within 7 days.
- **"Subscription"**: the same bank name was linked to this subscription before. It's recognized even when the price changed.
- With another amount, the app asks whether to use the amount of the bank for this entry and the next ones. The date never changes.

### Balance of the bank

At the top of Incoming:

```
account in the app + waiting movements = balance of the bank
```

It says "Matches the bank", or how much the account is below or above it. When a paid subscription that isn't linked yet explains the whole difference, it's listed and it counts as matching. The box of the account on the home page shows the result in short.

- The balance is only shown. The app never corrects an account by itself.
- There is no comparison when the balance is over 24 hours old, or older than the last update of the movements.
- A balance marked "(available)" can already be without card payments that aren't in the movements yet.
- Logins from before this existed only allowed movements. The app then asks to log in once more.

## Updating

- When the app opens or comes back to the front, at most every 15 minutes.
- When Incoming or one of the main pages is pulled down, always. On the main pages this also makes a Drive backup, if one is due.
- When the bank allows no more requests, the automatic updates wait 6 hours.
- The app can be used normally meanwhile. Each page of movements is saved as it arrives, so an interrupted update continues the next time.

## Security

- The key, the session and the last balance are only in the encrypted storage of the phone (Android Keystore). They are never in the database, the settings, the logs or a backup, and Android's own backup leaves them out.
- The movements are in the database, so they are in the backups. After restoring on another phone, choose the key again and log in.
- The login opens in the browser, not inside the app. Each login has a random `state`, and an answer is only accepted once and only for a login that was started in the app.
- The callback page ([source](https://github.com/GalaxyXYZ888/Cashew/tree/gh-pages/callback)) only passes the answer on to the app. It stores nothing. The one-time code in it is useless without the key.

## How it works inside

| File in `budget/lib` | What it does |
|---|---|
| `struct/bankApi.dart` | Reads the key, signs the requests (RS256 JWT, valid for minutes), and talks to Enable Banking |
| `struct/bankSync.dart` | Login, session, fetching, recognizing movements, balance |
| `struct/bankInbox.dart` | Approving, linking, suggestions, comparing with the bank |
| `pages/incomingPage.dart` | The Incoming page |
| `pages/bankPage.dart` | Setup, connection and status |
| `pages/homePage/homePageIncoming.dart` | The card on the home page |
| `widgets/movementSheet.dart` | The sheet of a movement, and turning an entry into a transfer |
| `widgets/bankBalance.dart` | The comparison on Incoming and in the account box |

**Tables**
- `bank_accounts`: the linked account of the app, the account at the bank, the start date and the last update.
- `bank_movements`: every movement as the bank sent it, its status (waiting, approved, ignored) and its entry.

They are separate from `transactions`, so a waiting movement can't get into any total. Approving saves the entry and the status in one database transaction: both or nothing.

**Recognizing movements**
- The key is `entry_reference`. `transaction_id` can change, so it isn't used.
- Without a reference, or when two movements share one, it's a hash of the date, amount, text and balance after it, with a counter for identical movements on one day.
- Every update fetches the last 7 days again, because the bank can add movements to a day that was already fetched.
- After a new login the `uid` of an account changes. `identification_hash` stays the same and is used to recognize it.

**What ABANCA sends** (seen in December 2026, in a small sample)
- `booking_date` is the date the ABANCA app shows, and the one used here. `value_date` can be some days earlier, and was wrong for a purchase that was checked.
- There is no name of the other party, only one line of text of at most 40 characters. Card purchases start with `TPA-`, which is left out of the name.
- Amounts are always positive, the direction is a separate field.
- The currency of the account is `XXX` (not given), so the currency of the movements is used.
- To recognize a shop, words with digits are left out: `TPA-WWW.SHOP A1B2C3 shop.com` and `TPA-WWW.SHOP Z9Y8X7 shop.com` are the same one.

## Known problems

- **"Error while updating authentication status"** on the page of Enable Banking, before the login of ABANCA appears. It was seen once on a phone where another app (LinkSheet) handles the links. The likely cause is that such an app follows the link itself and gives the browser only the last address, without the session. Try again, or turn off following redirects for `enablebanking.com` in that app.
