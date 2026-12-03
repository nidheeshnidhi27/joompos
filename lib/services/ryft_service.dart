import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config.dart';

class PaymentResult {
  final bool approved;
  final String message;
  final String? transactionId;
  PaymentResult({
    required this.approved,
    required this.message,
    this.transactionId,
  });
}

class RyftService {
  final Map<String, String> headers;
  RyftService({required this.headers});

  Future<PaymentResult> startPayment(double amount) async {
    final uri = Uri.parse(AppConfig.ryftConnectUrl);
    final res = await http
        .post(
          uri,
          headers: {
            ...headers,
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode({'amount': amount}),
        )
        .timeout(Duration(seconds: AppConfig.connectTimeoutSeconds));

    if (res.statusCode < 200 || res.statusCode >= 300) {
      return PaymentResult(
        approved: false,
        message: 'Payment connect failed (${res.statusCode})',
      );
    }

    final body = res.body.isNotEmpty ? jsonDecode(res.body) : {};
    final txId = (body is Map) ? body['transaction_id']?.toString() : null;
    if (txId == null || txId.isEmpty) {
      return PaymentResult(
        approved: false,
        message: 'Missing transaction id from connect',
      );
    }

    return await _pollStatus(txId);
  }

  Future<PaymentResult> _pollStatus(String transactionId) async {
    final start = DateTime.now();
    while (DateTime.now().difference(start).inSeconds <
        AppConfig.connectTimeoutSeconds) {
      final uri = Uri.parse(
        '${AppConfig.ryftStatusUrl}?transaction_id=$transactionId',
      );
      final res = await http.get(uri, headers: headers);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final body = res.body.isNotEmpty ? jsonDecode(res.body) : {};
        final status = (body is Map) ? body['status']?.toString() : null;
        final message = (body is Map) ? body['message']?.toString() ?? '' : '';
        if (status == 'approved' || status == 'success') {
          return PaymentResult(
            approved: true,
            message: message,
            transactionId: transactionId,
          );
        }
        if (status == 'declined' ||
            status == 'failed' ||
            status == 'error' ||
            status == 'cancelled') {
          return PaymentResult(
            approved: false,
            message: message,
            transactionId: transactionId,
          );
        }
      }
      await Future.delayed(Duration(seconds: AppConfig.pollIntervalSeconds));
    }
    return PaymentResult(
      approved: false,
      message: 'Payment status timeout',
      transactionId: transactionId,
    );
  }
}
