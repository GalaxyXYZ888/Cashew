import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:budget/database/tables.dart';
import 'package:budget/struct/bankApi.dart';
import 'package:budget/struct/bankInbox.dart';
import 'package:budget/struct/bankSync.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Everything here is invented: the key is made for every run, and there is no
// real bank behind it.

late final RSAPublicKey publicKey;
late final String pem;

void createKey() {
  final Random random = Random(7);
  final FortunaRandom fortuna = FortunaRandom()
    ..seed(KeyParameter(
        Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)))));
  final pair = (RSAKeyGenerator()
        ..init(ParametersWithRandom(
            RSAKeyGeneratorParameters(BigInt.from(65537), 1024, 12), fortuna)))
      .generateKeyPair();
  publicKey = pair.publicKey as RSAPublicKey;
  final RSAPrivateKey key = pair.privateKey as RSAPrivateKey;
  final BigInt p = key.p!, q = key.q!, d = key.privateExponent!;
  final ASN1Sequence numbers = ASN1Sequence(elements: [
    for (BigInt number in [
      BigInt.zero,
      key.modulus!,
      BigInt.from(65537),
      d,
      p,
      q,
      d % (p - BigInt.one),
      d % (q - BigInt.one),
      q.modInverse(p)
    ])
      ASN1Integer(number)
  ]);
  final ASN1Sequence info = ASN1Sequence(elements: [
    ASN1Integer(BigInt.zero),
    ASN1Sequence(
        elements: [ASN1ObjectIdentifier.fromName("rsaEncryption"), ASN1Null()]),
    ASN1OctetString(octets: numbers.encode()),
  ]);
  pem = "-----BEGIN PRIVATE KEY-----\n"
      "${base64.encode(info.encode())}\n"
      "-----END PRIVATE KEY-----\n";
}

Map<String, dynamic> movement(
  String day,
  String amount, {
  String text = "TPA-SHOP.PT A1B2",
  String? reference = "",
  String? valueDay,
  String direction = "DBIT",
  String status = "BOOK",
  String? balance,
}) =>
    {
      // Like the real ones: a time around midnight and the amount
      "entry_reference": reference == ""
          ? "${valueDay ?? day}T00:12:34.${text.hashCode % 900000 + 100000}+00:00$amount"
          : reference,
      "transaction_amount": {"currency": "EUR", "amount": amount},
      "credit_debit_indicator": direction,
      "status": status,
      "booking_date": day,
      "value_date": valueDay ?? day,
      "transaction_date": null,
      "remittance_information": [text],
      "balance_after_transaction": {"currency": "EUR", "amount": balance},
    };

Map<String, dynamic> balance(String amount, {String type = "ITBD"}) => {
      "name": "",
      "balance_amount": {"currency": "EUR", "amount": amount},
      "balance_type": type,
    };

/// An invented Enable Banking
class FakeBank {
  List<List<Map<String, dynamic>>> pages = [[]];
  // Fails when this page is asked for
  int? failAtPage;
  ({int status, String code}) failure = (status: 500, code: "ASPSP_ERROR");
  String uid = "uid-1";
  // What the real one sends
  String currency = "XXX";
  String validUntil = "2027-06-01T10:00:00Z";
  bool refusesHeaders = false;
  bool refusesDefault = false;
  bool allowsBalances = true;
  List<Map<String, dynamic>> balances = [balance("100.00")];
  ({int status, String code})? balanceFailure;
  final List<http.BaseRequest> requests = [];
  final List<String> bodies = [];

  Iterable<Uri> get fetches => requests
      .map((request) => request.url)
      .where((url) => url.path.endsWith("/transactions"));

  http.Response answer(dynamic body, [int status = 200]) =>
      http.Response.bytes(utf8.encode(json.encode(body)), status);

