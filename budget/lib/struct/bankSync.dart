import 'dart:convert';
import 'dart:math';

import 'package:budget/database/tables.dart';
import 'package:budget/struct/bankApi.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

// Fetches the movements of the bank into the inbox. The key and the session are
// only in the secure storage of the phone: never in the database, the settings,
// the logs or a backup.

const String bankShownName = "ABANCA";
const String _bankName = "Abanca";
const String _bankCountry = "PT";

const Duration automaticSyncInterval = Duration(minutes: 15);
const Duration rateLimitWait = Duration(hours: 6);
// An older balance says little about the account in the app
const Duration balanceIsRecent = Duration(hours: 24);
const Duration reconnectWarning = Duration(days: 7);
// The bank can add a movement to a day that was already fetched
const int daysFetchedAgain = 7;

/// An account as the bank lists it after a login
class SessionAccount {
  SessionAccount({
    required this.uid,
    required this.identificationHash,
    required this.lastDigits,
    required this.name,
    required this.currency,
  });
  // Changes with every login
  final String uid;
  final String identificationHash;
  final String lastDigits;
  final String name;
  final String currency;

  // ABANCA sends XXX, the official code for no currency
  bool get hasCurrency => currency != "" && currency.toUpperCase() != "XXX";

  factory SessionAccount.fromBank(Map<String, dynamic> account) {
    final dynamic id = account["account_id"];
    final String number = (id is Map
            ? id["iban"] ??
                (id["other"] is Map ? id["other"]["identification"] : null)
            : null)
        .toString();
    return SessionAccount(
      uid: account["uid"].toString(),
      identificationHash: account["identification_hash"].toString(),
      lastDigits: id == null || number == "null"
          ? ""
          : number.substring(max(0, number.length - 4)),
      name: (account["product"] ?? account["details"] ?? "").toString().trim(),
      currency: (account["currency"] ?? "").toString(),
    );
  }

  factory SessionAccount.fromJson(Map<String, dynamic> json) => SessionAccount(
        uid: json["uid"],
        identificationHash: json["hash"],
        lastDigits: json["digits"],
        name: json["name"],
        currency: json["currency"],
      );

  Map<String, dynamic> toJson() => {
        "uid": uid,
        "hash": identificationHash,
        "digits": lastDigits,
        "name": name,
        "currency": currency,
      };
}

/// What is in the account according to the bank
class BankBalance {
  BankBalance({
    required this.identificationHash,
    required this.amount,
    required this.currency,
    required this.type,
    required this.time,
  });
  final String identificationHash;
  final double amount;
  final String currency;
  final String type;
  final DateTime time;

  // The best one first. Booked ones fit the movements, because those are booked
  // too. The available ones can already be without payments that come later
  static const List<String> _booked = ["ITBD", "CLBD", "XPCD"];
  static const List<String> _available = ["ITAV", "CLAV", "FWAV"];

  bool get isAvailable => _available.contains(type);

  static BankBalance? read(
      List<dynamic> balances, String identificationHash, DateTime now) {
    BankBalance? best;
    int bestRank = 100;
    for (dynamic balance in balances) {
      if (balance is! Map || balance["balance_amount"] is! Map) continue;
      final double? amount =
          double.tryParse(balance["balance_amount"]["amount"].toString());
      if (amount == null || amount.isFinite == false) continue;
      final String type = balance["balance_type"].toString();
      final int index = [..._booked, ..._available].indexOf(type);
      final int rank = index == -1 ? 99 : index;
      if (rank >= bestRank) continue;
      bestRank = rank;
      best = BankBalance(
        identificationHash: identificationHash,
        amount: amount,
        currency: balance["balance_amount"]["currency"].toString(),
        type: type,
        time: now,
      );
    }
    return best;
  }

  factory BankBalance.fromJson(Map<String, dynamic> json) => BankBalance(
        identificationHash: json["hash"],
        amount: json["amount"].toDouble(),
        currency: json["currency"],
        type: json["type"],
        time: DateTime.parse(json["time"]).toLocal(),
      );

  Map<String, dynamic> toJson() => {
        "hash": identificationHash,
        "amount": amount,
        "currency": currency,
        "type": type,
        "time": time.toUtc().toIso8601String(),
      };
}

class BankSession {
  BankSession({
    required this.sessionId,
    required this.validUntil,
    required this.accounts,
    this.hasBalances = false,
    this.isEnded = false,
  });
  final String sessionId;
  final DateTime validUntil;
  final List<SessionAccount> accounts;
  // The first logins only asked for the movements
  final bool hasBalances;
  // The bank said so, before the date
  final bool isEnded;

