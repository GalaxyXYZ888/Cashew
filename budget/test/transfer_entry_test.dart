import 'package:budget/database/tables.dart';
import 'package:budget/widgets/transactionEntry/transferEntry.dart';
import 'package:flutter_test/flutter_test.dart';

// All names and amounts here are invented.

final TransactionCategory category = TransactionCategory(
  categoryPk: "0",
  name: "Invented",
  dateCreated: DateTime(2026),
  order: 0,
  income: false,
);

TransactionWithCategory item(String pk, double amount,
        {String? pair, bool isTransfer = true}) =>
    TransactionWithCategory(
      category: category,
      objectiveLoan: null,
      transaction: Transaction(
        transactionPk: pk,
        pairedTransactionFk: pair,
        name: pk,
        amount: amount,
        note: "",
        categoryFk: "0",
        walletFk: "0",
        dateCreated: DateTime(2026, 12, 5),
        income: amount > 0,
        paid: true,
        skipPaid: false,
        isTransfer: isTransfer,
      ),
    );

List<String> ids(List<TransactionWithCategory> items) =>
    [for (final item in groupTransfers(items)) item.id];

void main() {
  test("both sides become one entry, with the outgoing side first", () {
    expect(
        ids([
          item("lunch", -10, isTransfer: false),
          item("in", 200),
          item("coffee", -1, isTransfer: false),
          item("out", -200, pair: "in"),
          item("pay", 1000, isTransfer: false),
        ]),
        ["lunch", "out+in", "coffee", "pay"]);
    // Whichever side holds the link
    expect(ids([item("out", -200), item("in", 200, pair: "out")]), ["out+in"]);
  });

  test("a side without the other one stays a normal entry", () {
    expect(ids([item("out", -200, pair: "in")]), ["out"]);
    expect(ids([item("a", -5), item("b", 5)]), ["a", "b"]);
  });

  test("nothing is lost or repeated when the links are odd", () {
    // Both go the same way
    expect(ids([item("a", 5, pair: "b"), item("b", 5)]), ["a", "b"]);
    // Linked to itself
    expect(ids([item("a", 5, pair: "a")]), ["a"]);
    // Three linked together
    final List<String> three = ids([
      item("a", -5, pair: "c"),
      item("b", -5, pair: "c"),
      item("c", 5),
    ]);
    expect(three.expand((id) => id.split("+")).toList()..sort(),
        ["a", "b", "c"]);
    // Linked, but not transfers
    expect(
        ids([
          item("a", -5, pair: "b", isTransfer: false),
          item("b", 5, isTransfer: false)
        ]),
        ["a", "b"]);
  });

  test("the title", () {
    String? title(String outgoing, String incoming) => getTransferTitle(
          outgoing: outgoing,
          incoming: incoming,
          transferOut: "Transfer Out",
          transferIn: "Transfer In",
          transfer: "Transfer",
        );
    expect(title("Rent", "Rent "), "Rent");
    expect(title("", ""), null);
    expect(title("Rent", ""), "Rent");
    expect(title("", "Rent"), "Rent");
    expect(title("Bank Transfer Out", "Savings Transfer In"), "Transfer");
    expect(title("Rent", "Deposit"), "Rent / Deposit");
  });
}
