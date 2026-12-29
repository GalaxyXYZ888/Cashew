import 'package:budget/database/tables.dart';
import 'package:budget/struct/bankInbox.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// All names and amounts here are invented.

final DateTime day = DateTime(2026, 12, 5);

Transaction transaction(String pk, double amount,
        {String category = "food",
        String wallet = "0",
        DateTime? date,
        bool paid = true,
        String note = ""}) =>
    Transaction(
      transactionPk: pk,
      name: "Invented $pk",
      amount: amount,
      note: note,
      categoryFk: category,
      walletFk: wallet,
      dateCreated: date ?? day,
      income: amount > 0,
      paid: paid,
      skipPaid: false,
      isTransfer: false,
    );

Future<BankMovement> addMovement(String pk, double amount,
    {String name = "TPA-SHOP.PT A1B2", DateTime? date, DateTime? value}) async {
  await database.into(database.bankMovements).insert(
      BankMovementsCompanion.insert(
          bankMovementPk: Value(pk),
          bankAccountFk: "bank",
          dedupeKey: "key $pk",
          rawName: name,
          rawJson: "{}",
          amount: amount,
          currency: "EUR",
          bookingDate: date ?? day,
          valueDate: Value(value)));
  return (await entry(pk)).movement;
}

Future<List<BankMovementEntry>> entries() =>
    database.watchBankMovements().first;

Future<BankMovementEntry> entry(String pk) async =>
    (await entries()).firstWhere((e) => e.movement.bankMovementPk == pk);

Future<AllWallets> wallets() async {
  final List<TransactionWallet> list = await database.getAllWallets();
  return AllWallets(
      list: list, indexedByPk: {for (final w in list) w.walletPk: w});
}

Future<double> balance(String walletPk) async =>
    (await database.watchTotalOfWalletNoConversion(walletPk).first) ?? 0;

Future<int> numberOfTransactions() async =>
    (await database.select(database.transactions).get()).length;

Future<({Transaction side, Transaction otherSide})> sides(Transaction entry,
    {String to = "1", String? category}) async {
  final AllWallets all = await wallets();
  return buildTransferSides(entry,
      allWallets: all,
      otherWallet: all.indexedByPk[to]!,
      transferNote: "Transferred",
      category: category == null
          ? null
          : await database.getCategoryInstance(category));
}

