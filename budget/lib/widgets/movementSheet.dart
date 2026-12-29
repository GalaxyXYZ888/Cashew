import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/pages/addTransactionPage.dart';
import 'package:budget/pages/addWalletPage.dart';
import 'package:budget/pages/settingsPage.dart';
import 'package:budget/struct/bankInbox.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/accountFilterChips.dart';
import 'package:budget/widgets/button.dart';
import 'package:budget/widgets/categoryIcon.dart';
import 'package:budget/widgets/framework/popupFramework.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/widgets/openBottomSheet.dart';
import 'package:budget/widgets/openPopup.dart';
import 'package:budget/widgets/openSnackbar.dart';
import 'package:budget/widgets/selectChips.dart';
import 'package:budget/widgets/slidingSelectorIncomeExpense.dart';
import 'package:budget/widgets/tappable.dart';
import 'package:budget/widgets/textInput.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:budget/widgets/transactionEntry/incomeAmountArrow.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

void _showError(Object error) {
  openSnackbar(SnackbarMessage(
    title: "Not saved",
    description: error.toString(),
    icon: appStateSettings["outlinedIcons"]
        ? Icons.warning_amber_outlined
        : Icons.warning_amber_rounded,
  ));
}

/// Amount with an arrow instead of a sign
class ArrowAmount extends StatelessWidget {
  const ArrowAmount({
    required this.amount,
    required this.currencyKey,
    required this.fontSize,
    super.key,
  });
  final double amount;
  final String? currencyKey;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final bool isIncome = amount > 0;
    final Color color =
        getColor(context, isIncome ? "incomeAmount" : "expenseAmount");
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IncomeOutcomeArrow(
          isIncome: isIncome,
          color: color,
          width: fontSize * 0.7,
          height: fontSize * 0.6,
          iconSize: fontSize * 1.4,
        ),
        SizedBox(width: 3),
        TextFont(
          text: convertToMoney(Provider.of<AllWallets>(context), amount.abs(),
              currencyKey: currencyKey, finalNumber: amount.abs()),
          fontSize: fontSize,
          fontWeight: FontWeight.bold,
          textColor: color,
        ),
      ],
    );
  }
}

class SheetLabel extends StatelessWidget {
  const SheetLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsetsDirectional.only(
            start: 20, end: 20, top: 12, bottom: 7),
        child: TextFont(
          text: text,
          fontSize: 14,
          maxLines: 5,
          textColor: getColor(context, "textLight"),
        ),
      );
}

class _CategoryChoice {
  const _CategoryChoice(this.category, [this.subCategory]) : isMore = false;
  const _CategoryChoice.more()
      : category = null,
        subCategory = null,
        isMore = true;
  final TransactionCategory? category;
  final TransactionCategory? subCategory;
  final bool isMore;

  bool isSame(TransactionCategory? category, TransactionCategory? sub) =>
      isMore == false &&
      this.category?.categoryPk == category?.categoryPk &&
      subCategory?.categoryPk == sub?.categoryPk;
}

/// The categories used most, and "More" for all of them
class CategoryChoiceChips extends StatefulWidget {
  const CategoryChoiceChips({
    required this.category,
    required this.subCategory,
    required this.onSelected,
    required this.isIncome,
    required this.isTransfer,
    super.key,
  });
  final TransactionCategory? category;
  final TransactionCategory? subCategory;
  final Function(TransactionCategory? category, TransactionCategory? sub)
      onSelected;
  final bool isIncome;
  // A transfer can go without a category
  final bool isTransfer;

  @override
  State<CategoryChoiceChips> createState() => _CategoryChoiceChipsState();
}

class _CategoryChoiceChipsState extends State<CategoryChoiceChips> {
  List<TransactionCategory> frequent = [];
  // Chosen with "More", so it stays there after choosing another one
  late _CategoryChoice? extra = widget.category == null
      ? null
      : _CategoryChoice(widget.category, widget.subCategory);

  @override
  void initState() {
    super.initState();
    database
        .getFrequentCategories(
            income: widget.isIncome, isTransfer: widget.isTransfer)
        .then((found) {
      if (mounted) setState(() => frequent = found);
    });
  }

