import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/pages/addTransactionPage.dart';
import 'package:budget/pages/bankPage.dart';
import 'package:budget/struct/bankInbox.dart';
import 'package:budget/struct/bankSync.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/widgets/bankBalance.dart';
import 'package:budget/widgets/button.dart';
import 'package:budget/widgets/categoryIcon.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/widgets/movementSheet.dart';
import 'package:budget/widgets/noResults.dart';
import 'package:budget/widgets/openBottomSheet.dart';
import 'package:budget/widgets/openPopup.dart';
import 'package:budget/widgets/openSnackbar.dart';
import 'package:budget/widgets/slidingSelectorIncomeExpense.dart';
import 'package:budget/widgets/tappable.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:budget/widgets/transactionEntry/transactionLabel.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// The movements of the bank: the ones waiting, and what was done with the rest
class IncomingPage extends StatefulWidget {
  const IncomingPage({super.key});

  @override
  State<IncomingPage> createState() => _IncomingPageState();
}

class _IncomingPageState extends State<IncomingPage> {
  final Stream<List<BankMovementEntry>> movements =
      database.watchBankMovements();
  final Stream<Set<String>> possibleDuplicates =
      database.watchPossibleDuplicates();
  final Stream<Map<String, SubscriptionMatch>> subscriptions =
      database.watchSubscriptionMatches();
  bool showHandled = false;
  List<TransactionAssociatedTitle> titles = [];
  Map<String, TransactionCategory> categories = {};

  @override
  void initState() {
    super.initState();
    Future(() async {
      final List<TransactionAssociatedTitle> titles =
          await database.select(database.associatedTitles).get();
      final List<TransactionCategory> categories =
          await database.select(database.categories).get();
      if (mounted)
        setState(() {
          this.titles = titles;
          this.categories = {
            for (TransactionCategory c in categories) c.categoryPk: c
          };
        });
    });
  }

