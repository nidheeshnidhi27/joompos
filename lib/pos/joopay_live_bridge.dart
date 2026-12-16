import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../services/joopay_auth_service.dart';
import '../services/pax_app_to_app_service.dart';
import '../utils/app_tone.dart';
import 'core/services/joopay_service.dart';

/// Callback signature pointing to JOOPAY's live card payment flow.
typedef JoopayChargeHandler = Future<JoopayTransactionResult> Function({
  required double amount,
  required String currencyCode,
  required String idempotencyKey,
});

/// Overrides Simple POS's [JoopayService] so Card & Split payments route
/// directly through JOOPAY's real card terminal engine.
class LiveJoopayBridgeService extends JoopayService {
  final JoopayChargeHandler onChargeCard;
  final Future<void> Function()? onCancelActivePayment;
  final String terminalLabel;

  LiveJoopayBridgeService({
    required this.onChargeCard,
    this.onCancelActivePayment,
    this.terminalLabel = '',
  });

  @override
  Future<JoopayTransactionResult> initiateCardPayment({
    required double amount,
    required String currencyCode,
    required String idempotencyKey,
    JoopayOutcome simulatedOutcome = JoopayOutcome.approved,
  }) {
    return onChargeCard(
      amount: amount,
      currencyCode: currencyCode,
      idempotencyKey: idempotencyKey,
    );
  }

  Future<void> cancelActivePayment() async {
    await onCancelActivePayment?.call();
  }
}

/// Executes live in-person card payments against JOOPAY's Ryft terminal API
/// using the active merchant session & selected card machine from JOOPAY.
class JoopayRyftTerminalBridge {
  static const String _apiBaseUrl = 'https://api.ryftpay.com/v1';
  static const String _defaultTerminalId = 'tml_01M1B3Z0B7GT3J8WY7QXYZEMVD';
  static const String _defaultSubAccountId =
      'ac_c8ed2d76-8390-447f-9880-8daa9f8c6f6a';
  static const String _defaultApiKey =
      'sk_ZB+BsSsD4jo4wiZZ+mvvFvVzVMeFTN7/ZnoS2ozUzZTbvnvsPaO4jAnnNVcAofWB';
  static const double _defaultPlatformFeePercent = 1.0;

  final String? terminalIdOverride;
  final String? subAccountIdOverride;
  final String? apiKeyOverride;
  final double? platformFeePercentOverride;
  final String? terminalLabelOverride;

  bool _cancelRequested = false;
  String? _activeTerminalId;
  Map<String, String>? _activeHeaders;

  JoopayRyftTerminalBridge({
    this.terminalIdOverride,
    this.subAccountIdOverride,
    this.apiKeyOverride,
    this.platformFeePercentOverride,
    this.terminalLabelOverride,
  });

  String get displayLabel {
    if (terminalLabelOverride != null &&
        terminalLabelOverride!.trim().isNotEmpty) {
      return terminalLabelOverride!.trim();
    }
    if (terminalIdOverride != null && terminalIdOverride!.trim().isNotEmpty) {
      return terminalIdOverride!.trim();
    }
    return 'JOOPAY Terminal';
  }

  Future<({String terminalId, String subAccountId, String apiKey, double feePct})>
      _resolveConfig() async {
    final session = await JoopayAuthService.loadSession();

    var terminalId = terminalIdOverride?.trim() ?? '';
    var subAccountId = subAccountIdOverride?.trim() ?? '';
    final apiKey = (apiKeyOverride?.trim().isNotEmpty == true)
        ? apiKeyOverride!.trim()
        : _defaultApiKey;
    var feePct = platformFeePercentOverride ?? _defaultPlatformFeePercent;

    if (session != null) {
      if (subAccountId.isEmpty && session.joopayAccountId.isNotEmpty) {
        subAccountId = session.joopayAccountId;
      }
      if (terminalId.isEmpty) {
        terminalId = session.selectedTerminalId.isNotEmpty
            ? session.selectedTerminalId
            : (session.terminals.isNotEmpty ? session.terminals.first.id : '');
      }
      if (platformFeePercentOverride == null) {
        feePct = session.platformFeePercent;
      }
    }

    if (terminalId.isEmpty) terminalId = _defaultTerminalId;
    if (subAccountId.isEmpty) subAccountId = _defaultSubAccountId;

    return (
      terminalId: terminalId,
      subAccountId: subAccountId,
      apiKey: apiKey,
      feePct: feePct,
    );
  }

