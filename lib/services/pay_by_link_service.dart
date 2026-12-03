import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config.dart';

String _pblTake(String s, int n) => s.length <= n ? s : s.substring(0, n);

class GenerateLinkRequest {
  final String subMerchantId;
  final int amountCents;
  final String currency;
  final String orderId;
  final double platformFeePercent;
  final Map<String, double>? feeTierRules;

  const GenerateLinkRequest({
    required this.subMerchantId,
    required this.amountCents,
    required this.currency,
    required this.orderId,
    this.platformFeePercent = AppConfig.fallbackPlatformFeePercent,
    this.feeTierRules,
  });

  int get calculatedPlatformFee => PlatformFeeCalculator.calculateFeeCents(
        amountCents: amountCents,
        platformFeePercent: platformFeePercent,
        feeTierRules: feeTierRules,
      );

  Map<String, dynamic> toJson() => {
    'sub_merchant_id': subMerchantId,
    'amount': amountCents,
    'currency': currency,
    'order_id': orderId,
    'platform_fee_amount': calculatedPlatformFee,
  };
}

class GenerateLinkResponse {
  final bool success;
  final int paymentLinkId;
  final String token;
  final String url;
  final String paymentUrl;
  final int amount;
  final String amountFormatted;
  final String currency;
  final String orderId;
  final String subMerchantId;
  final String merchantName;
  final double platformFeePercent;
  final int platformFeeAmount;
  final String mode;
  final String status;
  final DateTime? expiresAt;
  final int expiresInMinutes;
  final int expiresInSeconds;
  final String message;
  final DateTime? paidAt;

  const GenerateLinkResponse({
    required this.success,
    required this.paymentLinkId,
    required this.token,
    required this.url,
    required this.paymentUrl,
    required this.amount,
    required this.amountFormatted,
    required this.currency,
    required this.orderId,
    required this.subMerchantId,
    required this.merchantName,
    required this.platformFeePercent,
    required this.platformFeeAmount,
    required this.mode,
    required this.status,
    required this.expiresAt,
    required this.expiresInMinutes,
    required this.expiresInSeconds,
    required this.message,
    this.paidAt,
  });

  factory GenerateLinkResponse._fromJson(Map<String, dynamic> j) {
    DateTime? exp;
    try {
      final s = (j['expires_at'] as String?)?.trim();
      if (s != null && s.isNotEmpty) exp = DateTime.parse(s);
    } catch (_) {}
    DateTime? paid;
    try {
      final s = (j['paid_at'] as String?)?.trim();
      if (s != null && s.isNotEmpty) paid = DateTime.parse(s);
    } catch (_) {}
    double? pf;
    try {
      final raw = j['platform_fee_percent'];
      if (raw is num) pf = raw.toDouble();
    } catch (_) {}
    return GenerateLinkResponse(
      success: (j['success'] as bool?) ?? false,
      paymentLinkId: (j['payment_link_id'] as num?)?.toInt() ?? 0,
      token: (j['token'] as String?)?.trim() ?? '',
      url: (j['url'] as String?)?.trim() ?? '',
      paymentUrl:
          (j['payment_url'] as String?)?.trim() ??
          ((j['url'] as String?)?.trim() ?? ''),
      amount: (j['amount'] as num?)?.toInt() ?? 0,
      amountFormatted: (j['amount_formatted'] as String?)?.trim() ?? '0.00',
      currency: (j['currency'] as String?)?.trim() ?? 'GBP',
      orderId: (j['order_id'] as String?)?.trim() ?? '',
      subMerchantId: (j['sub_merchant_id'] as String?)?.trim() ?? '',
      merchantName: (j['merchant_name'] as String?)?.trim() ?? '',
      platformFeePercent: pf ?? 0.0,
      platformFeeAmount: (j['platform_fee_amount'] as num?)?.toInt() ?? 0,
      mode: (j['mode'] as String?)?.trim() ?? 'test',
      status: (j['status'] as String?)?.trim() ?? 'pending',
      expiresAt: exp,
      expiresInMinutes: (j['expires_in_minutes'] as num?)?.toInt() ?? 0,
      expiresInSeconds: (j['expires_in_seconds'] as num?)?.toInt() ?? 600,
      message: (j['message'] as String?)?.trim() ?? '',
      paidAt: paid,
    );
  }

