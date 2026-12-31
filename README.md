<img src="budget/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="96" alt="Icon of Cashew Galaxy">

# Cashew Galaxy

A personal Android fork of [Cashew](https://github.com/jameskokoska/Cashew), the budgeting app by James Kokoska. It fetches the movements of an ABANCA account in Portugal and keeps them in an inbox until you approve them.

> [!IMPORTANT]
> I made this for myself, and it isn't meant for public use. The bank connection only works with ABANCA in Portugal, and the other changes follow how I use the app. If you're looking for a budgeting app, use the [official Cashew](https://cashewapp.web.app/). It's newer and also runs on iOS and the web.

The fork started in December 2026 from the public code of Cashew 5.4.3. It isn't affiliated with the original.

## What's different

- Bank movements arrive in a page called Incoming. You approve each one as an expense, income or transfer, or link it to an entry you already made. Nothing counts before that.
- The app compares the balance of the bank with the account in the app and shows the difference.
- Transfers can have a category, and you choose whether they count as expense or income. In lists, both sides are one entry.
- The home page has new cards for expenses, income, net worth and net total. The transactions page can be filtered by account.
- Backups go to a hidden folder in your own Google Drive. Backups of the official app can be imported, including those of newer versions up to database version 48.
- Shared budgets, device sync, purchases, and reading transactions from emails or notifications are gone.

The [full list of changes](docs/README.md) has the details and the reasons. Budgets, goals, subscriptions, loans, currencies and CSV import work as in the original.

## Installing it

There is no download, because the app is only for me. The code is public, so you can still build it yourself. You need Flutter 3.19.6, Java 17 and the Android SDK.

```bash
git clone https://github.com/GalaxyXYZ888/Cashew.git
cd Cashew/budget
flutter pub get
flutter build apk --debug
```

The app installs next to the official one and doesn't touch its data. For a release build you need your own signing key. Google Drive backups need your own Google Cloud project, and the bank needs a free application at Enable Banking.

- [Building, signing and the code](docs/development.md)
- [Connecting the bank](docs/bank-inbox.md)

## Privacy

Your data stays on your phone and, if you turn on backups, in your own Google Drive. The app has no server of its own. Bank movements reach your phone through Enable Banking, with read-only access. The [privacy policy](https://galaxyxyz888.github.io/Cashew/privacy.html) covers each connection the app makes.

## Licence

[GPL-3.0](LICENSE), like the original. Cashew was made by [James Kokoska](https://github.com/jameskokoska), and most of the code here is still theirs.
