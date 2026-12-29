import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/pages/homePage/homePageAllSpendingSummary.dart';
import 'package:budget/pages/transactionFilters.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/transactionEntries.dart';
import 'package:flutter/material.dart';

// The filters of the all / expense / income selector on the home page, used by
// the transactions list and the graph. Expense and income follow the same
// switches as the cards
SearchFilters getHomePageSelectorFilters(int selectedSlidingSelector) {
  final bool isExpense = selectedSlidingSelector == 2;
  final bool isIncome = selectedSlidingSelector == 3;
  if (appStateSettings["homePageTransactionsListIncomeAndExpenseOnly"] ==
      true) {
    return SearchFilters(
      expenseIncome: [
        if (isExpense) ExpenseIncome.expense,
        if (isIncome) ExpenseIncome.income,
      ],
      includeTransfers: (isExpense || isIncome) &&
          appStateSettings[
                  IncludeTransfersSwitch.settingKey(isIncome: isIncome)] ==
              true,
    );
  }
  // Outgoing and incoming always list transfers
  return SearchFilters(
    positiveCashFlow: isExpense
        ? false
        : isIncome
            ? true
            : null,
  );
}

class HomeTransactions extends StatelessWidget {
  const HomeTransactions({
    super.key,
    required this.selectedSlidingSelector,
  });
  final int selectedSlidingSelector;
  @override
  Widget build(BuildContext context) {
    SearchFilters searchFilters =
        getHomePageSelectorFilters(selectedSlidingSelector);
    int numberOfFutureDays = appStateSettings["futureTransactionDaysHomePage"];
    return TransactionEntries(
      showNumberOfDaysUntilForFutureDates: true,
      renderType: TransactionEntriesRenderType.implicitlyAnimatedNonSlivers,
      showNoResults: false,
      DateTime.now().justDay(monthOffset: -1),
      DateTime.now().justDay(dayOffset: numberOfFutureDays),
      dateDividerColor: Colors.transparent,
      useHorizontalPaddingConstrained: false,
      pastDaysLimitToShow: 7,
      limitPerDay: 50,
      searchFilters: searchFilters,
      enableFutureTransactionsCollapse: false,
    );
  }
}