  GenerateLinkResponse copyWith({
    bool? success,
    int? paymentLinkId,
    String? token,
    String? url,
    String? paymentUrl,
    int? amount,
    String? amountFormatted,
    String? currency,
    String? orderId,
    String? subMerchantId,
    String? merchantName,
    double? platformFeePercent,
    int? platformFeeAmount,
    String? mode,
    String? status,
    DateTime? expiresAt,
    int? expiresInMinutes,
    int? expiresInSeconds,
    String? message,
    DateTime? paidAt,
  }) => GenerateLinkResponse(
    success: success ?? this.success,
    paymentLinkId: paymentLinkId ?? this.paymentLinkId,
    token: token ?? this.token,
    url: url ?? this.url,
    paymentUrl: paymentUrl ?? this.paymentUrl,
    amount: amount ?? this.amount,
    amountFormatted: amountFormatted ?? this.amountFormatted,
    currency: currency ?? this.currency,
    orderId: orderId ?? this.orderId,
    subMerchantId: subMerchantId ?? this.subMerchantId,
    merchantName: merchantName ?? this.merchantName,
    platformFeePercent: platformFeePercent ?? this.platformFeePercent,
    platformFeeAmount: platformFeeAmount ?? this.platformFeeAmount,
    mode: mode ?? this.mode,
    status: status ?? this.status,
    expiresAt: expiresAt ?? this.expiresAt,
    expiresInMinutes: expiresInMinutes ?? this.expiresInMinutes,
    expiresInSeconds: expiresInSeconds ?? this.expiresInSeconds,
    message: message ?? this.message,
    paidAt: paidAt ?? this.paidAt,
  );

  @override
  String toString() {
    return 'GenerateLinkResponse{success:$success status:$status token:$token}';
  }
}

class LinkStatusResponse {
  final bool success;
  final String token;
  final String status;
  final bool isPaid;
  final bool isExpired;
  final int amount;
  final String amountFormatted;
  final String currency;
  final String orderId;
  final String subMerchantId;
  final String? ryftSessionId;
  final DateTime? expiresAt;
  final int remainingSeconds;
  final DateTime? paidAt;
  final String? apiMessage;

  const LinkStatusResponse({
    required this.success,
    required this.token,
    required this.status,
    required this.isPaid,
    required this.isExpired,
    required this.amount,
    required this.amountFormatted,
    required this.currency,
    required this.orderId,
    required this.subMerchantId,
    required this.ryftSessionId,
    required this.expiresAt,
    required this.remainingSeconds,
    required this.paidAt,
    this.apiMessage,
  });

  factory LinkStatusResponse._fromJson(Map<String, dynamic> j) {
    DateTime? exp;
    try {
      final s = (j['expires_at'] as String?)?.trim();
      if (s != null && s.isNotEmpty) exp = DateTime.parse(s);
    } catch (_) {}
    DateTime? paid;
    try {
      final s = (j['paid_at'] as String?)?.trim();
      if (s != null && s.isNotEmpty) paid = DateTime.parse(s);
    } catch (_) {}
    return LinkStatusResponse(
      success: (j['success'] as bool?) ?? false,
      token: (j['token'] as String?)?.trim() ?? '',
      status: (j['status'] as String?)?.trim() ?? 'unknown',
      isPaid: (j['is_paid'] as bool?) ?? false,
      isExpired: (j['is_expired'] as bool?) ?? false,
      amount: (j['amount'] as num?)?.toInt() ?? 0,
      amountFormatted: (j['amount_formatted'] as String?)?.trim() ?? '0.00',
      currency: (j['currency'] as String?)?.trim() ?? 'GBP',
      orderId: (j['order_id'] as String?)?.trim() ?? '',
      subMerchantId: (j['sub_merchant_id'] as String?)?.trim() ?? '',
      ryftSessionId: (j['ryft_session_id'] as String?)?.trim(),
      expiresAt: exp,
      remainingSeconds: (j['remaining_seconds'] as num?)?.toInt() ?? 0,
      paidAt: paid,
      apiMessage: (j['message'] as String?)?.trim(),
    );
  }
}

class PayByLinkException implements Exception {
  final int statusCode;
  final String apiMessage;
  final String bodySnippet;

  const PayByLinkException(this.statusCode, this.apiMessage, this.bodySnippet);

