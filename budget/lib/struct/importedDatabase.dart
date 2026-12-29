import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:budget/database/tables.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

// Every database file that is about to replace the current one goes through
// prepareImportedDatabase first (import from a file and Drive restore).
//
// Upstream and this fork both use schema 47 and up for different changes, so the
// version number can't tell them apart. The fork_info table does.

const int lastPublicUpstreamSchema = 46;
const List<int> convertibleUpstreamSchemas = [47, 48];

// Tables that every Cashew database has, whatever its version
const List<String> _requiredTables = [
  "wallets",
  "categories",
  "transactions",
  "budgets",
  "app_settings",
];

// Settings about login, sync, backup and purchases belong to the app the file
// came from. They go back to the fork's defaults.
const Set<String> settingsToReset = {
  "databaseJustImported",
  // login
  "hasSignedIn",
  "currentUserEmail",
  "forceAutoLogin",
  "enableGoogleLoginFlyIn",
  "autoLoginDisabledOnWebTip",
  // sync and sharing
  "backupSync",
  "syncEveryChange",
  "devicesHaveBeenSynced",
  "lastSynced",
  "sharedBudgets",
  "sendTransactionsToServerQueue",
  "usersNicknames",
  // scanning
  "notificationScanning",
  "notificationScanningDebug",
  "emailScanning",
  "emailScanningPullToRefresh",
  "AutoTransactions-canReadEmails",
  "EmailAutoTransactions-amountOfEmails",
  // backup
  "autoBackups",
  "autoBackupsFrequency",
  "backupLimit",
  "numBackups",
  "lastBackup",
  "showBackupLimit",
  "canShowBackupReminderPopup",
  // purchases
  "purchaseID",
  "premiumPopupAddTransactionCount",
  "premiumPopupAddTransactionLastShown",
  "premiumPopupFreeSeen",
};

// Read by the app but not part of the default preferences
const Set<String> _knownSettingsWithoutDefault = {
  "migratedSetLongTermLoansAmountTo0",
  "numberFormatLocale",
};

class ImportRejected implements Exception {
  ImportRejected(this.message);
  final String message;
  @override
  String toString() => message;
}

class ConversionReport {
  ConversionReport({required this.sourceVersion});
  final int sourceVersion;
  // Rows copied, by table name
  final Map<String, int> copiedRows = {};
  // Data that has no place in this app, or that was changed
  final List<String> warnings = [];
  // Names only. Never put setting values here
  final List<String> unknownSettings = [];
  final List<String> resetSettings = [];

  @override
  String toString() => [
        "Converted from schema $sourceVersion.",
        "",
        for (MapEntry<String, int> table in copiedRows.entries)
          "${table.key}: ${table.value}",
        "",
        if (warnings.isEmpty) "Nothing was left out except settings.",
        ...warnings,
        "",
        "Settings this app doesn't have (${unknownSettings.length}): " +
            unknownSettings.join(", "),
        "",
        "Settings reset (${resetSettings.length}): " + resetSettings.join(", "),
      ].join("\n");
}

class PreparedImport {
  PreparedImport({required this.bytes, this.report});
  final Uint8List bytes;
  // Only set when the file had to be converted
  final ConversionReport? report;
}

String _quote(String name) => '"' + name.replaceAll('"', '""') + '"';

List<String> _tableNames(sqlite.Database db) => db
    .select("SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name NOT LIKE 'sqlite_%'")
    .map((row) => row["name"] as String)
    .toList();

int _count(sqlite.Database db, String table, [String where = ""]) =>
    db.select("SELECT COUNT(*) AS c FROM $table $where").first["c"] as int;

/// Checks [bytes] and converts them when needed. Throws [ImportRejected] with a
/// message for the user when the file can't be used. The current database is
/// never touched here, so it is safe to call before overwriting anything.
Future<PreparedImport> prepareImportedDatabase(
  Uint8List bytes, {
  required Map<String, dynamic> defaultSettings,
}) async {
  final Directory folder =
      await Directory.systemTemp.createTemp("cashew_import_");
  try {
    final File source = File(p.join(folder.path, "source.sqlite"));
    await source.writeAsBytes(bytes, flush: true);

    final bool needsConversion;
    try {
      needsConversion = _checkSource(source.path);
    } on sqlite.SqliteException {
      throw ImportRejected("This file is not a readable Cashew database.");
    }
    if (needsConversion == false) return PreparedImport(bytes: bytes);

    final File target = File(p.join(folder.path, "target.sqlite"));
    final ConversionReport report;
    try {
      // Let drift create the tables, so they can't differ from a fresh install
      await _openWithDrift(target, (db) => db.customSelect("SELECT 1").get());
      report = _copyAll(source.path, target.path, defaultSettings);
      // Read every row back the way the app does. A value the app doesn't know,
      // such as a new transaction type, fails here and not after overwriting
      await _openWithDrift(target, _readEverything);
    } on ImportRejected {
      rethrow;
    } catch (e) {
      throw ImportRejected("This file could not be converted: $e");
    }
    return PreparedImport(bytes: await target.readAsBytes(), report: report);
  } finally {
    await folder.delete(recursive: true);
  }
}