  Future<void> cancelActivePayment() async {
    _cancelRequested = true;
    final terminalId = _activeTerminalId;
    final headers = _activeHeaders;
    if (terminalId == null || terminalId.isEmpty || headers == null) return;
    try {
      await _postCancelTerminal(terminalId, headers);
    } catch (e) {
      debugPrint('[JOOPAY-POS] Cancel terminal action failed (ignored): $e');
    }
  }

  Future<JoopayTransactionResult> chargeCard({
    required double amount,
    required String currencyCode,
    required String idempotencyKey,
  }) async {
    _cancelRequested = false;
    final amountMinor = (amount * 100).round();
    if (amountMinor <= 0) {
      return const JoopayTransactionResult(
        outcome: JoopayOutcome.declined,
        message: 'Card payment amount must be greater than 0.00.',
      );
    }

    final cfg = await _resolveConfig();
    final headers = <String, String>{
      'Authorization': cfg.apiKey,
      'Account': cfg.subAccountId,
      'Accept': 'application/json',
    };
    final jsonHeaders = <String, String>{
      ...headers,
      'Content-Type': 'application/json',
    };

    _activeTerminalId = cfg.terminalId;
    _activeHeaders = headers;

    try {
      // 1. Verify terminal is reachable
      try {
        final checkRes = await http
            .get(
              Uri.parse(
                '$_apiBaseUrl/in-person/terminals/${Uri.encodeComponent(cfg.terminalId)}',
              ),
              headers: headers,
            )
            .timeout(const Duration(seconds: 7));
        if (checkRes.statusCode < 200 || checkRes.statusCode >= 300) {
          final decoded = checkRes.body.isEmpty ? null : jsonDecode(checkRes.body);
          return JoopayTransactionResult(
            outcome: JoopayOutcome.declined,
            message:
                'Card machine unavailable: ${_extractErrorMessage(decoded)}',
          );
        }
      } on TimeoutException {
        return const JoopayTransactionResult(
          outcome: JoopayOutcome.timeout,
          message:
              'Card machine did not respond. Please ensure it is turned on and connected.',
        );
      } on SocketException {
        return const JoopayTransactionResult(
          outcome: JoopayOutcome.declined,
          message:
              'Could not reach the card machine. Check its power and network connection.',
        );
      }

      if (_cancelRequested) {
        return const JoopayTransactionResult(
          outcome: JoopayOutcome.cancelled,
          message: 'Payment cancelled before terminal action started.',
        );
      }

      // 2. Initiate in-person terminal payment
      final paymentReference =
          'POS_${DateTime.now().millisecondsSinceEpoch}_${1000 + DateTime.now().millisecond}';
      final platformFeeAmount = ((amountMinor * cfg.feePct) / 100)
          .round()
          .clamp(0, amountMinor);
      final normalizedCurrency = currencyCode.trim().isEmpty
          ? 'GBP'
          : currencyCode.trim().toUpperCase();

      final payload = <String, Object>{
        'amounts': <String, int>{'requested': amountMinor},
        'currency': normalizedCurrency,
        'paymentSession': <String, Object>{
          'platformFee': platformFeeAmount,
          'metadata': <String, String>{
            'payment_reference': paymentReference,
            'idempotency_key': idempotencyKey,
            'source': 'simple_pos',
          },
        },
      };

      final startRes = await http
          .post(
            Uri.parse(
              '$_apiBaseUrl/in-person/terminals/${Uri.encodeComponent(cfg.terminalId)}/payment',
            ),
            headers: jsonHeaders,
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 30));

      final dynamic startDecoded =
          startRes.body.isEmpty ? null : jsonDecode(startRes.body);

      if (startRes.statusCode < 200 || startRes.statusCode >= 300) {
        return JoopayTransactionResult(
          outcome: JoopayOutcome.declined,
          message: _extractErrorMessage(startDecoded),
        );
      }

      final paymentSessionId = _extractPaymentSessionId(startDecoded);
      if (paymentSessionId == null || paymentSessionId.isEmpty) {
        return const JoopayTransactionResult(
          outcome: JoopayOutcome.declined,
          message: 'Payment started, but payment session ID was not returned.',
        );
      }

      // 2b. App-to-App handoff: if JOOMPOS is running on the same PAX terminal as
      // STS Payments (com.stspayments.pax.v2), bring it to the foreground so the
      // card tap/insert screen is visible immediately while we poll Ryft status.
      final launchedLocalPaxApp = await PaxAppToAppService.launchPaymentApp();

      // 3. Poll payment session & terminal action status (up to ~60s)
      try {
        for (var attempt = 1; attempt <= 30; attempt++) {
          if (_cancelRequested) {
            await _postCancelTerminal(cfg.terminalId, headers);
            return const JoopayTransactionResult(
              outcome: JoopayOutcome.cancelled,
              message: 'Payment was cancelled on the terminal.',
            );
          }

          try {
            final pollRes = await http
                .get(
                  Uri.parse('$_apiBaseUrl/payment-sessions/$paymentSessionId'),
                  headers: headers,
                )
                .timeout(const Duration(seconds: 8));

            if (pollRes.statusCode >= 200 && pollRes.statusCode < 300) {
              final dynamic session =
                  pollRes.body.isEmpty ? null : jsonDecode(pollRes.body);
              final status = session is Map<String, dynamic>
                  ? session['status']?.toString()
                  : null;

              if (_isSuccessfulStatus(status)) {
                unawaited(AppTone.playSuccessTone());
                return JoopayTransactionResult(
                  outcome: JoopayOutcome.approved,
                  providerRef: paymentSessionId,
                  serverVerified: true,
                  message: 'Approved & verified via JOOPAY ($paymentSessionId)',
                );
              }

              if (_isFailureStatus(status)) {
                final outcome = (status == 'Cancelled' || status == 'Voided')
                    ? JoopayOutcome.cancelled
                    : (status == 'Expired'
                        ? JoopayOutcome.timeout
                        : JoopayOutcome.declined);
                final reason = _extractPaymentFailureReason(session) ??
                    (status == 'Cancelled'
                        ? 'Payment was cancelled on the terminal.'
                        : status == 'Voided'
                            ? 'Payment was voided before capture.'
                            : 'Payment failed ($status).');
                return JoopayTransactionResult(
                  outcome: outcome,
                  providerRef: paymentSessionId,
                  serverVerified: false,
                  message: reason,
                );
              }
            }
          } catch (pollErr) {
            debugPrint('[JOOPAY-POS] Session poll error: $pollErr');
          }

          // Secondary check against terminal action state for faster decline/cancel detection
          try {
            final termRes = await http
                .get(
                  Uri.parse(
                    '$_apiBaseUrl/in-person/terminals/${Uri.encodeComponent(cfg.terminalId)}',
                  ),
                  headers: headers,
                )
                .timeout(const Duration(seconds: 4));
            if (termRes.statusCode >= 200 && termRes.statusCode < 300) {
              final dynamic termBody =
                  termRes.body.isEmpty ? null : jsonDecode(termRes.body);
              final termFailure = _extractTerminalActionFailure(
                termBody,
                expectedPaymentSessionId: paymentSessionId,
              );
              if (termFailure != null) {
                return JoopayTransactionResult(
                  outcome: termFailure.outcome,
                  providerRef: paymentSessionId,
                  serverVerified: false,
                  message: termFailure.message,
                );
              }
            }
          } catch (_) {}

          if (attempt < 30 && !_cancelRequested) {
            await Future<void>.delayed(const Duration(seconds: 2));
          }
        }

        // Timed out after ~60s — auto-void terminal action just like PayScreen
        try {
          await _postCancelTerminal(cfg.terminalId, headers);
        } catch (_) {}
        return JoopayTransactionResult(
          outcome: JoopayOutcome.timeout,
          providerRef: paymentSessionId,
          serverVerified: false,
          message:
              'No response after 1 minute. The terminal action was automatically voided.',
        );
      } finally {
        if (launchedLocalPaxApp) {
          await PaxAppToAppService.bringAppToForeground();
        }
      }
    } on TimeoutException {
      try {
        await _postCancelTerminal(cfg.terminalId, headers);
      } catch (_) {}
      return const JoopayTransactionResult(
        outcome: JoopayOutcome.timeout,
        message:
            'Card machine took too long to respond. Please check its connection and retry.',
      );
    } catch (e) {
      return JoopayTransactionResult(
        outcome: JoopayOutcome.declined,
        message: 'Card payment error: ${e.toString().replaceFirst('Exception: ', '')}',
      );
    } finally {
      _activeTerminalId = null;
      _activeHeaders = null;
    }
  }

  Future<void> _postCancelTerminal(
    String terminalId,
    Map<String, String> headers,
  ) async {
    await http
        .post(
          Uri.parse(
            '$_apiBaseUrl/in-person/terminals/${Uri.encodeComponent(terminalId)}/cancel-action',
          ),
          headers: headers,
        )
        .timeout(const Duration(seconds: 5));
  }

  bool _isSuccessfulStatus(String? status) =>
      const {'Approved', 'Captured', 'Succeeded'}.contains(status);

  bool _isFailureStatus(String? status) => const {
        'Failed',
        'Cancelled',
        'Expired',
        'Voided',
        'Declined',
        'Error',
        'AuthenticationFailed',
        'NotApproved',
      }.contains(status);

  String _extractErrorMessage(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      return decoded['message']?.toString() ??
          decoded['error']?.toString() ??
          decoded['lastError']?.toString() ??
          'Unknown terminal error';
    }
    return 'Unknown terminal error';
  }

  String? _extractPaymentSessionId(dynamic source) {
    if (source is Map<String, dynamic>) {
      final direct = source['paymentSessionId']?.toString();
      if (direct != null && direct.startsWith('ps_')) return direct;

      final paymentSession = source['paymentSession'];
      if (paymentSession is Map<String, dynamic>) {
        final id = paymentSession['id']?.toString();
        if (id != null && id.startsWith('ps_')) return id;
      }

      final transaction = source['transaction'];
      if (transaction is Map<String, dynamic>) {
        final id = transaction['paymentSessionId']?.toString();
        if (id != null && id.startsWith('ps_')) return id;
      }

      for (final value in source.values) {
        final nested = _extractPaymentSessionId(value);
        if (nested != null) return nested;
      }
    }
    if (source is List) {
      for (final value in source) {
        final nested = _extractPaymentSessionId(value);
        if (nested != null) return nested;
      }
    }
    return null;
  }

  String? _extractPaymentFailureReason(dynamic session) {
    if (session is! Map<String, dynamic>) return null;
    final lastError = session['lastError'];
    if (lastError is Map<String, dynamic>) {
      final code = lastError['code']?.toString();
      final message = lastError['message']?.toString();
      final parts = <String>[
        if (code != null && code.isNotEmpty) code,
        if (message != null && message.isNotEmpty) message,
      ];
      if (parts.isNotEmpty) return parts.join(' — ');
    }
    final reason = session['failureReason']?.toString() ??
        session['reason']?.toString() ??
        session['errorMessage']?.toString() ??
        session['lastErrorMessage']?.toString();
    if (reason != null && reason.trim().isNotEmpty) return reason.trim();
    final status = session['status']?.toString();
    if (status == 'Declined') return 'Transaction declined by card issuer.';
    if (status == 'Error') return 'Card terminal reported an error.';
    if (status == 'AuthenticationFailed') {
      return 'Card authentication failed (PIN / CVV mismatch).';
    }
    if (status == 'NotApproved') return 'Card not approved for this amount.';
    return null;
  }

  ({JoopayOutcome outcome, String message})? _extractTerminalActionFailure(
    dynamic terminalBody, {
    required String expectedPaymentSessionId,
  }) {
    if (terminalBody is! Map<String, dynamic>) return null;
    final action = terminalBody['action'];
    if (action is! Map<String, dynamic>) return null;
    final transaction = action['transaction'] as Map<String, dynamic>?;
    final actionPaymentId = transaction?['paymentSessionId']?.toString();
    if (actionPaymentId != null &&
        actionPaymentId.isNotEmpty &&
        actionPaymentId != expectedPaymentSessionId) {
      return null;
    }
    final status = action['status']?.toString() ?? '';
    final error = action['error'] as Map<String, dynamic>?;
    final errCode = error?['code']?.toString() ?? '';
    final errMsg = error?['message']?.toString() ?? '';
    final rawReason = [
      if (errCode.isNotEmpty) errCode,
      if (errMsg.isNotEmpty) errMsg,
    ].join(' — ');

    const failureStatuses = {
      'Failed',
      'Declined',
      'Cancelled',
      'Error',
      'AuthenticationFailed',
      'NotApproved',
    };
    if (!failureStatuses.contains(status) && rawReason.isEmpty) return null;

    final outcome = status == 'Cancelled'
        ? JoopayOutcome.cancelled
        : JoopayOutcome.declined;
    final message = rawReason.isNotEmpty
        ? rawReason
        : (status == 'Cancelled'
            ? 'Payment was cancelled on the terminal.'
            : status == 'Declined'
                ? 'Transaction declined by card issuer.'
                : 'Terminal status: $status.');
    return (outcome: outcome, message: message);
  }
}
