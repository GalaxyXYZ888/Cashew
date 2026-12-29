import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:budget/database/tables.dart';
import 'package:budget/struct/importedDatabase.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

// All names and amounts here are invented.

const Map<String, dynamic> defaults = {
  "theme": "system",
  "selectedWalletPk": "0",
  "autoBackups": true,
  "hasSignedIn": false,
  "purchaseID": null,
  "percentagePrecision": 0,
};

late Directory folder;
int fileCount = 0;

String newPath() => p.join(folder.path, "db${fileCount++}.sqlite");

int seconds(int year, int month, int day) =>
    DateTime(year, month, day).millisecondsSinceEpoch ~/ 1000;

void addTransaction(sqlite.Database db, String pk, double amount,
    {String category = "1",
    String wallet = "0",
    String? pair,
    int month = 12,
    int second = 0,
    int? type}) {
  db.execute(
      "INSERT INTO transactions (transaction_pk, paired_transaction_fk, name, "
      "amount, note, category_fk, wallet_fk, date_created, income, paid, type) "
      "VALUES (?, ?, ?, ?, '', ?, ?, ?, ?, 1, ?)",
      [
        pk,
        pair,
        "Invented $pk",
        amount,
        category,
        wallet,
        seconds(2026, month, 5) + second,
        amount > 0 ? 1 : 0,
        type,
      ]);
}

void addSampleData(sqlite.Database db) {
  for (String pk in ["0", "1"])
    db.execute(
        "INSERT INTO wallets (wallet_pk, name, date_created, \"order\", currency, home_page_widget_display) "
        "VALUES (?, ?, 0, ?, 'eur', '[0,1]')",
        [pk, "Account $pk", int.parse(pk)]);
  for (String pk in ["0", "1", "2"])
    db.execute(
        "INSERT INTO categories (category_pk, name, date_created, \"order\", income) "
        "VALUES (?, ?, 0, ?, ?)",
        [pk, "Category $pk", int.parse(pk), pk == "2" ? 1 : 0]);
  db.execute(
      "INSERT INTO associated_titles (associated_title_pk, category_fk, title, date_created, \"order\") "
      "VALUES ('t1', '1', 'Invented shop', 0, 0)");
  addTransaction(db, "coffee", -1.2);
  addTransaction(db, "salary", 1000, category: "2");
  addTransaction(db, "old", -50.55, month: 3);
  addTransaction(db, "out", -200, category: "0");
  addTransaction(db, "in", 200, category: "0", wallet: "1", pair: "out");
  addTransaction(db, "correction", 12.34, category: "0", wallet: "1");
  db.execute(
      "INSERT INTO app_settings (settings_pk, settings_j_s_o_n, date_updated) VALUES (1, ?, 0)",
      [
        json.encode({
          "theme": "dark",
          "selectedWalletPk": "1",
          "migratedSetLongTermLoansAmountTo0": true,
          "autoBackups": false,
          "hasSignedIn": true,
          "purchaseID": "something",
          "percentagePrecision": "now a string",
          "onlyInNewerVersions": 3,
        })
      ]);
}

/// A made-up official database with the v48 layout
Uint8List upstreamV48(
    {int version = 48, void Function(sqlite.Database db)? change}) {
  final String path = newPath();
  final sqlite.Database db = sqlite.sqlite3.open(path);
  db.execute(File("test/fixtures/upstream_v48_schema.sql").readAsStringSync());
  addSampleData(db);
  change?.call(db);
  db.userVersion = version;
  db.dispose();
  return File(path).readAsBytesSync();
}

Future<Uint8List> forkDatabase({void Function(sqlite.Database db)? change}) async {
  final String path = newPath();
  final FinanceDatabase db = FinanceDatabase(NativeDatabase(File(path)));
  await db.customSelect("SELECT 1").get();
  await db.close();
  final sqlite.Database raw = sqlite.sqlite3.open(path);
  addSampleData(raw);
  change?.call(raw);
  raw.dispose();
  return File(path).readAsBytesSync();
}

/// Schema 48 had one more column, which said if a transfer counts
void backToV48(sqlite.Database db) {
  db.execute("ALTER TABLE transactions ADD COLUMN count_in_totals INTEGER "
      "NOT NULL DEFAULT 1 CHECK (\"count_in_totals\" IN (0, 1))");
  db.execute("UPDATE transactions SET is_transfer = 1, count_in_totals = 0 "
      "WHERE category_fk = '0'");
  db.userVersion = 48;
}

