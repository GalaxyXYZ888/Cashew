import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/categoryIcon.dart';
import 'package:budget/widgets/openBottomSheet.dart';
import 'package:budget/widgets/selectedTransactionsAppBar.dart';
import 'package:budget/widgets/tappable.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:budget/widgets/transactionEntry/incomeAmountArrow.dart';
import 'package:budget/widgets/transactionEntry/swipeToSelectTransactions.dart';
import 'package:budget/widgets/transactionEntry/transactionEntry.dart';
import 'package:budget/widgets/transactionEntry/transactionEntryAmount.dart';
import 'package:budget/widgets/transactionEntry/transactionEntryNote.dart';
import 'package:budget/widgets/transactionEntry/transactionEntryTag.dart';
import 'package:budget/widgets/transactionEntry/transactionEntryTypeButton.dart';
import 'package:budget/widgets/transactionEntry/transactionLabel.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

/// One item of a transactions list: a transaction, or both sides of a transfer
class TransactionListItem {
  TransactionListItem(this.transaction) : incoming = null;
  TransactionListItem.transfer(
      {required TransactionWithCategory outgoing,
      required TransactionWithCategory this.incoming})
      : transaction = outgoing;

  // The outgoing side, if this is a transfer
  final TransactionWithCategory transaction;
  final TransactionWithCategory? incoming;

  bool get isTransfer => incoming != null;

  String get id => [
        transaction.transaction.transactionPk,
        if (incoming != null) incoming!.transaction.transactionPk,
      ].join("+");
}

/// Joins the two sides of a transfer when both are in [transactions]. The rest
/// of the order stays the same. A side without the other one is not changed, for
/// example when the list only shows one account.
List<TransactionListItem> groupTransfers(
    List<TransactionWithCategory> transactions) {
  final Map<String, String> pairs = findMatchingPairsPks(
      [for (final item in transactions) item.transaction]);
  final Map<String, TransactionWithCategory> byPk = {
    for (final item in transactions) item.transaction.transactionPk: item
  };
  final Set<String> added = {};
  final List<TransactionListItem> items = [];
  for (final TransactionWithCategory item in transactions) {
    final String pk = item.transaction.transactionPk;
    if (added.contains(pk)) continue;
    final TransactionWithCategory? other = byPk[pairs[pk]];
    if (other == null ||
        other.transaction.transactionPk == pk ||
        added.contains(other.transaction.transactionPk) ||
        // More than two transactions are linked to each other
        pairs[other.transaction.transactionPk] != pk ||
        item.transaction.income == other.transaction.income) {
      items.add(TransactionListItem(item));
      added.add(pk);
    } else {
      items.add(TransactionListItem.transfer(
        outgoing: item.transaction.income ? other : item,
        incoming: item.transaction.income ? item : other,
      ));
      added.addAll([pk, other.transaction.transactionPk]);
    }
  }
  return items;
}

/// The title of both sides together, or null when neither has one. Without a
/// title of my own, each side is saved as "<account> Transfer Out" or "In".
String? getTransferTitle({
  required String outgoing,
  required String incoming,
  required String transferOut,
  required String transferIn,
  required String transfer,
}) {
  final String out = outgoing.trim();
  final String into = incoming.trim();
  if (out == into) return out == "" ? null : out;
  if (out == "") return into;
  if (into == "") return out;
  if (out.endsWith(transferOut) && into.endsWith(transferIn)) return transfer;
  return out + " / " + into;
}

/// Both sides of a transfer as one entry: the category and title once, and a
/// line for each account. Each line is a normal transaction entry that can be
/// opened, selected and swiped by itself. The title selects both.
class TransferEntry extends StatelessWidget {
  const TransferEntry({
    required this.outgoing,
    required this.incoming,
    required this.openPage,
    this.listID,
    this.onSelected,
    this.containerColor,
    this.categoryTintColor,
    this.useHorizontalPaddingConstrained = true,
    this.allowSelect,
    this.showObjectivePercentage = true,
    this.allowOpenIntoObjectiveLoanPage = true,
    this.showExcludedBudgetTag,
    this.enableFutureTransactionsDivider = false,
    super.key,
  });

