import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/struct/bankInbox.dart';
import 'package:budget/struct/bankSync.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/widgets/openBottomSheet.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:budget/widgets/transactionEntry/transactionLabel.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Compares the account of the app with the balance of the bank. There is
/// nothing to compare without a balance in the same currency
class BankComparisonBuilder extends StatelessWidget {
  const BankComparisonBuilder({required this.builder, super.key});
  final Widget Function(BuildContext context, BankBalance? balance,
      BankComparison? comparison) builder;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: bankSync,
      builder: (context, _) {
        final BankBalance? balance = bankSync.balance;
        final BankAccount? account = bankSync.account;
        final TransactionWallet? wallet =
            Provider.of<AllWallets>(context).indexedByPk[account?.walletFk];
        if (balance == null ||
            wallet == null ||
            wallet.currency?.toLowerCase() != balance.currency.toLowerCase())
          return builder(context, null, null);
        return _Comparison(
          key: ValueKey((account!.bankAccountPk, account.walletFk)),
          account: account,
          builder: (context, comparison) =>
              builder(context, balance, comparison),
        );
      },
    );
  }
}

class _Comparison extends StatefulWidget {
  const _Comparison({required this.account, required this.builder, super.key});
  final BankAccount account;
  final Widget Function(BuildContext context, BankComparison? comparison)
      builder;

  @override
  State<_Comparison> createState() => _ComparisonState();
}

class _ComparisonState extends State<_Comparison> {
  late final Stream<BankComparison> comparison =
      database.watchBankComparison(widget.account);

  @override
  Widget build(BuildContext context) => StreamBuilder<BankComparison>(
        stream: comparison,
        builder: (context, snapshot) => widget.builder(context, snapshot.data),
      );
}

String _money(BuildContext context, double amount, String currency) =>
    convertToMoney(Provider.of<AllWallets>(context), amount,
        currencyKey: currency.toLowerCase(), finalNumber: amount);

/// The line in the box of an account on the home page: a check when the bank
/// has the same, otherwise what the bank has. [otherwise] for other accounts,
/// and when the balance isn't recent
class AccountBankLine extends StatelessWidget {
  const AccountBankLine(
      {required this.walletPk, required this.otherwise, super.key});
  final String walletPk;
  final Widget otherwise;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: bankSync,
      builder: (context, _) {
        if (bankSync.account?.walletFk != walletPk ||
            bankSync.hasRecentBalance == false) return otherwise;
        return BankComparisonBuilder(
          builder: (context, balance, comparison) {
            if (balance == null || comparison == null) return otherwise;
            if (comparison.explain(balance.amount) == null)
              return TextFont(
                text: "$bankShownName "
                    "${_money(context, balance.amount, balance.currency)}",
                fontSize: 14,
                textColor: getColor(context, "warningOrange"),
              );
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_rounded,
                    size: 14, color: getColor(context, "incomeAmount")),
                SizedBox(width: 3),
                TextFont(
                  text: bankShownName,
                  fontSize: 14,
                  textColor: getColor(context, "black").withOpacity(0.65),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// The whole calculation, on the Incoming page
class BankComparisonCard extends StatelessWidget {
  const BankComparisonCard({super.key});

  @override
  Widget build(BuildContext context) {
    return BankComparisonBuilder(
      builder: (context, balance, comparison) {
        final Widget? content = balance == null || comparison == null
            ? buildError(context)
            : buildComparison(context, balance, comparison);
        if (content == null) return SizedBox.shrink();
        return Padding(
          padding: EdgeInsetsDirectional.only(
              start: getHorizontalPaddingConstrained(context) + 13,
              end: getHorizontalPaddingConstrained(context) + 13,
              bottom: 10),
          child: Container(
            decoration: BoxDecoration(
              color: getColor(context, "lightDarkAccentHeavyLight"),
              borderRadius: BorderRadius.circular(15),
            ),
            padding: const EdgeInsetsDirectional.symmetric(
                horizontal: 16, vertical: 11),
            child: content,
          ),
        );
      },
    );
  }

  Widget? buildError(BuildContext context) =>
      bankSync.balanceError == null || bankSync.state != BankState.connected
          ? null
          : TextFont(
              text: "No balance of $bankShownName: ${bankSync.balanceError}",
              fontSize: 14,
              maxLines: 4,
              textColor: getColor(context, "textLight"),
            );

  Widget buildComparison(
      BuildContext context, BankBalance balance, BankComparison comparison) {
    final String account = Provider.of<AllWallets>(context)
            .indexedByPk[bankSync.account!.walletFk]
            ?.name ??
        "";
    final double difference = comparison.difference(balance.amount);
    // An old balance doesn't fit the movements that came after it
    final bool isRecent = bankSync.hasRecentBalance;
    final List<Transaction>? explained =
        isRecent ? comparison.explain(balance.amount) : null;
    String signed(double amount) =>
        (amount < 0 ? "−" : "+") +
        _money(context, amount.abs(), balance.currency);
    return Column(
      children: [
        _Line(account, _money(context, comparison.appTotal, balance.currency)),
        if (comparison.numberWaiting > 0)
          _Line("Waiting here (${comparison.numberWaiting})",
              signed(comparison.waitingTotal)),
        for (Transaction entry in explained ?? [])
          _Line(
              getTransactionLabelSync(entry, null) +
                  (comparison.toLink.contains(entry.transactionPk)
                      ? ", to link below"
                      : ", not at the bank yet"),
              signed(-entry.amount)),
        _Line(
            bankShownName +
                (balance.isAvailable ? " (available)" : "") +
                (isRecent
                    ? ""
                    : " on ${getWordedDateShort(balance.time, showTodayTomorrow: false)}, "
                        "${getWordedTime(context.locale.toString(), balance.time)}"),
            _money(context, balance.amount, balance.currency)),
        SizedBox(height: 5),
        Row(
          children: [
            Icon(
              explained != null
                  ? Icons.check_circle_rounded
                  : Icons.error_outline_rounded,
              size: 17,
              color: getColor(context,
                  explained != null ? "incomeAmount" : "warningOrange"),
            ),
            SizedBox(width: 6),
            Expanded(
              child: TextFont(
                text: isRecent == false
                    ? "No newer balance yet. "
                        "${bankSync.balanceError ?? "It comes with a next update."}"
                    : explained != null
                        ? "Matches the bank"
                        : "$account is ${_money(context, difference.abs(), balance.currency)} "
                            "${difference > 0 ? "below" : "above"} the bank",
                fontSize: 14,
                fontWeight: FontWeight.bold,
                maxLines: 4,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.amount);
  final String label;
  final String amount;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsetsDirectional.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(
              child: TextFont(
                text: label,
                fontSize: 14,
                maxLines: 2,
                textColor: getColor(context, "textLight"),
              ),
            ),
            SizedBox(width: 10),
            TextFont(text: amount, fontSize: 14),
          ],
        ),
      );
}
