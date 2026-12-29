import 'dart:io';

import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/pages/editWalletsPage.dart';
import 'package:budget/struct/bankApi.dart';
import 'package:budget/struct/bankInbox.dart';
import 'package:budget/struct/bankSync.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/button.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/framework/popupFramework.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/widgets/movementSheet.dart';
import 'package:budget/widgets/navigationFramework.dart';
import 'package:budget/widgets/openBottomSheet.dart';
import 'package:budget/widgets/openPopup.dart';
import 'package:budget/widgets/openSnackbar.dart';
import 'package:budget/widgets/selectChips.dart';
import 'package:budget/widgets/settingsContainers.dart';
import 'package:budget/widgets/tappable.dart';
import 'package:budget/widgets/textInput.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:budget/widgets/util/showDatePicker.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:timer_builder/timer_builder.dart';

String _wordedDay(DateTime date) => getWordedDateShort(date,
    includeYear: date.year != DateTime.now().year, showTodayTomorrow: false);

void _showError(Object error) {
  openSnackbar(SnackbarMessage(
    title: "That didn't work",
    description: error.toString(),
    icon: Icons.warning_amber_rounded,
    timeout: Duration(milliseconds: 6000),
  ));
}

/// Opens the login of the bank, and shows what went wrong
Future<void> logInToBank() async {
  try {
    await bankSync.startLogin();
  } on BankException catch (e) {
    _showError(e);
  }
}

/// The callback page opened the app after a login
Future<void> handleBankCallback(Uri answer) async {
  try {
    if (await bankSync.finishLogin(answer) == false) return;
  } on BankException catch (e) {
    _showError(e);
    return;
  }
  if (bankSync.state == BankState.connected) {
    openSnackbar(SnackbarMessage(
      title: "$bankShownName is connected",
      icon: Icons.check_rounded,
    ));
    await bankSync.sync();
  } else {
    await chooseBankAccount();
  }
}

Future<void> chooseBankAccount() async {
  final BuildContext? context = navigatorKey.currentContext;
  if (context == null) return;
  await openBottomSheet(context, ChooseBankAccountSheet(), fullSnap: true);
}

/// The connection with the bank: the key, the login and the account
class BankPage extends StatelessWidget {
  const BankPage({super.key});

  Future<void> chooseKey(BuildContext context) async {
    try {
      final FilePickerResult? result = await FilePicker.platform.pickFiles();
      final PlatformFile? file = result?.files.single;
      if (file?.path == null) return;
      if (file!.size > 50000) throw BankException("This file isn't a key.");
      final String pem = String.fromCharCodes(
          await File(file.path!).readAsBytes()); // a key only has plain letters
      parsePrivateKey(pem);
      // Enable Banking names the file after the application
      String? appId = RegExp(r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}")
          .stringMatch(file.name.toLowerCase());
      appId ??= await _askAppId(context);
      if (appId == null) return;
      await bankSync.saveKey(pem, appId);
      openSnackbar(SnackbarMessage(
        title: "Key saved",
        description: "You can delete the file from this phone now.",
        icon: Icons.key_rounded,
        timeout: Duration(milliseconds: 6000),
      ));
    } on BankException catch (e) {
      _showError(e);
    } on FileSystemException {
      _showError("The file can't be read.");
    } finally {
      // The picker makes its own copy of the file
      await FilePicker.platform.clearTemporaryFiles();
    }
  }

  Future<String?> _askAppId(BuildContext context) async {
    String value = "";
    final dynamic result = await openBottomSheet(
      context,
      popupWithKeyboard: true,
      Builder(
        builder: (context) => PopupFramework(
          title: "Application ID",
          subtitle: "It's in the control panel of Enable Banking.",
          child: Column(children: [
            TextInput(
              labelText: "Application ID",
              autoFocus: true,
              onChanged: (text) => value = text,
              padding: EdgeInsetsDirectional.zero,
            ),
            SizedBox(height: 15),
            Button(
              label: "ok".tr(),
              expandedLayout: true,
              onTap: () => popRoute(context, value.trim()),
            ),
          ]),
        ),
      ),
    );
    return result is String && result != "" ? result : null;
  }

  Future<void> changeWallet(BuildContext context, BankAccount account) async {
    final AllWallets all = Provider.of<AllWallets>(context, listen: false);
    final TransactionWallet? wallet = await selectWalletPopup(
      context,
      selectedWallet: all.indexedByPk[account.walletFk],
      allowEditWallet: false,
      allowDeleteWallet: false,
    );
    if (wallet != null) await bankSync.changeAccount(walletPk: wallet.walletPk);
  }

