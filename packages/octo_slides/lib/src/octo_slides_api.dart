import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// The signed-in account's Firebase ID token, from the host app. Null when
/// signed out, or when the host has no sign-in (local dev).
typedef IdToken = Future<String?> Function();

/// The client for `octoslides-api` (backend-rs/crates/octoslides-api).
class OctoSlidesApi {
  OctoSlidesApi({String? baseUrl, this.idToken, http.Client? client})
      : baseUrl = baseUrl ?? defaultBaseUrl,
        _http = client ?? http.Client();

  /// Override with `--dart-define=OCTOSLIDES_API_URL=https://...`.
  /// Falls back to the API on the host machine (10.0.2.2 from the Android
  /// emulator).
  static String get defaultBaseUrl {
    const configured = String.fromEnvironment('OCTOSLIDES_API_URL');
    if (configured.isNotEmpty) return configured;
    final androidEmulator =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return androidEmulator ? 'http://10.0.2.2:8797' : 'http://127.0.0.1:8797';
  }

  final String baseUrl;
  /// The host app's sign-in.
  final IdToken? idToken;
  final http.Client _http;

  Future<Map<String, String>> _headers() async {
    final token = await idToken?.call();
    return {
      'Accept': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  Future<Map<String, dynamic>> _get(String path) async {
    final res = await _http
        .get(Uri.parse('$baseUrl$path'), headers: await _headers())
        .timeout(const Duration(seconds: 15));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw OctoSlidesApiException(res.statusCode, res.body);
    }
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  /// Liveness of the API and its database.
  Future<Map<String, dynamic>> health() => _get('/health');

  /// The signed-in account, as the API sees it.
  Future<Map<String, dynamic>> me() => _get('/v1/me');
}

class OctoSlidesApiException implements Exception {
  OctoSlidesApiException(this.status, this.body);

  final int status;
  final String body;

  @override
  String toString() => 'OctoSlides API $status: $body';
}