Future<CategorySuggester> suggester() async => CategorySuggester(
      entries: await entries(),
      titles: await database.select(database.associatedTitles).get(),
      categories: {
        for (final c in await database.select(database.categories).get())
          c.categoryPk: c
      },
    );

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    sharedPreferences = await SharedPreferences.getInstance();
    appStateSettings = {
      "selectedWalletPk": "0",
      "sharedBudgets": false,
      "customCurrencyAmounts": {},
      "cachedCurrencyExchange": {"eur": 0.5, "usd": 1},
    };
    database = FinanceDatabase(NativeDatabase.memory());
    for (String pk in ["0", "1", "usd"])
      await database.into(database.wallets).insert(WalletsCompanion.insert(
          walletPk: Value(pk),
          name: "Account $pk",
          order: 0,
          currency: Value(pk == "usd" ? "usd" : "eur")));
    for (String pk in ["0", "food", "savings", "work"])
      await database.into(database.categories).insert(
          CategoriesCompanion.insert(
              categoryPk: Value(pk), name: pk, order: 0));
    await database.into(database.categories).insert(CategoriesCompanion.insert(
        categoryPk: Value("coffee"),
        mainCategoryPk: Value("food"),
        name: "coffee",
        order: 0));
    await database.into(database.bankAccounts).insert(
        BankAccountsCompanion.insert(
            bankAccountPk: Value("bank"),
            walletFk: "0",
            identificationHash: "hash",
            bankName: "Invented Bank",
            country: "PT",
            startDate: day));
  });
  tearDown(() => database.close());

  group("names", () {
    test("codes don't matter, the shop does", () {
      expect(bankNameForMatching("TPA-WWW.SHOP A1B2C3D4E     shop.com/bi"),
          "www.shop shop.com/bi");
      expect(bankNameForMatching("TPA-WWW.SHOP ZZ9Y8 shop.com/bi"),
          "www.shop shop.com/bi");
      expect(bankNameForMatching("TPA-OTHER A1B2C3D4E shop.com/bi"),
          isNot("www.shop shop.com/bi"));
    });
    test("transfers with only a number match nothing", () {
      for (String name in ["TRANSF. 999000111", "DEPÓSITO EM 0001", "TPA-12"])
        expect(bankNameForMatching(name), isNull);
    });
    test("shown without the prefix and extra spaces", () {
      expect(displayBankName("TPA-SHOP  A1B2   Lisbon "), "SHOP A1B2 Lisbon");
      expect(displayBankName("TRANSF. 999"), "TRANSF. 999");
    });
  });

  test("the entry is on the booking day, never in the future", () async {
    final BankMovement movement = await addMovement("m", -5);
    expect(entryDateOfMovement(movement, now: DateTime(2026, 12, 9)),
        DateTime(2026, 12, 5, 12));
    expect(entryDateOfMovement(movement, now: DateTime(2026, 12, 5, 9)),
        DateTime(2026, 12, 5, 9));
  });

  test("the same movement can't be there twice", () async {
    await addMovement("m", -5);
    await expectLater(
        database.into(database.bankMovements).insert(
            BankMovementsCompanion.insert(
                bankAccountFk: "bank",
                dedupeKey: "key m",
                rawName: "x",
                rawJson: "{}",
                amount: -5,
                currency: "EUR",
                bookingDate: day)),
        throwsA(anything));
  });

  test("waiting movements change no total", () async {
    await addMovement("m", -5);
    expect(await balance("0"), 0);
    expect(await numberOfTransactions(), 0);
    expect(await database.watchNumberOfWaitingMovements().first, 1);
  });

  group("approving", () {
    test("makes one entry with the amount and account of the bank", () async {
      final BankMovement movement = await addMovement("m", -5);
      final String pk = await database.approveBankMovement(
          movement, transaction("-1", 999, wallet: "1"), "0");
      final Transaction saved = await database.getTransactionFromPk(pk);
      expect((saved.amount, saved.income, saved.walletFk), (-5, false, "0"));
      expect(await balance("0"), -5);
      expect((await entry("m")).transaction!.transactionPk, pk);
      expect(await database.watchNumberOfWaitingMovements().first, 0);
    });

    test("twice only counts once", () async {
      final BankMovement movement = await addMovement("m", -5);
      await database.approveBankMovement(movement, transaction("-1", -5), "0");
      await expectLater(
          database.approveBankMovement(movement, transaction("-1", -5), "0"),
          throwsA(isA<BankMovementAlreadyHandled>()));
      expect(await numberOfTransactions(), 1);
    });

    test("that fails leaves the movement waiting and saves nothing", () async {
      final BankMovement movement = await addMovement("m", -5);
      final both = await sides(transaction("side", -5));
      await expectLater(
          database.approveBankMovement(
              movement, both.side.copyWith(categoryFk: "gone"), "0",
              otherSide: both.otherSide),
          throwsA(anything));
      expect((await entry("m")).isWaiting, true);
      expect(await numberOfTransactions(), 0);
    });

    for (double amount in [-200, 150])
      test("as a transfer moves $amount between the accounts", () async {
        final BankMovement movement = await addMovement("m", amount);
        final both = await sides(transaction("side", amount),
            category: amount < 0 ? "savings" : null);
        await database.approveBankMovement(movement, both.side, "0",
            otherSide: both.otherSide);
        expect(await balance("0"), amount);
        expect(await balance("1"), -amount);
        final BankMovementEntry handled = await entry("m");
        expect(handled.transaction!.isTransfer, true);
        expect(handled.otherSide!.walletFk, "1");
        for (Transaction side in [handled.transaction!, handled.otherSide!])
          expect(side.categoryFk, amount < 0 ? "savings" : "0");
        expect(
            handled.transaction!.note,
            endsWith(amount < 0
                ? "Account 0 → Account 1"
                : "Account 1 → Account 0"));
      });

    test("a transfer to another currency is converted", () async {
      final both = await sides(transaction("side", -10), to: "usd");
      expect(both.side.amount, -10);
      expect(both.otherSide.amount, 20);
    });
  });

  group("handled", () {
    test("deleting the entry doesn't bring it back, restoring does", () async {
      final BankMovement movement = await addMovement("m", -5);
      final String pk = await database.approveBankMovement(
          movement, transaction("-1", -5), "0");
      expect((await entry("m")).canRestore, false);
      await database.restoreBankMovement(await entry("m"));
      expect((await entry("m")).isWaiting, false);

      await database.deleteTransaction(pk);
      expect(await database.watchNumberOfWaitingMovements().first, 0);
      expect((await entry("m")).isEntryDeleted, true);
      await database.restoreBankMovement(await entry("m"));
      expect((await entry("m")).isWaiting, true);
      await database.approveBankMovement(
          (await entry("m")).movement, transaction("-1", -5), "0");
      expect(await balance("0"), -5);
    });

    test("ignored ones count nowhere and can be restored", () async {
      await database.ignoreBankMovement(await addMovement("m", -5));
      expect(await numberOfTransactions(), 0);
      expect((await entry("m")).canRestore, true);
      await database.restoreBankMovement(await entry("m"));
      expect((await entry("m")).isWaiting, true);
    });
  });

  group("possible duplicates", () {
    test("same account and amount within 5 days of the value date", () async {
      await database.createOrUpdateTransaction(
          transaction("same", -5, date: DateTime(2026, 12, 1, 20)));
      await database.createOrUpdateTransaction(
          transaction("other account", -7, wallet: "1"));
      await database.createOrUpdateTransaction(
          transaction("too early", -8, date: DateTime(2026, 11, 29)));
      await database
          .createOrUpdateTransaction(transaction("unpaid", -9, paid: false));
      for (double amount in [5, 7, 8, 9])
        await addMovement("m$amount", -amount,
            date: DateTime(2026, 12, 7), value: DateTime(2026, 12, 5));
      await addMovement("income", 5);
      expect(await database.watchPossibleDuplicates().first, {"m5.0"});
      expect(
          (await database
                  .getEntriesLikeMovement((await entry("m8.0")).movement))
              .map((t) => t.transactionPk),
          ["too early"]);
    });

    test("linking changes no entry, and frees it again when restored",
        () async {
      await database.createOrUpdateTransaction(transaction("mine", -5));
      final BankMovement first = await addMovement("first", -5);
      await addMovement("second", -5);
      expect(
          await database.watchPossibleDuplicates().first, {"first", "second"});
      final Transaction before = await database.getTransactionFromPk("mine");
      await database.linkBankMovement(first, "mine");
      expect(await database.getTransactionFromPk("mine"), before);
      expect(await numberOfTransactions(), 1);
      // One entry can only be one movement
      expect(await database.watchPossibleDuplicates().first, isEmpty);
      await database.restoreBankMovement(await entry("first"));
      expect(await numberOfTransactions(), 1);
      expect((await entry("first")).isWaiting, true);
    });
  });

  group("subscriptions", () {
    // One that is paid on the 22nd, with the next one waiting
    Future<void> addSubscription(
        {double amount = -5, String pk = "sub"}) async {
      for (final (int number, int month) in [(1, 12), (2, 13)])
        await database.createOrUpdateTransaction(transaction(
                "$pk::predict::$number", amount,
                date: DateTime(2026, month, 22, 21), paid: number == 1)
            .copyWith(type: Value(TransactionSpecialType.subscription)));
    }

    // The bank books it later, with a code that changes every month
    Future<BankMovement> addLater(String pk, double amount,
            {String name = "TPA-INVENTED TV A1B2", int month = 12}) =>
        addMovement(pk, amount,
            name: name,
            date: DateTime(2026, month, 24),
            value: DateTime(2026, month, 20));

    Future<Map<String, SubscriptionMatch>> matches() =>
        database.watchSubscriptionMatches().first;

    Future<void> payNext() async => database.createOrUpdateTransaction(
        (await database.getTransactionFromPk("sub::predict::2"))
            .copyWith(paid: true));

    test("suggested with the same amount, linking keeps the day", () async {
      await addSubscription();
      final BankMovement movement = await addLater("m", -5);
      final SubscriptionMatch match = (await matches())["m"]!;
      expect(
          (match.entry.transactionPk, match.isSameAmount, match.isFromLastTime),
          ("sub::predict::1", true, false));
      final Transaction before = match.entry;
      await database.linkBankMovement(movement, before.transactionPk);
      expect(await database.getTransactionFromPk(before.transactionPk), before);
      expect(await numberOfTransactions(), 2);
      expect(await matches(), isEmpty);
    });

    test("another amount only after it was linked once", () async {
      await addSubscription();
      final BankMovement first = await addLater("first", -6);
      expect(await matches(), isEmpty);
      // By hand it can be chosen
      expect(
          (await database.getEntriesLikeMovement(first))
              .map((t) => t.transactionPk),
          ["sub::predict::1"]);
      await database.linkBankMovement(first, "sub::predict::1");
      await payNext();
      await addLater("next", -7, name: "TPA-INVENTED TV Z9Y8", month: 13);
      await addLater("other", -7, name: "TPA-OTHER", month: 13);
      final Map<String, SubscriptionMatch> found = await matches();
      expect(found.keys, ["next"]);
      expect(found["next"]!.entry.transactionPk, "sub::predict::2");
      expect(found["next"]!.isFromLastTime, true);
    });

    test("the known name wins from the same amount", () async {
      await addSubscription();
      await database.linkBankMovement(
          await addLater("first", -5), "sub::predict::1");
      await payNext();
      await addLater("coffee", -5, name: "TPA-CAFE", month: 13);
      await addLater("next", -7, month: 13);
      expect((await matches()).keys, ["next"]);
    });

    test("the new price goes to this one and the next, not to others",
        () async {
      await addSubscription();
      await addSubscription(pk: "other");
      await database.linkBankMovement(
          await addLater("m", -6), "sub::predict::1",
          updateAmount: true);
      Future<double> amount(String pk) async =>
          (await database.getTransactionFromPk(pk)).amount;
      expect(await amount("sub::predict::1"), -6);
      expect(await amount("sub::predict::2"), -6);
      expect(await amount("other::predict::1"), -5);
      expect(await amount("other::predict::2"), -5);
      expect(
          (await database.getTransactionFromPk("sub::predict::1")).dateCreated,
          DateTime(2026, 12, 22, 21));
    });

    test("an old one doesn't change a later one that was paid", () async {
      await addSubscription();
      await payNext();
      await database.linkBankMovement(
          await addLater("m", -6), "sub::predict::1",
          updateAmount: true);
      expect(
          (await database.getTransactionFromPk("sub::predict::2")).amount, -5);
    });

    test("not for one that isn't paid, or money coming in", () async {
      await addSubscription();
      await addLater("income", 5);
      await addLater("early", -5, month: 13);
      expect(await matches(), isEmpty);
    });
  });

  group("next to the bank", () {
    final DateTime now = DateTime(2026, 12, 25, 12);
    Future<BankComparison> compare() async => database
        .watchBankComparison((await database.watchBankAccounts().first).single,
            now: now)
        .first;
    Future<void> add(String pk, double amount, {bool subscription = false}) =>
        database.createOrUpdateTransaction(
            transaction(pk, amount, date: DateTime(2026, 12, 22, 21)).copyWith(
                type: Value(subscription
                    ? TransactionSpecialType.subscription
                    : null)))!;

    test("waiting movements count, other accounts and unpaid ones don't",
        () async {
      await add("start", 100.1);
      await database.createOrUpdateTransaction(
          transaction("other account", 7, wallet: "1"));
      await database
          .createOrUpdateTransaction(transaction("unpaid", -9, paid: false));
      await addMovement("a", -0.2);
      await addMovement("b", 30);
      await database.ignoreBankMovement(await addMovement("ignored", -50));
      final BankComparison found = await compare();
      expect((found.numberWaiting, found.difference(129.9)), (2, 0));
      expect(found.explain(129.9), isEmpty);
      expect(found.difference(135.39), 5.49);
      expect(found.explain(135.39), null);
    });

    test("a subscription the bank doesn't have yet explains it", () async {
      await add("start", 100);
      await add("cloud", -5.49, subscription: true);
      await add("tv", -9.99, subscription: true);
      final BankComparison found = await compare();
      List<String>? pks(double bank) =>
          found.explain(bank)?.map((entry) => entry.transactionPk).toList();
      expect(pks(84.52), []);
      expect(pks(90.01), ["cloud"]);
      expect(pks(94.51), ["tv"]);
      expect(pks(100)?.toSet(), {"cloud", "tv"});
      expect(pks(95), null);
      expect(found.toLink, isEmpty);
    });

    test("one that waits to be linked isn't counted twice", () async {
      await add("start", 100);
      await add("cloud", -5.49, subscription: true);
      final BankMovement movement = await addMovement("m", -5.49,
          date: DateTime(2026, 12, 24), value: DateTime(2026, 12, 20));
      BankComparison found = await compare();
      expect(found.explain(94.51)!.single.transactionPk, "cloud");
      expect(found.toLink, {"cloud"});
      await database.linkBankMovement(movement, "cloud");
      found = await compare();
      expect(found.unlinked, isEmpty);
      expect(found.explain(94.51), isEmpty);
    });
  });

  group("suggested category", () {
    test("the one used last for the same shop", () async {
      final BankMovement first = await addMovement("a", -5);
      await database.approveBankMovement(first,
          transaction("-1", -5).copyWith(subCategoryFk: Value("coffee")), "0");
      final CategorySuggester suggest = await suggester();
      final CategorySuggestion found = suggest
          .suggest(await addMovement("b", -9, name: "TPA-SHOP.PT Z9Y8X7"))!;
      expect((
        found.category.categoryPk,
        found.subCategory?.categoryPk,
        found.isFromLastTime
      ), (
        "food",
        "coffee",
        true
      ));
      expect(suggest.suggest(await addMovement("c", -9, name: "TPA-OTHER")),
          isNull);
    });

    test("nothing for transfers with a number, or learned from a transfer",
        () async {
      await database.approveBankMovement(
          await addMovement("a", -5, name: "TRANSF. 111"),
          transaction("-1", -5),
          "0");
      final both = await sides(transaction("side", -5), category: "savings");
      await database.approveBankMovement(
          await addMovement("b", -5, name: "INVENTED PERSON"), both.side, "0",
          otherSide: both.otherSide);
      final CategorySuggester suggest = await suggester();
      for (String name in ["TRANSF. 222", "INVENTED PERSON"])
        expect(
            suggest.suggest(await addMovement(name, -5, name: name)), isNull);
    });

    test("otherwise the longest title of the app in the name", () async {
      for (final (String pk, String title, String category) in [
        ("1", "Shop", "work"),
        ("2", "Shop Coffee", "coffee"),
        ("3", "hop", "savings")
      ])
        await database.into(database.associatedTitles).insert(
            AssociatedTitlesCompanion.insert(
                associatedTitlePk: Value(pk),
                categoryFk: category,
                title: title,
                order: 0));
      final CategorySuggestion found = (await suggester()).suggest(
          await addMovement("a", -5, name: "TPA-SHOP COFFEE 12 LISBON"))!;
      expect((found.category.categoryPk, found.subCategory?.categoryPk),
          ("food", "coffee"));
      expect(
          (await suggester())
              .suggest(await addMovement("b", -5, name: "TPA-WORKSHOPS")),
          isNull);
    });
  });

  test("turning an entry into a transfer keeps it linked to its movement",
      () async {
    final BankMovement movement = await addMovement("m", -5);
    final String pk = await database.approveBankMovement(
        movement, transaction("-1", -5, note: "my note"), "0");
    final both = await sides(await database.getTransactionFromPk(pk));
    await database.saveTransferSides(both.side, both.otherSide);
    expect(await numberOfTransactions(), 2);
    expect(await balance("0"), -5);
    expect(await balance("1"), 5);
    final BankMovementEntry handled = await entry("m");
    expect(handled.transaction!.transactionPk, pk);
    expect(handled.transaction!.isTransfer, true);
    expect(handled.transaction!.note, startsWith("my note"));
    expect(handled.otherSide!.amount, 5);
  });

  test("the bank follows an account that is merged, not a deleted one",
      () async {
    await database.moveBankAccounts("0", "1");
    expect((await database.watchBankAccounts().first).single.walletFk, "1");
    await database.deleteWallet("1", 0);
    expect((await database.watchBankAccounts().first).single.walletFk, "");
  });
}