  @override
  String toString() =>
      'PayByLinkException{$statusCode ${apiMessage.isNotEmpty ? apiMessage : bodySnippet}}';
}

class PayByLinkService {
  static const String _base =
      'https://checkout.joopay.co.uk/api/v1/pay-by-link';
  static const _kTimeout = Duration(seconds: 15);

  static String _snippetBody(dynamic body) {
    try {
      if (body == null) return '';
      final s = (body is String) ? body : jsonEncode(body);
      return s.length <= 180 ? s : s.substring(0, 180);
    } catch (_) {
      return '';
    }
  }

  static String? _extractMessage(dynamic body) {
    try {
      if (body is Map<String, dynamic>) {
        final m = body['message'];
        if (m is String) return m;
        final e = body['error'];
        if (e is String) return e;
        final msg = body['errors'];
        if (msg is List) return msg.map((o) => o.toString()).join('; ');
      } else if (body is String && body.isNotEmpty) {
        final decoded = jsonDecode(body);
        return _extractMessage(decoded);
      }
    } catch (_) {}
    return null;
  }

  Future<GenerateLinkResponse> generateLink(GenerateLinkRequest req) async {
    try {
      final resp = await http
          .post(
            Uri.parse(_base),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode(req.toJson()),
          )
          .timeout(_kTimeout);
      dynamic body;
      try {
        body = jsonDecode(utf8.decode(resp.bodyBytes));
      } catch (_) {
        body = resp.body;
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw PayByLinkException(
          resp.statusCode,
          _extractMessage(body) ?? '',
          _snippetBody(body),
        );
      }
      if (body is Map<String, dynamic>) {
        final parsed = GenerateLinkResponse._fromJson(body);
        if (!parsed.success) {
          throw PayByLinkException(
            resp.statusCode,
            parsed.message,
            _snippetBody(body),
          );
        }
        return parsed;
      }
      throw PayByLinkException(
        resp.statusCode,
        '',
        'Unexpected response body type: ${_snippetBody(body)}',
      );
    } on TimeoutException {
      throw PayByLinkException(0, 'Request timed out', '');
    } on PayByLinkException {
      rethrow;
    } catch (e) {
      if (e is PayByLinkException) rethrow;
      throw PayByLinkException(0, '', _pblTake(e.toString(), 180));
    }
  }

  Future<LinkStatusResponse> checkStatus(String token) async {
    try {
      final resp = await http
          .get(
            Uri.parse('$_base/$token'),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
          )
          .timeout(_kTimeout);
      dynamic body;
      try {
        body = jsonDecode(utf8.decode(resp.bodyBytes));
      } catch (_) {
        body = resp.body;
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw PayByLinkException(
          resp.statusCode,
          _extractMessage(body) ?? '',
          _snippetBody(body),
        );
      }
      if (body is Map<String, dynamic>) {
        return LinkStatusResponse._fromJson(body);
      }
      throw PayByLinkException(
        resp.statusCode,
        '',
        'Unexpected response body type: ${_snippetBody(body)}',
      );
    } on TimeoutException {
      throw PayByLinkException(0, 'Request timed out', '');
    } on PayByLinkException {
      rethrow;
    } catch (e) {
      throw PayByLinkException(0, '', _pblTake(e.toString(), 180));
    }
  }

  Future<void> cancelLink(String token) async {
    try {
      final resp = await http
          .post(
            Uri.parse('$_base/$token/cancel'),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({}),
          )
          .timeout(_kTimeout);
      dynamic body;
      try {
        body = jsonDecode(utf8.decode(resp.bodyBytes));
      } catch (_) {
        body = resp.body;
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw PayByLinkException(
          resp.statusCode,
          _extractMessage(body) ?? '',
          _snippetBody(body),
        );
      }
      if (body is Map<String, dynamic>) {
        final ok = (body['success'] as bool?) ?? true;
        if (!ok) {
          throw PayByLinkException(
            resp.statusCode,
            (body['message'] as String?)?.trim() ?? '',
            _snippetBody(body),
          );
        }
      }
      return;
    } on TimeoutException {
      throw PayByLinkException(0, 'Request timed out', '');
    } on PayByLinkException {
      rethrow;
    } catch (e) {
      throw PayByLinkException(0, '', _pblTake(e.toString(), 180));
    }
  }
}
