import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../shared/models/models.dart';

class PosApiException implements Exception {
  final int? statusCode;
  final String? code;
  final String message;
  final bool isNetworkError;

  const PosApiException({
    this.statusCode,
    this.code,
    required this.message,
    this.isNetworkError = false,
  });

  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() => message;
}

class PosAuthSessionPayload {
  final String accessToken;
  final String? refreshToken;
  final int? expiresIn;
  final AppUser user;
  final Business business;
  final PrinterConfig? defaultPrinter;
  final bool hasFullBusinessProfile;

  const PosAuthSessionPayload({
    required this.accessToken,
    this.refreshToken,
    this.expiresIn,
    required this.user,
    required this.business,
    this.defaultPrinter,
    this.hasFullBusinessProfile = true,
  });
}

class PosMePayload {
  final AppUser user;
  final Business business;

  const PosMePayload({
    required this.user,
    required this.business,
  });
}

/// REST API client for Simple POS Authentication endpoints:
/// - POST /api/v1/auth/register
/// - POST /api/v1/auth/login/pin
/// - GET  /api/v1/auth/me
/// - POST /api/v1/auth/logout
class PosAuthApiService {
  static const String baseUrl = 'https://test.tokyotoro.uk/api/v1';
  static const Duration _timeout = Duration(seconds: 20);