  bool isOver(DateTime now) => isEnded || now.isBefore(validUntil) == false;

  factory BankSession.fromJson(Map<String, dynamic> json) => BankSession(
        sessionId: json["id"],
        validUntil: DateTime.parse(json["validUntil"]).toLocal(),
        accounts: [
          for (dynamic account in json["accounts"])
            SessionAccount.fromJson(account)
        ],
        hasBalances: json["hasBalances"] == true,
        isEnded: json["isEnded"] == true,
      );

  Map<String, dynamic> toJson() => {
        "id": sessionId,
        "validUntil": validUntil.toUtc().toIso8601String(),
        "accounts": [for (SessionAccount account in accounts) account.toJson()],
        "hasBalances": hasBalances,
        "isEnded": isEnded,
      };
}

/// A movement of the bank, read but not saved yet
class FetchedMovement {
  FetchedMovement._({
    required this.raw,
    required this.reference,
    required this.name,
    required this.amount,
    required this.currency,
    required this.bookingDate,
    required this.valueDate,
    required this.referenceDate,
  });
  final Map<String, dynamic> raw;
  final String? reference;
  final String name;
  // Negative when it left the account
  final double amount;
  final String currency;
  final DateTime bookingDate;
  final DateTime? valueDate;
  final DateTime? referenceDate;

  /// Null when it isn't booked yet, because those can still change
  static FetchedMovement? read(Map<String, dynamic> raw) {
    if (raw["status"] != "BOOK") return null;
    final dynamic money = raw["transaction_amount"];
    final double? amount =
        money is Map ? double.tryParse(money["amount"].toString()) : null;
    final dynamic direction = raw["credit_debit_indicator"];
    final String reference = (raw["entry_reference"] ?? "").toString().trim();
    final DateTime? referenceDate = DateTime.tryParse(
            RegExp(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?([+-]\d\d:\d\d|Z)")
                    .stringMatch(reference) ??
                "")
        ?.toLocal();
    final DateTime? valueDate = _day(raw["value_date"]);
    final DateTime? bookingDate =
        _day(raw["booking_date"]) ?? valueDate ?? referenceDate;
    if (amount == null ||
        bookingDate == null ||
        (direction != "CRDT" && direction != "DBIT"))
      throw BankException("The bank sent a movement that can't be read.");
    final dynamic lines = raw["remittance_information"];
    final dynamic other = raw[direction == "DBIT" ? "creditor" : "debtor"];
    final String description = lines is List ? lines.join(" ") : "";
    final String otherName =
        other is Map ? (other["name"] ?? "").toString() : "";
    return FetchedMovement._(
      raw: raw,
      reference: reference == "" ? null : reference,
      name: description.trim() != ""
          ? description
          : otherName.trim() != ""
              ? otherName
              : "No description",
      amount: direction == "DBIT" ? -amount.abs() : amount.abs(),
      currency: money["currency"].toString(),
      bookingDate:
          DateTime(bookingDate.year, bookingDate.month, bookingDate.day),
      valueDate: valueDate,
      referenceDate: referenceDate,
    );
  }

  static DateTime? _day(dynamic value) {
    final DateTime? date = DateTime.tryParse(value?.toString() ?? "");
    return date == null ? null : DateTime(date.year, date.month, date.day);
  }

  static String _hash(List<dynamic> values) =>
      sha256.convert(utf8.encode(json.encode(values))).toString();

  List<dynamic> get _what => [
        raw["booking_date"],
        raw["value_date"],
        raw["transaction_amount"],
        raw["credit_debit_indicator"],
        raw["creditor"],
        raw["debtor"],
        raw["remittance_information"],
      ];

  // For movements without a reference
  late final String contentKey = "content " + _hash(_what);
  // For different movements with the same reference
  late final String sharedReferenceKey =
      "$reference " + _hash([..._what, raw["balance_after_transaction"]]);
}

/// Which of [fetched] are new, with the key to save them with. [fetched] has
/// everything of this sync until now, because equal movements are counted.
/// [saved] has the ones that are there already, by their key
Map<String, FetchedMovement> findNewMovements(
    List<FetchedMovement> fetched, Map<String, BankMovement> saved) {
  final Map<String, Set<String>> perReference = {};
  for (FetchedMovement movement in fetched)
    if (movement.reference != null)
      perReference
          .putIfAbsent(movement.reference!, () => {})
          .add(movement.sharedReferenceKey);
  final Map<String, int> equalOnes = {};
  final Map<String, FetchedMovement> result = {};
  for (FetchedMovement movement in fetched) {
    final String? reference = movement.reference;
    if (reference == null) {
      // Two identical coffees on one day are two movements
      final int number = equalOnes.update(movement.contentKey, (n) => n + 1,
          ifAbsent: () => 1);
      final String key = "${movement.contentKey} $number";
      if (saved.containsKey(key) == false) result[key] = movement;
      continue;
    }
    if (saved.containsKey(movement.sharedReferenceKey)) continue;
    final BankMovement? same = saved[reference];
    final bool isShared = perReference[reference]!.length > 1;
    if (same == null) {
      result[isShared ? movement.sharedReferenceKey : reference] = movement;
      continue;
    }
    // The bank can still change the text of a movement, but not its amount
    final bool isSame = isShared
        ? FetchedMovement.read(json.decode(same.rawJson))?.sharedReferenceKey ==
            movement.sharedReferenceKey
        : (same.amount - movement.amount).abs() < 0.005;
    if (isSame == false) result[movement.sharedReferenceKey] = movement;
  }
  return result;
}

enum BankState {
  // Nothing chosen yet
  noKey,
  // There is a key, and it never logged in or the login is over
  noLogin,
  // Logged in, but it isn't known yet which account to follow
  noAccount,
  connected,
}

class BankSync extends ChangeNotifier {
  BankSync({
    http.Client? client,
    this.now = DateTime.now,
    Future<bool> Function(Uri url)? openBrowser,
  })  : _client = client,
        _openBrowser = openBrowser ??
            ((url) => launchUrl(url, mode: LaunchMode.externalApplication));