/// The fork's schema 47 doesn't know about transfers
void backToV47(sqlite.Database db) {
  db.execute("ALTER TABLE transactions DROP COLUMN is_transfer");
  db.userVersion = 47;
}

/// The fork's schema 47 only adds fork_info, so this is schema 46
Future<Uint8List> upstreamV46() => forkDatabase(change: (db) {
      backToV47(db);
      db.execute("DROP TABLE fork_info");
      db.userVersion = 46;
    });

/// transaction_pk|is_transfer|other side it links to|category
List<String> transferColumns(Uint8List bytes) => read(
    bytes,
    (db) => db
        .select("SELECT transaction_pk, is_transfer, "
            "IFNULL(paired_transaction_fk, '-') AS pair, category_fk "
            "FROM transactions ORDER BY transaction_pk")
        .map((row) => row.values.join("|"))
        .toList());

const List<String> expectedTransferColumns = [
  "coffee|0|-|1",
  "correction|1|-|0",
  "in|1|out|0",
  "old|0|-|1",
  "out|1|-|0",
  "salary|0|-|2",
];

/// Transfers from before the app linked the two sides
void addUnlinkedTransfers(sqlite.Database db) {
  void add(String pk, double amount, int second, {String wallet = "0"}) =>
      addTransaction(db, pk, amount,
          category: "0", month: 6, second: second, wallet: wallet);
  add("a out", -70, 12);
  add("a in", 65, 13, wallet: "1"); // Another currency
  // Editing one side moved it to second 30
  add("b out", -40, 90);
  add("b in", 40, 65, wallet: "1");
  // Two possible matches
  add("c out", -5, 200);
  add("c in 1", 5, 200, wallet: "1");
  add("c in 2", 5, 201, wallet: "1");
  // The same account, the same direction, or not the same moment
  add("d out", -8, 300);
  add("d in", 8, 300);
  add("e out", -9, 400);
  add("e out 2", -9, 400, wallet: "1");
  add("f out", -11, 500);
  add("f in", 12, 505, wallet: "1");
}

const List<String> expectedLinks = ["a out > a in", "b out > b in", "in > out"];

List<String> links(Uint8List bytes) => read(
    bytes,
    (db) => db
        .select("SELECT transaction_pk || ' > ' || paired_transaction_fk AS l "
            "FROM transactions WHERE paired_transaction_fk IS NOT NULL ORDER BY l")
        .map((row) => row["l"] as String)
        .toList());

T read<T>(Uint8List bytes, T Function(sqlite.Database db) action) {
  final String path = newPath();
  File(path).writeAsBytesSync(bytes);
  final sqlite.Database db = sqlite.sqlite3.open(path);
  try {
    return action(db);
  } finally {
    db.dispose();
  }
}

/// Everything that has to match the official app, rounded to cents
Map<String, Object> totals(Uint8List bytes) => read(bytes, (db) {
      List<String> rows(String sql) =>
          db.select(sql).map((row) => row.values.join("|")).toList();
      return {
        "accounts": rows(
            "SELECT wallet_pk, name, currency FROM wallets ORDER BY wallet_pk"),
        "balances": rows("SELECT wallet_fk, CAST(ROUND(SUM(amount) * 100) AS INTEGER) "
            "FROM transactions WHERE paid = 1 GROUP BY wallet_fk ORDER BY wallet_fk"),
        "transactions": rows("SELECT COUNT(*) FROM transactions"),
        "months": rows(
            "SELECT strftime('%Y-%m', date_created, 'unixepoch', 'localtime') AS month, income, "
            "CAST(ROUND(SUM(amount) * 100) AS INTEGER), COUNT(*) FROM transactions "
            "WHERE paid = 1 AND category_fk != '0' GROUP BY month, income ORDER BY month, income"),
      };
    });

Future<PreparedImport> prepare(Uint8List bytes) =>
    prepareImportedDatabase(bytes, defaultSettings: defaults);

Matcher rejects(String text) => throwsA(isA<ImportRejected>()
    .having((error) => error.message, "message", contains(text)));