  final TransactionWithCategory outgoing;
  final TransactionWithCategory incoming;
  final Widget Function(Transaction transaction) openPage;
  final String? listID;
  final Function(Transaction transaction, bool selected)? onSelected;
  final Color? containerColor;
  final Color? categoryTintColor;
  final bool useHorizontalPaddingConstrained;
  final bool? allowSelect;
  final bool showObjectivePercentage;
  final bool allowOpenIntoObjectiveLoanPage;
  final bool Function(Transaction transaction)? showExcludedBudgetTag;
  final bool enableFutureTransactionsDivider;

  // Selects both sides, or none when both already are. Like a long press on any
  // entry, dragging further does the same to the next ones
  void toggleBoth() {
    if (allowSelect == false) return;
    final List<String> selected =
        globalSelectedID.value[listID ?? "0"] ??= <String>[];
    final List<Transaction> sides = [
      outgoing.transaction,
      incoming.transaction
    ];
    final bool deselect =
        sides.every((side) => selected.contains(side.transactionPk));
    final List<Transaction> changed = sides
        .where((side) => selected.contains(side.transactionPk) == deselect)
        .toList();
    for (final Transaction side in changed) {
      if (deselect)
        selected.remove(side.transactionPk);
      else
        selected.add(side.transactionPk);
    }
    selectingTransactionsActive = deselect ? -1 : 1;
    globalSelectedID.notifyListeners();
    for (final Transaction side in changed) onSelected?.call(side, deselect);
  }

