import 'package:budget/database/tables.dart';

// Shared budgets needed the original developer's Firebase project, so they are
// disabled in this fork. The database code still calls these functions for rows
// that have a sharedKey, so they are kept as no-ops.

Future<bool> removedSharedFromBudget(Budget sharedBudget,
        {bool removeFromServer = true}) async =>
    false;

Future<bool> leaveSharedBudget(Budget sharedBudget) async => false;

Future<bool> sendTransactionSet(Transaction transaction, Budget budget) async =>
    false;

Future<bool> sendTransactionAdd(Transaction transaction, Budget budget) async =>
    false;

Future<bool> sendTransactionDelete(
        Transaction transaction, Budget budget) async =>
    false;

Future<bool> updateTransactionOnServerAfterChangingCategoryInformation(
        TransactionCategory category) async =>
    false;