  Future<void> selectFromAll() async {
    final MainAndSubcategory result = await selectCategorySequence(
      context,
      selectedCategory: widget.category,
      // The picker only closes when it has these
      setSelectedCategory: (_) {},
      selectedSubCategory: widget.subCategory,
      setSelectedSubCategory: (_) {},
      selectedIncomeInitial: widget.isTransfer ? null : widget.isIncome,
    );
    if (result.main == null || mounted == false) return;
    if (result.main!.categoryPk == balanceCorrectionCategoryPk) {
      widget.onSelected(null, null);
      return;
    }
    setState(() => extra = _CategoryChoice(result.main, result.sub));
    widget.onSelected(result.main, result.sub);
  }

  @override
  Widget build(BuildContext context) {
    final List<_CategoryChoice> choices = [
      if (widget.isTransfer) _CategoryChoice(null),
      if (extra != null) extra!,
      for (TransactionCategory category in frequent)
        if (extra?.isSame(category, null) != true) _CategoryChoice(category),
      _CategoryChoice.more(),
    ];
    return SelectChips<_CategoryChoice>(
      // The height is measured once, from the first chips
      key: ValueKey(choices.length),
      wrapped: true,
      allowMultipleSelected: false,
      extraHorizontalPadding: -5,
      items: choices,
      getSelected: (choice) =>
          choice.isSame(widget.category, widget.subCategory),
      onSelected: (choice) => choice.isMore
          ? selectFromAll()
          : widget.onSelected(choice.category, choice.subCategory),
      getLabel: (choice) => choice.isMore
          ? "More…"
          : choice.category == null
              ? "none".tr()
              : choice.subCategory == null
                  ? choice.category!.name
                  : choice.category!.name + " / " + choice.subCategory!.name,
      getCustomBorderColor: (choice) => choice.category == null
          ? null
          : chipBorderColor(
              context, (choice.subCategory ?? choice.category)!.colour),
    );
  }
}

/// Every account except [excludedWalletPk]
class AccountChoiceChips extends StatelessWidget {
  const AccountChoiceChips({
    required this.selected,
    required this.onSelected,
    required this.excludedWalletPk,
    super.key,
  });
  final TransactionWallet? selected;
  final Function(TransactionWallet wallet) onSelected;
  final String excludedWalletPk;

  @override
  Widget build(BuildContext context) {
    return SelectChips<TransactionWallet>(
      wrapped: true,
      allowMultipleSelected: false,
      extraHorizontalPadding: -5,
      items: Provider.of<AllWallets>(context)
          .list
          .where((wallet) => wallet.walletPk != excludedWalletPk)
          .toList(),
      getSelected: (wallet) => wallet.walletPk == selected?.walletPk,
      onSelected: onSelected,
      getLabel: (wallet) =>
          getWalletStringName(Provider.of<AllWallets>(context), wallet),
      getCustomBorderColor: (wallet) => chipBorderColor(context, wallet.colour),
    );
  }
}

/// The other account and the category of a transfer
class TransferChoices extends StatelessWidget {
  const TransferChoices({
    required this.wallet,
    required this.isIncome,
    required this.otherWallet,
    required this.onOtherWallet,
    required this.category,
    required this.subCategory,
    required this.onCategory,
    super.key,
  });
  final TransactionWallet wallet;
  final bool isIncome;
  final TransactionWallet? otherWallet;
  final Function(TransactionWallet wallet) onOtherWallet;
  final TransactionCategory? category;
  final TransactionCategory? subCategory;
  final Function(TransactionCategory? category, TransactionCategory? sub)
      onCategory;

  @override
  Widget build(BuildContext context) {
    final List<String> route = [wallet.name, otherWallet?.name ?? ""];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SheetLabel(isIncome ? "From which account?" : "To which account?"),
        AccountChoiceChips(
          selected: otherWallet,
          onSelected: onOtherWallet,
          excludedWalletPk: wallet.walletPk,
        ),
        if (otherWallet != null)
          Center(
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(
                  horizontal: 20, vertical: 5),
              child: TextFont(
                text: (isIncome ? route.reversed : route).join("  →  "),
                fontSize: 17,
                fontWeight: FontWeight.bold,
                textAlign: TextAlign.center,
                maxLines: 2,
              ),
            ),
          ),
        SheetLabel("Category (optional)"),
        CategoryChoiceChips(
          category: category,
          subCategory: subCategory,
          onSelected: onCategory,
          isIncome: isIncome,
          isTransfer: true,
        ),
      ],
    );
  }
}