void main() {
  setUpAll(() => folder = Directory.systemTemp.createTempSync("cashew_test_"));
  tearDownAll(() => folder.deleteSync(recursive: true));

  group("converting an official v48 file", () {
    test("keeps accounts, balances, counts and monthly totals", () async {
      final Uint8List source = upstreamV48();
      final PreparedImport result = await prepare(source);

      expect(totals(result.bytes), totals(source));
      expect(result.report!.copiedRows["transactions"], 6);
      expect(result.report!.copiedRows["wallets"], 2);
      expect(result.report!.copiedRows["categories"], 3);
      expect(result.report!.copiedRows["associated_titles"], 1);
      expect(result.report!.warnings, isEmpty);
    });

    test("marks balance corrections as transfers that don't count", () async {
      final PreparedImport result = await prepare(upstreamV48());
      expect(transferColumns(result.bytes), expectedTransferColumns);
    });

    test("links old transfers that were never linked", () async {
      final PreparedImport result =
          await prepare(upstreamV48(change: addUnlinkedTransfers));
      expect(links(result.bytes), expectedLinks);
    });

    test("gives a database this app recognizes as its own", () async {
      final PreparedImport result = await prepare(upstreamV48());
      read(result.bytes, (db) => expect(db.userVersion, schemaVersionGlobal));

      final PreparedImport again = await prepare(result.bytes);
      expect(again.report, isNull);
      expect(again.bytes, result.bytes);
    });

    test("keeps good transfer links and clears broken ones", () async {
      final PreparedImport result = await prepare(upstreamV48(
          change: (db) => addTransaction(db, "lonely", -5, pair: "deleted")));
      final Map<String, Object?> links = read(
          result.bytes,
          (db) => {
                for (final row in db.select(
                    "SELECT transaction_pk, paired_transaction_fk FROM transactions"))
                  row["transaction_pk"] as String: row["paired_transaction_fk"]
              });
      expect(links["in"], "out");
      expect(links.containsKey("lonely"), true);
      expect(links["lonely"], isNull);
      expect(result.report!.warnings.single, contains("1 links"));
    });

    test("warns about data in columns and tables that only v48 has", () async {
      final PreparedImport result = await prepare(upstreamV48(change: (db) {
        db.execute("UPDATE wallets SET archived = 1 WHERE wallet_pk = '1'");
        db.execute("UPDATE wallets SET emoji_icon_name = 'x'");
        db.execute(
            "INSERT INTO tags (tag_pk, name, date_created, \"order\") VALUES ('g', 'Tag', 0, 0)");
      }));
      final String warnings = result.report!.warnings.join("\n");
      expect(result.report!.warnings.length, 3);
      expect(warnings, contains("wallets.archived: 1 rows"));
      expect(warnings, contains("wallets.emoji_icon_name: 2 rows"));
      expect(warnings, contains("tags: 1 rows"));
    });

    test("copies known settings, resets login, backup and purchases", () async {
      final PreparedImport result = await prepare(upstreamV48());
      final Map<String, dynamic> settings = read(
          result.bytes,
          (db) => json.decode(db
              .select("SELECT settings_j_s_o_n AS s FROM app_settings")
              .single["s"]));
      expect(settings, {
        "theme": "dark",
        "selectedWalletPk": "1",
        "migratedSetLongTermLoansAmountTo0": true,
      });
      expect(result.report!.unknownSettings,
          ["percentagePrecision", "onlyInNewerVersions"]);
      expect(result.report!.resetSettings,
          ["autoBackups", "hasSignedIn", "purchaseID"]);
      expect(result.report.toString(), isNot(contains("something")));
    });

    test("refuses values this app can't read", () async {
      await expectLater(
          prepare(upstreamV48(
              change: (db) => addTransaction(db, "future", -1, type: 99))),
          rejects("could not be converted"));
    });
  });

  group("choosing what to do with a file", () {
    test("official files up to schema 46 are accepted as they are", () async {
      final Uint8List source = await upstreamV46();
      final PreparedImport result = await prepare(source);
      expect(result.report, isNull);
      expect(result.bytes, source);
    });

    test("an official v47 file is converted, not mistaken for the fork's",
        () async {
      final PreparedImport result = await prepare(upstreamV48(version: 47));
      expect(result.report!.sourceVersion, 47);
    });

    test("other files are rejected", () async {
      await expectLater(prepare(Uint8List.fromList(utf8.encode("not a database"))),
          rejects("not a readable"));
      await expectLater(prepare(Uint8List(0)), rejects("not a Cashew"));
      await expectLater(
          prepare(upstreamV48(version: 49)), rejects("db-v48"));
      await expectLater(prepare(upstreamV48(version: 0)), rejects("version 0"));
      await expectLater(
          prepare(await forkDatabase(
              change: (db) => db.userVersion = schemaVersionGlobal + 1)),
          rejects("newer version"));
      final Uint8List full = upstreamV48();
      await expectLater(prepare(full.sublist(0, full.length ~/ 2)),
          throwsA(isA<ImportRejected>()));
    });

    test("no temporary copies are left behind", () async {
      int leftovers() => Directory.systemTemp
          .listSync()
          .where((entry) => entry.path.contains("cashew_import_"))
          .length;
      final int before = leftovers();
      await prepare(upstreamV48());
      await expectLater(
          prepare(upstreamV48(version: 49)), throwsA(isA<ImportRejected>()));
      expect(leftovers(), before);
    });
  });

  Future<Uint8List> migrate(Uint8List source) async {
    final String path = newPath();
    File(path).writeAsBytesSync(source);
    final FinanceDatabase db = FinanceDatabase(NativeDatabase(File(path)));
    await db.select(db.transactions).get();
    await db.close();
    return File(path).readAsBytesSync();
  }

  Future<void> checkMigration(Uint8List source) async {
    final Uint8List migrated = await migrate(source);
    expect(totals(migrated), totals(source));
    expect(transferColumns(migrated), expectedTransferColumns);
    expect((await prepare(migrated)).report, isNull);
    read(migrated, (db) {
      expect(db.userVersion, schemaVersionGlobal);
      expect(db.select("SELECT name FROM fork_info").single["name"],
          forkMarkerName);
    });
  }

  test("migrating schema 46 keeps the data and adds the fork marker",
      () async => checkMigration(await upstreamV46()));

  test("migrating a phase 1 backup (schema 47) keeps the data", () async {
    final Uint8List source = await forkDatabase(change: backToV47);
    // Drive restore and file import accept it as it is
    expect((await prepare(source)).report, isNull);
    await checkMigration(source);
  });

  test("migrating schema 48 keeps the data and drops the old switch", () async {
    final Uint8List source = await forkDatabase(change: (db) {
      backToV48(db);
      db.execute("UPDATE transactions SET count_in_totals = 1 "
          "WHERE transaction_pk = 'out'");
    });
    expect((await prepare(source)).report, isNull);
    await checkMigration(source);
  });

  test("migrating links old transfers and gives both sides one category",
      () async {
    final Uint8List result = await migrate(await forkDatabase(change: (db) {
      addUnlinkedTransfers(db);
      backToV48(db);
      db.execute("UPDATE transactions SET category_fk = '1' "
          "WHERE transaction_pk IN ('a out', 'b in', 'c out')");
    }));
    expect(links(result), expectedLinks);
    final List<String> rows = transferColumns(result);
    expect(
        rows,
        containsAll([
          "a in|1|-|1",
          "a out|1|a in|1",
          "b in|1|-|1",
          "b out|1|b in|1",
          "c in 1|1|-|0",
          "c out|1|-|1",
        ]));
  });

  // Runs on a copy of a real export. Prints counts and setting names only:
  // CASHEW_EXPORT=/path/to/copy.sqlite flutter test test/imported_database_test.dart
  final String? export = Platform.environment["CASHEW_EXPORT"];
  test("a real export converts with identical totals", () async {
    final Uint8List source = File(export!).readAsBytesSync();
    final PreparedImport result = await prepare(source);
    final Map<String, Object> before = totals(source);
    final Map<String, Object> after = totals(result.bytes);
    // Not expect(after, before): a failure would print private data
    for (String key in before.keys)
      expect(json.encode(after[key]) == json.encode(before[key]), true,
          reason: "$key differ");
    print(result.report!.copiedRows);
    print(result.report!.warnings.join("\n"));
  }, skip: export == null ? "set CASHEW_EXPORT to run this" : false);
}