  Widget side(TransactionWithCategory item, {required bool isFirst}) {
    return TransactionEntry(
      key: ValueKey(item.transaction.transactionPk),
      transactionBefore: isFirst ? null : outgoing.transaction,
      transactionAfter: isFirst ? incoming.transaction : null,
      openPage: openPage(item.transaction),
      transaction: item.transaction,
      listID: listID,
      category: item.category,
      onSelected: onSelected,
      containerColor: containerColor,
      categoryTintColor: categoryTintColor,
      useHorizontalPaddingConstrained: false,
      customPadding: EdgeInsetsDirectional.zero,
      allowSelect: allowSelect,
      contents: _TransferSide(
        item: item,
        containerColor: containerColor,
        showObjectivePercentage: showObjectivePercentage,
        allowOpenIntoObjectiveLoanPage: allowOpenIntoObjectiveLoanPage,
        showExcludedBudgetTag: showExcludedBudgetTag,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double fontSize = getIsFullScreen(context) == false ? 15.5 : 16.5;
    final Transaction transaction = outgoing.transaction;
    final String? title = getTransferTitle(
      outgoing: transaction.name,
      incoming: incoming.transaction.name,
      transferOut: "transfer-out".tr(),
      transferIn: "transfer-in".tr(),
      transfer: "transfer".tr(),
    );
    final VoidCallback open =
        () => pushRoute(context, openPage(outgoing.transaction));

    return Padding(
      padding: EdgeInsetsDirectional.symmetric(
          horizontal: getHorizontalPaddingConstrained(context,
              enabled: useHorizontalPaddingConstrained)),
      child: CollapseFutureTransactions(
        alwaysExpanded: enableFutureTransactionsDivider == false,
        dateToCompare: transaction.dateCreated,
        listID: listID,
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(
                    start: 8, end: 2, top: 4, bottom: 4),
                child: CategoryIcon(
                  cacheImage: true,
                  category: outgoing.category,
                  categoryPk: transaction.categoryFk,
                  size: 27,
                  sizePadding: 20,
                  margin: EdgeInsetsDirectional.zero,
                  borderRadius: 100,
                  onTap: open,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Tappable(
                      color: Colors.transparent,
                      borderRadius: 12,
                      onTap: open,
                      onLongPress: () {
                        HapticFeedback.selectionClick();
                        toggleBoth();
                      },
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(
                            start: 11, end: 10, top: 6, bottom: 2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            title == null
                                ? TransactionCategoryNameLabel(
                                    transaction: transaction,
                                    category: outgoing.category,
                                    fontSize: fontSize,
                                  )
                                : TransactionTitleNameLabel(
                                    transaction:
                                        transaction.copyWith(name: title),
                                    fontSize: fontSize,
                                  ),
                            // The category is shared, so the subcategory too
                            if (outgoing.subCategory != null)
                              Transform.translate(
                                offset: Offset(-3, 0),
                                child: SubCategoryTag(
                                    category: outgoing.subCategory!),
                              ),
                          ],
                        ),
                      ),
                    ),
                    side(outgoing, isFirst: true),
                    side(incoming, isFirst: false),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TransferSide extends StatelessWidget {
  const _TransferSide({
    required this.item,
    required this.containerColor,
    required this.showObjectivePercentage,
    required this.allowOpenIntoObjectiveLoanPage,
    required this.showExcludedBudgetTag,
  });
  final TransactionWithCategory item;
  final Color? containerColor;
  final bool showObjectivePercentage;
  final bool allowOpenIntoObjectiveLoanPage;
  final bool Function(Transaction transaction)? showExcludedBudgetTag;

  @override
  Widget build(BuildContext context) {
    final Transaction transaction = item.transaction;
    final Color iconColor = dynamicPastel(
        context, Theme.of(context).colorScheme.primary,
        amount: 0.3);
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: 30),
      child: Row(
        children: [
          TransactionEntryActionButton(
            padding: const EdgeInsetsDirectional.only(end: 2),
            transaction: transaction,
            iconColor: iconColor,
            containerColor: containerColor,
            allowOpenIntoObjectiveLoanPage: allowOpenIntoObjectiveLoanPage,
          ),
          Expanded(
            child: LayoutBuilder(builder: (context, constraints) {
              return Row(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                        maxWidth: (constraints.maxWidth - 20)
                            .clamp(0, double.infinity)),
                    child: TransactionEntryTag(
                      transaction: transaction,
                      showObjectivePercentage: showObjectivePercentage,
                      budget: item.budget,
                      objective: item.objective,
                      objectiveLoan: item.objectiveLoan,
                      showExcludedBudgetTag: showExcludedBudgetTag,
                      isTransferSide: true,
                    ),
                  ),
                  Expanded(
                    child: Container(
                      margin: const EdgeInsetsDirectional.symmetric(
                          horizontal: 8),
                      height: 2,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(2),
                        color: iconColor.withOpacity(0.25),
                      ),
                    ),
                  ),
                ],
              );
            }),
          ),
          TransactionEntryNote(
            transaction: transaction,
            iconColor: iconColor,
            padding: const EdgeInsetsDirectional.only(end: 3),
          ),
          _TransferSideAmount(transaction: transaction),
        ],
      ),
    );
  }
}

// In the currency of its own account, because the two sides can differ
class _TransferSideAmount extends StatelessWidget {
  const _TransferSideAmount({required this.transaction});
  final Transaction transaction;

  @override
  Widget build(BuildContext context) {
    final AllWallets allWallets = Provider.of<AllWallets>(context);
    final TransactionWallet? wallet =
        allWallets.indexedByPk[transaction.walletFk];
    final Color color = getTransactionAmountColor(context, transaction);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IncomeOutcomeArrow(
          isIncome: transaction.income,
          color: color,
          width: 15,
          iconSize: 24,
        ),
        TextFont(
          text: convertToMoney(
            allWallets,
            transaction.amount.abs(),
            decimals: wallet?.decimals ?? 2,
            currencyKey: wallet?.currency,
            addCurrencyName: wallet?.currency !=
                allWallets.indexedByPk[appStateSettings["selectedWalletPk"]]
                    ?.currency,
          ),
          fontSize: 16.5,
          textColor: color,
        ),
      ],
    );
  }
}