// The sheet keeps its height when there is more in it, and the button would be
// below the screen
void showWholeSheet() {
  Future.delayed(Duration(milliseconds: 100), () {
    bottomSheetControllerGlobal.snapToExtent(double.infinity,
        duration: Duration(milliseconds: 300));
  });
}

/// Uses an entry that is there for [movement]. With another amount it asks which
/// one is right. Returns false when that was cancelled
Future<bool> linkMovementToEntry(BuildContext context, BankMovement movement,
    Transaction entry, String? currencyKey) async {
  bool? updateAmount = false;
  if ((entry.amount - movement.amount).abs() >= 0.005) {
    final AllWallets allWallets =
        Provider.of<AllWallets>(context, listen: false);
    String money(double amount) => convertToMoney(allWallets, amount.abs(),
        currencyKey: currencyKey, finalNumber: amount.abs());
    updateAmount = await openPopup<bool>(
      context,
      icon: appStateSettings["outlinedIcons"]
          ? Icons.price_change_outlined
          : Icons.price_change_rounded,
      title: "Different amount",
      description:
          "The bank says ${money(movement.amount)}, your entry says ${money(entry.amount)}. Use the amount of the bank for this entry and the next ones?",
      onCancelLabel: "Keep mine",
      onCancel: () => popRoute(context, false),
      onSubmitLabel: "Use ${money(movement.amount)}",
      onSubmit: () => popRoute(context, true),
    );
    if (updateAmount == null) return false;
  }
  await database.linkBankMovement(movement, entry.transactionPk,
      updateAmount: updateAmount);
  return true;
}

String subscriptionTag(SubscriptionMatch match) =>
    (match.entry.type == TransactionSpecialType.subscription
        ? "Subscription"
        : "Repeating") +
    // Only the amount is the same, so it can be something else
    (match.isFromLastTime ? "" : "?");

/// What to do with a movement of the bank: nothing is saved before Approve
class IncomingMovementSheet extends StatefulWidget {
  const IncomingMovementSheet({
    required this.movement,
    required this.wallet,
    required this.suggestion,
    required this.isPossibleDuplicate,
    this.subscription,
    super.key,
  });
  final BankMovement movement;
  final TransactionWallet wallet;
  final CategorySuggestion? suggestion;
  final bool isPossibleDuplicate;
  final SubscriptionMatch? subscription;

  @override
  State<IncomingMovementSheet> createState() => _IncomingMovementSheetState();
}

class _IncomingMovementSheetState extends State<IncomingMovementSheet> {
  late final BankMovement movement = widget.movement;
  late final bool isIncome = movement.amount > 0;
  late String name = displayBankName(movement.rawName);
  late DateTime date = entryDateOfMovement(movement);
  bool isTransfer = false;
  bool isSaving = false;

  late TransactionCategory? category = widget.suggestion?.category;
  late TransactionCategory? subCategory = widget.suggestion?.subCategory;

  TransactionWallet? otherWallet;
  TransactionCategory? transferCategory;
  TransactionCategory? transferSubCategory;

  // An action that returns false was cancelled
  Future<void> save(Future<Object?> Function() action, String message) async {
    if (isSaving) return;
    setState(() => isSaving = true);
    try {
      if (await action() == false) {
        if (mounted) setState(() => isSaving = false);
        return;
      }
      savingHapticFeedback();
      if (mounted) popRoute(context);
      openSnackbar(SnackbarMessage(
        title: message,
        description: name,
        icon: appStateSettings["outlinedIcons"]
            ? Icons.check_circle_outlined
            : Icons.check_circle_rounded,
      ));
    } catch (e) {
      _showError(e);
      if (mounted) setState(() => isSaving = false);
    }
  }