  late final http.Client client = MockClient((request) async {
    requests.add(request);
    bodies.add(request.body);
    checkJwt(request.headers["Authorization"]!);
    expect(request.url.scheme + request.url.host, "https$bankApiHost");
    switch (request.method + " " + request.url.path) {
      case "GET /application":
        return answer({
          "active": true,
          "redirect_urls": [bankCallbackPage]
        });
      case "GET /aspsps":
        return answer({
          "aspsps": [
            {"name": "Other", "country": "PT"},
            {
              "name": "Abanca",
              "country": "PT",
              "maximum_consent_validity": 15552000
            }
          ]
        });
      case "POST /auth":
        return answer({"url": "https://login.invalid/start"});
      case "POST /sessions":
        return answer({
          "session_id": "session-of-$uid",
          "access": {"valid_until": validUntil, "balances": allowsBalances},
          "accounts": [
            for (String name in ["empty", "main"])
              {
                "uid": "$uid-$name",
                "identification_hash": "hash-$name",
                "account_id": {"iban": "PT50000000000000000${name.length}123"},
                "currency": currency,
              }
          ]
        });
    }
    if (request.url.path != "/accounts/$uid-main/transactions" &&
        request.url.path != "/accounts/$uid-main/balances")
      return answer({"error": "ACCOUNT_DOES_NOT_EXIST"}, 404);
    if (refusesHeaders && request.headers.containsKey("Psu-User-Agent"))
      return answer({"error": "PSU_HEADER_NOT_PROVIDED"}, 422);
    if (request.url.path == "/accounts/$uid-main/balances")
      return balanceFailure == null
          ? answer({"balances": balances})
          : answer({"error": balanceFailure!.code}, balanceFailure!.status);
    if (refusesDefault && request.url.queryParameters["strategy"] == "default")
      return answer({"error": "WRONG_TRANSACTIONS_PERIOD"}, 422);
    final int page =
        int.parse(request.url.queryParameters["continuation_key"] ?? "0");
    if (page == failAtPage)
      return answer({"error": failure.code}, failure.status);
    return answer({
      "transactions": pages[page],
      "continuation_key": page + 1 < pages.length ? "${page + 1}" : null
    });
  });
}

void checkJwt(String header) {
  final List<String> parts = header.substring("Bearer ".length).split(".");
  Map<String, dynamic> read(String part) =>
      json.decode(utf8.decode(base64Url.decode(base64Url.normalize(part))));
  expect(read(parts[0]), {"typ": "JWT", "alg": "RS256", "kid": "app-id"});
  final Map<String, dynamic> claims = read(parts[1]);
  expect(claims["iss"], "enablebanking.com");
  expect(claims["aud"], "api.enablebanking.com");
  expect(claims["exp"] - claims["iat"], lessThan(3600));
  final RSASigner verifier = RSASigner(SHA256Digest(), "0609608648016503040201")
    ..init(false, PublicKeyParameter<RSAPublicKey>(publicKey));
  expect(
      verifier.verifySignature(utf8.encode("${parts[0]}.${parts[1]}"),
          RSASignature(base64Url.decode(base64Url.normalize(parts[2])))),
      true);
}

late FakeBank bank;
late BankSync sync;
late Map<String, String> secrets;
DateTime now = DateTime(2026, 12, 20, 15);
List<Uri> opened = [];

BankSync newSync() => BankSync(
      client: bank.client,
      now: () => now,
      openBrowser: (url) async {
        opened.add(url);
        return true;
      },
    );

String get lastState => json.decode(bank.bodies.last)["state"];

Future<void> login() async {
  await sync.startLogin();
  expect(
      await sync.finishLogin(
          Uri.parse("cashewgalaxy://bank-callback?code=once&state=$lastState")),
      true);
}

Future<void> connect({DateTime? start}) async {
  await sync.load();
  await sync.saveKey(pem, "app-id");
  await login();
  await sync.linkAccount(
      sync.session!.accounts[1], "0", start ?? DateTime(2026, 12, 1));
}

Future<List<BankMovement>> saved() async =>
    (await database.watchBankMovements().first).map((e) => e.movement).toList();

