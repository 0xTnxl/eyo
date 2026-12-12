import 'dart:convert';

import 'package:http/http.dart' as http;

const kApiBase = 'https://fincore.mhetlabs.com';

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode, this.code});
  final String message;
  final int? statusCode;
  final String? code;

  bool get isForbidden => statusCode == 403;
  bool get isNetwork => statusCode == null;

  @override
  String toString() => message;
}

/// Envelope returned by the API: {success, message, data}.
class ApiResponse {
  ApiResponse(this.success, this.message, this.data);
  final bool success;
  final String message;
  final dynamic data;

  Map<String, dynamic> get map =>
      data is Map ? Map<String, dynamic>.from(data as Map) : {};

  static ApiResponse parse(int status, String body) {
    dynamic json;
    try {
      json = body.isEmpty ? null : jsonDecode(body);
    } catch (_) {
      json = null;
    }
    final ok = status >= 200 && status < 300;
    if (json is Map) {
      final success = json['success'] is bool ? json['success'] as bool : ok;
      final message = (json['message'] ?? json['error'] ?? '').toString();
      if (!ok || !success) {
        throw ApiException(
          friendlyMessage(status, message),
          statusCode: status,
          code: (json['code'] ?? json['errorCode'])?.toString(),
        );
      }
      return ApiResponse(
        success,
        message,
        json.containsKey('data') ? json['data'] : json,
      );
    }
    if (!ok) {
      throw ApiException(friendlyMessage(status, ''), statusCode: status);
    }
    return ApiResponse(true, '', json);
  }

  static String friendlyMessage(int status, String serverMessage) {
    if (serverMessage.isNotEmpty && status != 500) return serverMessage;
    switch (status) {
      case 401:
        return 'Your session expired. Please sign in again.';
      case 403:
        return 'You do not have permission to do that.';
      case 404:
        return 'Not found.';
      case 409:
        return 'This request was already processed.';
      default:
        return status >= 500
            ? 'The server had a problem. Try again shortly.'
            : (serverMessage.isEmpty
                  ? 'Request failed ($status).'
                  : serverMessage);
    }
  }
}

class ApiClient {
  ApiClient({http.Client? client, this.baseUrl = kApiBase})
    : _client = client ?? http.Client();

  final http.Client _client;
  final String baseUrl;
  String? token;

  /// Called when an authenticated request gets HTTP 401 (expired session).
  void Function()? onUnauthorized;

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    if (token != null) 'Authorization': 'Bearer $token',
  };

  Future<ApiResponse> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final uri = Uri.parse('$baseUrl$path');
    try {
      final http.Response r;
      if (method == 'GET') {
        r = await _client
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 20));
      } else {
        r = await _client
            .post(uri, headers: _headers, body: jsonEncode(body ?? {}))
            .timeout(const Duration(seconds: 20));
      }
      if (r.statusCode == 401 && token != null) onUnauthorized?.call();
      return ApiResponse.parse(r.statusCode, r.body);
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException('Cannot reach the server. Check your connection.');
    }
  }

  Future<ApiResponse> get(String path) => _send('GET', path);
  Future<ApiResponse> post(String path, [Map<String, dynamic>? body]) =>
      _send('POST', path, body: body);

  // Auth
  Future<ApiResponse> register(Map<String, dynamic> body) =>
      post('/api/auth/register', body);
  Future<ApiResponse> login(Map<String, dynamic> body) =>
      post('/api/auth/login', body);
  Future<ApiResponse> profile() => get('/api/auth/profile');

  // Wallet
  Future<ApiResponse> createWallet() => post('/api/wallet-accounts', {});
  Future<ApiResponse> myWallet() => get('/api/wallet-accounts/me');
  Future<ApiResponse> fundWallet(num amount) =>
      post('/api/wallet-funding/initialize', {'amount': amount});

  // Transfers
  Future<ApiResponse> lookupRecipient(String phone) =>
      get('/api/transfers/recipient/${Uri.encodeComponent(phone)}');
  Future<ApiResponse> sendTransfer(String phone, num amount, String key) =>
      post('/api/transfers/send', {
        'recipientPhoneNumber': phone,
        'amount': amount,
        'idempotencyKey': key,
      });

  // Cards
  Future<ApiResponse> generateCard() =>
      post('/api/card-assignments/generate', {});
  Future<ApiResponse> assignCard(String userId, String cardNumber) => post(
    '/api/card-assignments/assign',
    {'userId': userId, 'cardNumber': cardNumber},
  );
  Future<ApiResponse> cardByTag(String tag) =>
      get('/api/card-assignments/tag/${Uri.encodeComponent(tag)}');

  // Offline
  Future<ApiResponse> registerDevice(
    String deviceId,
    String name,
    String platform,
  ) => post('/offline/devices/register', {
    'deviceId': deviceId,
    'deviceName': name,
    'platform': platform,
  });
  Future<ApiResponse> reconcile(Map<String, dynamic> body) =>
      post('/offline/reconcile', body);
}
