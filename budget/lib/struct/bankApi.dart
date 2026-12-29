import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart';
import 'package:pointycastle/asn1.dart';

// The connection to Enable Banking. Read-only: there is nothing here that could
// make a payment. Never print anything of this file, the logs are not private.

const String bankApiHost = "api.enablebanking.com";
const String bankCallbackPage =
    "https://galaxyxyz888.github.io/cashew-callback/";

class BankException implements Exception {
  BankException(this.message, {this.code = "", this.status});
  final String message;
  // The text code of the API, for example EXPIRED_SESSION
  final String code;
  final int? status;

  bool get isRateLimit => code == "ASPSP_RATE_LIMIT_EXCEEDED" || status == 429;
  bool get needsNewLogin => const {
        "EXPIRED_SESSION",
        "REVOKED_SESSION",
        "CLOSED_SESSION",
        "SESSION_DOES_NOT_EXIST",
        "WRONG_SESSION_STATUS",
        "ACCOUNT_DOES_NOT_EXIST",
        "ASPSP_PSU_ACTION_REQUIRED",
      }.contains(code);

  @override
  String toString() => message;
}

/// Reads a private key like the one of Enable Banking ("BEGIN PRIVATE KEY")
RSAPrivateKey parsePrivateKey(String pem) {
  final RegExpMatch? match =
      RegExp(r"-----BEGIN PRIVATE KEY-----([\s\S]+?)-----END PRIVATE KEY-----")
          .firstMatch(pem);
  if (match == null) throw BankException("This file isn't a private key.");
  try {
    final Uint8List outer =
        base64.decode(match.group(1)!.replaceAll(RegExp(r"\s"), ""));
    final ASN1Sequence info = ASN1Parser(outer).nextObject() as ASN1Sequence;
    final ASN1Sequence key =
        ASN1Parser((info.elements![2] as ASN1OctetString).valueBytes!)
            .nextObject() as ASN1Sequence;
    BigInt number(int index) => (key.elements![index] as ASN1Integer).integer!;
    return RSAPrivateKey(number(1), number(3), number(4), number(5));
  } catch (_) {
    // Never show what is in the file
    throw BankException("This key can't be read.");
  }
}

