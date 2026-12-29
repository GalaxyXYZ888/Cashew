import 'package:budget/database/tables.dart';
import 'package:budget/struct/currencyFunctions.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:drift/drift.dart';

// The bank inbox: movements wait here until they are approved, linked to an
// entry that is already there, or ignored. Nothing here ever decides by itself.

final RegExp _cardPrefix = RegExp(r"^\s*TPA-", caseSensitive: false);

// What is left of a description that names nobody
const Set<String> _genericNames = {
  "transf",
  "transf.",
  "transferência",
  "transferencia",
  "depósito",
  "deposito",
  "depósito em",
  "deposito em",
};

/// The name shown and filled in, for example "WWW.SHOP A1B2C3 shop.com"
String displayBankName(String rawName) => rawName
    .replaceFirst(_cardPrefix, "")
    .replaceAll(RegExp(r"\s+"), " ")
    .trim();

/// The name without codes, only used to recognize the same shop. Null when
/// nothing specific is left, or every transfer would match every other one
String? bankNameForMatching(String rawName) {
  final String name = rawName
      .replaceFirst(_cardPrefix, "")
      .split(RegExp(r"[\s-]+"))
      .where((word) => word != "" && word.contains(RegExp(r"\d")) == false)
      .join(" ")
      .toLowerCase();
  if (name == "" || _genericNames.contains(name)) return null;
  return name;
}

/// The bank only gives a day. Noon keeps it on that day, but never later than
/// now, or an entry of today would be in the future
DateTime entryDateOfMovement(BankMovement movement, {DateTime? now}) {
  final DateTime noon = movement.bookingDate
      .copyWith(hour: 12, minute: 0, second: 0, millisecond: 0, microsecond: 0);
  now ??= DateTime.now();
  return noon.isAfter(now) ? now : noon;
}

/// A movement with what was done with it
class BankMovementEntry {
  BankMovementEntry({
    required this.movement,
    this.account,
    this.transaction,
    this.category,
    this.subCategory,
    this.otherSide,
  });
  final BankMovement movement;
  final BankAccount? account;
  final Transaction? transaction;
  final TransactionCategory? category;
  final TransactionCategory? subCategory;
  // Of a transfer
  final Transaction? otherSide;

  bool get isWaiting => movement.status == BankMovementStatus.pending;
  bool get isEntryDeleted =>
      movement.status == BankMovementStatus.approved && transaction == null;
  // Restoring one that has its own entry would make it count twice
  bool get canRestore =>
      movement.status == BankMovementStatus.ignored ||
      isEntryDeleted ||
      (movement.status == BankMovementStatus.approved &&
          movement.isLinkedToExisting);
}

class CategorySuggestion {
  CategorySuggestion(this.category,
      {this.subCategory, required this.isFromLastTime});
  final TransactionCategory category;
  final TransactionCategory? subCategory;
  // Otherwise it comes from the titles of the app
  final bool isFromLastTime;
}

/// Suggests categories from the last approved movement of the same shop, then
/// from the titles of the app
class CategorySuggester {
  CategorySuggester({
    required List<BankMovementEntry> entries,
    this.titles = const [],
    this.categories = const {},
  }) {
    final List<BankMovementEntry> approved = entries
        .where((entry) =>
            entry.category != null && entry.transaction?.isTransfer == false)
        .toList()
      ..sort((a, b) => (b.movement.dateHandled ?? DateTime(0))
          .compareTo(a.movement.dateHandled ?? DateTime(0)));
    for (BankMovementEntry entry in approved) {
      final String? name = bankNameForMatching(entry.movement.rawName);
      if (name == null) continue;
      _lastTime.putIfAbsent(
          name,
          () => CategorySuggestion(entry.category!,
              subCategory: entry.subCategory, isFromLastTime: true));
    }
  }
  final List<TransactionAssociatedTitle> titles;
  final Map<String, TransactionCategory> categories;
  final Map<String, CategorySuggestion> _lastTime = {};