  Transaction buildEntry() => Transaction(
        transactionPk: uuid.v4(),
        name: name.trim(),
        amount: movement.amount,
        note: "",
        categoryFk: category?.categoryPk ?? balanceCorrectionCategoryPk,
        subCategoryFk: subCategory?.categoryPk,
        walletFk: widget.wallet.walletPk,
        dateCreated: date,
        income: isIncome,
        paid: true,
        skipPaid: false,
        isTransfer: false,
      );

  Future<void> approve() async {
    if (isTransfer == false) {
      return save(
          () => database.approveBankMovement(
              movement, buildEntry(), widget.wallet.walletPk),
          "Approved");
    }
    final AllWallets allWallets =
        Provider.of<AllWallets>(context, listen: false);
    return save(() async {
      await initializeBalanceCorrectionCategory();
      final both = buildTransferSides(
        buildEntry(),
        allWallets: allWallets,
        otherWallet: otherWallet!,
        transferNote: "transferred-balance".tr(),
        category: transferCategory,
        subCategory: transferSubCategory,
      );
      await database.approveBankMovement(
          movement, both.side, widget.wallet.walletPk,
          otherSide: both.otherSide);
      return true;
    }, "Transfer approved");
  }

  Future<void> openAllDetails() async {
    await pushRoute(
      context,
      AddTransactionPage(
        routesToPopAfterDelete: RoutesToPopAfterDelete.None,
        startInitialAddTransactionSequence: false,
        bankMovement: movement,
        selectedAmount: movement.amount,
        selectedIncome: isIncome,
        selectedTitle: name.trim(),
        selectedCategory: category,
        selectedSubCategory: subCategory,
        selectedWallet: widget.wallet,
        selectedDate: date,
      ),
    );
    final bool isWaiting = await database.isMovementWaiting(movement);
    if (isWaiting == false && mounted) popRoute(context);
  }

  Future<void> openAlreadyAdded() async {
    final List<Transaction> entries =
        await database.getEntriesLikeMovement(movement);
    if (mounted == false) return;
    final dynamic chosen = await openBottomSheet(
      context,
      PopupFramework(
        title: "Already added",
        subtitle: entries.isEmpty
            ? "There is no entry in ${widget.wallet.name} with this amount within a month of this date."
            : "Tap the entry that is this movement. Nothing new is created and the date of the entry doesn't change.",
        child: Column(
          children: [
            for (Transaction entry in entries)
              Padding(
                padding: const EdgeInsetsDirectional.only(top: 8),
                child: _ExistingEntry(
                    entry: entry, currencyKey: widget.wallet.currency),
              ),
          ],
        ),
      ),
    );
    if (chosen is Transaction) await link(chosen);
  }

  Future<void> link(Transaction entry) => save(
      () =>
          linkMovementToEntry(context, movement, entry, widget.wallet.currency),
      "Linked");