  @override
  Widget build(BuildContext context) {
    return PageFramework(
      title: "Incoming",
      dragDownToDismiss: true,
      // Pulling down updates instead
      dragDownToDismissEnabled: false,
      onPullDownToRefresh: () => bankSync.sync(),
      getPullDownText: () => bankSync.account?.lastSync == null
          ? "Update"
          : "Updated ${getTimeAgo(bankSync.account!.lastSync!).toLowerCase()}",
      actions: [
        IconButton(
          tooltip: bankShownName,
          padding: EdgeInsetsDirectional.all(15),
          onPressed: () => pushRoute(context, BankPage()),
          icon: Icon(Icons.account_balance_rounded),
        ),
      ],
      slivers: [
        SliverToBoxAdapter(child: BankStatusLine()),
        SliverToBoxAdapter(child: BankComparisonCard()),
        StreamBuilder<List<BankMovementEntry>>(
          stream: movements,
          builder: (context, snapshot) {
            if (snapshot.hasData == false)
              return SliverToBoxAdapter(child: SizedBox.shrink());
            return StreamBuilder<Set<String>>(
              stream: possibleDuplicates,
              builder: (context, duplicates) =>
                  StreamBuilder<Map<String, SubscriptionMatch>>(
                stream: subscriptions,
                builder: (context, subscriptions) => buildList(
                    context,
                    snapshot.data!,
                    duplicates.data ?? {},
                    subscriptions.data ?? {}),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget buildList(BuildContext context, List<BankMovementEntry> all,
      Set<String> duplicates, Map<String, SubscriptionMatch> subscriptions) {
    final List<BankMovementEntry> waiting =
        all.where((entry) => entry.isWaiting).toList();
    final List<BankMovementEntry> handled = all
        .where((entry) => entry.isWaiting == false)
        .toList()
      ..sort((a, b) => (b.movement.dateHandled ?? DateTime(0))
          .compareTo(a.movement.dateHandled ?? DateTime(0)));
    final List<BankMovementEntry> shown = showHandled ? handled : waiting;
    final CategorySuggester suggester =
        CategorySuggester(entries: all, titles: titles, categories: categories);

    return SliverList.builder(
      itemCount: shown.isEmpty ? 2 : shown.length + 1,
      itemBuilder: (context, index) {
        if (index == 0)
          return Padding(
            padding: const EdgeInsetsDirectional.only(bottom: 8),
            child: SlidingSelectorIncomeExpense(
              // The number changes, the tab doesn't
              initialIndex: showHandled ? 1 : 0,
              options: [
                waiting.isEmpty ? "Waiting" : "Waiting · ${waiting.length}",
                "Handled"
              ],
              onSelected: (index) => setState(() => showHandled = index == 2),
            ),
          );
        if (shown.isEmpty)
          return NoResults(
              message: showHandled
                  ? "Nothing handled yet."
                  : "Nothing is waiting. New movements of the bank appear here.");
        final BankMovementEntry entry = shown[index - 1];
        final DateTime day = entry.movement.bookingDate;
        final bool isNewDay = showHandled == false &&
            (index == 1 ||
                shown[index - 2].movement.bookingDate.justDay() !=
                    day.justDay());
        return Padding(
          padding: EdgeInsetsDirectional.symmetric(
              horizontal: getHorizontalPaddingConstrained(context) + 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isNewDay)
                Padding(
                  padding: const EdgeInsetsDirectional.only(
                      start: 6, top: 10, bottom: 3),
                  child: TextFont(
                    text: getWordedDate(day,
                        includeMonthDate: true,
                        includeYearIfNotCurrentYear: true),
                    fontSize: 14,
                    textColor: getColor(context, "textLight"),
                  ),
                ),
              Padding(
                padding: const EdgeInsetsDirectional.symmetric(vertical: 4),
                child: showHandled
                    ? _HandledMovement(entry: entry)
                    : _WaitingMovement(
                        entry: entry,
                        suggestion: suggester.suggest(entry.movement),
                        isPossibleDuplicate:
                            duplicates.contains(entry.movement.bankMovementPk),
                        subscription:
                            subscriptions[entry.movement.bankMovementPk],
                        subscriptionCategory: categories[
                            subscriptions[entry.movement.bankMovementPk]
                                ?.entry
                                .categoryFk],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MovementCard extends StatelessWidget {
  const _MovementCard({
    required this.entry,
    required this.name,
    required this.details,
    required this.onTap,
    this.category,
    this.icon,
    this.tag,
    this.isWarning = true,
    this.isFaded = false,
    this.trailing,
  });
  final BankMovementEntry entry;
  final String name;
  final String details;
  final VoidCallback? onTap;
  // Without a category there is an icon
  final TransactionCategory? category;
  final IconData? icon;
  final String? tag;
  final bool isWarning;
  final bool isFaded;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Tappable(
      color: getColor(context, "lightDarkAccentHeavyLight"),
      borderRadius: 15,
      onTap: onTap,
      child: Padding(
        padding:
            const EdgeInsetsDirectional.symmetric(horizontal: 13, vertical: 12),
        child: Row(
          children: [
            Opacity(
              opacity: isFaded ? 0.5 : 1,
              child: category != null
                  ? IgnorePointer(
                      child: CategoryIcon(
                        key: ValueKey(category!.categoryPk),
                        category: category,
                        size: 27,
                        sizePadding: 20,
                        margin: EdgeInsetsDirectional.zero,
                        borderRadius: 100,
                      ),
                    )
                  : Container(
                      width: 47,
                      height: 47,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Theme.of(context).colorScheme.secondaryContainer,
                      ),
                      child: Icon(icon,
                          color: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer),
                    ),
            ),
            SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFont(
                    text: name,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    maxLines: 2,
                    textColor: isFaded ? getColor(context, "textLight") : null,
                  ),
                  SizedBox(height: 2),
                  TextFont(
                    text: details,
                    fontSize: 13,
                    maxLines: 2,
                    textColor: getColor(context, "textLight"),
                  ),
                  if (tag != null)
                    Container(
                      margin: EdgeInsetsDirectional.only(top: 4),
                      padding: EdgeInsetsDirectional.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: isWarning
                            ? getColor(context, "warningOrange")
                                .withOpacity(0.17)
                            : Theme.of(context).colorScheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: TextFont(text: tag!, fontSize: 12),
                    ),
                ],
              ),
            ),
            SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Opacity(
                  opacity: isFaded ? 0.5 : 1,
                  child: ArrowAmount(
                    amount: entry.movement.amount,
                    currencyKey: entry.movement.currency.toLowerCase(),
                    fontSize: 17,
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _WaitingMovement extends StatelessWidget {
  const _WaitingMovement({
    required this.entry,
    required this.suggestion,
    required this.isPossibleDuplicate,
    required this.subscription,
    required this.subscriptionCategory,
  });
  final BankMovementEntry entry;
  final CategorySuggestion? suggestion;
  final bool isPossibleDuplicate;
  final SubscriptionMatch? subscription;
  final TransactionCategory? subscriptionCategory;

  Future<void> link(BuildContext context) async {
    try {
      final bool isLinked = await linkMovementToEntry(context, entry.movement,
          subscription!.entry, entry.movement.currency.toLowerCase());
      if (isLinked)
        openSnackbar(SnackbarMessage(
          title: "Linked",
          description: getTransactionLabelSync(
              subscription!.entry, subscriptionCategory),
          icon: Icons.check_circle_rounded,
        ));
    } catch (e) {
      openSnackbar(SnackbarMessage(
        title: "Not saved",
        description: e.toString(),
        icon: Icons.warning_amber_rounded,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final TransactionCategory? category =
        subscriptionCategory ?? suggestion?.subCategory ?? suggestion?.category;
    return _MovementCard(
      entry: entry,
      name: displayBankName(entry.movement.rawName),
      category: category,
      icon: Icons.question_mark_rounded,
      details: subscription != null
          ? getTransactionLabelSync(subscription!.entry, subscriptionCategory) +
              ", " +
              getWordedDateShort(subscription!.entry.dateCreated,
                  showTodayTomorrow: false)
          : category == null
              ? "Tap to choose"
              : "Suggested: " + category.name,
      tag: subscription != null
          ? subscriptionTag(subscription!)
          : isPossibleDuplicate
              ? "Possible duplicate"
              : null,
      isWarning: subscription == null,
      trailing: subscription == null
          ? null
          : _CardButton(label: "Link", onTap: () => link(context)),
      onTap: () {
        final TransactionWallet? wallet =
            Provider.of<AllWallets>(context, listen: false)
                .indexedByPk[entry.account?.walletFk];
        if (wallet == null) {
          openSnackbar(SnackbarMessage(
            title: "The account was deleted",
            description: "Choose the account of this bank first.",
            icon: Icons.warning_amber_rounded,
          ));
          return;
        }
        openBottomSheet(
          context,
          IncomingMovementSheet(
            movement: entry.movement,
            wallet: wallet,
            suggestion: suggestion,
            isPossibleDuplicate: isPossibleDuplicate,
            subscription: subscription,
          ),
          fullSnap: true,
        );
      },
    );
  }
}

class _HandledMovement extends StatelessWidget {
  const _HandledMovement({required this.entry});
  final BankMovementEntry entry;

  String getDetails(BuildContext context) {
    if (entry.movement.status == BankMovementStatus.ignored) return "Ignored";
    final Transaction? transaction = entry.transaction;
    if (transaction == null) return "You deleted the entry";
    if (entry.movement.isLinkedToExisting) return "Linked to your own entry";
    if (transaction.isTransfer == false)
      return "Approved: " + (entry.subCategory ?? entry.category)!.name;
    final Map<String, TransactionWallet> wallets =
        Provider.of<AllWallets>(context).indexedByPk;
    final String? own = wallets[transaction.walletFk]?.name;
    final String? other = wallets[entry.otherSide?.walletFk]?.name;
    if (own == null || other == null) return "transfer".tr();
    return transaction.income ? "$other → $own" : "$own → $other";
  }

  @override
  Widget build(BuildContext context) {
    final Transaction? transaction = entry.transaction;
    final bool isIgnored = entry.movement.status == BankMovementStatus.ignored;
    final String name = transaction?.name.trim() ?? "";
    return _MovementCard(
      entry: entry,
      name: name == "" ? displayBankName(entry.movement.rawName) : name,
      category: transaction == null || transaction.isTransfer
          ? null
          : entry.subCategory ?? entry.category,
      icon: isIgnored
          ? Icons.block_rounded
          : transaction == null
              ? Icons.delete_rounded
              : Icons.compare_arrows_rounded,
      details: getDetails(context),
      isFaded: transaction == null,
      onTap: transaction == null
          ? null
          : () => pushRoute(
                context,
                AddTransactionPage(
                  transaction: transaction,
                  routesToPopAfterDelete: RoutesToPopAfterDelete.One,
                ),
              ),
      trailing: entry.canRestore == false
          ? null
          : _CardButton(
              label: "restore".tr(),
              onTap: () async {
                await database.restoreBankMovement(entry);
                openSnackbar(SnackbarMessage(
                  title: "Back in the inbox",
                  description: displayBankName(entry.movement.rawName),
                  icon: Icons.undo_rounded,
                ));
              },
            ),
    );
  }
}

class _CardButton extends StatelessWidget {
  const _CardButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsetsDirectional.only(top: 5),
        child: Button(
          label: label,
          fontSize: 13,
          padding: EdgeInsetsDirectional.symmetric(horizontal: 13, vertical: 7),
          color: Theme.of(context).colorScheme.secondaryContainer,
          textColor: Theme.of(context).colorScheme.onSecondaryContainer,
          onTap: onTap,
        ),
      );
}