/// Returns true when the file has to be converted
bool _checkSource(String path) {
  final sqlite.Database db =
      sqlite.sqlite3.open(path, mode: sqlite.OpenMode.readOnly);
  try {
    final List<String> tables = _tableNames(db);
    if (_requiredTables.any((table) => tables.contains(table) == false))
      throw ImportRejected("This file is not a Cashew database.");
    if (db.select("PRAGMA integrity_check").first.values.first != "ok")
      throw ImportRejected("This database file is damaged.");

    final int version = db.userVersion;
    final bool isFork = tables.contains("fork_info") &&
        db
            .select("SELECT 1 FROM fork_info WHERE name = ?", [forkMarkerName])
            .isNotEmpty;
    if (isFork) {
      if (version > schemaVersionGlobal)
        throw ImportRejected("This backup was made by a newer version of this "
            "app (db-v$version, this app uses db-v$schemaVersionGlobal). "
            "Update the app first.");
      return false;
    }
    if (version >= 1 && version <= lastPublicUpstreamSchema) return false;
    if (convertibleUpstreamSchemas.contains(version)) return true;
    throw ImportRejected("This file uses database version $version. This app "
        "can only import official Cashew files up to db-v"
        "${convertibleUpstreamSchemas.last}.");
  } finally {
    db.dispose();
  }
}

Future<void> _openWithDrift(
    File file, Future<dynamic> Function(FinanceDatabase db) action) async {
  final FinanceDatabase db = FinanceDatabase(NativeDatabase(file));
  try {
    await action(db);
  } finally {
    await db.close();
  }
}

Future<void> _readEverything(FinanceDatabase db) async {
  for (final table in db.allTables) {
    await db.select(table).get();
  }
}

ConversionReport _copyAll(String sourcePath, String targetPath,
    Map<String, dynamic> defaultSettings) {
  final sqlite.Database db = sqlite.sqlite3.open(targetPath);
  try {
    db.execute("ATTACH DATABASE ? AS source", [sourcePath]);
    final ConversionReport report = ConversionReport(
        sourceVersion:
            db.select("PRAGMA source.user_version").first.values.first as int);
    final List<String> targetTables = _tableNames(db);
    final List<String> sourceTables = db
        .select("SELECT name FROM source.sqlite_master WHERE type = 'table' "
            "AND name NOT LIKE 'sqlite_%'")
        .map((row) => row["name"] as String)
        .toList();

    db.execute("BEGIN");
    for (String table in sourceTables) {
      final String from = "source." + _quote(table);
      if (targetTables.contains(table) == false) {
        final int rows = _count(db, from);
        if (rows > 0)
          report.warnings.add("$table: $rows rows left out. "
              "This app has no such table.");
        continue;
      }

      final Set<String> targetColumns = db
          .select("SELECT name FROM pragma_table_info(?)", [table])
          .map((row) => row["name"] as String)
          .toSet();
      final List<String> shared = [];
      for (final column in db.select(
          "SELECT name, dflt_value FROM pragma_table_info(?, 'source')",
          [table])) {
        final String name = column["name"];
        if (targetColumns.contains(name)) {
          shared.add(_quote(name));
          continue;
        }
        final int rows = _count(db, from,
            "WHERE ${_quote(name)} IS NOT NULL AND ${_quote(name)} IS NOT (${column["dflt_value"] ?? "NULL"})");
        if (rows > 0)
          report.warnings.add("$table.$name: $rows rows have data that was "
              "left out. This app has no such column.");
      }

      final String columns = shared.join(", ");
      db.execute("INSERT INTO main.${_quote(table)} ($columns) "
          "SELECT $columns FROM $from");
      final int expected = _count(db, from);
      final int copied = _count(db, "main." + _quote(table));
      if (copied != expected)
        throw ImportRejected("$table: only $copied of $expected rows copied.");
      report.copiedRows[table] = copied;
    }

    // This file never goes through the migrations that do this
    db.execute(markBalanceCorrectionsAsTransfers);
    _clearBrokenTransferLinks(db, report);
    db.execute(linkOldTransferSides);
    _convertSettings(db, report, defaultSettings);
    db.execute("COMMIT");
    db.execute("DETACH DATABASE source");
    return report;
  } finally {
    db.dispose();
  }
}

// A transfer side whose other side was deleted. The link points to nothing
void _clearBrokenTransferLinks(sqlite.Database db, ConversionReport report) {
  db.execute("UPDATE main.transactions SET paired_transaction_fk = NULL "
      "WHERE paired_transaction_fk IS NOT NULL AND paired_transaction_fk "
      "NOT IN (SELECT transaction_pk FROM main.transactions)");
  final int cleared = db.updatedRows;
  if (cleared > 0)
    report.warnings.add("transactions: $cleared links to a deleted transfer "
        "side cleared. The transactions themselves were kept.");
}

void _convertSettings(sqlite.Database db, ConversionReport report,
    Map<String, dynamic> defaultSettings) {
  for (final row in db.select(
      "SELECT settings_pk, settings_j_s_o_n AS settings FROM main.app_settings")) {
    final Map<String, dynamic> settings = json.decode(row["settings"]);
    final Map<String, dynamic> kept = {};
    settings.forEach((key, value) {
      if (settingsToReset.contains(key)) {
        report.resetSettings.add(key);
      } else if (_knownSettingsWithoutDefault.contains(key) ||
          (defaultSettings.containsKey(key) &&
              _isSameKind(defaultSettings[key], value))) {
        kept[key] = value;
      } else {
        report.unknownSettings.add(key);
      }
    });
    db.execute(
        "UPDATE main.app_settings SET settings_j_s_o_n = ? WHERE settings_pk = ?",
        [json.encode(kept), row["settings_pk"]]);
  }
}

// The same name can hold something else in a newer version
bool _isSameKind(dynamic defaultValue, dynamic value) {
  if (defaultValue == null || value == null) return true;
  if (defaultValue is bool) return value is bool;
  if (defaultValue is num) return value is num;
  if (defaultValue is String) return value is String;
  if (defaultValue is List) return value is List;
  if (defaultValue is Map) return value is Map;
  return true;
}
