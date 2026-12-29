import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/widgets/countNumber.dart';
import 'package:budget/widgets/openContainerNavigation.dart';
import 'package:budget/widgets/tappable.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:budget/widgets/transactionEntry/incomeAmountArrow.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// A home page card with one or more totals next to each other. Tapping it
/// anywhere opens [openPage].
class AmountSummaryCard extends StatelessWidget {
  const AmountSummaryCard({
    required this.openPage,
    required this.summaries,
    super.key,
  });
  final Widget openPage;
  final List<AmountSummary> summaries;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration:
          BoxDecoration(boxShadow: boxShadowCheck(boxShadowGeneral(context))),
      child: OpenContainerNavigation(
        closedColor: getColor(context, "lightDarkAccentHeavyLight"),
        openPage: openPage,
        borderRadius: 15,
        button: (openContainer) {
          return Tappable(
            color: getColor(context, "lightDarkAccentHeavyLight"),
            onTap: () => openContainer(),
            child: Row(
              children: [
                for (int i = 0; i < summaries.length; i++) ...[
                  if (i > 0)
                    Container(
                      width: 1.5,
                      height: 90,
                      color: getColor(context, "dividerColor"),
                    ),
                  Expanded(child: summaries[i]),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The title, amount, number of transactions and period of one total
class AmountSummary extends StatelessWidget {
  const AmountSummary({
    required this.label,
    required this.period,
    required this.totalWithCountStream,
    required this.textColor,
    this.getTextColor,
    this.isIncome,
    this.currencyKey,
    this.onLongPress,
    super.key,
  });
  final String label;
  final String period;
  final Stream<TotalWithCount?> totalWithCountStream;
  final Color textColor;
  final Color Function(double)? getTextColor;
  // When set, there is an arrow in front of the title and the amount has no sign
  final bool? isIncome;
  final String? currencyKey;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: onLongPress == null
          ? null
          : () {
              Feedback.forLongPress(context);
              onLongPress!();
            },
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(
            horizontal: 20, vertical: 18),
        child: StreamBuilder<TotalWithCount?>(
          stream: totalWithCountStream,
          builder: (context, snapshot) {
            final double total = snapshot.data?.total ?? 0;
            final double amount = isIncome == null ? total : total.abs();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (isIncome != null)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 5),
                        child: IncomeOutcomeArrow(
                          isIncome: isIncome!,
                          width: 12,
                          height: 10,
                          iconSize: 26,
                        ),
                      ),
                    Expanded(
                      child: TextFont(
                        text: label,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        maxLines: 1,
                        autoSizeText: true,
                        minFontSize: 12,
                        maxFontSize: 18,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 11),
                CountNumber(
                  count: amount,
                  duration: Duration(milliseconds: 1000),
                  initialCount: (0),
                  textBuilder: (number) {
                    return TextFont(
                      text: convertToMoney(
                          Provider.of<AllWallets>(context), number,
                          currencyKey: currencyKey,
                          addCurrencyName: currencyKey != null,
                          finalNumber: amount),
                      textColor:
                          getTextColor == null ? textColor : getTextColor!(total),
                      fontWeight: FontWeight.bold,
                      textAlign: TextAlign.end,
                      autoSizeText: true,
                      fontSize: 21,
                      maxFontSize: 21,
                      minFontSize: 10,
                      maxLines: 1,
                    );
                  },
                ),
                SizedBox(height: 11),
                Row(
                  children: [
                    TextFont(
                      text: "×" + (snapshot.data?.count ?? 0).toString(),
                      fontSize: 13,
                      textColor: getColor(context, "textLight"),
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: TextFont(
                        text: period,
                        fontSize: 13,
                        textAlign: TextAlign.end,
                        textColor: getColor(context, "textLight"),
                        maxLines: 1,
                        autoSizeText: true,
                        minFontSize: 9,
                        maxFontSize: 13,
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
