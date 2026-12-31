# Bank inbox

The app fetches the movements of an ABANCA account in Portugal through [Enable Banking](https://enablebanking.com/docs/). They stay on a page called Incoming until you approve them. Back to [all differences](README.md).

The app has no server of its own. It talks to Enable Banking directly, with your own key. The access is read-only, so it can see movements and balances but can't make payments.

## Setting it up

You need an application at Enable Banking in its restricted mode, which gives free access to your own accounts, with the ABANCA account linked in the control panel. Its redirect address has to be `https://galaxyxyz888.github.io/Cashew/callback/`.

1. In the app, open More → Incoming → **Connect ABANCA**.
2. Choose the key file (`.pem`). Its file name is the application ID, so don't rename it. Delete the file from the phone afterwards, because the app keeps its own encrypted copy.
3. Log in at ABANCA in the browser. The app opens again by itself.
4. Choose the account of the bank, the account in the app it belongs to, and the start date. Use the day after the last entry you added by hand.

The access lasts 180 days. In the last 7 days the app asks you to log in again. No movements get lost or doubled when you do.

**Disconnect** on the ABANCA page ends the access and removes the key and the login from the phone. Everything in Incoming stays.

## Using it

New movements are under Waiting. Opening one shows a sheet with the name, date and category filled in where possible. The amount, the direction and the account come from the bank and can't be changed.

| Choice | What happens |
|---|---|
| **Approve** | Makes an expense or income |
| **Transfer**, then the other account | Makes a linked transfer, with an optional category. Works in both directions. The app never decides by itself that something is a transfer |
| **All details** | Opens the normal page for a new transaction, filled in |
| **Already added** | Links the movement to an entry that is already there. Nothing new is made |
| **Link** | The same, for a subscription. See below |
| **Ignore** | Puts it away without an entry |

Everything you approved, linked or ignored is under Handled. "Restore" brings a movement back if you ignored or linked it, or if its entry was deleted. An approved movement can't go back while its entry is still there, because it would count twice.

The suggested category is the one you used last time for the same shop. If there is none, it comes from the titles in the app. "Possible duplicate" means that the same account has an entry with the same amount within 5 days.

### Subscriptions

A subscription can reach the bank days after the day it was paid. Cashew makes its entry on the right day, so you link the movement of the bank to that entry instead of approving it as a new one.

- "Subscription?" with a Link button means that a paid subscription or repeating entry within 7 days has the same amount.
- "Subscription" without the question mark means that you linked the same bank name to this subscription before. The app recognizes it even when the price changed.
- If the amount is different, the app asks whether to use the amount of the bank for this entry and the next ones. The date never changes.

### Balance of the bank

The app makes this comparison at the top of Incoming:

```
account in the app + waiting movements = balance of the bank
```

It says "Matches the bank", or how much the account is below or above it. If a paid subscription that isn't linked yet explains the whole difference, the app lists it and counts the balance as matching. The box of the account on the home page shows a short version of the result.

- The app only shows the difference. It never corrects an account by itself.
- There is no comparison when the balance is over 24 hours old, or older than the last update of the movements.
- A balance marked "(available)" may already leave out card payments that aren't in the movements yet.
- Logins made before this feature existed only allowed movements, so the app asks you to log in once more.

## Updating

- The app updates when it opens or comes back to the front, at most every 15 minutes.
- Pulling down on Incoming or one of the main pages always updates. On the main pages it also makes a Drive backup, if one is due.
- When the bank allows no more requests, the automatic updates wait 6 hours.
- You can keep using the app during an update. Each page of movements is saved as it arrives, so an interrupted update continues the next time.

## Security

- The key, the session and the last balance are only in the encrypted storage of the phone (Android Keystore). They are never in the database, the settings, the logs or a backup, and Android's own backup leaves them out.
- The movements are in the database, so they are in the backups. After restoring on another phone, choose the key again and log in.
- The login opens in the browser, not inside the app. Each login has a random `state`, and an answer is only accepted once and only for a login that was started in the app.
- The callback page ([source](https://github.com/GalaxyXYZ888/Cashew/tree/gh-pages/callback)) only passes the answer on to the app and stores nothing. The one-time code in the answer is useless without the key.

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

### Tables

- `bank_accounts`: the linked account of the app, the account at the bank, the start date and the last update.
- `bank_movements`: every movement as the bank sent it, its status (waiting, approved, ignored) and its entry.

They are separate from `transactions`, so a waiting movement can't get into any total. Approving saves the entry and the status in one database transaction, so it can't save one without the other.

### Recognizing movements

- The app recognizes a movement by its `entry_reference`. It doesn't use `transaction_id`, because that can change.
- If there is no reference, or two movements share one, it uses a hash of the date, amount, text and balance after it, with a counter for identical movements on one day.
- Every update fetches the last 7 days again, because the bank can add movements to a day that was already fetched.
- The `uid` of an account changes after a new login, so the app recognizes the account by its `identification_hash`, which stays the same.

### What ABANCA sends

This comes from a small sample in December 2026.

- `booking_date` is the date the ABANCA app shows, and the one used here. `value_date` can be some days earlier, and was wrong for a purchase that was checked.
- ABANCA doesn't send the name of the other party, only one line of text of at most 40 characters. Card purchases start with `TPA-`, which is left out of the name.
- Amounts are always positive, and the direction is a separate field.
- The currency of the account is `XXX` (not given), so the currency of the movements is used.
- To recognize a shop, the app leaves out words with digits. `TPA-WWW.SHOP A1B2C3 shop.com` and `TPA-WWW.SHOP Z9Y8X7 shop.com` count as the same shop.

## Known problems

The page of Enable Banking can show "Error while updating authentication status" before the login of ABANCA appears. This happened on a phone where another app (LinkSheet) handles the links. The likely cause is that such an app follows the link itself and gives the browser only the last address, without the session. Try again, or turn off following redirects for `enablebanking.com` in that app.