  Map<String, String> _jsonHeaders({String? bearerToken}) => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        if (bearerToken != null && bearerToken.isNotEmpty)
          'Authorization': 'Bearer $bearerToken',
      };

  Map<String, String> _bearerAcceptHeaders(String accessToken) => {
        'Authorization': 'Bearer $accessToken',
        'Accept': 'application/json',
      };

  /// Builds an API URI and attaches `business_id` as a query parameter whenever provided.
  Uri buildEndpointUri(
    String path, {
    int? businessId,
    Map<String, String>? queryParams,
  }) {
    final params = <String, String>{
      if (businessId != null && businessId > 0)
        'business_id': businessId.toString(),
      ...?queryParams,
    };
    final base = Uri.parse('$baseUrl$path');
    return params.isEmpty ? base : base.replace(queryParameters: params);
  }

  /// POST /api/v1/auth/register
  Future<PosAuthSessionPayload> register({
    required Business business,
    required String ownerName,
    required String mobile,
    required String email,
    required String password,
    required String pin,
    required String defaultPrinterType,
    required String defaultPrinterName,
    required String defaultPrinterAddress,
    required int defaultPrinterPaperWidthMm,
    bool seedSampleMenu = false,
  }) async {
    final payload = <String, dynamic>{
      'owner': <String, dynamic>{
        'name': ownerName.trim(),
        'mobile': mobile.trim(),
        'email': email.trim(),
        'password': password,
        'pin': pin.trim(),
      },
      'business': <String, dynamic>{
        'name': business.name.trim(),
        'business_type': business.businessType.value,
        'address': business.address.trim(),
        'country': business.country.trim(),
        'currency_code': business.currencyCode,
        'currency_symbol': business.currencySymbol,
        'default_tax_rate': business.defaultTaxRate,
        'kot_enabled': business.kotEnabled,
        'kot_before_payment': business.kotBeforePayment,
        'cash_enabled': business.cashEnabled,
        'card_enabled': business.cardEnabled,
        'split_enabled': business.splitEnabled,
        'receipt_header': business.receiptHeader.trim(),
        'receipt_footer': business.receiptFooter.trim(),
      },
      'default_printer': <String, dynamic>{
        'name': defaultPrinterName.trim(),
        'printer_type': defaultPrinterType,
        'address': defaultPrinterAddress.trim(),
        'paper_width_mm': defaultPrinterPaperWidthMm,
      },
      'seed_sample_menu': seedSampleMenu,
    };

    final raw = await _postJsonRaw('/auth/register', payload);
    return _parseSessionPayload(raw, fallbackBusiness: business);
  }

  /// POST /api/v1/auth/login/pin
  /// Always sends both `business_id` and `pin`.
  Future<PosAuthSessionPayload> loginWithPin({
    required int businessId,
    required String pin,
  }) async {
    if (businessId <= 0) {
      throw const PosApiException(
        message: 'Business ID is required to sign in with PIN.',
      );
    }
    final payload = <String, dynamic>{
      'business_id': businessId,
      'pin': pin.trim(),
    };
    final raw = await _postJsonRaw(
      '/auth/login/pin',
      payload,
      businessId: businessId,
    );
    return _parseSessionPayload(raw);
  }

  /// Optional email/password login if exposed by backend (/auth/login).
  Future<PosAuthSessionPayload> loginWithEmail({
    required String email,
    required String password,
    int? businessId,
  }) async {
    final payload = <String, dynamic>{
      if (businessId != null && businessId > 0) 'business_id': businessId,
      'email': email.trim(),
      'password': password,
    };
    final raw = await _postJsonRaw(
      '/auth/login',
      payload,
      businessId: businessId,
    );
    return _parseSessionPayload(raw);
  }

  /// `POST /api/v1/auth/refresh?business_id=<id>` (Public — omits Authorization header)
  /// Exchanges a valid `refresh_token` for a fresh `access_token` + rotated `refresh_token`.
  Future<PosAuthSessionPayload> refreshAccessToken({
    required String refreshToken,
    int? businessId,
  }) async {
    final cleanToken = refreshToken.trim();
    if (cleanToken.isEmpty) {
      throw const PosApiException(
        statusCode: 401,
        message: 'Refresh token is missing.',
      );
    }
    final raw = await _postJsonRaw(
      '/auth/refresh',
      <String, dynamic>{
        'refresh_token': cleanToken,
      },
      businessId: businessId,
    );
    return _parseSessionPayload(raw);
  }

  /// `PUT /api/v1/auth/pin?business_id=<id>` (Auth Required)
  /// Updates the Owner's PIN using either `current_pin` or `password`.
  Future<String> changeOwnerPin({
    required String accessToken,
    required int businessId,
    required String newPin,
    String? currentPin,
    String? password,
  }) async {
    final payload = <String, dynamic>{
      'business_id': businessId,
      if (currentPin != null && currentPin.trim().isNotEmpty)
        'current_pin': currentPin.trim(),
      if (password != null && password.isNotEmpty) 'password': password,
      'new_pin': newPin.trim(),
    };

    try {
      final uri = buildEndpointUri('/auth/pin', businessId: businessId);
      final res = await http
          .put(
            uri,
            headers: _jsonHeaders(bearerToken: accessToken),
            body: jsonEncode(payload),
          )
          .timeout(_timeout);

      debugPrint('[POS-AUTH] PUT $uri -> ${res.statusCode} body=${res.body}');
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }
      if (decoded is Map<String, dynamic>) {
        final msg = decoded['message']?.toString();
        if (msg != null && msg.trim().isNotEmpty) return msg.trim();
      }
      return 'PIN updated.';
    } on PosApiException {
      rethrow;
    } on SocketException catch (e) {
      throw PosApiException(
        message: 'Could not reach server (${e.message}). Check your internet connection.',
        isNetworkError: true,
      );
    } on TimeoutException {
      throw const PosApiException(
        message: 'Server request timed out. Please try again.',
        isNetworkError: true,
      );
    } catch (e) {
      throw PosApiException(message: 'Failed to update PIN: $e');
    }
  }

  /// `GET /api/v1/auth/me?business_id=<id>`
  Future<PosMePayload> getMe(
    String accessToken, {
    int? businessId,
  }) async {
    try {
      final res = await http
          .get(
            buildEndpointUri('/auth/me', businessId: businessId),
            headers: _bearerAcceptHeaders(accessToken),
          )
          .timeout(_timeout);

      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final data = _extractDataMap(decoded);
      final userMap = _asMap(data['user']);
      final bizMap = _asMap(data['business']);
      if (userMap == null || bizMap == null) {
        throw const PosApiException(
          message: 'Session response is missing user or business profile.',
        );
      }

      final business = _parseBusiness(bizMap);
      final user = _parseUser(userMap, fallbackBusinessId: business.id ?? 0);
      return PosMePayload(user: user, business: business);
    } on PosApiException {
      rethrow;
    } on SocketException catch (e) {
      throw PosApiException(
        message: 'No internet connection (${e.message}).',
        isNetworkError: true,
      );
    } on TimeoutException {
      throw const PosApiException(
        message: 'Server request timed out. Please try again.',
        isNetworkError: true,
      );
    } catch (e) {
      throw PosApiException(
        message: 'Failed to load profile: $e',
        isNetworkError: true,
      );
    }
  }

  /// `POST /api/v1/auth/logout?business_id=<id>`
  /// Sends `Authorization: Bearer <access_token>` and `Accept: application/json` with no body.
  Future<void> logout(
    String accessToken, {
    int? businessId,
  }) async {
    if (accessToken.trim().isEmpty) return;
    try {
      final res = await http
          .post(
            buildEndpointUri('/auth/logout', businessId: businessId),
            headers: _bearerAcceptHeaders(accessToken),
          )
          .timeout(const Duration(seconds: 10));
      debugPrint(
        '[POS-AUTH] POST /auth/logout -> ${res.statusCode} ${res.body}',
      );
    } catch (e) {
      debugPrint('[POS-AUTH] Logout request error (ignored locally): $e');
    }
  }

  Future<Map<String, dynamic>> _postJsonRaw(
    String path,
    Map<String, dynamic> body, {
    int? businessId,
  }) async {
    try {
      final uri = buildEndpointUri(path, businessId: businessId);
      final res = await http
          .post(
            uri,
            headers: _jsonHeaders(),
            body: jsonEncode(body),
          )
          .timeout(_timeout);

      debugPrint('[POS-AUTH] POST $uri -> ${res.statusCode}');
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }
      if (decoded is Map<String, dynamic>) return decoded;
      return <String, dynamic>{};
    } on PosApiException {
      rethrow;
    } on SocketException catch (e) {
      throw PosApiException(
        message: 'Could not reach server (${e.message}). Check your internet connection.',
        isNetworkError: true,
      );
    } on TimeoutException {
      throw const PosApiException(
        message: 'Server request timed out. Please try again.',
        isNetworkError: true,
      );
    } on http.ClientException catch (e) {
      throw PosApiException(
        message: 'Network error: ${e.message}',
        isNetworkError: true,
      );
    } catch (e) {
      throw PosApiException(message: e.toString());
    }
  }

  dynamic _decodeBody(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return {'message': raw};
    }
  }

  bool _isSuccess(dynamic decoded) {
    if (decoded is Map<String, dynamic> && decoded.containsKey('success')) {
      return decoded['success'] == true;
    }
    return true;
  }

  Map<String, dynamic> _extractDataMap(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      final inner = decoded['data'];
      if (inner is Map<String, dynamic>) return inner;
      return decoded;
    }
    return <String, dynamic>{};
  }

  PosApiException _buildException(int statusCode, dynamic decoded) {
    String? code;
    String message = 'Request failed (HTTP $statusCode).';

    if (decoded is Map<String, dynamic>) {
      code = decoded['code']?.toString();
      final errObj = decoded['error'];
      if (errObj is Map<String, dynamic>) {
        code ??= errObj['code']?.toString();
        final errMsg = errObj['message']?.toString();
        if (errMsg != null && errMsg.trim().isNotEmpty) {
          message = errMsg.trim();
        }
        final fields = errObj['fields'];
        if (fields is Map && fields.isNotEmpty) {
          final firstVal = fields.values.first;
          final detail = firstVal is List && firstVal.isNotEmpty
              ? firstVal.first.toString()
              : firstVal.toString();
          if (detail.trim().isNotEmpty && !message.contains(detail)) {
            message = '$message ($detail)';
          }
        }
      } else {
        final topMsg = decoded['message']?.toString();
        if (topMsg != null && topMsg.trim().isNotEmpty) {
          message = topMsg.trim();
        }
        final errors = decoded['errors'];
        if (errors is Map && errors.isNotEmpty) {
          final firstVal = errors.values.first;
          final detail = firstVal is List && firstVal.isNotEmpty
              ? firstVal.first.toString()
              : firstVal.toString();
          if (detail.trim().isNotEmpty) {
            message = detail.trim();
          }
        }
      }
    }

    return PosApiException(
      statusCode: statusCode,
      code: code,
      message: message,
    );
  }

  PosAuthSessionPayload _parseSessionPayload(
    Map<String, dynamic> raw, {
    Business? fallbackBusiness,
  }) {
    final data = _extractDataMap(raw);
    final accessToken = (data['access_token'] ??
            data['token'] ??
            raw['access_token'] ??
            raw['token'])
        ?.toString()
        .trim() ??
        '';
    if (accessToken.isEmpty) {
      throw const PosApiException(
        message: 'Authentication succeeded but no access_token was returned.',
      );
    }

    final refreshToken =
        (data['refresh_token'] ?? raw['refresh_token'])?.toString().trim();
    final expiresIn = _asInt(data['expires_in'] ?? raw['expires_in']);
    final userMap = _asMap(data['user']) ?? _asMap(raw['user']);
    final bizMap = _asMap(data['business']) ?? _asMap(raw['business']);
    final printerMap =
        _asMap(data['default_printer']) ?? _asMap(raw['default_printer']);

    if (userMap == null) {
      throw const PosApiException(
        message: 'Authentication response is missing user data.',
      );
    }

    final hasFullBusiness = bizMap != null && bizMap.containsKey('business_type');
    final business = bizMap != null
        ? _parseBusiness(bizMap, fallback: fallbackBusiness)
        : (fallbackBusiness ??
            Business(
              id: _asInt(userMap['business_id']),
              name: 'My Business',
              businessType: BusinessType.retail,
              createdAt: DateTime.now(),
            ));

    final user = _parseUser(
      userMap,
      fallbackBusinessId: business.id ?? _asInt(userMap['business_id']) ?? 0,
    );

    final defaultPrinter = printerMap != null
        ? _parsePrinter(printerMap, fallbackBusinessId: business.id ?? user.businessId)
        : null;

    return PosAuthSessionPayload(
      accessToken: accessToken,
      refreshToken: (refreshToken != null && refreshToken.isNotEmpty)
          ? refreshToken
          : null,
      expiresIn: expiresIn,
      user: user,
      business: business,
      defaultPrinter: defaultPrinter,
      hasFullBusinessProfile: hasFullBusiness,
    );
  }

  Business _parseBusiness(Map<String, dynamic> map, {Business? fallback}) {
    return Business(
      id: _asInt(map['id']) ?? fallback?.id,
      name: (map['name']?.toString().trim().isNotEmpty == true)
          ? map['name'].toString().trim()
          : (fallback?.name ?? 'My Business'),
      businessType: map['business_type'] != null
          ? BusinessType.fromString(map['business_type'].toString())
          : (fallback?.businessType ?? BusinessType.retail),
      address: map['address']?.toString() ?? fallback?.address ?? '',
      country: map['country']?.toString() ?? fallback?.country ?? 'United Kingdom',
      currencyCode:
          map['currency_code']?.toString() ?? fallback?.currencyCode ?? 'GBP',
      currencySymbol:
          map['currency_symbol']?.toString() ?? fallback?.currencySymbol ?? '£',
      timezone: map['timezone']?.toString() ??
          fallback?.timezone ??
          'Europe/London',
      vatNumber: map['vat_number']?.toString() ?? fallback?.vatNumber ?? '',
      defaultTaxRate:
          _asDouble(map['default_tax_rate']) ?? fallback?.defaultTaxRate ?? 0.0,
      tipsEnabled:
          _asBool(map['tips_enabled']) ?? fallback?.tipsEnabled ?? false,
      defaultDiscountType: map.containsKey('default_discount_type')
          ? (map['default_discount_type']?.toString().trim().isNotEmpty == true
              ? map['default_discount_type'].toString().trim()
              : null)
          : fallback?.defaultDiscountType,
      defaultDiscountValue: _asDouble(map['default_discount_value']) ??
          fallback?.defaultDiscountValue ??
          0.0,
      kotEnabled: _asBool(map['kot_enabled']) ?? fallback?.kotEnabled ?? false,
      kotBeforePayment: _asBool(map['kot_before_payment']) ??
          fallback?.kotBeforePayment ??
          false,
      cashEnabled:
          _asBool(map['cash_enabled']) ?? fallback?.cashEnabled ?? true,
      cardEnabled:
          _asBool(map['card_enabled']) ?? fallback?.cardEnabled ?? true,
      splitEnabled:
          _asBool(map['split_enabled']) ?? fallback?.splitEnabled ?? true,
      receiptHeader:
          map['receipt_header']?.toString() ?? fallback?.receiptHeader ?? '',
      receiptFooter: map['receipt_footer']?.toString() ??
          fallback?.receiptFooter ??
          'Thank you for your business!',
      createdAt: _asDateTime(map['created_at']) ??
          fallback?.createdAt ??
          DateTime.now(),
    );
  }

  AppUser _parseUser(
    Map<String, dynamic> map, {
    required int fallbackBusinessId,
  }) {
    return AppUser(
      id: _asInt(map['id']),
      businessId: _asInt(map['business_id']) ?? fallbackBusinessId,
      name: map['name']?.toString().trim() ?? 'Staff',
      mobile: map['mobile']?.toString().trim() ?? '',
      email: map['email']?.toString().trim().toLowerCase() ?? '',
      passwordHash: '',
      pinHash: '',
      role: UserRole.fromString(map['role']?.toString() ?? 'cashier'),
      isActive: _asBool(map['is_active']) ?? true,
      createdAt: _asDateTime(map['created_at']) ?? DateTime.now(),
    );
  }

  PrinterConfig _parsePrinter(
    Map<String, dynamic> map, {
    required int fallbackBusinessId,
  }) {
    final type = map['printer_type']?.toString() ?? 'pax_builtin';
    return PrinterConfig(
      id: _asInt(map['id']),
      businessId: _asInt(map['business_id']) ?? fallbackBusinessId,
      name: map['name']?.toString().trim() ?? 'Default Printer',
      printerType: type,
      role: map['role']?.toString() ?? 'both',
      address: map['address']?.toString() ?? '',
      paperWidthMm: _asInt(map['paper_width_mm']) ??
          ((type == 'pax_builtin' || type == 'sunmi_builtin') ? 58 : 80),
      isDefault: _asBool(map['is_default']) ?? true,
      isActive: _asBool(map['is_active']) ?? true,
    );
  }

  Map<String, dynamic>? _asMap(dynamic v) =>
      v is Map<String, dynamic> ? v : null;

  int? _asInt(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString().trim());
  }

  double? _asDouble(dynamic v) {
    if (v == null) return null;
    if (v is double) return v;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString().trim());
  }

  bool? _asBool(dynamic v) {
    if (v == null) return null;
    if (v is bool) return v;
    if (v is num) return v != 0;
    final s = v.toString().trim().toLowerCase();
    if (s == 'true' || s == '1') return true;
    if (s == 'false' || s == '0') return false;
    return null;
  }

  DateTime? _asDateTime(dynamic v) {
    if (v == null) return null;
    return DateTime.tryParse(v.toString());
  }
}