  CategorySuggestion? suggest(BankMovement movement) {
    final String? name = bankNameForMatching(movement.rawName);
    if (name == null) return null;
    return _lastTime[name] ?? _fromTitles(name);
  }

  // The longest title that appears in the name as whole words
  CategorySuggestion? _fromTitles(String name) {
    TransactionAssociatedTitle? best;
    for (TransactionAssociatedTitle title in titles) {
      final String text = title.title.trim().toLowerCase();
      if (text.length < 3 || text.length <= (best?.title.trim().length ?? 0))
        continue;
      if (RegExp(r"(^|[\s./*])" + RegExp.escape(text) + r"($|[\s./*])")
          .hasMatch(name)) best = title;
    }
    final TransactionCategory? found = categories[best?.categoryFk];
    if (found == null || found.categoryPk == balanceCorrectionCategoryPk)
      return null;
    final TransactionCategory? main = categories[found.mainCategoryPk];
    return CategorySuggestion(main ?? found,
        subCategory: main == null ? null : found, isFromLastTime: false);
  }
}

/// Both sides of a transfer. [entry] becomes the side of its own account, the
/// other side is new. The first one keeps its pk, so everything that points to
/// it stays valid
({Transaction side, Transaction otherSide}) buildTransferSides(
  Transaction entry, {
  required AllWallets allWallets,
  required TransactionWallet otherWallet,
  required String transferNote,
  TransactionCategory? category,
  TransactionCategory? subCategory,
}) {
  final TransactionWallet wallet = allWallets.indexedByPk[entry.walletFk]!;
  final String route = entry.income
      ? otherWallet.name + " → " + wallet.name
      : wallet.name + " → " + otherWallet.name;
  final String note = transferNote + "\n" + route;
  final String categoryFk = category?.categoryPk ?? balanceCorrectionCategoryPk;
  final Transaction otherSide = Transaction(
    transactionPk: uuid.v4(),
    name: entry.name,
    amount: entry.amount *
        -1 *
        (wallet.currency == otherWallet.currency
            ? 1
            : amountRatioFromToCurrency(
                    wallet.currency ?? "", otherWallet.currency ?? "") ??
                1),
    note: note,
    categoryFk: categoryFk,
    subCategoryFk: subCategory?.categoryPk,
    walletFk: otherWallet.walletPk,
    dateCreated: entry.dateCreated,
    income: entry.income == false,
    paid: true,
    skipPaid: false,
    isTransfer: true,
  );
  return (
    side: entry.copyWith(
      isTransfer: true,
      pairedTransactionFk: Value(otherSide.transactionPk),
      categoryFk: categoryFk,
      subCategoryFk: Value(subCategory?.categoryPk),
      note: entry.note.trim() == "" ? note : entry.note + "\n\n" + note,
    ),
    otherSide: otherSide,
  );
}

/// The entries a subscription makes share this part of their pk, see
/// updatePredictableKey
String subscriptionSeries(String transactionPk) =>
    transactionPk.split("::predict::").first;

/// The bank often takes the money of a subscription days after it was paid. The
/// entry is there already, on the right day
class SubscriptionMatch {
  SubscriptionMatch(this.entry,
      {required this.isSameAmount, required this.isFromLastTime});
  final Transaction entry;
  final bool isSameAmount;
  // This name of the bank was this subscription before, so the price can differ
  final bool isFromLastTime;
}

/// The account in the app next to the balance of the bank
class BankComparison {
  BankComparison({
    required this.appTotal,
    required this.waitingTotal,
    required this.numberWaiting,
    this.unlinked = const [],
    this.toLink = const {},
  });
  final double appTotal;
  final double waitingTotal;
  final int numberWaiting;
  // Paid subscriptions of the last days that aren't linked to a movement
  final List<Transaction> unlinked;
  // The pks of those with a waiting movement
  final Set<String> toLink;

  static int _cents(double amount) => (amount * 100).round();