  @override
  Widget build(BuildContext context) {
    final bool canApprove = isSaving == false &&
        (isTransfer ? otherWallet != null : category != null);
    return PopupFramework(
      hasPadding: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 20),
            child: Row(
              children: [
                Icon(
                  appStateSettings["outlinedIcons"]
                      ? Icons.lock_outlined
                      : Icons.lock_rounded,
                  size: 16,
                  color: getColor(context, "textLight"),
                ),
                SizedBox(width: 6),
                Expanded(
                  child: TextFont(
                    text: widget.wallet.name,
                    fontSize: 16,
                    maxLines: 2,
                    textColor: getColor(context, "textLight"),
                  ),
                ),
                SizedBox(width: 10),
                ArrowAmount(
                  amount: movement.amount,
                  currencyKey: widget.wallet.currency,
                  fontSize: 25,
                ),
              ],
            ),
          ),
          SizedBox(height: 13),
          if (widget.subscription != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(
                  start: 18, end: 18, bottom: 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFont(
                    text: widget.subscription!.isFromLastTime
                        ? "This is already in the app, on the day it was paid:"
                        : "Is this it? It is already in the app, on the day it was paid:",
                    fontSize: 14,
                    maxLines: 3,
                    textColor: getColor(context, "textLight"),
                  ),
                  SizedBox(height: 7),
                  _ExistingEntry(
                    entry: widget.subscription!.entry,
                    currencyKey: widget.wallet.currency,
                    onTap: () => link(widget.subscription!.entry),
                  ),
                  SizedBox(height: 9),
                  Button(
                    label: "Link",
                    onTap: () => link(widget.subscription!.entry),
                    disabled: isSaving,
                    expandedLayout: true,
                  ),
                  SizedBox(height: 12),
                  TextFont(
                    text: "Or add it as something new:",
                    fontSize: 14,
                    textColor: getColor(context, "textLight"),
                  ),
                ],
              ),
            )
          else if (widget.isPossibleDuplicate)
            Padding(
              padding: const EdgeInsetsDirectional.only(
                  start: 18, end: 18, bottom: 13),
              child: Tappable(
                onTap: openAlreadyAdded,
                borderRadius: 13,
                color: getColor(context, "warningOrange").withOpacity(0.13),
                child: Padding(
                  padding: const EdgeInsetsDirectional.symmetric(
                      horizontal: 14, vertical: 11),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextFont(
                          text:
                              "Possible duplicate: there is an entry with this amount around this date. Tap to see it.",
                          fontSize: 14,
                          maxLines: 4,
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded),
                    ],
                  ),
                ),
              ),
            ),
          SlidingSelectorIncomeExpense(
            useHorizontalPaddingConstrained: false,
            customPadding: EdgeInsetsDirectional.symmetric(horizontal: 18),
            options: [isIncome ? "income" : "expense", "transfer"],
            onSelected: (index) {
              setState(() => isTransfer = index == 2);
              showWholeSheet();
            },
          ),
          SizedBox(height: 10),
          TextInput(
            labelText: "name".tr(),
            initialValue: name,
            icon: appStateSettings["outlinedIcons"]
                ? Icons.title_outlined
                : Icons.title_rounded,
            onChanged: (text) => name = text,
          ),
          DateButton(
            internalPadding: EdgeInsetsDirectional.only(
                start: 20, end: 18, top: 6, bottom: 0),
            initialSelectedDate: date,
            initialSelectedTime: TimeOfDay.fromDateTime(date),
            setSelectedDate: (picked) =>
                date = picked.copyWith(hour: date.hour, minute: date.minute),
            setSelectedTime: (time) =>
                date = date.copyWith(hour: time.hour, minute: time.minute),
          ),
          if (isTransfer)
            TransferChoices(
              wallet: widget.wallet,
              isIncome: isIncome,
              otherWallet: otherWallet,
              onOtherWallet: (wallet) {
                setState(() => otherWallet = wallet);
                showWholeSheet();
              },
              category: transferCategory,
              subCategory: transferSubCategory,
              onCategory: (category, sub) {
                setState(() {
                  transferCategory = category;
                  transferSubCategory = sub;
                });
                showWholeSheet();
              },
            )
          else ...[
            SheetLabel(widget.suggestion == null
                ? "Category"
                : widget.suggestion!.isFromLastTime
                    ? "Category (suggested: same as last time)"
                    : "Category (suggested from your titles)"),
            CategoryChoiceChips(
              key: ValueKey("normal"),
              category: category,
              subCategory: subCategory,
              onSelected: (category, sub) => setState(() {
                this.category = category;
                subCategory = sub;
              }),
              isIncome: isIncome,
              isTransfer: false,
            ),
          ],
          SheetLabel("Bank text: " + movement.rawName.trim()),
          Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 18),
            child: Column(
              children: [
                Button(
                  label: isTransfer
                      ? otherWallet == null
                          ? "Choose an account"
                          : "Approve transfer"
                      : category == null
                          ? "Choose a category"
                          : "Approve",
                  onTap: approve,
                  disabled: canApprove == false,
                  expandedLayout: true,
                  // Then "Link" is the main one
                  color: widget.subscription == null
                      ? null
                      : Theme.of(context).colorScheme.secondaryContainer,
                  textColor: widget.subscription == null
                      ? null
                      : Theme.of(context).colorScheme.onSecondaryContainer,
                ),
                SizedBox(height: 9),
                Row(
                  children: [
                    for (final (int index, (String label, VoidCallback onTap))
                        in [
                      if (isTransfer == false) ("All details", openAllDetails),
                      ("Already added", openAlreadyAdded),
                      (
                        "Ignore",
                        () => save(() => database.ignoreBankMovement(movement),
                            "Ignored")
                      ),
                    ].indexed) ...[
                      if (index > 0) SizedBox(width: 9),
                      Expanded(
                        child: Button(
                          label: label,
                          onTap: onTap,
                          fontSize: 13,
                          padding: EdgeInsetsDirectional.symmetric(
                              horizontal: 6, vertical: 12),
                          color:
                              Theme.of(context).colorScheme.secondaryContainer,
                          textColor: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ExistingEntry extends StatelessWidget {
  const _ExistingEntry(
      {required this.entry, required this.currencyKey, this.onTap});
  final Transaction entry;
  final String? currencyKey;
  // Otherwise the sheet closes with the entry
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tappable(
      color: getColor(context, "lightDarkAccentHeavyLight"),
      borderRadius: 15,
      onTap: onTap ?? () => popRoute(context, entry),
      child: Padding(
        padding:
            const EdgeInsetsDirectional.symmetric(horizontal: 13, vertical: 10),
        child: Row(
          children: [
            IgnorePointer(
              child: CategoryIcon(
                categoryPk: entry.categoryFk,
                size: 27,
                sizePadding: 20,
                margin: EdgeInsetsDirectional.zero,
                borderRadius: 100,
              ),
            ),
            SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (entry.name.trim() != "")
                    TextFont(text: entry.name, fontSize: 16, maxLines: 2),
                  TextFont(
                    text: getWordedDateShortMore(entry.dateCreated,
                        includeYear:
                            entry.dateCreated.year != DateTime.now().year),
                    fontSize: 13,
                    textColor: getColor(context, "textLight"),
                  ),
                ],
              ),
            ),
            SizedBox(width: 8),
            ArrowAmount(
                amount: entry.amount, currencyKey: currencyKey, fontSize: 16),
          ],
        ),
      ),
    );
  }
}

/// Turns a saved expense or income into a transfer. Returns true when it did
class TurnIntoTransferSheet extends StatefulWidget {
  const TurnIntoTransferSheet({
    required this.entry,
    required this.wallet,
    super.key,
  });
  final Transaction entry;
  final TransactionWallet wallet;

  @override
  State<TurnIntoTransferSheet> createState() => _TurnIntoTransferSheetState();
}

class _TurnIntoTransferSheetState extends State<TurnIntoTransferSheet> {
  TransactionWallet? otherWallet;
  TransactionCategory? category;
  TransactionCategory? subCategory;
  bool isSaving = false;

  Future<void> save() async {
    if (isSaving) return;
    setState(() => isSaving = true);
    final AllWallets allWallets =
        Provider.of<AllWallets>(context, listen: false);
    try {
      await initializeBalanceCorrectionCategory();
      final both = buildTransferSides(
        widget.entry,
        allWallets: allWallets,
        otherWallet: otherWallet!,
        transferNote: "transferred-balance".tr(),
        category: category,
        subCategory: subCategory,
      );
      await database.saveTransferSides(both.side, both.otherSide);
      savingHapticFeedback();
      if (mounted) popRoute(context, true);
    } catch (e) {
      _showError(e);
      if (mounted) setState(() => isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopupFramework(
      title: "Turn into transfer",
      subtitle:
          "This entry becomes a transfer. It stops counting as ${widget.entry.income ? "income" : "an expense"}.",
      hasPadding: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: ArrowAmount(
              amount: widget.entry.amount,
              currencyKey: widget.wallet.currency,
              fontSize: 25,
            ),
          ),
          TransferChoices(
            wallet: widget.wallet,
            isIncome: widget.entry.income,
            otherWallet: otherWallet,
            onOtherWallet: (wallet) {
              setState(() => otherWallet = wallet);
              showWholeSheet();
            },
            category: category,
            subCategory: subCategory,
            onCategory: (category, sub) {
              setState(() {
                this.category = category;
                subCategory = sub;
              });
              showWholeSheet();
            },
          ),
          Padding(
            padding:
                const EdgeInsetsDirectional.only(start: 18, end: 18, top: 10),
            child: Button(
              label:
                  otherWallet == null ? "Choose an account" : "Save transfer",
              onTap: save,
              disabled: otherWallet == null || isSaving,
              expandedLayout: true,
            ),
          ),
        ],
      ),
    );
  }
}