  Future<void> changeStart(BuildContext context, BankAccount account) async {
    final DateTime? date =
        await showCustomDatePicker(context, account.startDate);
    if (date == null || date == account.startDate) return;
    await bankSync.changeAccount(startDate: date);
    await bankSync.sync();
  }

  Future<void> disconnect(BuildContext context) async {
    final dynamic result = await openPopup(
      context,
      icon: Icons.link_off_rounded,
      title: "Disconnect $bankShownName?",
      description:
          "The key and the login are removed from this phone. Everything in Incoming stays.",
      onCancelLabel: "cancel".tr(),
      onCancel: () => popRoute(context, false),
      onSubmitLabel: "Disconnect",
      onSubmit: () => popRoute(context, true),
    );
    if (result != true) return;
    try {
      await bankSync.disconnect();
    } on BankException catch (e) {
      _showError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PageFramework(
      title: bankShownName,
      dragDownToDismiss: true,
      horizontalPaddingConstrained: true,
      listWidgets: [
        ListenableBuilder(
          listenable: bankSync,
          builder: (context, _) => bankSync.state == BankState.connected
              ? buildConnected(context, bankSync.account!)
              : buildSteps(context),
        ),
        SizedBox(height: 30),
      ],
    );
  }

  Widget buildSteps(BuildContext context) {
    final BankState state = bankSync.state;
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(horizontal: 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.symmetric(
                horizontal: 5, vertical: 8),
            child: TextFont(
              text: bankSync.account != null
                  ? "The access to $bankShownName has to be renewed. Nothing gets lost: the movements since the last update are fetched afterwards."
                  : "New movements of your bank account appear in Incoming. The app can only read them, never pay.",
              fontSize: 15,
              maxLines: 10,
            ),
          ),
          _Step(
            number: 1,
            title: "Bank key",
            details: state == BankState.noKey
                ? "The .pem file of Enable Banking. It's kept encrypted on this phone, and never in a backup."
                : "Saved on this phone",
            isDone: state != BankState.noKey,
            isNext: state == BankState.noKey,
            button: "Choose the file",
            onTap: () => chooseKey(context),
          ),
          _Step(
            number: 2,
            title: "Log in to $bankShownName",
            details: state == BankState.noAccount
                ? "Done"
                : "Opens your browser. Afterwards you come back here.",
            isDone: state == BankState.noAccount,
            isNext: state == BankState.noLogin,
            button: "Log in",
            onTap: logInToBank,
          ),
          if (bankSync.account == null)
            _Step(
              number: 3,
              title: "Account and start date",
              details: "Which account it is in the app, and from which day on.",
              isDone: false,
              isNext: state == BankState.noAccount,
              button: "Choose",
              onTap: chooseBankAccount,
            ),
        ],
      ),
    );
  }

  Widget buildConnected(BuildContext context, BankAccount account) {
    final TransactionWallet? wallet =
        Provider.of<AllWallets>(context).indexedByPk[account.walletFk];
    return Column(
      children: [
        BankStatusLine(),
        SettingsContainer(
          title: "Account in the app",
          description: wallet?.name ?? "It was deleted. Choose another one.",
          descriptionColor:
              wallet == null ? getColor(context, "warningOrange") : null,
          icon: Icons.account_balance_wallet_rounded,
          onTap: () => changeWallet(context, account),
        ),
        SettingsContainer(
          title: "Start date",
          description:
              "Movements booked since ${_wordedDay(account.startDate)}",
          icon: Icons.event_rounded,
          onTap: () => changeStart(context, account),
        ),
        SettingsContainer(
          title: "Access",
          description:
              "Until ${_wordedDay(bankSync.session!.validUntil)}. Tap to log in again.",
          icon: Icons.lock_clock_rounded,
          onTap: logInToBank,
        ),
        SettingsContainer(
          title: "Disconnect",
          description: "Removes the key and the login from this phone",
          icon: Icons.link_off_rounded,
          onTap: () => disconnect(context),
        ),
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.title,
    required this.details,
    required this.isDone,
    required this.isNext,
    required this.button,
    required this.onTap,
  });
  final int number;
  final String title;
  final String details;
  final bool isDone;
  final bool isNext;
  final String button;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsetsDirectional.symmetric(vertical: 5),
      padding: const EdgeInsetsDirectional.all(15),
      decoration: BoxDecoration(
        color: getColor(context, "lightDarkAccentHeavyLight"),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color:
                  isDone || isNext ? colors.primary : colors.secondaryContainer,
            ),
            child: isDone
                ? Icon(Icons.check_rounded, size: 20, color: colors.onPrimary)
                : TextFont(
                    text: number.toString(),
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    textColor:
                        isNext ? colors.onPrimary : colors.onSecondaryContainer,
                  ),
          ),
          SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFont(
                  text: title,
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  maxLines: 2,
                ),
                SizedBox(height: 2),
                TextFont(
                  text: details,
                  fontSize: 14,
                  maxLines: 5,
                  textColor: getColor(context, "textLight"),
                ),
                if (isNext) ...[
                  SizedBox(height: 12),
                  Button(
                    label: bankSync.isBusy ? "One moment…" : button,
                    disabled: bankSync.isBusy,
                    onTap: onTap,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// How up to date the inbox is, or what has to be done first
class BankStatusLine extends StatelessWidget {
  const BankStatusLine({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: bankSync,
      builder: (context, _) {
        if (bankSync.isLoaded == false) return SizedBox.shrink();
        final BankAccount? account = bankSync.account;
        if (bankSync.state != BankState.connected || bankSync.endsSoon)
          return _BankNotice(
            title: account == null
                ? "Connect $bankShownName"
                : "Reconnect $bankShownName",
            details: account == null
                ? "New movements then appear here by themselves."
                : bankSync.endsSoon
                    ? "The access ends on ${_wordedDay(bankSync.session!.validUntil)}."
                    : "The access ended. Nothing gets lost.",
            isWarning: account != null,
            onTap: account != null && bankSync.hasKey
                ? logInToBank
                : () => pushRoute(context, BankPage()),
          );
        if (Provider.of<AllWallets>(context)
                .indexedByPk
                .containsKey(account!.walletFk) ==
            false)
          return _BankNotice(
            title: "Choose an account",
            details: "The account of $bankShownName was deleted in the app.",
            isWarning: true,
            onTap: () => pushRoute(context, BankPage()),
          );
        if (bankSync.mustLogInForBalance)
          return _BankNotice(
            title: "See the balance of $bankShownName",
            details: "Log in once more to allow it. Nothing gets lost.",
            isWarning: false,
            onTap: logInToBank,
          );
        return Tappable(
          color: Colors.transparent,
          onTap: () => bankSync.sync(),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(
                horizontal: 20, vertical: 9),
            child: Row(
              children: [
                SizedBox(
                  width: 17,
                  height: 17,
                  child: bankSync.isSyncing || bankSync.isBusy
                      ? Padding(
                          padding: const EdgeInsetsDirectional.all(2),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          bankSync.error == null
                              ? Icons.sync_rounded
                              : Icons.sync_problem_rounded,
                          size: 17,
                          color: bankSync.error == null
                              ? getColor(context, "textLight")
                              : getColor(context, "warningOrange"),
                        ),
                ),
                SizedBox(width: 8),
                Expanded(
                  child: TimerBuilder.periodic(
                    Duration(seconds: 20),
                    builder: (context) => TextFont(
                      text: getText(context, account),
                      fontSize: 14,
                      maxLines: 3,
                      textColor: getColor(context, "textLight"),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String getText(BuildContext context, BankAccount account) {
    if (bankSync.isSyncing) return "Updating…";
    final String updated = account.lastSync == null
        ? "Not updated yet"
        : "Updated ${getTimeAgo(account.lastSync!).toLowerCase()}";
    final DateTime? waitUntil = bankSync.waitUntil;
    if (waitUntil != null)
      return "$updated. The bank allows no more for now, the next try is after "
          "${getWordedTime(context.locale.toString(), waitUntil)}.";
    if (bankSync.error != null) return "$updated. ${bankSync.error}";
    return updated;
  }
}

class _BankNotice extends StatelessWidget {
  const _BankNotice({
    required this.title,
    required this.details,
    required this.isWarning,
    required this.onTap,
  });
  final String title;
  final String details;
  final bool isWarning;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Padding(
      padding:
          const EdgeInsetsDirectional.symmetric(horizontal: 13, vertical: 5),
      child: Tappable(
        color: isWarning
            ? getColor(context, "warningOrange").withOpacity(0.17)
            : colors.secondaryContainer,
        borderRadius: 15,
        onTap: bankSync.isBusy ? null : onTap,
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(
              horizontal: 15, vertical: 12),
          child: Row(
            children: [
              Icon(isWarning
                  ? Icons.sync_problem_rounded
                  : Icons.account_balance_rounded),
              SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextFont(
                      text: title,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      maxLines: 2,
                    ),
                    TextFont(
                      text: bankSync.isBusy ? "One moment…" : details,
                      fontSize: 14,
                      maxLines: 4,
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
      ),
    );
  }
}

/// After the first login: which account it is, and since when
class ChooseBankAccountSheet extends StatefulWidget {
  const ChooseBankAccountSheet({super.key});

  @override
  State<ChooseBankAccountSheet> createState() => _ChooseBankAccountSheetState();
}

class _ChooseBankAccountSheetState extends State<ChooseBankAccountSheet> {
  late final List<SessionAccount> accounts = bankSync.session?.accounts ?? [];
  // How many movements each one had in the last 30 days
  final Map<String, ({int count, String? currency})> recent = {};
  bool isCounting = true;
  SessionAccount? chosen;
  TransactionWallet? wallet;
  DateTime? lastEntry;
  DateTime? startDate;
  bool isStartChosen = false;

  @override
  void initState() {
    super.initState();
    if (accounts.length == 1) chosen = accounts.single;
    Future(() async {
      final AllWallets all = Provider.of<AllWallets>(context, listen: false);
      await setWallet(all.indexedByPk[appStateSettings["selectedWalletPk"]]);
      for (SessionAccount account in accounts) {
        final ({int count, String? currency})? found =
            await bankSync.getRecentMovements(account);
        if (found != null) recent[account.uid] = found;
      }
      if (mounted == false) return;
      setState(() {
        isCounting = false;
        final List<SessionAccount> used = accounts
            .where((account) => (recent[account.uid]?.count ?? 0) > 0)
            .toList();
        if (used.length == 1) chosen ??= used.single;
      });
      showWholeSheet();
    });
  }

  Future<void> setWallet(TransactionWallet? value) async {
    final DateTime? last = value == null
        ? null
        : await database.getDateOfLastEntry(value.walletPk);
    if (mounted == false) return;
    setState(() {
      wallet = value;
      lastEntry = last;
      if (isStartChosen == false) {
        final DateTime today = DateTime.now().justDay();
        final DateTime? next = lastEntry?.justDay(dayOffset: 1);
        startDate = next == null || next.isAfter(today) ? today : next;
      }
    });
    showWholeSheet();
  }

  String getAccountLabel(SessionAccount account) {
    final int? count = recent[account.uid]?.count;
    return (account.lastDigits == ""
            ? "Account ${accounts.indexOf(account) + 1}"
            : "···· ${account.lastDigits}") +
        (count == null
            ? ""
            : count == 1
                ? " · 1 movement"
                : " · $count movements");
  }

  @override
  Widget build(BuildContext context) {
    // Without one there is nothing to compare
    final String? currency = recent[chosen?.uid]?.currency?.toLowerCase();
    final bool isOtherCurrency = wallet != null &&
        currency != null &&
        wallet!.currency != null &&
        wallet!.currency!.toLowerCase() != currency;
    final bool isReady = chosen != null &&
        wallet != null &&
        startDate != null &&
        isOtherCurrency == false;
    return PopupFramework(
      title: "Account of $bankShownName",
      hasPadding: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SheetLabel(isCounting
              ? "Which account? Looking for movements of the last 30 days…"
              : "Which account? With the movements of the last 30 days"),
          SelectChips<SessionAccount>(
            wrapped: true,
            allowMultipleSelected: false,
            extraHorizontalPadding: -5,
            items: accounts,
            getSelected: (account) => account.uid == chosen?.uid,
            onSelected: (account) => setState(() => chosen = account),
            getLabel: getAccountLabel,
          ),
          SheetLabel("Which account is it in the app?"),
          AccountChoiceChips(
            selected: wallet,
            excludedWalletPk: "",
            onSelected: setWallet,
          ),
          if (isOtherCurrency)
            SheetLabel(
                "This account has another currency than the one of the bank."),
          SheetLabel(lastEntry == null
              ? "From which day on?"
              : "From which day on? Your last entry in ${wallet!.name} is from ${_wordedDay(lastEntry!)}."),
          Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 18),
            child: Button(
              label: startDate == null ? "…" : _wordedDay(startDate!),
              icon: Icons.event_rounded,
              color: Theme.of(context).colorScheme.secondaryContainer,
              textColor: Theme.of(context).colorScheme.onSecondaryContainer,
              onTap: () async {
                final DateTime? date = await showCustomDatePicker(
                    context, startDate ?? DateTime.now());
                if (date != null)
                  setState(() {
                    startDate = date;
                    isStartChosen = true;
                  });
              },
            ),
          ),
          SheetLabel(
              "Card purchases are booked some days later. For ones you added yourself, choose \"Already added\" in Incoming."),
          Padding(
            padding:
                const EdgeInsetsDirectional.only(start: 18, end: 18, top: 10),
            child: Button(
              label: isReady
                  ? "Start"
                  : isOtherCurrency
                      ? "Choose another account"
                      : "Choose both accounts",
              expandedLayout: true,
              disabled: isReady == false,
              onTap: () async {
                await bankSync.linkAccount(
                    chosen!, wallet!.walletPk, startDate!);
                popRoute(context);
                await bankSync.sync();
              },
            ),
          ),
        ],
      ),
    );
  }
}