  /// What the bank has more than the app, after approving all that waits
  double difference(double bankAmount) =>
      _cents(bankAmount - appTotal - waitingTotal) / 100;

  /// The subscriptions that make up the whole difference: they are in the app
  /// since the day they were paid, and the bank is later. Empty when nothing
  /// has to be explained, null when they don't explain it
  List<Transaction>? explain(double bankAmount) {
    final int cents = _cents(difference(bankAmount));
    if (cents == 0) return [];
    final List<Transaction> possible = unlinked.take(6).toList();
    List<Transaction>? best;
    for (int choice = 1; choice < 1 << possible.length; choice++) {
      final List<Transaction> chosen = [
        for (final (int index, Transaction entry) in possible.indexed)
          if (choice & (1 << index) != 0) entry
      ];
      if (chosen.fold(0, (sum, entry) => sum + _cents(entry.amount)) ==
              -cents &&
          (best == null || chosen.length < best.length)) best = chosen;
    }
    return best;
  }
}

class BankMovementAlreadyHandled implements Exception {
  @override
  String toString() => "This movement was already handled.";
}

extension BankInbox on FinanceDatabase {
  /// Every movement, newest first
  Stream<List<BankMovementEntry>> watchBankMovements() {
    final $CategoriesTable subCategories = alias(categories, "sub_categories");
    final $TransactionsTable otherSides = alias(transactions, "other_sides");
    return (select(bankMovements).join([
      leftOuterJoin(bankAccounts,
          bankAccounts.bankAccountPk.equalsExp(bankMovements.bankAccountFk)),
      leftOuterJoin(transactions,
          transactions.transactionPk.equalsExp(bankMovements.transactionFk)),
      leftOuterJoin(
          categories, categories.categoryPk.equalsExp(transactions.categoryFk)),
      leftOuterJoin(subCategories,
          subCategories.categoryPk.equalsExp(transactions.subCategoryFk)),
      leftOuterJoin(
          otherSides,
          otherSides.transactionPk.equalsExp(transactions.pairedTransactionFk) &
              transactions.isTransfer.equals(true)),
    ])
          ..orderBy([
            OrderingTerm.desc(bankMovements.bookingDate),
            OrderingTerm.desc(bankMovements.referenceDate),
            OrderingTerm.desc(bankMovements.dedupeKey),
          ]))
        .watch()
        .map((rows) => rows
            .map((row) => BankMovementEntry(
                  movement: row.readTable(bankMovements),
                  account: row.readTableOrNull(bankAccounts),
                  transaction: row.readTableOrNull(transactions),
                  category: row.readTableOrNull(categories),
                  subCategory: row.readTableOrNull(subCategories),
                  otherSide: row.readTableOrNull(otherSides),
                ))
            .toList());
  }

  Stream<int> watchNumberOfWaitingMovements() {
    final Expression<int> count = bankMovements.bankMovementPk.count();
    return (selectOnly(bankMovements)
          ..addColumns([count])
          ..where(bankMovements.status.equalsValue(BankMovementStatus.pending)))
        .watchSingle()
        .map((row) => row.read(count) ?? 0);
  }

  Future<bool> isMovementWaiting(BankMovement movement) async =>
      (await (select(bankMovements)
                ..where(
                    (m) => m.bankMovementPk.equals(movement.bankMovementPk)))
              .getSingleOrNull())
          ?.status ==
      BankMovementStatus.pending;

  Stream<List<BankAccount>> watchBankAccounts() => select(bankAccounts).watch();

  Future<DateTime?> getDateOfLastEntry(String walletPk) async {
    final Expression<DateTime> last = transactions.dateCreated.max();
    return (await (selectOnly(transactions)
              ..addColumns([last])
              ..where(transactions.walletFk.equals(walletPk) &
                  transactions.paid.equals(true) &
                  transactions.dateCreated
                      .isSmallerOrEqualValue(DateTime.now())))
            .getSingle())
        .read(last);
  }

