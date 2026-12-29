import 'package:budget/database/tables.dart';
import 'package:budget/pages/homePage/homePageLineGraph.dart';
import 'package:budget/pages/homePage/homeTransactions.dart';
import 'package:budget/pages/transactionFilters.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/selectedTransactionsAppBar.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

// All names and amounts here are invented.

final DateTime day = DateTime(2026, 12, 5, 10, 20);

Transaction transaction(
  String pk,
  double amount, {
  String category = "food",
  String wallet = "0",
  String? pair,
  bool isTransfer = false,
  String? loan,
}) =>
    Transaction(
      transactionPk: pk,
      pairedTransactionFk: pair,
      name: "Invented $pk",
      amount: amount,
      note: "",
      categoryFk: category,
      walletFk: wallet,
      dateCreated: day,
      income: amount > 0,
      paid: true,
      skipPaid: false,
      isTransfer: isTransfer,
      objectiveLoanFk: loan,
    );

/// €200 from Bank ("0") to Savings account ("1"), saved the way
/// TransferBalancePopup does it: first the incoming side, then the outgoing one
Future<void> addTransfer({String category = "savings", String? loan}) async {
  await database.createOrUpdateTransaction(transaction("in", 200,
      wallet: "1", category: category, isTransfer: true));
  await database.createOrUpdateTransaction(transaction("out", -200,
      pair: "in", category: category, isTransfer: true, loan: loan));
}

/// The total and number of transactions of the income or expense card
Future<(double, int)> card(ExpenseIncome type,
    {required bool includeTransfers}) async {
  final TotalWithCount total = (await database
      .watchTotalWithCountOfWallet(
        isIncome: type == ExpenseIncome.income,
        allWallets: await wallets(),
        onlyIncomeAndExpense: true,
        searchFilters: SearchFilters(includeTransfers: includeTransfers),
      )
      .first)!;
  return (total.total, total.count);
}

/// What the page that opens from the card lists
Future<Set<String>> search(SearchFilters filters) async => (await database
        .getTransactionCategoryWithDay(null, null,
            budgetTransactionFilters: null,
            memberTransactionFilters: null,
            searchFilters: filters)
        .first)
    .map((t) => t.transaction.transactionPk)
    .toSet();

Matcher _same((Set<String>, double) expected) =>
    isA<(Set<String>, double)>()
        .having((tab) => tab.$1, "list", expected.$1)
        .having((tab) => tab.$2, "total", expected.$2);

Future<Transaction> get(String pk) => database.getTransactionFromPk(pk);

Future<AllWallets> wallets() async {
  final List<TransactionWallet> list = await database.getAllWallets();
  return AllWallets(
      list: list, indexedByPk: {for (final w in list) w.walletPk: w});
}

Future<double> walletTotal({
  bool? isIncome,
  bool onlyIncomeAndExpense = false,
  SearchFilters? filters,
}) async =>
    (await database
            .watchTotalWithCountOfWallet(
              isIncome: isIncome,
              allWallets: await wallets(),
              searchFilters: filters,
              onlyIncomeAndExpense: onlyIncomeAndExpense,
            )
            .first)!
        .total;

Future<Map<String, double>> categoryTotals({
  required bool? isIncome,
  Budget? budget,
}) async {
  final List<CategoryWithTotal> totals = await database
      .watchTotalSpentInEachCategoryInTimeRangeFromCategories(
        allWallets: await wallets(),
        start: day,
        end: day,
        categoryFks: null,
        categoryFksExclude: null,
        budgetTransactionFilters: budget?.budgetTransactionFilters,
        memberTransactionFilters: null,
        budget: budget,
        isIncome: isIncome,
        countUnassignedTransactions: true,
        includeAllSubCategories: true,
      )
      .first;
  return {for (final t in totals) t.category.categoryPk: t.total};
}

/// Everything the "Done when" of phase 2 talks about
Future<Map<String, double>> summary() async => {
      "expense": await walletTotal(isIncome: false, onlyIncomeAndExpense: true),
      "income": await walletTotal(isIncome: true, onlyIncomeAndExpense: true),
      "net worth": await walletTotal(),
      "bank": (await database.watchTotalOfWalletNoConversion("0").first)!,
      "savings account":
          (await database.watchTotalOfWalletNoConversion("1").first) ?? 0,
    };

Budget budget(List<BudgetTransactionFilters> filters) => Budget(
      budgetPk: "b",
      name: "Budget",
      amount: 1000,
      startDate: DateTime(2026, 12, 1),
      endDate: DateTime(2026, 12, 31),
      addedTransactionsOnly: false,
      periodLength: 1,
      reoccurrence: BudgetReoccurence.monthly,
      dateCreated: day,
      pinned: false,
      order: 0,
      walletFk: "0",
      isAbsoluteSpendingLimit: false,
      budgetTransactionFilters: filters,
      income: false,
      archived: false,
    );