void main() {
  setUpAll(createKey);

  setUp(() async {
    now = DateTime(2026, 12, 20, 15);
    opened = [];
    bank = FakeBank();
    secrets = {};
    FlutterSecureStorage.setMockInitialValues(secrets);
    SharedPreferences.setMockInitialValues({});
    sharedPreferences = await SharedPreferences.getInstance();
    appStateSettings = {"selectedWalletPk": "0"};
    database = FinanceDatabase(NativeDatabase.memory());
    sync = newSync();
  });
  tearDown(() => database.close());

  group("connecting", () {
    test("goes through the steps", () async {
      await sync.load();
      expect(sync.state, BankState.noKey);
      await sync.saveKey(pem, "app-id");
      expect(sync.state, BankState.noLogin);
      await sync.startLogin();
      expect(opened.single.host, "login.invalid");
      final Map<String, dynamic> asked = json.decode(bank.bodies.last);
      expect(asked["access"]["transactions"], true);
      expect(asked["access"]["balances"], true);
      expect(asked["redirect_url"], bankCallbackPage);
      expect(
          DateTime.parse(asked["access"]["valid_until"]).difference(now).inDays,
          179);
      // The app was closed while the browser was open
      sync = newSync();
      expect(
          await sync.finishLogin(Uri.parse(
              "cashewgalaxy://bank-callback?code=once&state=${asked["state"]}")),
          true);
      expect(sync.state, BankState.noAccount);
      expect(sync.session!.accounts[1].lastDigits, "4123");
      await sync.linkAccount(
          sync.session!.accounts[1], "0", DateTime(2026, 12, 1));
      expect(sync.state, BankState.connected);
    });

    test("ignores answers to a login that wasn't started here", () async {
      await sync.load();
      await sync.saveKey(pem, "app-id");
      final Uri answer = Uri.parse(
          "cashewgalaxy://bank-callback?code=other&state=somebody-else");
      expect(await sync.finishLogin(answer), false);
      await sync.startLogin();
      expect(await sync.finishLogin(answer), false);
      expect(bank.requests.where((r) => r.url.path == "/sessions"), isEmpty);
      expect(sync.state, BankState.noLogin);
    });

    test("an answer only works once, and cancelling says so", () async {
      await sync.load();
      await sync.saveKey(pem, "app-id");
      await sync.startLogin();
      final Uri answer = Uri.parse(
          "cashewgalaxy://bank-callback?error=access_denied&state=$lastState");
      await expectLater(
          sync.finishLogin(answer), throwsA(isA<BankException>()));
      expect(sync.error!.message, "The login was cancelled.");
      expect(await sync.finishLogin(answer), false);
    });

    test("refuses files that aren't a key, without showing them", () async {
      await sync.load();
      for (String file in [
        "secret text",
        "-----BEGIN PRIVATE KEY-----\nc2VjcmV0\n-----END PRIVATE KEY-----"
      ]) {
        await expectLater(
            sync.saveKey(file, "app-id"), throwsA(isA<BankException>()));
        expect(sync.error!.message.contains("secret"), false);
        expect(sync.error!.message.contains("c2Vj"), false);
      }
      expect(sync.state, BankState.noKey);
      expect(bank.requests, isEmpty);
    });

    test("the key and session aren't in the database or settings", () async {
      final File file = File(
          "${Directory.systemTemp.createTempSync("bank_sync_test").path}/db");
      await database.close();
      database = FinanceDatabase(NativeDatabase(file));
      bank.pages = [
        [movement("2026-12-05", "10.00")]
      ];
      await connect();
      await sync.sync();
      expect(sync.error, null);
      expect((await saved()).length, 1);
      await database.customStatement("PRAGMA wal_checkpoint(TRUNCATE)");
      final String content = latin1.decode(file.readAsBytesSync());
      expect(content.contains("hash-main"), true);
      expect(content.contains("session-of"), false);
      expect(content.contains("PRIVATE KEY"), false);
      expect(content.contains("app-id"), false);
      expect(sharedPreferences.getKeys(), isEmpty);
      expect(json.encode(appStateSettings).contains("session"), false);
      file.parent.deleteSync(recursive: true);
    });

    test("an account without a currency has the one of its movements",
        () async {
      bank.pages = [
        [movement("2026-12-05", "10.00"), movement("2026-12-06", "20.00")]
      ];
      await connect();
      final SessionAccount account = sync.session!.accounts[1];
      expect(account.hasCurrency, false);
      expect(
          await sync.getRecentMovements(account), (count: 2, currency: "EUR"));
      bank.pages = [[]];
      expect(
          await sync.getRecentMovements(account), (count: 0, currency: null));
      // The other one can't be read
      expect(await sync.getRecentMovements(sync.session!.accounts[0]), null);
      bank.currency = "USD";
      await login();
      expect(
          (await sync.getRecentMovements(sync.session!.accounts[1]))!.currency,
          "USD");
    });

    test("disconnecting removes the secrets and keeps the inbox", () async {
      bank.pages = [
        [movement("2026-12-05", "10.00")]
      ];
      await connect();
      await sync.sync();
      await sync.disconnect();
      expect(await FlutterSecureStorage().readAll(), isEmpty);
      expect(bank.requests.last.method, "DELETE");
      expect(sync.state, BankState.noKey);
      expect((await saved()).length, 1);
    });
  });

  group("syncing", () {
    test("reads a movement", () async {
      bank.pages = [
        [
          movement("2026-12-05", "10.50",
              valueDay: "2026-12-03", text: "TPA-SHOP   DEPÓSITO"),
          movement("2026-12-06", "20.00", direction: "CRDT"),
          movement("2026-12-07", "30.00", status: "PDNG"),
        ]
      ];
      await connect();
      await sync.sync();
      expect(sync.error, null);
      final List<BankMovement> all = await saved();
      expect(all.map((m) => m.amount), [20, -10.5]);
      final BankMovement last = all.last;
      expect(last.rawName, "TPA-SHOP   DEPÓSITO");
      expect(last.bookingDate, DateTime(2026, 12, 5));
      expect(last.valueDate, DateTime(2026, 12, 3));
      expect(last.referenceDate!.toUtc().day, 3);
      expect(last.status, BankMovementStatus.pending);
      expect(json.decode(last.rawJson)["status"], "BOOK");
    });

    test("twice adds nothing, also after a new login", () async {
      bank.pages = [
        [movement("2026-12-05", "10.00"), movement("2026-12-06", "20.00")]
      ];
      await connect();
      await sync.sync();
      await sync.sync();
      expect((await saved()).length, 2);
      bank.uid = "uid-2";
      await login();
      expect(sync.state, BankState.connected);
      expect(sync.account!.uid, "uid-2-main");
      bank.pages[0].add(movement("2026-12-20", "30.00"));
      await sync.sync();
      expect(sync.error, null);
      expect((await saved()).length, 3);
    });

    test("handled ones don't come back", () async {
      bank.pages = [
        [movement("2026-12-05", "10.00"), movement("2026-12-06", "20.00")]
      ];
      await connect();
      await sync.sync();
      final List<BankMovementEntry> all =
          await database.watchBankMovements().first;
      await database.ignoreBankMovement(all[0].movement);
      await sync.sync();
      expect((await saved()).map((m) => m.status),
          [BankMovementStatus.ignored, BankMovementStatus.pending]);
    });

    test("the start date counts for the booking date only", () async {
      bank.pages = [
        [
          movement("2026-12-10", "10.00", valueDay: "2026-12-07"),
          movement("2026-12-09", "20.00"),
        ]
      ];
      await connect(start: DateTime(2026, 12, 10));
      await sync.sync();
      expect((await saved()).single.amount, -10);
      expect(bank.fetches.last.queryParameters["date_from"], "2026-12-03");
      expect(bank.fetches.last.queryParameters["strategy"], "longest");
    });

    test("later ones go back 7 days, even before the start date", () async {
      await connect(start: DateTime(2026, 12, 19));
      await sync.sync();
      now = DateTime(2026, 12, 21, 9);
      await sync.sync();
      expect(bank.fetches.last.queryParameters["date_from"], "2026-12-13");
      expect(bank.fetches.last.queryParameters["strategy"], "default");
    });

    test("an earlier start date fetches everything again", () async {
      bank.pages = [
        [movement("2026-12-02", "1.00"), movement("2026-12-11", "2.00")]
      ];
      await connect(start: DateTime(2026, 12, 10));
      await sync.sync();
      expect((await saved()).length, 1);
      await sync.changeAccount(startDate: DateTime(2026, 12, 1));
      await sync.sync();
      expect((await saved()).length, 2);
      expect(bank.fetches.last.queryParameters["date_from"], "2026-11-24");
    });

    test("follows every page, also after an empty one", () async {
      bank.pages = [
        [movement("2026-12-05", "10.00")],
        [],
        // Pages can overlap
        [movement("2026-12-05", "10.00"), movement("2026-12-06", "20.00")]
      ];
      await connect();
      await sync.sync();
      expect((await saved()).length, 2);
    });

    test("stopped halfway keeps what it has and continues later", () async {
      bank.pages = [
        [
          movement("2026-12-05", "10.00"),
          movement("2026-12-05", "1.00", reference: null),
        ],
        [
          movement("2026-12-05", "1.00", reference: null),
          movement("2026-12-06", "20.00"),
        ]
      ];
      bank.failAtPage = 1;
      await connect();
      await sync.sync();
      expect(sync.error!.code, "ASPSP_ERROR");
      expect((await saved()).length, 2);
      expect(sync.account!.lastSync, null);
      expect(sync.state, BankState.connected);
      bank.failAtPage = null;
      await sync.sync();
      expect(sync.error, null);
      expect((await saved()).length, 4);
      expect(sync.account!.lastSync, now);
    });

    test("too long ago takes what the bank still has", () async {
      await connect();
      await sync.sync();
      bank.refusesDefault = true;
      bank.pages = [
        [movement("2026-12-18", "10.00")]
      ];
      await sync.sync();
      expect(sync.error, null);
      expect((await saved()).length, 1);
    });

    test("says that the user is there, or nothing when it's refused", () async {
      await connect();
      await sync.sync();
      expect(bank.requests.last.headers["Psu-User-Agent"], isNotNull);
      bank.refusesHeaders = true;
      await sync.sync();
      expect(sync.error, null);
      expect(sync.balanceError, null);
      expect(bank.requests.last.headers["Psu-User-Agent"], null);
    });
  });

  group("recognizing movements", () {
    test("two identical coffees without a reference", () async {
      final Map<String, dynamic> coffee =
          movement("2026-12-05", "1.00", reference: null);
      bank.pages = [
        [coffee]
      ];
      await connect();
      await sync.sync();
      expect((await saved()).length, 1);
      bank.pages = [
        [coffee, coffee]
      ];
      await sync.sync();
      await sync.sync();
      expect((await saved()).length, 2);
    });

    test("different movements with the same reference", () async {
      final a = movement("2026-12-05", "1.00", reference: "same", text: "A");
      final b = movement("2026-12-05", "1.00", reference: "same", text: "B");
      final c = movement("2026-12-05", "7.00", reference: "same", text: "C");
      for (List<List<Map<String, dynamic>>> pages in [
        [
          [a, b]
        ],
        [
          [a],
          [b]
        ],
      ]) {
        await database.close();
        database = FinanceDatabase(NativeDatabase.memory());
        FlutterSecureStorage.setMockInitialValues({});
        sync = newSync();
        bank.pages = pages;
        await connect();
        await sync.sync();
        await sync.sync();
        expect((await saved()).map((m) => m.rawName).toSet(), {"A", "B"});
        expect((await saved()).length, 2);
        bank.pages = [
          [c]
        ];
        await sync.sync();
        expect((await saved()).length, 3);
      }
    });

    test("a changed text is still the same movement", () async {
      bank.pages = [
        [movement("2026-12-05", "1.00", reference: "one", text: "A")]
      ];
      await connect();
      await sync.sync();
      bank.pages = [
        [movement("2026-12-05", "1.00", reference: "one", text: "A B")]
      ];
      await sync.sync();
      expect((await saved()).single.rawName, "A");
    });
  });

  group("balance", () {
    test("is there after an update, and after opening the app again", () async {
      await connect();
      expect(sync.balance, null);
      await sync.sync();
      expect((sync.balance!.amount, sync.balance!.currency), (100, "EUR"));
      sync = newSync();
      await sync.load();
      expect(sync.balance!.amount, 100);
      expect(sync.hasRecentBalance, true);
      now = now.add(Duration(hours: 25));
      expect(sync.hasRecentBalance, false);
    });

    test("prefers the booked one, and takes a negative one", () async {
      await connect();
      bank.balances = [
        balance("90.00", type: "ITAV"),
        balance("50.00", type: "OTHR"),
        balance("-10.50", type: "CLBD"),
      ];
      await sync.sync();
      expect((sync.balance!.amount, sync.balance!.isAvailable), (-10.5, false));
      bank.balances = [balance("90.00", type: "CLAV")];
      await sync.sync();
      expect((sync.balance!.amount, sync.balance!.isAvailable), (90, true));
    });

    test("isn't asked for with a login that doesn't allow it", () async {
      bank.allowsBalances = false;
      await connect();
      await sync.sync();
      expect(sync.mustLogInForBalance, true);
      expect(sync.balance, null);
      expect(bank.requests.where((r) => r.url.path.endsWith("/balances")),
          isEmpty);
      bank.allowsBalances = true;
      await login();
      await sync.sync();
      expect(sync.mustLogInForBalance, false);
      expect(sync.balance!.amount, 100);
    });

    test("that fails doesn't stop the movements, and keeps the last one",
        () async {
      await connect();
      await sync.sync();
      bank.pages = [
        [movement("2026-12-19", "5.00")]
      ];
      bank.balanceFailure = (status: 429, code: "ASPSP_RATE_LIMIT_EXCEEDED");
      expect(sync.hasRecentBalance, true);
      now = now.add(Duration(minutes: 20));
      await sync.sync();
      // It doesn't have the new movement
      expect(sync.hasRecentBalance, false);
      expect((sync.error, sync.waitUntil), (null, null));
      expect(sync.balanceError, isNotNull);
      expect(sync.balance!.amount, 100);
      expect((await saved()).length, 1);
      // It leaves the bank alone for some hours
      final int requests = bank.requests.length;
      await sync.sync();
      expect(bank.requests.length, requests + 1);
      bank.balanceFailure = null;
      now = now.add(Duration(hours: 7));
      await sync.sync();
      expect(sync.balanceError, null);
      expect(sync.hasRecentBalance, true);
    });

    test("isn't in the database or the settings, and goes with the login",
        () async {
      bank.balances = [balance("98765.43")];
      await connect();
      await sync.sync();
      for (final table in database.allTables)
        for (QueryRow row in await database
            .customSelect("SELECT * FROM ${table.actualTableName}")
            .get()) expect(row.data.toString(), isNot(contains("98765")));
      for (String key in sharedPreferences.getKeys())
        expect(sharedPreferences.get(key).toString(), isNot(contains("98765")));
      await sync.disconnect();
      sync = newSync();
      await sync.load();
      expect(sync.balance, null);
      expect(await FlutterSecureStorage().readAll(), isEmpty);
    });
  });

  group("when it can't", () {
    test("automatic ones wait 15 minutes, manual ones don't", () async {
      await connect();
      await sync.sync(automatic: true);
      final int fetches = bank.fetches.length;
      now = now.add(Duration(minutes: 14));
      await sync.sync(automatic: true);
      expect(bank.fetches.length, fetches);
      await sync.sync();
      expect(bank.fetches.length, fetches + 1);
      now = now.add(Duration(minutes: 16));
      await sync.sync(automatic: true);
      expect(bank.fetches.length, fetches + 2);
    });

    test("at the limit of the bank it waits 6 hours", () async {
      await connect();
      bank.failAtPage = 0;
      bank.failure = (status: 429, code: "ASPSP_RATE_LIMIT_EXCEEDED");
      await sync.sync();
      expect(sync.waitUntil, now.add(Duration(hours: 6)));
      final int fetches = bank.fetches.length;
      now = now.add(Duration(hours: 5));
      await sync.sync(automatic: true);
      expect(bank.fetches.length, fetches);
      bank.failAtPage = null;
      now = now.add(Duration(hours: 2));
      expect(sync.waitUntil, null);
      await sync.sync(automatic: true);
      expect(sync.error, null);
      expect(bank.fetches.length, fetches + 1);
    });

    test("an ended session asks for a new login and loses nothing", () async {
      bank.pages = [
        [movement("2026-12-05", "10.00")]
      ];
      await connect();
      await sync.sync();
      bank.failAtPage = 0;
      bank.failure = (status: 401, code: "EXPIRED_SESSION");
      await sync.sync();
      expect(sync.mustReconnect, true);
      // Also after opening the app again, without asking the bank
      sync = newSync();
      final int requests = bank.requests.length;
      await sync.sync(automatic: true);
      expect(sync.mustReconnect, true);
      expect(bank.requests.length, requests);
      bank.failAtPage = null;
      bank.pages[0].add(movement("2026-12-20", "5.00"));
      await login();
      expect(sync.mustReconnect, false);
      await sync.sync();
      expect((await saved()).length, 2);
    });

    test("warns 7 days before the login ends", () async {
      await connect();
      expect(sync.endsSoon, false);
      now = DateTime.parse(bank.validUntil).subtract(Duration(days: 6));
      expect(sync.endsSoon, true);
      expect(sync.mustReconnect, false);
      now = now.add(Duration(days: 7));
      expect(sync.mustReconnect, true);
    });

    test("a new phone with a restored backup has to connect", () async {
      await connect();
      FlutterSecureStorage.setMockInitialValues({});
      sync = newSync();
      await sync.load();
      expect(sync.state, BankState.noKey);
      expect(sync.mustReconnect, true);
      await sync.saveKey(pem, "app-id");
      await login();
      expect(sync.state, BankState.connected);
    });
  });
}