  // Same account and amount, and not used by another movement
  static const String _sameEntry = """
FROM bank_movements AS m
JOIN bank_accounts AS a ON a.bank_account_pk = m.bank_account_fk
JOIN transactions AS t ON t.wallet_fk = a.wallet_fk AND t.paid = 1
  AND ABS(t.amount - m.amount) < 0.005
WHERE m.status = 0
  AND t.transaction_pk NOT IN (SELECT transaction_fk FROM bank_movements
    WHERE transaction_fk IS NOT NULL AND status = 1)
""";
  static const String _daysApart =
      "ABS(t.date_created - COALESCE(m.value_date, m.booking_date) - 43200)";

  /// The waiting movements that may already be in the app: an entry with the
  /// same amount within 5 days of the value date
  Stream<Set<String>> watchPossibleDuplicates() {
    return customSelect(
      "SELECT DISTINCT m.bank_movement_pk AS pk $_sameEntry "
      "AND $_daysApart <= 5.5 * 86400",
      readsFrom: {bankMovements, bankAccounts, transactions},
    ).watch().map((rows) => rows.map((row) => row.read<String>("pk")).toSet());
  }

  // A paid subscription around the date, with any amount
  static const String _subscriptionEntry = """
FROM bank_movements AS m
JOIN bank_accounts AS a ON a.bank_account_pk = m.bank_account_fk
JOIN transactions AS t ON t.wallet_fk = a.wallet_fk AND t.paid = 1
  AND t.type IN (1, 2) AND t.is_transfer = 0 AND t.amount * m.amount > 0
WHERE m.status = 0 AND $_daysApart <= 7.5 * 86400
  AND t.transaction_pk NOT IN (SELECT transaction_fk FROM bank_movements
    WHERE transaction_fk IS NOT NULL AND status = 1)
""";

  /// The waiting movements that look like a subscription that is in the app: the
  /// same amount, or a name that was this subscription before. An entry is only
  /// suggested for the movement that fits best
  Stream<Map<String, SubscriptionMatch>> watchSubscriptionMatches() {
    return customSelect(
      "SELECT t.*, m.bank_movement_pk AS movement_pk, "
      "m.raw_name AS movement_name, m.amount AS movement_amount, "
      "$_daysApart AS seconds_apart $_subscriptionEntry",
      readsFrom: {bankMovements, bankAccounts, transactions},
    ).watch().asyncMap((rows) async {
      if (rows.isEmpty) return {};
      final Set<(String, String)> known = {
        for (BankMovement movement in await (select(bankMovements)
              ..where((m) =>
                  m.status.equalsValue(BankMovementStatus.approved) &
                  m.transactionFk.isNotNull()))
            .get())
          if (bankNameForMatching(movement.rawName) != null)
            (
              bankNameForMatching(movement.rawName)!,
              subscriptionSeries(movement.transactionFk!)
            )
      };
      final List<(String, SubscriptionMatch, int)> found = [];
      for (QueryRow row in rows) {
        final Transaction entry = await transactions.mapFromRow(row);
        final SubscriptionMatch match = SubscriptionMatch(
          entry,
          isSameAmount:
              (entry.amount - row.read<double>("movement_amount")).abs() <
                  0.005,
          isFromLastTime: known.contains((
            bankNameForMatching(row.read<String>("movement_name")),
            subscriptionSeries(entry.transactionPk)
          )),
        );
        if (match.isSameAmount || match.isFromLastTime)
          found.add((
            row.read<String>("movement_pk"),
            match,
            row.read<int>("seconds_apart")
          ));
      }
      int rank(SubscriptionMatch match) =>
          (match.isFromLastTime ? 0 : 2) + (match.isSameAmount ? 0 : 1);
      found.sort((a, b) =>
          rank(a.$2) != rank(b.$2) ? rank(a.$2) - rank(b.$2) : a.$3 - b.$3);
      final Map<String, SubscriptionMatch> best = {};
      final Set<String> used = {};
      for (final (String movementPk, SubscriptionMatch match, _) in found) {
        if (best.containsKey(movementPk) ||
            used.contains(match.entry.transactionPk)) continue;
        best[movementPk] = match;
        used.add(match.entry.transactionPk);
      }
      return best;
    });
  }

