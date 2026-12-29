import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/pages/incomingPage.dart';
import 'package:budget/struct/bankInbox.dart';
import 'package:budget/struct/bankSync.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/openContainerNavigation.dart';
import 'package:budget/widgets/tappable.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:budget/widgets/util/keepAliveClientMixin.dart';
import 'package:flutter/material.dart';

/// How many movements of the bank are waiting. Not there when there are none
class HomePageIncoming extends StatefulWidget {
  const HomePageIncoming({super.key});

  @override
  State<HomePageIncoming> createState() => _HomePageIncomingState();
}

class _HomePageIncomingState extends State<HomePageIncoming> {
  final Stream<int> waiting = database.watchNumberOfWaitingMovements();
  final Stream<List<BankAccount>> banks = database.watchBankAccounts();

  @override
  Widget build(BuildContext context) {
    return KeepAliveClientMixin(
      child: ListenableBuilder(
        listenable: bankSync,
        builder: (context, _) => StreamBuilder<int>(
          stream: waiting,
          builder: (context, snapshot) {
            final int number = snapshot.data ?? 0;
            // Without a key it was disconnected on purpose, or never connected
            final bool mustLogIn = bankSync.hasKey &&
                (bankSync.mustReconnect || bankSync.endsSoon);
            if (number == 0 && mustLogIn == false) return SizedBox.shrink();
            return Padding(
              padding: const EdgeInsetsDirectional.only(
                  bottom: 13, start: 13, end: 13),
              child: Container(
                decoration: BoxDecoration(
                    boxShadow: boxShadowCheck(boxShadowGeneral(context))),
                child: OpenContainerNavigation(
                  closedColor: getColor(context, "lightDarkAccentHeavyLight"),
                  openPage: IncomingPage(),
                  borderRadius: 15,
                  button: (openContainer) => Tappable(
                    color: getColor(context, "lightDarkAccentHeavyLight"),
                    onTap: () => openContainer(),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.symmetric(
                          horizontal: 20, vertical: 14),
                      child: Row(
                        children: [
                          Icon(
                            appStateSettings["outlinedIcons"]
                                ? Icons.move_to_inbox_outlined
                                : Icons.move_to_inbox_rounded,
                            size: 28,
                            color: Theme.of(context).colorScheme.secondary,
                          ),
                          SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                TextFont(
                                  text: "Incoming",
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                                StreamBuilder<List<BankAccount>>(
                                  stream: banks,
                                  builder: (context, snapshot) => TextFont(
                                    text: mustLogIn
                                        ? "Reconnect $bankShownName"
                                        : (snapshot.data ?? [])
                                            .map((bank) => bank.bankName)
                                            .toSet()
                                            .join(", "),
                                    fontSize: 13,
                                    textColor: getColor(context, "textLight"),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (mustLogIn)
                            Padding(
                              padding: const EdgeInsetsDirectional.only(end: 8),
                              child: Icon(Icons.sync_problem_rounded,
                                  color: getColor(context, "warningOrange")),
                            ),
                          if (number > 0)
                            Container(
                              padding: EdgeInsetsDirectional.symmetric(
                                  horizontal: 12, vertical: 5),
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.primary,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: TextFont(
                                text: number.toString(),
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                textColor:
                                    Theme.of(context).colorScheme.onPrimary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
