import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/widgets/selectChips.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

// A quick filter: all accounts, or only the tapped one
class AccountFilterChips extends StatelessWidget {
  const AccountFilterChips({
    required this.selectedWalletPks,
    required this.onSelected,
    super.key,
  });
  // Empty means all accounts
  final List<String> selectedWalletPks;
  final Function(List<String> walletPks) onSelected;

  @override
  Widget build(BuildContext context) {
    final List<TransactionWallet> wallets =
        Provider.of<AllWallets>(context).list;
    if (wallets.length <= 1) return SizedBox.shrink();
    return SelectChips<TransactionWallet?>(
      items: [null, ...wallets],
      getSelected: (wallet) => wallet == null
          ? selectedWalletPks.isEmpty
          : selectedWalletPks.contains(wallet.walletPk),
      onSelected: (wallet) => onSelected(
          walletFilterAfterTap(selectedWalletPks, wallet?.walletPk)),
      getLabel: (wallet) => wallet?.name ?? "all".tr(),
      getCustomBorderColor: (wallet) => wallet == null
          ? null
          : chipBorderColor(context, wallet.colour),
    );
  }
}

// The border of a chip in the colour of its account or category
Color chipBorderColor(BuildContext context, String? colour) => dynamicPastel(
      context,
      lightenPastel(
        HexColor(colour, defaultColor: Theme.of(context).colorScheme.primary),
        amount: 0.3,
      ),
      amount: 0.4,
    );

// Tapping "all" (null), or the only selected account again, shows every account
List<String> walletFilterAfterTap(List<String> selected, String? tapped) {
  if (tapped == null) return [];
  if (selected.length == 1 && selected.first == tapped) return [];
  return [tapped];
}