  Stream<BankComparison> watchBankComparison(BankAccount account,
      {DateTime? now}) {
    return customSelect(
      "SELECT (SELECT COALESCE(SUM(amount), 0) FROM transactions "
      "WHERE wallet_fk = ? AND paid = 1) AS app_total, "
      "(SELECT COALESCE(SUM(amount), 0) FROM bank_movements "
      "WHERE bank_account_fk = ? AND status = 0) AS waiting_total, "
      "(SELECT COUNT(*) FROM bank_movements "
      "WHERE bank_account_fk = ? AND status = 0) AS number_waiting",
      variables: [
        Variable.withString(account.walletFk),
        Variable.withString(account.bankAccountPk),
        Variable.withString(account.bankAccountPk),
      ],
      readsFrom: {bankMovements, transactions},
    ).watchSingle().asyncMap((row) async {
      final DateTime today = now ?? DateTime.now();
      final List<QueryRow> unlinked = await customSelect(
        "SELECT * FROM transactions WHERE wallet_fk = ? AND paid = 1 "
        "AND type IN (1, 2) AND is_transfer = 0 "
        "AND date_created > ? AND date_created <= ? "
        "AND transaction_pk NOT IN (SELECT transaction_fk FROM bank_movements "
        "WHERE transaction_fk IS NOT NULL AND status = 1) "
        "ORDER BY date_created DESC",
        variables: [
          Variable.withString(account.walletFk),
          Variable.withDateTime(today.subtract(Duration(days: 10))),
          Variable.withDateTime(today),
        ],
      ).get();
      return BankComparison(
        appTotal: row.read<double>("app_total"),
        waitingTotal: row.read<double>("waiting_total"),
        numberWaiting: row.read<int>("number_waiting"),
        unlinked: await Future.wait(
            unlinked.map((row) => transactions.mapFromRow(row))),
        toLink: unlinked.isEmpty
            ? {}
            : (await watchSubscriptionMatches().first)
                .values
                .map((match) => match.entry.transactionPk)
                .toSet(),
      );
    });
  }

  /// The entries [movement] can be linked to, the closest date first, then the
  /// subscriptions with another amount
  Future<List<Transaction>> getEntriesLikeMovement(BankMovement movement,
      {int days = 31}) async {
    final List<QueryRow> rows = await customSelect(
      "SELECT t.* $_sameEntry AND m.bank_movement_pk = ? "
      "AND $_daysApart <= (? + 0.5) * 86400 ORDER BY $_daysApart",
      variables: [
        Variable.withString(movement.bankMovementPk),
        Variable.withInt(days)
      ],
    ).get();
    final List<QueryRow> subscriptions = await customSelect(
      "SELECT t.* $_subscriptionEntry AND m.bank_movement_pk = ? "
      "AND ABS(t.amount - m.amount) >= 0.005 ORDER BY $_daysApart",
      variables: [Variable.withString(movement.bankMovementPk)],
    ).get();
    return Future.wait(
        [...rows, ...subscriptions].map((row) => transactions.mapFromRow(row)));
  }

  /// The categories used most in the last months, for the quick choices
  Future<List<TransactionCategory>> getFrequentCategories({
    required bool income,
    required bool isTransfer,
    int limit = 5,
  }) async {
    final List<QueryRow> rows = await customSelect(
      "SELECT c.* FROM transactions AS t "
      "JOIN categories AS c ON c.category_pk = t.category_fk "
      "WHERE t.is_transfer = ? AND (t.is_transfer = 1 OR t.income = ?) "
      "AND c.category_pk <> ? AND t.date_created > ? "
      "GROUP BY c.category_pk ORDER BY COUNT(*) DESC, c.\"order\" LIMIT ?",
      variables: [
        Variable.withBool(isTransfer),
        Variable.withBool(income),
        Variable.withString(balanceCorrectionCategoryPk),
        Variable.withDateTime(DateTime.now().subtract(Duration(days: 120))),
        Variable.withInt(limit),
      ],
    ).get();
    return Future.wait(rows.map((row) => categories.mapFromRow(row)));
  }