String _base64Url(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll("=", "");

/// Proves to the API that the request comes from the owner of the key
String createJwt(({String pem, String appId, DateTime now}) input,
    {Duration validity = const Duration(minutes: 10)}) {
  final int now = input.now.millisecondsSinceEpoch ~/ 1000;
  final String content = _base64Url(utf8.encode(
          json.encode({"typ": "JWT", "alg": "RS256", "kid": input.appId}))) +
      "." +
      _base64Url(utf8.encode(json.encode({
        "iss": "enablebanking.com",
        "aud": bankApiHost,
        // Phones can be a bit ahead
        "iat": now - 30,
        "exp": now + validity.inSeconds,
      })));
  final RSASigner signer = RSASigner(SHA256Digest(), "0609608648016503040201")
    ..init(
        true, PrivateKeyParameter<RSAPrivateKey>(parsePrivateKey(input.pem)));
  return content +
      "." +
      _base64Url(signer.generateSignature(utf8.encode(content)).bytes);
}

String _createJwt(({String pem, String appId, DateTime now}) input) =>
    createJwt(input);

class BankApi {
  BankApi({required this.pem, required this.appId, http.Client? client})
      : client = client ?? http.Client();
  final String pem;
  final String appId;
  final http.Client client;

  String? _jwt;
  DateTime? _jwtCreated;

  Future<String> _getJwt() async {
    final DateTime now = DateTime.now();
    if (_jwt == null || now.difference(_jwtCreated!).abs().inMinutes >= 5) {
      // Signing takes a moment, so not on the thread of the interface
      _jwt = await compute(_createJwt, (pem: pem, appId: appId, now: now));
      _jwtCreated = now;
    }
    return _jwt!;
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
    Map<String, String> headers = const {},
  }) async {
    final http.Request request =
        http.Request(method, Uri.https(bankApiHost, path, query))
          ..followRedirects = false
          ..headers.addAll({
            "Authorization": "Bearer " + await _getJwt(),
            "Accept": "application/json",
            ...headers,
          });
    if (body != null) {
      request.headers["Content-Type"] = "application/json";
      request.body = json.encode(body);
    }
    final http.Response response;
    try {
      response = await http.Response.fromStream(
              await client.send(request).timeout(Duration(seconds: 90)))
          .timeout(Duration(seconds: 90));
    } on TimeoutException {
      throw BankException("The bank didn't answer in time.", code: "TIMEOUT");
    } on SocketException {
      throw BankException("No internet connection.", code: "OFFLINE");
    } on http.ClientException {
      throw BankException("No internet connection.", code: "OFFLINE");
    } on HandshakeException {
      throw BankException("No safe connection to Enable Banking.",
          code: "OFFLINE");
    }
    dynamic result;
    try {
      result = json.decode(utf8.decode(response.bodyBytes));
    } catch (_) {}
    if (response.statusCode == 200 && result is Map<String, dynamic>)
      return result;
    final String code =
        result is Map && result["error"] is String ? result["error"] : "";
    throw BankException(
      _explain(code, response.statusCode),
      code: code,
      status: response.statusCode,
    );
  }

  String _explain(String code, int status) {
    if (code == "ASPSP_RATE_LIMIT_EXCEEDED" || status == 429)
      return "The bank allows no more updates for now.";
    if (code == "ASPSP_ERROR" || code == "ASPSP_TIMEOUT" || status >= 500)
      return "The bank isn't answering. Try again later.";
    if (code == "EXPIRED_AUTHORIZATION_CODE" ||
        code == "WRONG_AUTHORIZATION_CODE")
      return "The login took too long. Try again.";
    if (code == "NO_ACCOUNTS_ADDED" || code == "ACCESS_DENIED")
      return "Enable Banking doesn't allow this account for your key ($code).";
    if (status == 401) return "Enable Banking didn't accept the key.";
    return "Something went wrong (${code == "" ? status : code}).";
  }

  Future<Map<String, dynamic>> getApplication() =>
      _request("GET", "/application");

  Future<Map<String, dynamic>> getBank(String name, String country) async {
    final Map<String, dynamic> result =
        await _request("GET", "/aspsps", query: {"country": country});
    for (dynamic bank in result["aspsps"] ?? [])
      if (bank["name"].toString().toLowerCase() == name.toLowerCase())
        return bank;
    throw BankException("$name isn't available at Enable Banking right now.");
  }

  /// Returns the page where the user logs in to the bank
  Future<Uri> startLogin({
    required Map<String, dynamic> bank,
    required String state,
    required DateTime validUntil,
  }) async {
    final Map<String, dynamic> result = await _request("POST", "/auth", body: {
      "access": {
        "valid_until": validUntil.toUtc().toIso8601String(),
        "transactions": true,
        "balances": true,
      },
      "aspsp": {"name": bank["name"], "country": bank["country"]},
      "state": state,
      "redirect_url": bankCallbackPage,
      "psu_type": "personal",
    });
    final Uri url = Uri.parse(result["url"].toString());
    if (url.isScheme("https") == false)
      throw BankException("The login page of the bank isn't safe.");
    return url;
  }

  Future<Map<String, dynamic>> createSession(String code) =>
      _request("POST", "/sessions", body: {"code": code});

  Future<void> deleteSession(String sessionId) =>
      _request("DELETE", "/sessions/$sessionId");

  Future<Map<String, dynamic>> _getForUser(String path,
      [Map<String, String>? query]) async {
    try {
      // Tells the bank that this isn't a background job
      return await _request("GET", path,
          query: query, headers: {"Psu-User-Agent": "CashewGalaxy (Android)"});
    } on BankException catch (e) {
      if (e.code.startsWith("PSU_HEADER") == false) rethrow;
      return await _request("GET", path, query: query);
    }
  }

  /// The bank can give more than one kind of balance
  Future<List<dynamic>> getBalances(String accountUid) async {
    final dynamic balances =
        (await _getForUser("/accounts/$accountUid/balances"))["balances"];
    return balances is List ? balances : [];
  }

  /// One page of movements. There can be an empty page with more after it
  Future<({List<Map<String, dynamic>> movements, String? next})> getMovements(
    String accountUid, {
    required DateTime from,
    bool longest = false,
    String? continuationKey,
  }) async {
    final Map<String, dynamic> result =
        await _getForUser("/accounts/$accountUid/transactions", {
      "date_from": bankDate(from),
      "strategy": longest ? "longest" : "default",
      if (continuationKey != null) "continuation_key": continuationKey,
    });
    final String? next = result["continuation_key"]?.toString();
    return (
      movements: [
        for (dynamic movement in result["transactions"] ?? [])
          movement as Map<String, dynamic>
      ],
      next: next == "" ? null : next,
    );
  }
}

String bankDate(DateTime date) => "${date.year.toString().padLeft(4, "0")}-"
    "${date.month.toString().padLeft(2, "0")}-"
    "${date.day.toString().padLeft(2, "0")}";