  final http.Client? _client;
  final DateTime Function() now;
  final Future<bool> Function(Uri url) _openBrowser;

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      keyCipherAlgorithm:
          KeyCipherAlgorithm.RSA_ECB_OAEPwithSHA_256andMGF1Padding,
      storageCipherAlgorithm: StorageCipherAlgorithm.AES_GCM_NoPadding,
    ),
  );
  static const String _keyKey = "bankKey";
  static const String _appIdKey = "bankAppId";
  static const String _sessionKey = "bankSession";
  static const String _loginKey = "bankLogin";
  static const String _balanceKey = "bankBalance";
  // Not a secret
  static const String _waitKey = "bankWaitUntil";
  static const String _balanceWaitKey = "bankBalanceWaitUntil";

  final Set<String> _answered = {};
  Future<void>? _running;
  BankApi? _api;
  BankSession? session;
  // The account that is followed
  BankAccount? account;
  bool isLoaded = false;
  bool isSyncing = false;
  // Logging in or checking the key
  bool isBusy = false;
  BankException? error;
  BankBalance? _balance;
  // Without a balance the movements still work
  BankException? balanceError;

  /// The last balance of the account that is followed
  BankBalance? get balance => state == BankState.connected &&
          _balance?.identificationHash == account!.identificationHash
      ? _balance
      : null;

  /// Not when the movements were updated without it: they wouldn't fit
  bool get hasRecentBalance =>
      balance != null &&
      balance!.time.isBefore(account!.lastSync ?? balance!.time) == false &&
      now().difference(balance!.time).abs() < balanceIsRecent;
  bool get mustLogInForBalance =>
      state == BankState.connected && session!.hasBalances == false;

  BankState get state {
    if (_api == null) return BankState.noKey;
    if (session == null || session!.isOver(now())) return BankState.noLogin;
    return account == null ? BankState.noAccount : BankState.connected;
  }

  bool get hasKey => _api != null;

  /// It worked before, and now a new login is needed
  bool get mustReconnect => account != null && state != BankState.connected;
  bool get endsSoon =>
      state == BankState.connected &&
      session!.validUntil.difference(now()) < reconnectWarning;

  DateTime? get waitUntil => _getWait(_waitKey);

  DateTime? _getWait(String key) {
    final int? time = sharedPreferences.getInt(key);
    if (time == null) return null;
    final DateTime until = DateTime.fromMillisecondsSinceEpoch(time);
    // Also when the clock of the phone was wrong
    return until.isAfter(now()) &&
            until.isBefore(now().add(rateLimitWait + Duration(minutes: 1)))
        ? until
        : null;
  }

  Future<void> load() async {
    try {
      final String? pem = await _storage.read(key: _keyKey);
      final String? appId = await _storage.read(key: _appIdKey);
      final String? savedSession = await _storage.read(key: _sessionKey);
      _api = pem == null || appId == null
          ? null
          : BankApi(pem: pem, appId: appId, client: _client);
      session = savedSession == null
          ? null
          : BankSession.fromJson(json.decode(savedSession));
      final String? savedBalance = await _storage.read(key: _balanceKey);
      _balance = savedBalance == null
          ? null
          : BankBalance.fromJson(json.decode(savedBalance));
    } catch (_) {
      // Android can lose the key of the storage. Then it starts over
      _api = null;
      session = null;
    }
    await _loadAccount();
    isLoaded = true;
    notifyListeners();
  }

  Future<void> _loadAccount() async {
    final List<BankAccount> all =
        await database.select(database.bankAccounts).get();
    account = null;
    for (BankAccount saved in all)
      if (session == null || _sessionAccount(saved) != null) account = saved;
  }

  SessionAccount? _sessionAccount(BankAccount saved) {
    for (SessionAccount account in session?.accounts ?? [])
      if (account.identificationHash == saved.identificationHash)
        return account;
    return null;
  }

  Future<void> _saveSession(BankSession? value) async {
    session = value;
    if (value == null) {
      await _storage.delete(key: _sessionKey);
    } else {
      await _storage.write(
          key: _sessionKey, value: json.encode(value.toJson()));
    }
  }

  Future<T> _busy<T>(Future<T> Function() work) async {
    isBusy = true;
    error = null;
    notifyListeners();
    try {
      return await work();
    } on BankException catch (e) {
      error = e;
      rethrow;
    } catch (_) {
      // Without details, they could have something secret in them
      error = BankException("Something went wrong. Try again.");
      throw error!;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  /// Checks the key with Enable Banking before it is kept
  Future<void> saveKey(String pem, String appId) => _busy(() async {
        parsePrivateKey(pem);
        final BankApi api = BankApi(pem: pem, appId: appId, client: _client);
        final Map<String, dynamic> application = await api.getApplication();
        if (application["active"] == false)
          throw BankException("This key isn't active at Enable Banking.");
        final dynamic pages = application["redirect_urls"];
        if (pages is List && pages.contains(bankCallbackPage) == false)
          throw BankException(
              "$bankCallbackPage isn't registered for this key.");
        await _storage.write(key: _keyKey, value: pem);
        await _storage.write(key: _appIdKey, value: appId);
        _api = api;
      });

  /// Opens the login of the bank in the browser. [finishLogin] does the rest
  Future<void> startLogin() => _busy(() async {
        final BankApi api = _api!;
        final Map<String, dynamic> bank =
            await api.getBank(_bankName, _bankCountry);
        final dynamic seconds = bank["maximum_consent_validity"];
        final Random random = Random.secure();
        final String state = base64Url
            .encode(List.generate(32, (_) => random.nextInt(256)))
            .replaceAll("=", "");
        final Uri url = await api.startLogin(
          bank: bank,
          state: state,
          // A bit less than the maximum, the clocks can be different
          validUntil: now().add(
              Duration(seconds: seconds is int ? seconds : 90 * 24 * 3600) -
                  Duration(hours: 1)),
        );
        // The app can be closed while the browser is open
        await _storage.write(key: _loginKey, value: state);
        if (await _openBrowser(url) == false)
          throw BankException("The browser can't be opened.");
      });

  /// Handles the answer of the callback page. False when it isn't the answer
  /// to the last login that was started here
  Future<bool> finishLogin(Uri answer) async {
    if (isLoaded == false) await load();
    final String? expected = await _storage.read(key: _loginKey);
    if (expected == null || answer.queryParameters["state"] != expected)
      return false;
    // Every answer only works once, and Android can send it twice
    if (_answered.add(expected) == false) return false;
    await _storage.delete(key: _loginKey);
    // It still uses the old login
    await _running;
    await _busy(() async {
      final String? code = answer.queryParameters["code"];
      if (code == null || code == "" || _api == null)
        throw BankException(answer.queryParameters["error"] == "access_denied"
            ? "The login was cancelled."
            : "The bank didn't finish the login.");
      final Map<String, dynamic> result = await _api!.createSession(code);
      if (result["accounts"] is! List || result["accounts"].isEmpty)
        throw BankException("$bankShownName didn't share an account.");
      final DateTime? validUntil =
          DateTime.tryParse(result["access"]?["valid_until"]?.toString() ?? "");
      await _saveSession(BankSession(
        sessionId: result["session_id"],
        validUntil: (validUntil ?? now().add(Duration(days: 90))).toLocal(),
        accounts: [
          for (dynamic account in result["accounts"] ?? [])
            SessionAccount.fromBank(account)
        ],
        hasBalances: result["access"]?["balances"] != false,
      ));
      balanceError = null;
      await _loadAccount();
      final BankAccount? known = account;
      if (known != null) {
        await (database.update(database.bankAccounts)
              ..where((a) => a.bankAccountPk.equals(known.bankAccountPk)))
            .write(BankAccountsCompanion(
          uid: Value(_sessionAccount(known)!.uid),
          consentExpiry: Value(session!.validUntil),
        ));
        await _loadAccount();
      }
    });
    return true;
  }

  /// To recognize the right account: how many movements it had in the last 30
  /// days, and in which currency. Null when it isn't known
  Future<({int count, String? currency})?> getRecentMovements(
      SessionAccount account) async {
    try {
      int count = 0;
      String? currency = account.hasCurrency ? account.currency : null;
      await for (List<Map<String, dynamic>> page in _getPages(
          account.uid, now().subtract(Duration(days: 30)),
          longest: false)) {
        count += page.length;
        for (Map<String, dynamic> movement in page)
          currency ??= movement["transaction_amount"]?["currency"]?.toString();
      }
      return (count: count, currency: currency);
    } on BankException {
      return null;
    }
  }

  /// Follows [chosen] from now on, for the account [walletPk] of the app
  Future<void> linkAccount(
      SessionAccount chosen, String walletPk, DateTime startDate) async {
    await database
        .into(database.bankAccounts)
        .insert(BankAccountsCompanion.insert(
          walletFk: walletPk,
          identificationHash: chosen.identificationHash,
          uid: Value(chosen.uid),
          bankName: bankShownName,
          country: _bankCountry,
          startDate: DateTime(startDate.year, startDate.month, startDate.day),
          consentExpiry: Value(session?.validUntil),
        ));
    await _loadAccount();
    notifyListeners();
  }

  Future<void> changeAccount({String? walletPk, DateTime? startDate}) async {
    await (database.update(database.bankAccounts)
          ..where((a) => a.bankAccountPk.equals(account!.bankAccountPk)))
        .write(BankAccountsCompanion(
      walletFk: Value.absentIfNull(walletPk),
      startDate: Value.absentIfNull(startDate == null
          ? null
          : DateTime(startDate.year, startDate.month, startDate.day)),
      // An earlier day has to be fetched again
      lastSync: startDate != null && startDate.isBefore(account!.startDate)
          ? Value(null)
          : Value.absent(),
    ));
    await _loadAccount();
    notifyListeners();
  }

  /// Forgets the key and the login. The inbox stays
  Future<void> disconnect() => _busy(() async {
        try {
          if (session != null && session!.isOver(now()) == false)
            await _api?.deleteSession(session!.sessionId);
        } on BankException {
          // It also ends by itself
        }
        for (String key in [
          _keyKey,
          _appIdKey,
          _sessionKey,
          _loginKey,
          _balanceKey
        ]) await _storage.delete(key: key);
        await sharedPreferences.remove(_waitKey);
        await sharedPreferences.remove(_balanceWaitKey);
        _balance = null;
        balanceError = null;
        _api = null;
        session = null;
      });

  Stream<List<Map<String, dynamic>>> _getPages(String uid, DateTime from,
      {required bool longest}) async* {
    final Set<String> seen = {};
    String? next;
    do {
      final ({List<Map<String, dynamic>> movements, String? next}) page;
      try {
        page = await _api!.getMovements(uid,
            from: from, longest: longest, continuationKey: next);
      } on BankException catch (e) {
        // Too long ago for the bank: take what there is
        if (e.code == "WRONG_TRANSACTIONS_PERIOD" &&
            longest == false &&
            next == null) {
          yield* _getPages(uid, from, longest: true);
          return;
        }
        rethrow;
      }
      yield page.movements;
      next = page.next;
      if (next != null && seen.add(next) == false)
        throw BankException("The bank keeps sending the same page.");
    } while (next != null);
  }

  /// Fetches new movements. The automatic ones are skipped shortly after
  /// another one. Never throws: what went wrong is in [error]
  Future<void> sync({bool automatic = false}) =>
      _running = _sync(automatic: automatic);

  Future<void> _sync({required bool automatic}) async {
    if (isSyncing) return _running;
    if (isBusy) return;
    isSyncing = true;
    BankSession? usedSession;
    try {
      if (isLoaded == false) await load();
      usedSession = session;
      await _loadAccount();
      final BankAccount? account = this.account;
      if (state != BankState.connected || account == null) return;
      final DateTime start = now();
      final Duration? sinceLast =
          account.lastSync == null ? null : start.difference(account.lastSync!);
      if (automatic &&
          (waitUntil != null ||
              (sinceLast != null &&
                  sinceLast.isNegative == false &&
                  sinceLast < automaticSyncInterval))) return;
      error = null;
      notifyListeners();
      await _fetch(account, start);
      await _fetchBalance(account);
      await sharedPreferences.remove(_waitKey);
      await _loadAccount();
    } on BankException catch (e) {
      error = e;
      if (e.isRateLimit)
        await sharedPreferences.setInt(
            _waitKey, now().add(rateLimitWait).millisecondsSinceEpoch);
      if (e.needsNewLogin && session != null && session == usedSession)
        await _saveSession(BankSession(
          sessionId: session!.sessionId,
          validUntil: session!.validUntil,
          accounts: session!.accounts,
          hasBalances: session!.hasBalances,
          isEnded: true,
        ));
    } catch (_) {
      // Without details, they could have data of the bank in them
      error = BankException("Something went wrong while updating.");
    } finally {
      isSyncing = false;
      notifyListeners();
    }
  }

  /// The movements are more important, so this never stops them
  Future<void> _fetchBalance(BankAccount account) async {
    if (session!.hasBalances == false || _getWait(_balanceWaitKey) != null)
      return;
    try {
      final BankBalance? found = BankBalance.read(
          await _api!.getBalances(_sessionAccount(account)!.uid),
          account.identificationHash,
          now());
      if (found == null)
        throw BankException("$bankShownName didn't give a balance.");
      await _storage.write(
          key: _balanceKey, value: json.encode(found.toJson()));
      _balance = found;
      balanceError = null;
      await sharedPreferences.remove(_balanceWaitKey);
    } on BankException catch (e) {
      if (e.needsNewLogin) rethrow;
      balanceError = e;
      if (e.isRateLimit)
        await sharedPreferences.setInt(
            _balanceWaitKey, now().add(rateLimitWait).millisecondsSinceEpoch);
    }
  }

  Future<void> _fetch(BankAccount account, DateTime start) async {
    // The start date only counts for the booking date. The bank filters by
    // another date, up to some days earlier
    final DateTime last = account.lastSync ?? account.startDate;
    final DateTime earliest = last.isAfter(start) ? start : last;
    final DateTime from = DateTime(
        earliest.year, earliest.month, earliest.day - daysFetchedAgain);
    final List<FetchedMovement> fetched = [];
    await for (List<Map<String, dynamic>> page in _getPages(
      _sessionAccount(account)!.uid,
      from,
      longest:
          account.lastSync == null || start.difference(earliest).inDays > 60,
    )) {
      for (Map<String, dynamic> raw in page) {
        final FetchedMovement? movement = FetchedMovement.read(raw);
        if (movement != null &&
            movement.bookingDate.isBefore(account.startDate) == false)
          fetched.add(movement);
      }
      // Saved per page, so nothing is lost when it stops halfway
      await _save(account, fetched);
    }
    await (database.update(database.bankAccounts)
          ..where((a) => a.bankAccountPk.equals(account.bankAccountPk)))
        .write(BankAccountsCompanion(lastSync: Value(start)));
  }

  Future<void> _save(BankAccount account, List<FetchedMovement> fetched) =>
      database.transaction(() async {
        final $BankMovementsTable table = database.bankMovements;
        final List<BankMovement> saved = await (database.select(table)
              ..where((m) => m.bankAccountFk.equals(account.bankAccountPk)))
            .get();
        final Map<String, FetchedMovement> newOnes = findNewMovements(
            fetched, {for (BankMovement m in saved) m.dedupeKey: m});
        for (MapEntry<String, FetchedMovement> entry in newOnes.entries)
          await database.into(table).insert(BankMovementsCompanion.insert(
                bankAccountFk: account.bankAccountPk,
                dedupeKey: entry.key,
                rawName: entry.value.name,
                rawJson: json.encode(entry.value.raw),
                amount: entry.value.amount,
                currency: entry.value.currency,
                bookingDate: entry.value.bookingDate,
                valueDate: Value(entry.value.valueDate),
                referenceDate: Value(entry.value.referenceDate),
              ));
      });
}

final BankSync bankSync = BankSync();