  Future<void> _handle(BankMovement movement, BankMovementStatus status,
      {String? transactionPk, bool isLinked = false}) async {
    final int changed = await (update(bankMovements)
          ..where((m) =>
              m.bankMovementPk.equals(movement.bankMovementPk) &
              m.status.equalsValue(BankMovementStatus.pending)))
        .write(BankMovementsCompanion(
      status: Value(status),
      transactionFk: Value(transactionPk),
      isLinkedToExisting: Value(isLinked),
      dateHandled: Value(DateTime.now()),
    ));
    if (changed != 1) throw BankMovementAlreadyHandled();
  }

  /// Saves [entry] and marks the movement in one go: both or nothing. The
  /// amount, direction and account always come from the bank. Returns the pk
  Future<String> approveBankMovement(
      BankMovement movement, Transaction entry, String walletPk,
      {Transaction? otherSide}) {
    entry = entry.copyWith(
      transactionPk:
          entry.transactionPk == "-1" ? uuid.v4() : entry.transactionPk,
      amount: movement.amount,
      income: movement.amount > 0,
      walletFk: walletPk,
      paid: true,
    );
    return transaction(() async {
      await _handle(movement, BankMovementStatus.approved,
          transactionPk: entry.transactionPk);
      if (otherSide != null) await createOrUpdateTransaction(otherSide);
      if (await createOrUpdateTransaction(entry) == null)
        throw "This amount can't be saved.";
      return entry.transactionPk;
    });
  }

  /// "Already added": uses an entry that is there. The entry only changes with
  /// [updateAmount]: it gets the amount of the bank, and so do the next ones of
  /// its subscription. Its date never changes
  Future<void> linkBankMovement(BankMovement movement, String transactionPk,
      {bool updateAmount = false}) {
    return transaction(() async {
      await _handle(movement, BankMovementStatus.approved,
          transactionPk: transactionPk, isLinked: true);
      if (updateAmount == false) return;
      final Transaction entry = await getTransactionFromPk(transactionPk);
      final String series = subscriptionSeries(transactionPk);
      final List<Transaction> later = (await (select(transactions)
                ..where((t) =>
                    t.transactionPk.like("%::predict::%") &
                    t.dateCreated.isBiggerThanValue(entry.dateCreated)))
              .get())
          .where((t) => subscriptionSeries(t.transactionPk) == series)
          .toList();
      for (Transaction changed in [
        entry,
        // A later one that was paid already knows the price better
        if (later.every((t) => t.paid == false)) ...later,
      ])
        if (await createOrUpdateTransaction(
                changed.copyWith(amount: movement.amount)) ==
            null) throw "This amount can't be saved.";
    });
  }

  Future<void> ignoreBankMovement(BankMovement movement) =>
      _handle(movement, BankMovementStatus.ignored);

  /// Back to the inbox. Never touches transactions
  Future<void> restoreBankMovement(BankMovementEntry entry) async {
    if (entry.canRestore == false) return;
    await (update(bankMovements)
          ..where(
              (m) => m.bankMovementPk.equals(entry.movement.bankMovementPk)))
        .write(BankMovementsCompanion(
      status: Value(BankMovementStatus.pending),
      transactionFk: Value(null),
      isLinkedToExisting: Value(false),
      dateHandled: Value(null),
    ));
  }

  /// Turns an entry into a transfer, see [buildTransferSides]. The entry itself
  /// becomes one side, so there is nothing left that could count twice
  Future<void> saveTransferSides(Transaction side, Transaction otherSide) {
    return transaction(() async {
      await createOrUpdateTransaction(otherSide);
      await createOrUpdateTransaction(side);
    });
  }
}
