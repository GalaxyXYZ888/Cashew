import 'package:budget/database/tables.dart';
import 'package:budget/pages/homePage/homePageLineGraph.dart';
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
  bool countInTotals = true,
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
      countInTotals: countInTotals,
    );

/// €200 from Bank ("0") to Savings account ("1"), saved the way
/// TransferBalancePopup does it: first the incoming side, then the outgoing one
Future<void> addTransfer({
  String category = "savings",
  bool countExpense = false,
  bool countIncome = false,
}) async {
  await database.createOrUpdateTransaction(transaction("in", 200,
      wallet: "1",
      category: category,
      isTransfer: true,
      countInTotals: countIncome));
  await database.createOrUpdateTransaction(transaction("out", -200,
      pair: "in",
      category: category,
      isTransfer: true,
      countInTotals: countExpense));
}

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

  group("what each side adds to the totals", () {
    const Map<String, double> before = {
      "expense": -10,
      "income": 1000,
      "net worth": 990,
      "bank": 990,
      "savings account": 0,
    };
    for (bool countExpense in [false, true])
      for (bool countIncome in [false, true])
        test("expense counted: $countExpense, income counted: $countIncome",
            () async {
          expect(await summary(), before);
          await addTransfer(
              countExpense: countExpense, countIncome: countIncome);
          expect(await summary(), {
            "expense": countExpense ? -210 : -10,
            "income": countIncome ? 1200 : 1000,
            "net worth": 990,
            "bank": 790,
            "savings account": 200,
          });

          expect(await categoryTotals(isIncome: false),
              {"food": -10, if (countExpense) "savings": -200});
          expect(await categoryTotals(isIncome: true),
              {"work": 1000, if (countIncome) "savings": 200});

          // The net of the category, on pages filtered by it
          expect(await walletTotal(filters: SearchFilters(categoryPks: ["savings"])),
              (countExpense ? -200 : 0) + (countIncome ? 200 : 0));

          final Budget normal =
              budget([BudgetTransactionFilters.defaultBudgetTransactionFilters]);
          expect(await budgetTotal(normal), countExpense ? -210 : -10);
          expect(await categoryTotals(isIncome: null, budget: normal),
              {"food": -10, if (countExpense) "savings": -200});
        });

    test("without a category it works like before", () async {
      await addTransfer(category: "0", countExpense: true, countIncome: true);
      expect(await summary(), {
        ...before,
        "bank": 790,
        "savings account": 200,
      });
      for (String pk in ["in", "out"]) {
        expect((await get(pk)).isTransfer, true);
        expect((await get(pk)).countInTotals, false);
      }
    });

    test("a budget that includes balance corrections includes every side",
        () async {
      await addTransfer(countExpense: true);
      final Budget all = budget([
        BudgetTransactionFilters.includeIncome,
        BudgetTransactionFilters.includeBalanceCorrection,
      ]);
      expect(await budgetTotal(all), 990);
      final Budget onlyCounted = budget([BudgetTransactionFilters.includeIncome]);
      expect(await budgetTotal(onlyCounted), 790);
    });

    test("graphs leave out the side that doesn't count", () async {
      await addTransfer(countExpense: true);
      Future<double> graph({bool? isIncome, bool? removeCorrections}) async =>
          calculatePoints(CalculatePointsParams(
            transactions: await database.select(database.transactions).get(),
            customStartDate: DateTime(2026, 12, 5),
            customEndDate: DateTime(2026, 12, 5),
            totalSpentBefore: 0,
            isIncome: isIncome,
            removeBalanceCorrection: removeCorrections,
            allWallets: await wallets(),
            showCumulativeSpending: true,
            appStateSettingsPassed: appStateSettings,
            cycleThroughAllDays: true,
          )).last.y;
      expect(await graph(), 990);
      expect(await graph(removeCorrections: true), 790);
    });
  });

  group("listing", () {
    Future<Set<String>> search(SearchFilters filters) async => (await database
            .getTransactionCategoryWithDay(null, null,
                budgetTransactionFilters: null,
                memberTransactionFilters: null,
                searchFilters: filters)
            .first)
        .map((t) => t.transaction.transactionPk)
        .toSet();

    test("a side that doesn't count is still listed under its category",
        () async {
      await addTransfer(countExpense: true);
      expect(await search(SearchFilters(categoryPks: ["savings"])),
          {"in", "out"});
      expect(await search(SearchFilters(expenseIncome: [ExpenseIncome.income])),
          {"pay"});
      expect(await search(SearchFilters(expenseIncome: [ExpenseIncome.expense])),
          {"lunch", "out"});
      // Whatever is in neither of those shows up as a balance correction
      expect(await search(SearchFilters(categoryPks: ["0"])), {"in"});
    });
  });

  group("the two sides", () {
    test("share the category, but not whether they count", () async {
      await addTransfer(category: "0");
      await database.createOrUpdateTransaction((await get("out")).copyWith(
          categoryFk: "savings",
          subCategoryFk: Value("pension"),
          countInTotals: true));
      expect((await get("in")).categoryFk, "savings");
      expect((await get("in")).subCategoryFk, "pension");
      expect((await get("in")).countInTotals, false);
      expect((await get("out")).countInTotals, true);

      // And from the side that has no link of its own
      await database.createOrUpdateTransaction((await get("in"))
          .copyWith(categoryFk: "food", subCategoryFk: Value(null)));
      expect((await get("out")).categoryFk, "food");
      expect((await get("out")).subCategoryFk, isNull);
      expect((await get("out")).countInTotals, true);
      expect((await get("in")).countInTotals, false);

      // Without a category neither side can count
      await database.createOrUpdateTransaction(
          (await get("in")).copyWith(categoryFk: "0"));
      expect((await get("out")).categoryFk, "0");
      expect((await get("out")).countInTotals, false);
    });

    test("follow each other when many transactions are moved at once", () async {
      await addTransfer(countExpense: true);
      await database.moveTransactionsToCategory(
          [await get("out"), await get("lunch")], "work", null, true);
      expect((await get("in")).categoryFk, "work");
      expect((await get("in")).countInTotals, false);
      expect((await get("out")).countInTotals, true);
      expect((await get("lunch")).isTransfer, false);
      expect((await get("lunch")).countInTotals, true);
    });

    test("updating both keeps each side's choice and direction", () async {
      await addTransfer(countExpense: true);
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
      expect(updated.countInTotals, false);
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

  test("other transactions always count", () async {
    await database.createOrUpdateTransaction(
        transaction("wrong", -5, countInTotals: false));
    expect((await get("wrong")).countInTotals, true);
    await database.createBatchTransactionsOnly([
      transaction("csv", -5, category: "0").toCompanion(true),
      transaction("csv2", -5, countInTotals: false).toCompanion(true),
    ]);
    expect((await get("csv")).isTransfer, true);
    expect((await get("csv")).countInTotals, false);
    expect((await get("csv2")).countInTotals, true);
  });
}
