import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/pages/homePage/homePageNetWorth.dart';
import 'package:budget/pages/transactionFilters.dart';
import 'package:budget/pages/transactionsSearchPage.dart';
import 'package:budget/pages/walletDetailsPage.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/framework/popupFramework.dart';
import 'package:budget/widgets/navigationFramework.dart';
import 'package:budget/widgets/openBottomSheet.dart';
import 'package:budget/widgets/settingsContainers.dart';
import 'package:budget/widgets/util/keepAliveClientMixin.dart';
import 'package:budget/widgets/amountSummaryCard.dart';
import 'package:budget/widgets/periodCyclePicker.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class HomePageAllSpendingSummary extends StatelessWidget {
  const HomePageAllSpendingSummary({super.key});

  @override
  Widget build(BuildContext context) {
    final VoidCallback openSettings = () async {
      await openAllSpendingSettings(context);
      homePageStateKey.currentState?.refreshState();
    };
    return KeepAliveClientMixin(
      child: StreamBuilder<List<TransactionWallet>>(
        stream: database
            .getAllPinnedWallets(HomePageWidgetDisplay.AllSpendingSummary)
            .$1,
        builder: (context, snapshot) {
          if (snapshot.hasData ||
              appStateSettings["allSpendingSummaryAllWallets"] == true) {
            List<String>? walletPks =
                (snapshot.data ?? []).map((item) => item.walletPk).toList();
            if (walletPks.length <= 0 ||
                appStateSettings["allSpendingSummaryAllWallets"] == true)
              walletPks = null;
            return Padding(
              padding: const EdgeInsetsDirectional.only(
                  bottom: 13, start: 13, end: 13),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Expanded(
                    child: AmountSummaryCard(
                      summaries: [
                        AmountSummary(
                          onLongPress: openSettings,
                          label: "expense".tr(),
                          isIncome: false,
                          period: getLabelOfSelectedCustomPeriod(
                              "AllSpendingSummary"),
                          totalWithCountStream:
                              database.watchTotalWithCountOfWallet(
                            isIncome: false,
                            allWallets: Provider.of<AllWallets>(context),
                            followCustomPeriodCycle: true,
                            cycleSettingsExtension: "AllSpendingSummary",
                            onlyIncomeAndExpense: true,
                            searchFilters: SearchFilters(
                              walletPks: walletPks ?? [],
                              includeTransfers:
                                  appStateSettings["transfersCountAsExpense"] ==
                                      true,
                            ),
                          ),
                          textColor: getColor(context, "expenseAmount"),
                        ),
                      ],
                      openPage: TransactionsSearchPage(
                        showIncludeTransfersSwitch: true,
                        initialFilters: SearchFilters().copyWith(
                          dateTimeRange: getDateTimeRangeForPassedSearchFilters(
                              cycleSettingsExtension: "AllSpendingSummary"),
                          walletPks: walletPks ?? [],
                          expenseIncome: [ExpenseIncome.expense],
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: 13),
                  Expanded(
                    child: AmountSummaryCard(
                      summaries: [
                        AmountSummary(
                          onLongPress: openSettings,
                          label: "income".tr(),
                          isIncome: true,
                          period: getLabelOfSelectedCustomPeriod(
                              "AllSpendingSummary"),
                          totalWithCountStream:
                              database.watchTotalWithCountOfWallet(
                            isIncome: true,
                            allWallets: Provider.of<AllWallets>(context),
                            followCustomPeriodCycle: true,
                            cycleSettingsExtension: "AllSpendingSummary",
                            onlyIncomeAndExpense: true,
                            searchFilters: SearchFilters(
                              walletPks: walletPks ?? [],
                              includeTransfers:
                                  appStateSettings["transfersCountAsIncome"] ==
                                      true,
                            ),
                          ),
                          textColor: getColor(context, "incomeAmount"),
                        ),
                      ],
                      openPage: TransactionsSearchPage(
                        showIncludeTransfersSwitch: true,
                        initialFilters: SearchFilters().copyWith(
                          dateTimeRange: getDateTimeRangeForPassedSearchFilters(
                              cycleSettingsExtension: "AllSpendingSummary"),
                          walletPks: walletPks ?? [],
                          expenseIncome: [ExpenseIncome.income],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          }
          return SizedBox.shrink();
        },
      ),
    );
  }
}

Future openAllSpendingSettings(BuildContext context) {
  return openBottomSheet(
    context,
    PopupFramework(
      title: "income-and-expenses".tr(),
      subtitle: "applies-to-homepage".tr(),
      child: Column(
        children: [
          IncludeTransfersSwitch(isIncome: false),
          SizedBox(height: 7),
          IncludeTransfersSwitch(isIncome: true),
          SizedBox(height: 7),
          ShowHomePageSelectorSwitch(),
          SizedBox(height: 10),
          WalletPickerPeriodCycle(
            allWalletsSettingKey: "allSpendingSummaryAllWallets",
            cycleSettingsExtension: "AllSpendingSummary",
            homePageWidgetDisplay: HomePageWidgetDisplay.AllSpendingSummary,
          ),
        ],
      ),
    ),
  );
}

// Whether transfers count in the expense or income card, in the page that opens
// from it, and in the home page list and graph when expense or income is
// selected. Nothing else is affected
class IncludeTransfersSwitch extends StatelessWidget {
  const IncludeTransfersSwitch({
    required this.isIncome,
    this.onChanged,
    super.key,
  });
  final bool isIncome;
  final VoidCallback? onChanged;

  static String settingKey({required bool isIncome}) =>
      isIncome ? "transfersCountAsIncome" : "transfersCountAsExpense";

  @override
  Widget build(BuildContext context) {
    return SettingsContainerSwitch(
      icon: appStateSettings["outlinedIcons"]
          ? Icons.compare_arrows_outlined
          : Icons.compare_arrows_rounded,
      title: isIncome
          ? "Count transfers as income"
          : "Count transfers as expense",
      enableBorderRadius: true,
      backgroundColor:
          Theme.of(context).colorScheme.secondaryContainer.withOpacity(0.7),
      initialValue: appStateSettings[settingKey(isIncome: isIncome)] == true,
      onSwitched: (value) {
        updateSettings(settingKey(isIncome: isIncome), value,
            updateGlobalState: false, pagesNeedingRefresh: [0]);
        onChanged?.call();
      },
    );
  }
}

// Whether the home page has the all / expense / income selector above its list
class ShowHomePageSelectorSwitch extends StatelessWidget {
  const ShowHomePageSelectorSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsContainerSwitch(
      icon: appStateSettings["outlinedIcons"]
          ? Icons.view_week_outlined
          : Icons.view_week_rounded,
      title: "Show All / Expense / Income bar",
      enableBorderRadius: true,
      backgroundColor:
          Theme.of(context).colorScheme.secondaryContainer.withOpacity(0.7),
      initialValue: appStateSettings["showHomePageSelector"] == true,
      onSwitched: (value) {
        updateSettings("showHomePageSelector", value,
            updateGlobalState: false, pagesNeedingRefresh: [0]);
      },
    );
  }
}