Future<double> budgetTotal(Budget budget) async => (await database
    .watchTotalOfBudget(
      allWallets: await wallets(),
      start: day,
      end: day,
      categoryFks: null,
      categoryFksExclude: null,
      budgetTransactionFilters: budget.budgetTransactionFilters,
      memberTransactionFilters: null,
      budget: budget,
    )
    .first)!;

void main() {
  setUp(() async {
    appStateSettings = {"selectedWalletPk": "0", "sharedBudgets": false};
    database = FinanceDatabase(NativeDatabase.memory());
    for (String pk in ["0", "1"])
      await database.into(database.wallets).insert(WalletsCompanion.insert(
          walletPk: Value(pk),
          name: "Account $pk",
          order: int.parse(pk),
          currency: Value("eur")));
    for (String pk in ["0", "food", "savings", "work"])
      await database.into(database.categories).insert(
          CategoriesCompanion.insert(
              categoryPk: Value(pk),
              name: pk,
              order: 0,
              income: Value(pk == "work")));
    await database.into(database.categories).insert(
        CategoriesCompanion.insert(
            categoryPk: Value("pension"),
            mainCategoryPk: Value("savings"),
            name: "pension",
            order: 0));
    await database.createOrUpdateTransaction(transaction("lunch", -10));
    await database
        .createOrUpdateTransaction(transaction("pay", 1000, category: "work"));
  });
  tearDown(() => database.close());

  group("transfers", () {
    const Map<String, double> before = {
      "expense": -10,
      "income": 1000,
      "net worth": 990,
      "bank": 990,
      "savings account": 0,
    };
    for (String category in ["0", "savings"])
      test("only change account balances, category $category", () async {
        expect(await summary(), before);
        await addTransfer(category: category);
        expect(await summary(),
            {...before, "bank": 790, "savings account": 200});
        expect(await categoryTotals(isIncome: false), {"food": -10});
        expect(await categoryTotals(isIncome: true), {"work": 1000});
        // The net of the category, on pages filtered by it
        expect(
            await walletTotal(filters: SearchFilters(categoryPks: ["savings"])),
            0);

        final Budget normal =
            budget([BudgetTransactionFilters.defaultBudgetTransactionFilters]);
        expect(await budgetTotal(normal), -10);
        final Budget all = budget([
          BudgetTransactionFilters.includeIncome,
          BudgetTransactionFilters.includeBalanceCorrection,
        ]);
        expect(await budgetTotal(all), 990);
      });

    test("graphs leave them out", () async {
      await database.createOrUpdateTransaction(
          transaction("out", -200, category: "savings", isTransfer: true));
      Future<double> graph({bool? removeCorrections}) async =>
          calculatePoints(CalculatePointsParams(
            transactions: await database.select(database.transactions).get(),
            customStartDate: DateTime(2026, 12, 5),
            customEndDate: DateTime(2026, 12, 5),
            totalSpentBefore: 0,
            isIncome: null,
            removeBalanceCorrection: removeCorrections,
            allWallets: await wallets(),
            showCumulativeSpending: true,
            appStateSettingsPassed: appStateSettings,
            cycleThroughAllDays: true,
          )).last.y;
      expect(await graph(), 790);
      expect(await graph(removeCorrections: true), 990);
    });

    test("are listed under their category and as balance correction", () async {
      await addTransfer();
      expect(await search(SearchFilters(categoryPks: ["savings"])),
          {"in", "out"});
      expect(await search(SearchFilters(categoryPks: ["0"])), {"in", "out"});
    });
  });

  group("the switch on the income and expense cards", () {
    for (String category in ["0", "savings"])
      test("adds every transfer to its own side, category $category", () async {
        await addTransfer(category: category);
        expect(await card(ExpenseIncome.expense, includeTransfers: false),
            (-10, 1));
        expect(await card(ExpenseIncome.expense, includeTransfers: true),
            (-210, 2));
        expect(await card(ExpenseIncome.income, includeTransfers: false),
            (1000, 1));
        expect(await card(ExpenseIncome.income, includeTransfers: true),
            (1200, 2));
      });

    test("changes what the page lists in the same way", () async {
      await addTransfer();
      Future<Set<String>> page(ExpenseIncome type, bool includeTransfers) =>
          search(SearchFilters(
              expenseIncome: [type], includeTransfers: includeTransfers));
      expect(await page(ExpenseIncome.expense, false), {"lunch"});
      expect(await page(ExpenseIncome.expense, true), {"lunch", "out"});
      expect(await page(ExpenseIncome.income, false), {"pay"});
      expect(await page(ExpenseIncome.income, true), {"pay", "in"});
    });

    test("changes the home page selector's list and graph", () async {
      await addTransfer();
      // The selector's tabs: 1 is all, 2 is expense, 3 is income
      Future<(Set<String>, double)> tab(int index) async {
        final SearchFilters filters = getHomePageSelectorFilters(index);
        return (await search(filters), await walletTotal(filters: filters));
      }

      const (Set<String>, double) all = ({"lunch", "pay", "out", "in"}, 990);
      appStateSettings["homePageTransactionsListIncomeAndExpenseOnly"] = true;
      expect(await tab(1), _same(all));
      expect(await tab(2), _same(({"lunch"}, -10)));
      expect(await tab(3), _same(({"pay"}, 1000)));

      appStateSettings["transfersCountAsExpense"] = true;
      expect(await tab(1), _same(all));
      expect(await tab(2), _same(({"lunch", "out"}, -210)));
      expect(await tab(3), _same(({"pay"}, 1000)));

      appStateSettings["transfersCountAsExpense"] = false;
      appStateSettings["transfersCountAsIncome"] = true;
      expect(await tab(1), _same(all));
      expect(await tab(2), _same(({"lunch"}, -10)));
      expect(await tab(3), _same(({"pay", "in"}, 1200)));

      // Outgoing and incoming don't use the switches
      appStateSettings["homePageTransactionsListIncomeAndExpenseOnly"] = false;
      expect(await tab(2), _same(({"lunch", "out"}, -210)));
      expect(await tab(3), _same(({"pay", "in"}, 1200)));
    });

    test("leaves out balance corrections and loan payments", () async {
      await database.createOrUpdateTransaction(
          transaction("correction", -30, category: "0"));
      await database.into(database.objectives).insert(
          ObjectivesCompanion.insert(
              objectivePk: Value("loan"),
              name: "Invented loan",
              amount: 500,
              order: 0));
      await addTransfer(category: "0", loan: "loan");
      expect(
          await card(ExpenseIncome.expense, includeTransfers: true), (-10, 1));
      expect(
          await card(ExpenseIncome.income, includeTransfers: true), (1000, 1));
    });

    test("is never cleared or saved with the filters", () {
      final SearchFilters filters = SearchFilters(includeTransfers: true);
      expect(filters.isClear(), true);
      expect(filters.copyWith(walletPks: ["1"]).includeTransfers, true);
      filters.clearSearchFilters();
      expect(filters.includeTransfers, true);
      expect(filters.getFilterString(), SearchFilters().getFilterString());
    });
  });

  group("the two sides", () {
    test("share the category", () async {
      await addTransfer(category: "0");
      await database.createOrUpdateTransaction((await get("out")).copyWith(
          categoryFk: "savings",
          subCategoryFk: Value("pension")));
      expect((await get("in")).categoryFk, "savings");
      expect((await get("in")).subCategoryFk, "pension");

      // And from the side that has no link of its own
      await database.createOrUpdateTransaction((await get("in"))
          .copyWith(categoryFk: "food", subCategoryFk: Value(null)));
      expect((await get("out")).categoryFk, "food");
      expect((await get("out")).subCategoryFk, isNull);

      await database.createOrUpdateTransaction(
          (await get("in")).copyWith(categoryFk: "0"));
      expect((await get("out")).categoryFk, "0");
    });

    test("follow each other when many transactions are moved at once", () async {
      await addTransfer();
      await database.moveTransactionsToCategory(
          [await get("out"), await get("lunch")], "work", null, true);
      expect((await get("in")).categoryFk, "work");
      expect((await get("lunch")).isTransfer, false);
    });

    test("updating both keeps the direction of each side", () async {
      await addTransfer();
      final Transaction edited =
          (await get("out")).copyWith(amount: -300, categoryFk: "food");
      final Transaction? other =
          await database.getCloselyRelatedBalanceCorrectionTransaction(edited);
      expect(other?.transactionPk, "in");
      await database.updateCloselyRelatedBalanceTransfer(
          await wallets(), edited, other!);
      final Transaction updated = await get("in");
      expect(updated.amount, 300);
      expect(updated.categoryFk, "food");
      expect(updated.isTransfer, true);
      expect(updated.pairedTransactionFk, isNull);
    });

    test("are found without a link, as before", () async {
      for (Transaction side in [
        transaction("a", 50, wallet: "1", category: "0"),
        transaction("b", -50, category: "0")
      ]) await database.createOrUpdateTransaction(side);
      await database.createOrUpdateTransaction(
          (await get("b")).copyWith(categoryFk: "savings"));
      // No link, so nothing is changed without asking
      expect((await get("a")).categoryFk, "0");
      expect(
          (await database.getCloselyRelatedBalanceCorrectionTransaction(
                  await get("b")))
              ?.transactionPk,
          "a");
    });

    test("stay in order and are still a pair with a category", () async {
      await addTransfer();
      expect((await get("out")).dateCreated.second, 30);
      expect((await get("in")).dateCreated.second, 31);
      expect(findMatchingPairsPks([await get("in"), await get("out")]),
          {"in": "out", "out": "in"});
    });
  });

  test("everything in the balance correction category is a transfer",
      () async {
    await database.createBatchTransactionsOnly([
      transaction("csv", -5, category: "0").toCompanion(true),
      transaction("csv2", -5).toCompanion(true),
    ]);
    expect((await get("csv")).isTransfer, true);
    expect((await get("csv2")).isTransfer, false);
  });
}
