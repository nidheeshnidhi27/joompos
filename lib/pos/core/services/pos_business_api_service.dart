import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../shared/models/models.dart';
import 'pos_auth_api_service.dart';

/// REST API client for Simple POS Business Profile & Settings endpoints:
/// - `GET   /api/v1/business?business_id=<id>` (fetch full profile & settings)
/// - `PATCH /api/v1/business?business_id=<id>` (partial or full update)
class PosBusinessApiService {
  static const String baseUrl = PosAuthApiService.baseUrl;
  static const Duration _timeout = Duration(seconds: 20);

  Uri _buildUri(int businessId) => Uri.parse('$baseUrl/business')
      .replace(queryParameters: {'business_id': businessId.toString()});

  Map<String, String> _authHeaders(String accessToken, {bool jsonBody = false}) => {
        'Authorization': 'Bearer $accessToken',
        'Accept': 'application/json',
        if (jsonBody) 'Content-Type': 'application/json',
      };

  /// `GET https://test.tokyotoro.uk/api/v1/business?business_id=<id>`
  Future<Business> getBusiness({
    required String accessToken,
    required int businessId,
    Business? fallback,
  }) async {
    try {
      final uri = _buildUri(businessId);
      final res = await http
          .get(uri, headers: _authHeaders(accessToken))
          .timeout(_timeout);

      debugPrint(
        '[POS-BIZ] GET $uri -> ${res.statusCode}${res.statusCode >= 400 ? ' body=${res.body}' : ''}',
      );
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final dataMap = _extractObject(decoded);
      return _parseBusiness(
        dataMap,
        fallbackBusinessId: businessId,
        fallback: fallback,
      );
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
      throw PosApiException(message: 'Failed to load business profile: $e');
    }
  }

  /// `PATCH https://test.tokyotoro.uk/api/v1/business?business_id=<id>`
  /// Supports partial or full update; always sends `business_id` in query and body.
  Future<Business> updateBusiness({
    required String accessToken,
    required int businessId,
    required Map<String, dynamic> fields,
    Business? fallback,
  }) async {
    final payload = <String, dynamic>{
      'business_id': businessId,
      ...fields,
    };

    try {
      final uri = _buildUri(businessId);
      final res = await http
          .patch(
            uri,
            headers: _authHeaders(accessToken, jsonBody: true),
            body: jsonEncode(payload),
          )
          .timeout(_timeout);

      debugPrint('[POS-BIZ] PATCH $uri -> ${res.statusCode} body=${res.body}');
      final decoded = _decodeBody(res.body);
      if (res.statusCode < 200 || res.statusCode >= 300 || !_isSuccess(decoded)) {
        throw _buildException(res.statusCode, decoded);
      }

      final dataMap = _extractObject(decoded);
      return _parseBusiness(
        dataMap,
        fallbackBusinessId: businessId,
        fallback: fallback,
      );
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
      throw PosApiException(message: 'Failed to update business settings: $e');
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

  Map<String, dynamic> _extractObject(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      final data = decoded['data'];
      if (data is Map<String, dynamic>) {
        final inner = data['business'];
        if (inner is Map<String, dynamic>) return inner;
        return data;
      }
      final biz = decoded['business'];
      if (biz is Map<String, dynamic>) return biz;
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

  Business _parseBusiness(
    Map<String, dynamic> map, {
    required int fallbackBusinessId,
    Business? fallback,
  }) {
    final code =
        map['currency_code']?.toString() ?? fallback?.currencyCode ?? 'GBP';
    final rawSymbol = map['currency_symbol']?.toString();
    final resolvedSymbol = (rawSymbol != null && rawSymbol.isNotEmpty)
        ? rawSymbol
        : CurrencyOption.defaults
            .firstWhere(
              (c) => c.code == code,
              orElse: () => CurrencyOption(
                code,
                fallback?.currencySymbol ?? '£',
                code,
              ),
            )
            .symbol;

    return Business(
      id: _asInt(map['id']) ?? fallback?.id ?? fallbackBusinessId,
      name: (map['name']?.toString().trim().isNotEmpty == true)
          ? map['name'].toString().trim()
          : (fallback?.name ?? 'My Business'),
      businessType: map['business_type'] != null
          ? BusinessType.fromString(map['business_type'].toString())
          : (fallback?.businessType ?? BusinessType.retail),
      address: map['address']?.toString() ?? fallback?.address ?? '',
      country:
          map['country']?.toString() ?? fallback?.country ?? 'United Kingdom',
      currencyCode: code,
      currencySymbol: resolvedSymbol,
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
