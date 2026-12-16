import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show MethodChannel, PlatformException, SystemNavigator, rootBundle;
import 'package:flutter_email_sender/flutter_email_sender.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../login_screen.dart';
import '../main.dart';
import '../pos/simple_pos_module_screen.dart';
import '../services/joopay_auth_service.dart';
import '../services/pax_app_to_app_service.dart';
import '../utils/app_tone.dart';
import 'pay_by_link_screen.dart';
import 'report_screen.dart';
import 'settings_screen.dart';
import 'settlement_screen.dart';

class PayScreen extends StatefulWidget {
  final String token;
  const PayScreen({Key? key, required this.token}) : super(key: key);

  @override
  State<PayScreen> createState() => _PayScreenState();
}

class _PayScreenState extends State<PayScreen> {
  static const String _apiBaseUrl = 'https://api.ryftpay.com/v1';
  static const MethodChannel _emailChannel = MethodChannel('joopay/email');

  final TextEditingController _terminalIdController = TextEditingController();
  final TextEditingController _subAccountIdController = TextEditingController();

  int _amountInCents = 0;
  int _maxAmountGbp = SettingsScreen.kDefaultMaxAmountGbp;
  int? _lastExceedPopupShownCents;
  bool _isSubmitting = false;
  bool _terminalActionLive = false;
  bool _voidButtonVisible = false;
  Timer? _voidButtonTimer;
  static const Duration _kVoidButtonDelay = Duration(seconds: 3);
  Timer? _autoVoidTimer;
  static const Duration _kAutoVoidDelay = Duration(minutes: 1);
  bool _isCancelling = false;
  bool _receiptPromptShown = false;
  bool _receiptPromptScheduled = false;
  String? _statusMessage;
  bool _isError = false;
  String? _responseOutput;
  String? _paymentSessionId;
  String? _paymentStatusRaw;
  String? _terminalName;
  String? _terminalDeviceType;
  String? _terminalSerialNumber;
  bool _terminalAvailable = false;
  String? _terminalUnavailableReason;
  DateTime? _terminalLastCheckedAt;
  bool _isRefreshingTerminal = false;
  String _apiKey = '';
  double _platformFeePercent = 0;
  bool _showMenu = false;
  bool _showStatusOverlay = false;
  String _statusOverlayTitle = '';
  String _statusOverlayMessage = '';
  bool _statusOverlayIsError = false;
  JoopayMerchantSession? _merchantSession;
  String _currentTerminalLabel = '';

  Map<String, String> get _ryftHeaders => {
    'Authorization': _apiKey,
    'Account': _subAccountIdController.text.trim(),
    'Accept': 'application/json',
  };

  Map<String, String> get _ryftJsonHeaders => {
    ..._ryftHeaders,
    'Content-Type': 'application/json',
  };

  @override
  void initState() {
    super.initState();
    _initSettingsImmediately();
    unawaited(_loadMaxAmount());
  }

  Future<void> _loadMaxAmount() async {
    final stored = await SettingsScreen.readMaxAmountGbp();
    if (!mounted) return;
    setState(() => _maxAmountGbp = stored);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    precacheImage(
      const ResizeImage(kLogoAsset, height: kLogoCacheHeight),
      context,
    );
  }

  void _initSettingsImmediately() {
    const hardcodedTerminalId = 'tml_01M1B3Z0B7GT3J8WY7QXYZEMVD';
    const hardcodedSubAccountId = 'ac_c8ed2d76-8390-447f-9880-8daa9f8c6f6a';
    const hardcodedApiKey =
        'sk_ZB+BsSsD4jo4wiZZ+mvvFvVzVMeFTN7/ZnoS2ozUzZTbvnvsPaO4jAnnNVcAofWB';
    const hardcodedPlatformFee = 1.0;

    _terminalIdController.text = hardcodedTerminalId;
    _subAccountIdController.text = hardcodedSubAccountId;
    _apiKey = hardcodedApiKey;
    _platformFeePercent = hardcodedPlatformFee;
    _isError = false;
    _statusMessage = null;
    _isSubmitting = false;
    _terminalActionLive = false;
    _isCancelling = false;
    _cancelVoidButtonTimer();
    _cancelAutoVoidTimer();

    unawaited(_applySavedJoopaySession());
  }

  Future<void> _applySavedJoopaySession() async {
    final session = await JoopayAuthService.loadSession();
    if (!mounted) return;
    if (session == null) {
      _loadTerminalDetails();
      return;
    }
    final selectedTerminalId = session.selectedTerminalId.isNotEmpty
        ? session.selectedTerminalId
        : (session.terminals.isNotEmpty ? session.terminals.first.id : '');
    final device = selectedTerminalId.isEmpty
        ? null
        : session.terminals.cast<JoopayTerminalDevice?>().firstWhere(
            (t) => t?.id == selectedTerminalId,
            orElse: () =>
                session.terminals.isNotEmpty ? session.terminals.first : null,
          );
    setState(() {
      _merchantSession = session;
      _currentTerminalLabel = device?.displayLabel ?? '';
      if (session.joopayAccountId.isNotEmpty) {
        _subAccountIdController.text = session.joopayAccountId;
      }
      if (selectedTerminalId.isNotEmpty) {
        _terminalIdController.text = selectedTerminalId;
        _terminalDeviceType = device?.deviceType;
        _terminalSerialNumber = device?.serialNumber;
      }
    });
    _loadTerminalDetails();
  }

  @override
  void dispose() {
    _voidButtonTimer?.cancel();
    _voidButtonTimer = null;
    _autoVoidTimer?.cancel();
    _autoVoidTimer = null;
    _terminalIdController.dispose();
    _subAccountIdController.dispose();
    super.dispose();
  }

  void _cancelVoidButtonTimer() {
    _voidButtonTimer?.cancel();
    _voidButtonTimer = null;
    if (_voidButtonVisible && mounted) {
      setState(() {
        _voidButtonVisible = false;
      });
    }
  }

  void _cancelAutoVoidTimer() {
    _autoVoidTimer?.cancel();
    _autoVoidTimer = null;
  }

  void _restartVoidButtonTimer() {
    _cancelVoidButtonTimer();
    if (!_isSubmitting) {
      return;
    }
    _voidButtonTimer = Timer(_kVoidButtonDelay, () {
      if (!mounted) return;
      if (!_isSubmitting) return;
      setState(() {
        _voidButtonVisible = true;
      });
    });
  }

  Future<void> _onAutoVoidTimeout() async {
    if (!mounted) return;
    if (!_isSubmitting && !_terminalActionLive) return;
    final terminalId = _terminalIdController.text.trim();
    setState(() {
      _isCancelling = true;
      _isSubmitting = false;
      _terminalActionLive = false;
      _statusMessage = 'Payment timed out. Voiding terminal action…';
    });
    _cancelVoidButtonTimer();
    try {
      debugPrint('[RYFT] Auto-void after 1 min timeout for $terminalId');
      if (terminalId.isNotEmpty) {
        await _postCancelTerminal();
      }
      if (!mounted) return;
      setState(() {
        _isCancelling = false;
        _isSubmitting = false;
        _terminalActionLive = false;
      });
      _paymentStatusRaw = 'Cancelled';
      _showTerminalStatus(
        title: 'Payment Timed Out',
        message:
            'No response after 1 minute. The terminal action was automatically voided.',
        isError: true,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isCancelling = false;
        _isSubmitting = false;
        _terminalActionLive = false;
      });
      debugPrint('[RYFT] Auto-void after timeout failed: $error');
      _showTerminalStatus(
        title: 'Payment Timed Out',
        message:
            'No response after 1 minute. Please use the Reset Terminal option in the menu if the card machine remains stuck.',
        isError: true,
      );
    }
  }

  void _restartAutoVoidTimer() {
    _cancelAutoVoidTimer();
    if (!_isSubmitting) {
      return;
    }
    _autoVoidTimer = Timer(_kAutoVoidDelay, () {
      unawaited(_onAutoVoidTimeout());
    });
  }

  void _addDigit(int digit) {
    if (_amountInCents > 99999999) {
      return;
    }

    setState(() {
      _amountInCents = (_amountInCents * 10) + digit;
    });

    final pounds = _amountInCents ~/ 100;
    if (pounds > _maxAmountGbp) {
      final clampedCents = _maxAmountGbp * 100;
      if (clampedCents != _lastExceedPopupShownCents) {
        _lastExceedPopupShownCents = clampedCents;
        setState(() {
          _amountInCents = clampedCents;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _showAmountLimitExceededPopup();
        });
      } else {
        setState(() {
          _amountInCents = clampedCents;
        });
      }
    }
  }

  void _showAmountLimitExceededPopup() async {
    if (!mounted) return;
    final navigator = Navigator.of(context);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Colors.amber),
            const SizedBox(width: 10),
            Expanded(
              child: GradientText(
                'Amount Limit Exceeded',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          'Quick-entry amounts are limited to £$_maxAmountGbp maximum.\nThe amount has been clamped to £$_maxAmountGbp.00.',
          style: const TextStyle(fontSize: 14.5),
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AppColors.borderPurple, width: 1.3),
        ),
        backgroundColor: AppColors.surfaceCardAlt,
        actions: [
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [AppColors.primaryPurple, AppColors.accentPink],
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: FilledButton.icon(
              onPressed: () {
                Navigator.of(ctx).pop();
                _lastExceedPopupShownCents = null;
              },
              style: FilledButton.styleFrom(
                backgroundColor: Colors.transparent,
                shadowColor: Colors.transparent,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                textStyle: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
              icon: const Icon(Icons.check_circle_outlined, size: 18),
              label: const Text('OK'),
            ),
          ),
        ],
      ),
    );
    if (mounted) {
      // ensure state reset on return
    }
  }

  void _backspace() {
    setState(() {
      _amountInCents = _amountInCents ~/ 10;
    });
  }

  void _clear() {
    setState(() {
      _resetPaymentAndAmount();
    });
  }

  void _resetPaymentAndAmount() {
    _paymentSessionId = null;
    _paymentStatusRaw = null;
    _amountInCents = 0;
    _isSubmitting = false;
    _terminalActionLive = false;
    _isCancelling = false;
    _isError = false;
    _statusMessage = null;
    _responseOutput = null;
    _lastExceedPopupShownCents = null;
    _cancelVoidButtonTimer();
    _cancelAutoVoidTimer();
  }

  Widget _buildTerminalStatusPill() {
    if (_terminalLastCheckedAt == null) {
      return const SizedBox.shrink();
    }
    if (_terminalAvailable && !_isRefreshingTerminal) {
      return const SizedBox.shrink();
    }
    final isRefreshing = _isRefreshingTerminal;
    Color dotColor = AppColors.dangerRed;
    Color textColor = AppColors.dangerRed;
    Color bgColor = AppColors.dangerRed.withOpacity(0.10);
    String label = 'Card machine OFFLINE';
    if (isRefreshing) {
      dotColor = AppColors.primaryPurple;
      textColor = AppColors.primaryPurple;
      bgColor = AppColors.primaryPurple.withOpacity(0.10);
      label = 'Connecting to card machine…';
    } else if (!_terminalAvailable) {
      label = 'Card machine OFFLINE';
    }
    final onBodyTap = () {
      if (isRefreshing) return;
      FocusScope.of(context).unfocus();
      _showTerminalUnavailableDialog();
    };
    final minutesAgo = _terminalLastCheckedAt == null
        ? 0
        : DateTime.now().difference(_terminalLastCheckedAt!).inMinutes;
    final suffix = isRefreshing
        ? ''
        : (minutesAgo < 1 ? ' (just now)' : ' ($minutesAgo min ago)');
    return Container(
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: dotColor.withOpacity(0.45), width: 1),
      ),
      padding: const EdgeInsets.only(left: 14, top: 4, right: 6, bottom: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isRefreshing)
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                valueColor: AlwaysStoppedAnimation<Color>(
                  AppColors.primaryPurple,
                ),
              ),
            )
          else
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(color: dotColor.withOpacity(0.55), blurRadius: 8),
                ],
              ),
            ),
          const SizedBox(width: 8),
          Flexible(
            child: InkWell(
              onTap: onBodyTap,
              borderRadius: BorderRadius.circular(100),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  '$label$suffix',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: textColor,
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Container(
            decoration: BoxDecoration(
              gradient: isRefreshing
                  ? null
                  : const LinearGradient(
                      colors: [AppColors.primaryPurple, AppColors.accentPink],
                    ),
              color: isRefreshing
                  ? AppColors.primaryPurple.withOpacity(0.18)
                  : null,
              borderRadius: BorderRadius.circular(100),
            ),
            child: InkWell(
              onTap: isRefreshing ? null : () => _tryConnectTerminal(),
              borderRadius: BorderRadius.circular(100),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isRefreshing
                          ? Icons.hourglass_empty_rounded
                          : Icons.refresh_rounded,
                      size: 15,
                      color: isRefreshing
                          ? AppColors.primaryPurple
                          : Colors.white,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isRefreshing ? 'Trying…' : 'Try Connect',
                      style: TextStyle(
                        color: isRefreshing
                            ? AppColors.primaryPurple
                            : Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                        letterSpacing: 0.1,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showTerminalStatus({
    required String title,
    required String message,
    required bool isError,
  }) {
    if (!mounted) return;
    setState(() {
      _showStatusOverlay = true;
      _statusOverlayTitle = title;
      _statusOverlayMessage = message;
      _statusOverlayIsError = isError;
      _isError = false;
      _statusMessage = null;
      _responseOutput = null;
    });
  }

  void _dismissStatusAndReset() {
    if (!mounted) return;
    setState(() {
      _showStatusOverlay = false;
      _resetPaymentAndAmount();
    });
  }

  void _showValidationSnack(String message, {bool isError = true}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError
            ? AppColors.dangerRed
            : const Color(0xFF2E7D32),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  String get _formattedAmount {
    final pounds = _amountInCents ~/ 100;
    final cents = _amountInCents % 100;
    return '$pounds.${cents.toString().padLeft(2, '0')}';
  }

  bool get _paymentFailed => _isFailureStatus(_paymentStatusRaw);

  bool _isSuccessfulStatus(String? status) {
    return const {'Approved', 'Captured', 'Succeeded'}.contains(status);
  }

  bool _isFailureStatus(String? status) {
    return const {
      'Failed',
      'Cancelled',
      'Expired',
      'Voided',
      'Declined',
      'Error',
      'AuthenticationFailed',
      'NotApproved',
    }.contains(status);
  }

  String? _extractPaymentFailureReason(dynamic session) {
    if (session is! Map<String, dynamic>) return null;
    final lastError = session['lastError'];
    if (lastError is Map<String, dynamic>) {
      final message = lastError['message']?.toString();
      final code = lastError['code']?.toString();
      final combined = <String>[];
      if (code != null && code.isNotEmpty) combined.add(code);
      if (message != null && message.isNotEmpty) combined.add(message);
      if (combined.isNotEmpty) return combined.join(' — ');
    }
    final reason =
        session['failureReason']?.toString() ??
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

  _TerminalActionSnapshot? _parseTerminalActionSnapshot(
    dynamic terminalBody, {
    String? expectedPaymentSessionId,
  }) {
    if (terminalBody is! Map<String, dynamic>) return null;
    final action = terminalBody['action'];
    if (action is! Map<String, dynamic>) return null;
    final transaction = action['transaction'] as Map<String, dynamic>?;
    final actionPaymentId = transaction?['paymentSessionId']?.toString();
    if (expectedPaymentSessionId != null &&
        expectedPaymentSessionId.isNotEmpty &&
        actionPaymentId != null &&
        actionPaymentId.isNotEmpty &&
        actionPaymentId != expectedPaymentSessionId) {
      return null;
    }
    final amounts = transaction?['amounts'] as Map<String, dynamic>?;
    final error = action['error'] as Map<String, dynamic>?;
    final errorCode = error?['code']?.toString();
    final errorMessage = error?['message']?.toString();
    var reason = '';
    if (errorCode != null && errorCode.isNotEmpty) reason = errorCode;
    if (errorMessage != null && errorMessage.isNotEmpty) {
      reason = reason.isEmpty ? errorMessage : '$reason — $errorMessage';
    }
    final amountRequested = (amounts?['requested'] as num?)?.toInt();
    final amountAuthorised = (amounts?['authorised'] as num?)?.toInt();
    return _TerminalActionSnapshot(
      actionId: action['id']?.toString(),
      status: action['status']?.toString() ?? 'InProgress',
      amountRequested: amountRequested,
      amountAuthorised: amountAuthorised,
      paymentSessionId: actionPaymentId,
      reason: reason.isEmpty ? null : reason,
    );
  }

  String _friendlyTerminalActionReason(_TerminalActionSnapshot snap) {
    final raw = (snap.reason ?? '').trim();
    if (raw.isEmpty) {
      final s = snap.status;
      if (s == 'Declined') return 'Transaction declined by card issuer.';
      if (s == 'Error') return 'Card terminal reported an error.';
      if (s == 'AuthenticationFailed') {
        return 'Card authentication failed (PIN / CVV mismatch).';
      }
      if (s == 'NotApproved') return 'Card not approved for this amount.';
      return 'Terminal status: $s.';
    }
    final lower = raw.toLowerCase();
    if (lower.contains('insufficient') || lower.contains('no balance')) {
      return 'Insufficient funds on the card.';
    }
    if (lower.contains('decline'))
      return 'Transaction declined by card issuer.';
    if (lower.contains('pin') ||
        lower.contains('cvv') ||
        lower.contains('authentication')) {
      return 'Card authentication failed (PIN / CVV / 3DS).';
    }
    if (lower.contains('expired') && lower.contains('card')) {
      return 'The card has expired.';
    }
    if (lower.contains('timeout') || lower.contains('timed out')) {
      return 'Card machine took too long to respond.';
    }
    if (lower.contains('cancelled') || lower.contains('cancel')) {
      return 'Payment was cancelled on the terminal.';
    }
    return raw;
  }

  String _formatResponse(String body) {
    if (body.isEmpty) {
      return '';
    }

    try {
      final dynamic decoded = jsonDecode(body);
      return const JsonEncoder.withIndent('  ').convert(decoded);
    } catch (_) {
      return body;
    }
  }

  String _receiptFormattedDate() {
    final now = DateTime.now();
    final day = now.day.toString().padLeft(2, '0');
    final month = now.month.toString().padLeft(2, '0');
    final year = now.year.toString();
    final hour12 = (now.hour % 12 == 0 ? 12 : now.hour % 12).toString().padLeft(
      2,
      '0',
    );
    final minute = now.minute.toString().padLeft(2, '0');
    final meridiem = now.hour >= 12 ? 'PM' : 'AM';
    return '$day-$month-$year $hour12:$minute $meridiem';
  }

  Future<File> _generateReceiptPdf() async {
    final pdf = pw.Document();
    final logoBytes = (await rootBundle.load(
      'assets/logo/joopay_logo.png',
    )).buffer.asUint8List();
    final logoImage = pw.MemoryImage(logoBytes);
    final formattedDate = _receiptFormattedDate();
    final receiptNumber = _paymentSessionId == null
        ? 'Unavailable'
        : '#${_paymentSessionId!}';
    final reference =
        'REF-${DateTime.now().millisecondsSinceEpoch.toString().substring(0, 10)}';
    final supportStyle = pw.TextStyle(
      fontSize: 11,
      color: PdfColors.blueGrey800,
    );

    pdf.addPage(
      pw.MultiPage(
        margin: pw.EdgeInsets.zero,
        pageFormat: PdfPageFormat.a4,
        build: (context) => [
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(
              vertical: 28,
              horizontal: 24,
            ),
            decoration: pw.BoxDecoration(
              color: PdfColor.fromHex('#5E88D8'),
              borderRadius: const pw.BorderRadius.only(
                bottomLeft: pw.Radius.circular(20),
                bottomRight: pw.Radius.circular(20),
              ),
            ),
            child: pw.Column(
              children: [
                pw.Image(logoImage, height: 78),
                pw.SizedBox(height: 16),
                pw.Text(
                  'Payment Receipt',
                  style: pw.TextStyle(
                    color: PdfColors.white,
                    fontSize: 24,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 20),
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 24),
            child: pw.Column(
              children: [
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(12),
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromHex('#FFF6D6'),
                    border: pw.Border.all(color: PdfColor.fromHex('#F0C14B')),
                    borderRadius: pw.BorderRadius.circular(8),
                  ),
                  child: pw.Text(
                    'SECURITY NOTICE: This is a protected receipt. Do not share this email.',
                    style: pw.TextStyle(
                      color: PdfColor.fromHex('#9A6700'),
                      fontSize: 11,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ),
                pw.SizedBox(height: 16),
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(14),
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromHex('#DFF3E7'),
                    borderRadius: pw.BorderRadius.circular(8),
                  ),
                  child: pw.Row(
                    children: [
                      pw.Text(
                        'Payment Processed Successfully',
                        style: pw.TextStyle(
                          color: PdfColor.fromHex('#117A45'),
                          fontSize: 16,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(height: 18),
                pw.Text(
                  'Hello Customer,',
                  style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 10),
                pw.Text(
                  'Your payment has been processed successfully. This email serves as your official receipt. Please keep this email for your records.',
                  style: const pw.TextStyle(fontSize: 12, lineSpacing: 3),
                ),
                pw.SizedBox(height: 22),
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(20),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColor.fromHex('#D8DEE8')),
                    borderRadius: pw.BorderRadius.circular(8),
                  ),
                  child: pw.Column(
                    children: [
                      pw.Text(
                        'AMOUNT PAID',
                        style: pw.TextStyle(
                          fontSize: 12,
                          color: PdfColors.blueGrey700,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 12),
                      pw.Text(
                        'GBP $_formattedAmount',
                        style: pw.TextStyle(
                          fontSize: 24,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(height: 16),
                pw.Container(
                  width: double.infinity,
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColor.fromHex('#D8DEE8')),
                    borderRadius: pw.BorderRadius.circular(8),
                  ),
                  child: pw.Column(
                    children: [
                      _receiptRow('Receipt Number', receiptNumber),
                      _receiptRow(
                        'Transaction ID',
                        _paymentSessionId ?? 'Unavailable',
                      ),
                      _receiptRow('Reference', reference),
                      _receiptRow('Date & Time', formattedDate),
                      _receiptRow(
                        'Payment Status',
                        _paymentStatusRaw == null
                            ? 'Unknown'
                            : _paymentStatusRaw == 'Captured' ||
                                  _paymentStatusRaw == 'Succeeded' ||
                                  _paymentStatusRaw == 'Approved'
                            ? 'Confirmed'
                            : _paymentStatusRaw!,
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(height: 18),
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(16),
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromHex('#EAF4FF'),
                    borderRadius: pw.BorderRadius.circular(8),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'Support Information',
                        style: pw.TextStyle(
                          fontSize: 14,
                          color: PdfColor.fromHex('#2367B1'),
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 10),
                      pw.Text(
                        'For questions about this payment or to request a formal invoice, please contact:',
                        style: supportStyle,
                      ),
                      pw.SizedBox(height: 10),
                      pw.Text(
                        '- Email: info@justorderonline.co.uk',
                        style: supportStyle,
                      ),
                      pw.Text('- Phone: +44 20 8144 2123', style: supportStyle),
                      pw.Text(
                        '- Hours: Mon-Fri, 9:00-17:00 GMT',
                        style: supportStyle,
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(height: 26),
                pw.Center(
                  child: pw.Text(
                    'CONFIDENTIAL - This email contains sensitive financial information.',
                    style: pw.TextStyle(
                      fontSize: 10,
                      color: PdfColors.grey700,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Center(
                  child: pw.Text(
                    '(c) ${DateTime.now().year} JOO Pay. All rights reserved.',
                    style: const pw.TextStyle(
                      fontSize: 10,
                      color: PdfColors.grey700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final tempDir = await getTemporaryDirectory();
    final file = File(
      '${tempDir.path}${Platform.pathSeparator}joopay_receipt_${_paymentSessionId ?? DateTime.now().millisecondsSinceEpoch}.pdf',
    );
    await file.writeAsBytes(await pdf.save(), flush: true);
    return file;
  }

  pw.Widget _receiptRow(String label, String value) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: const pw.BoxDecoration(
        border: pw.Border(
          bottom: pw.BorderSide(color: PdfColors.grey300, width: 0.7),
        ),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            flex: 3,
            child: pw.Text(
              label,
              style: const pw.TextStyle(
                fontSize: 11,
                color: PdfColors.blueGrey700,
              ),
            ),
          ),
          pw.Expanded(
            flex: 4,
            child: pw.Align(
              alignment: pw.Alignment.centerRight,
              child: pw.Text(
                value,
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(
                  fontSize: 11,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _shareReceiptByEmail(String emailAddress) async {
    final receiptFile = await _generateReceiptPdf();
    final subject = 'JOOPAY Receipt ${_paymentSessionId ?? ''}'.trim();
    const body =
        'Hello,\n\nPlease find your JOOPAY receipt attached.\n\nRegards,\nJOOPAY';

    try {
      if (Platform.isAndroid) {
        await _emailChannel.invokeMethod('composeEmailWithAttachment', {
          'to': emailAddress,
          'subject': subject,
          'body': body,
          'filePath': receiptFile.path,
        });
        if (!mounted) {
          return;
        }
        setState(() {
          _isError = false;
          _statusMessage =
              'Email app opened with the entered address in the To field.';
        });
        return;
      }

      final email = Email(
        body: body,
        subject: subject,
        recipients: [emailAddress],
        attachmentPaths: [receiptFile.path],
        isHTML: false,
      );
      await FlutterEmailSender.send(email);
      if (!mounted) {
        return;
      }
      setState(() {
        _isError = false;
        _statusMessage = 'Email app opened with PDF receipt attached.';
      });
    } on PlatformException catch (error) {
      if (error.code == 'not_available') {
        await Share.shareXFiles(
          [XFile(receiptFile.path)],
          subject: subject,
          text: 'JOOPAY receipt PDF attached.',
        );
        if (!mounted) {
          return;
        }
        setState(() {
          _isError = false;
          _statusMessage =
              'Receipt PDF opened in the device share sheet. Choose Gmail to send it.';
        });
        return;
      }

      if (!mounted) {
        return;
      }
      setState(() {
        _isError = true;
        _statusMessage = 'Could not create or share the PDF receipt: $error';
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isError = true;
        _statusMessage = 'Could not create or share the PDF receipt: $error';
      });
    }
  }

  void _scheduleEmailReceiptPrompt() {
    // Email receipt popup disabled by user request — do nothing.
  }

  Future<void> _showEmailReceiptPrompt() async {
    // Email receipt popup disabled by user request — do nothing.
  }

  Future<Map<String, dynamic>> _fetchTerminalDetails(String terminalId) async {
    final response = await http.get(
      Uri.parse(
        '$_apiBaseUrl/in-person/terminals/${Uri.encodeComponent(terminalId)}',
      ),
      headers: _ryftHeaders,
    );

    final dynamic decoded = response.body.isEmpty
        ? null
        : jsonDecode(response.body);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(_extractErrorMessage(decoded));
    }

    return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
  }

  Future<void> _tryConnectTerminal({bool showSuccessToast = true}) async {
    final terminalId = _terminalIdController.text.trim();
    if (terminalId.isEmpty) {
      _showValidationSnack('No terminal ID configured. Please check Settings.');
      return;
    }
    if (_isRefreshingTerminal || _isSubmitting) {
      return;
    }
    setState(() {
      _isRefreshingTerminal = true;
    });
    final wasAvailable = _terminalAvailable;
    try {
      debugPrint('[RYFT] Try connect / refresh terminal $terminalId');
      await _loadTerminalDetails();
      if (!mounted) return;
      if (showSuccessToast) {
        if (_terminalAvailable && !wasAvailable) {
          _showValidationSnack(
            'Card machine is now online. Ready to take payments.',
            isError: false,
          );
        } else if (_terminalAvailable) {
          _showValidationSnack('Card machine connection OK.', isError: false);
        }
      }
    } catch (error) {
      debugPrint('[RYFT] Try connect failed: $error');
    } finally {
      if (mounted) {
        setState(() {
          _isRefreshingTerminal = false;
        });
      }
    }
  }

  Future<void> _loadTerminalDetails() async {
    final terminalId = _terminalIdController.text.trim();
    if (terminalId.isEmpty || _apiKey.trim().isEmpty) {
      return;
    }

    setState(() {});

    try {
      debugPrint('[RYFT] Loading terminal details for $terminalId');
      final available = await _checkTerminalAvailable(terminalId);
      if (!available || !mounted) {
        return;
      }
      final terminal = await _fetchTerminalDetails(
        terminalId,
      ).timeout(const Duration(seconds: 8));
      final device = terminal['device'] as Map<String, dynamic>?;

      if (!mounted) {
        return;
      }

      setState(() {
        _terminalName = terminal['name']?.toString();
        _terminalDeviceType = device?['type']?.toString();
        _terminalSerialNumber = device?['serialNumber']?.toString();
      });
      debugPrint(
        '[RYFT] Terminal loaded: name=$_terminalName, type=$_terminalDeviceType, '
        'serial=$_terminalSerialNumber',
      );
    } catch (error) {
      if (!mounted) {
        return;
      }

      setState(() {
        _terminalName = null;
        _terminalDeviceType = null;
        _terminalSerialNumber = null;
      });
      debugPrint('[RYFT] Terminal details failed: $error');
    }
  }

  String _friendlyTerminalError(Object error) {
    if (error is TimeoutException) {
      return 'Card machine did not respond. Please ensure it is turned on and connected to the network.';
    }
    if (error is SocketException ||
        error is http.ClientException ||
        error.toString().toLowerCase().contains('socket') ||
        error.toString().toLowerCase().contains('connection')) {
      return 'Could not reach the card machine. Check its power and Wi-Fi / Ethernet connection.';
    }
    final msg = error.toString();
    if (msg.contains('404') || msg.toLowerCase().contains('not found')) {
      return 'Terminal not recognised in Ryft. Please verify the terminal ID in Settings.';
    }
    if (msg.contains('401') || msg.contains('403')) {
      return 'Terminal rejected authentication. Please verify your Ryft API key and sub-account.';
    }
    if (msg.startsWith('Exception:')) {
      return msg.replaceFirst(RegExp(r'^Exception:\s*'), '');
    }
    return msg;
  }

  Future<bool> _checkTerminalAvailable(
    String terminalId, {
    Duration timeout = const Duration(seconds: 7),
    bool updateState = true,
  }) async {
    if (terminalId.isEmpty || _apiKey.trim().isEmpty) {
      if (updateState && mounted) {
        setState(() {
          _terminalAvailable = false;
          _terminalUnavailableReason =
              'Missing terminal ID or Ryft API key. Please configure Settings first.';
          _terminalLastCheckedAt = DateTime.now();
        });
      }
      return false;
    }
    try {
      final terminal = await _fetchTerminalDetails(terminalId).timeout(timeout);
      final hasDevice =
          (terminal['device'] is Map<String, dynamic>) &&
          ((terminal['device'] as Map<String, dynamic>).isNotEmpty ||
              terminal['id']?.toString().isNotEmpty == true);
      final ok =
          terminal.isNotEmpty && (terminal.containsKey('id') || hasDevice);
      if (updateState && mounted) {
        setState(() {
          _terminalAvailable = ok;
          _terminalUnavailableReason = ok
              ? null
              : 'Terminal configuration invalid (no id or device info returned).';
          _terminalLastCheckedAt = DateTime.now();
        });
      }
      return ok;
    } catch (error) {
      final friendly = _friendlyTerminalError(error);
      debugPrint('[RYFT] Terminal availability FAILED: $friendly ($error)');
      if (updateState && mounted) {
        setState(() {
          _terminalAvailable = false;
          _terminalUnavailableReason = friendly;
          _terminalLastCheckedAt = DateTime.now();
        });
      }
      return false;
    }
  }

  void _showTerminalUnavailableDialog({String? overrideReason}) {
    final reason =
        overrideReason ??
        _terminalUnavailableReason ??
        'The card machine could not be reached.';
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _TerminalOfflineDialog(
        initialReason: reason,
        onTryConnect: () => _tryConnectTerminal(showSuccessToast: false),
        watchIsRefreshing: () => _isRefreshingTerminal,
        watchIsOnline: () => _terminalAvailable,
      ),
    );
  }

  String _extractErrorMessage(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      return decoded['message']?.toString() ??
          decoded['error']?.toString() ??
          decoded['lastError']?.toString() ??
          'Unknown error';
    }
    return 'Unknown error';
  }

  String? _extractPaymentSessionId(dynamic source) {
    if (source is Map<String, dynamic>) {
      final direct = source['paymentSessionId']?.toString();
      if (direct != null && direct.startsWith('ps_')) {
        return direct;
      }

      final paymentSession = source['paymentSession'];
      if (paymentSession is Map<String, dynamic>) {
        final id = paymentSession['id']?.toString();
        if (id != null && id.startsWith('ps_')) {
          return id;
        }
      }

      final transaction = source['transaction'];
      if (transaction is Map<String, dynamic>) {
        final id = transaction['paymentSessionId']?.toString();
        if (id != null && id.startsWith('ps_')) {
          return id;
        }
      }

      for (final value in source.values) {
        final nested = _extractPaymentSessionId(value);
        if (nested != null) {
          return nested;
        }
      }
    }

    if (source is List) {
      for (final value in source) {
        final nested = _extractPaymentSessionId(value);
        if (nested != null) {
          return nested;
        }
      }
    }

    return null;
  }

  Future<Map<String, dynamic>> _fetchPaymentSession(
    String paymentSessionId,
  ) async {
    final response = await http
        .get(
          Uri.parse('$_apiBaseUrl/payment-sessions/$paymentSessionId'),
          headers: _ryftHeaders,
        )
        .timeout(const Duration(seconds: 8));

    final prettyResponse = _formatResponse(response.body);
    final dynamic decoded = response.body.isEmpty
        ? null
        : jsonDecode(response.body);

    if (!mounted) {
      return <String, dynamic>{};
    }

    setState(() {
      _responseOutput = prettyResponse;
    });

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(_extractErrorMessage(decoded));
    }

    return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
  }

  Future<void> _pollPaymentStatus(
    String paymentSessionId,
    String terminalId,
  ) async {
    for (var attempt = 1; attempt <= 60; attempt++) {
      try {
        final session = await _fetchPaymentSession(paymentSessionId);
        final status = session['status']?.toString();
        debugPrint(
          '[RYFT] Poll status: paymentSessionId=$paymentSessionId, status=$status',
        );

        if (!mounted) {
          return;
        }

        setState(() {
          _paymentStatusRaw = status;
        });

        if (_isSuccessfulStatus(status)) {
          if (!mounted) {
            return;
          }

          _cancelVoidButtonTimer();
          _cancelAutoVoidTimer();
          setState(() {
            _isSubmitting = false;
            _terminalActionLive = false;
            _isError = false;
          });
          final amount = _formattedAmount;
          unawaited(AppTone.playSuccessTone());
          _showTerminalStatus(
            title: 'Payment Successful',
            message: 'Payment completed successfully.',
            isError: false,
          );
          _scheduleEmailReceiptPrompt();
          return;
        }

        if (status == 'Approved') {
          setState(() {
            _statusMessage =
                'Payment approved by the card issuer. Waiting for final capture...';
          });
        } else if (status == 'PendingPayment' ||
            status == 'PendingAction' ||
            status == 'Processing') {
          setState(() {
            _statusMessage =
                'Waiting for terminal result... ${status ?? 'PendingPayment'}';
          });
        }

        if (_isFailureStatus(status)) {
          _cancelVoidButtonTimer();
          _cancelAutoVoidTimer();
          _isSubmitting = false;
          _terminalActionLive = false;
          final title = status == 'Voided'
              ? 'Payment Voided'
              : status == 'Cancelled'
              ? 'Payment Cancelled'
              : status == 'Declined'
              ? 'Card Declined'
              : 'Payment Failed';
          var message = status == 'Voided'
              ? 'Payment was voided before capture. No amount was charged.'
              : status == 'Cancelled'
              ? 'Payment was cancelled on the terminal.'
              : null;
          message ??=
              _extractPaymentFailureReason(session) ??
              'Payment failed. Status: $status.';
          _showTerminalStatus(title: title, message: message, isError: true);
          return;
        }
      } catch (error) {
        if (!mounted) {
          return;
        }

        setState(() {
          _statusMessage = 'Checking payment status...';
        });
        debugPrint('[RYFT] Poll failed: $error');
      }

      try {
        final terminal = await _fetchTerminalDetails(
          terminalId,
        ).timeout(const Duration(seconds: 4));
        final snap = _parseTerminalActionSnapshot(
          terminal,
          expectedPaymentSessionId: paymentSessionId,
        );
        if (snap != null) {
          final failureStatuses = const {
            'Failed',
            'Declined',
            'Cancelled',
            'Error',
            'AuthenticationFailed',
            'NotApproved',
          };
          if (failureStatuses.contains(snap.status) ||
              (snap.reason?.isNotEmpty ?? false)) {
            _cancelVoidButtonTimer();
            _cancelAutoVoidTimer();
            if (!mounted) return;
            _isSubmitting = false;
            _terminalActionLive = false;
            final title = snap.status == 'Cancelled'
                ? 'Payment Cancelled'
                : snap.status == 'Declined'
                ? 'Card Declined'
                : 'Payment Failed';
            final message = _friendlyTerminalActionReason(snap);
            _showTerminalStatus(title: title, message: message, isError: true);
            return;
          }
        }
      } catch (terminalError) {
        debugPrint(
          '[RYFT] Terminal action poll (secondary) skipped: $terminalError',
        );
      }

      if (attempt < 60) {
        await Future.delayed(const Duration(seconds: 2));
      }
    }

    if (!mounted) {
      return;
    }

    _cancelVoidButtonTimer();
    _cancelAutoVoidTimer();
    setState(() {
      _isSubmitting = false;
      _terminalActionLive = false;
      _isError = false;
      _statusMessage =
          'Payment is still pending. Use "Check Status" to refresh the final result.';
    });
  }

  Future<void> _initiatePayment() async {
    final terminalId = _terminalIdController.text.trim();
    final subAccountId = _subAccountIdController.text.trim();

    if (_apiKey.trim().isEmpty) {
      _showValidationSnack('API key is missing.');
      return;
    }

    if (terminalId.isEmpty) {
      _showValidationSnack('Enter a terminal ID before starting payment.');
      return;
    }

    if (subAccountId.isEmpty) {
      _showValidationSnack('Enter a sub account ID before starting payment.');
      return;
    }

    if (_amountInCents <= 0) {
      _showValidationSnack('Enter an amount greater than 0.00.');
      return;
    }

    final needsFreshCheck =
        !_terminalAvailable ||
        _terminalLastCheckedAt == null ||
        DateTime.now().difference(_terminalLastCheckedAt!).inSeconds > 30;
    if (needsFreshCheck) {
      final ok = await _checkTerminalAvailable(terminalId);
      if (!mounted) return;
      if (!ok) {
        _showTerminalUnavailableDialog();
        return;
      }
    }

    setState(() {
      _isSubmitting = true;
      _terminalActionLive = false;
      _voidButtonVisible = false;
      _isCancelling = false;
      _receiptPromptShown = false;
      _receiptPromptScheduled = false;
      _isError = false;
      _paymentSessionId = null;
      _paymentStatusRaw = null;
      _statusMessage = 'Preparing payment terminal $terminalId…';
      _responseOutput = null;
    });

    _restartVoidButtonTimer();
    _restartAutoVoidTimer();

    await _loadTerminalDetails();
    if (!mounted) {
      return;
    }

    final paymentReference =
        'TERM_${DateTime.now().millisecondsSinceEpoch}_${1000 + DateTime.now().millisecond}';
    final platformFeeAmount = ((_amountInCents * _platformFeePercent) / 100)
        .round()
        .clamp(0, _amountInCents);
    final payload = <String, Object>{
      'amounts': <String, int>{'requested': _amountInCents},
      'currency': 'GBP',
      'paymentSession': <String, Object>{
        'platformFee': platformFeeAmount,
        'metadata': <String, String>{'payment_reference': paymentReference},
      },
    };

    try {
      debugPrint(
        '[RYFT] Starting payment: terminalId=$terminalId, '
        'subAccountId=$subAccountId, amountInCents=$_amountInCents, '
        'platformFee=$platformFeeAmount',
      );
      debugPrint('[RYFT] Payment payload: ${jsonEncode(payload)}');
      final response = await http
          .post(
            Uri.parse(
              '$_apiBaseUrl/in-person/terminals/'
              '${Uri.encodeComponent(terminalId)}/payment',
            ),
            headers: _ryftJsonHeaders,
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 30));

      final prettyResponse = _formatResponse(response.body);
      final dynamic decoded = response.body.isEmpty
          ? null
          : jsonDecode(response.body);
      debugPrint(
        '[RYFT] Payment response: statusCode=${response.statusCode}, body=$prettyResponse',
      );

      if (!mounted) {
        return;
      }
      if (!_isSubmitting || _isCancelling) {
        return;
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        _cancelVoidButtonTimer();
        _cancelAutoVoidTimer();
        setState(() {
          _isSubmitting = false;
          _terminalActionLive = false;
        });
        _showTerminalStatus(
          title: 'Payment Failed',
          message: _extractErrorMessage(decoded),
          isError: true,
        );
        return;
      }

      final paymentSessionId = _extractPaymentSessionId(decoded);
      debugPrint('[RYFT] Extracted paymentSessionId=$paymentSessionId');
      if (!mounted || !_isSubmitting || _isCancelling) {
        return;
      }
      setState(() {
        _paymentSessionId = paymentSessionId;
        _terminalActionLive = paymentSessionId != null;
        _statusMessage = paymentSessionId == null
            ? 'Payment started, but payment session ID was not returned.'
            : 'Payment started. Waiting for terminal completion…';
      });

      if (paymentSessionId == null) {
        if (!mounted || !_isSubmitting || _isCancelling) return;
        _cancelVoidButtonTimer();
        _cancelAutoVoidTimer();
        setState(() {
          _isSubmitting = false;
          _terminalActionLive = false;
        });
        _showTerminalStatus(
          title: 'Payment Failed',
          message: 'Payment started, but session ID was not returned.',
          isError: true,
        );
        return;
      }

      if (!mounted || !_isSubmitting || _isCancelling) return;
      final launchedLocalPax = await PaxAppToAppService.launchPaymentApp();
      try {
        await _pollPaymentStatus(paymentSessionId, terminalId);
      } finally {
        if (launchedLocalPax) {
          await PaxAppToAppService.bringAppToForeground();
        }
      }
    } on TimeoutException catch (_) {
      if (!mounted) return;
      if (!_isSubmitting || _isCancelling) return;
      setState(() {
        _terminalAvailable = false;
        _terminalUnavailableReason =
            'Card machine took too long to start the payment flow.';
        _terminalActionLive = false;
      });
      try {
        await _cancelTerminalAction(silent: true);
      } catch (_) {}
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _showTerminalUnavailableDialog(
        overrideReason:
            'Card machine took too long to respond (30s timeout). Is the card machine turned on and connected?',
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      if (!_isSubmitting || _isCancelling) {
        return;
      }

      final friendly = _friendlyTerminalError(error);
      _cancelVoidButtonTimer();
      _cancelAutoVoidTimer();
      setState(() {
        _isSubmitting = false;
        _terminalActionLive = false;
        _terminalAvailable = false;
        _terminalUnavailableReason = friendly;
      });
      if (error is TimeoutException ||
          error is SocketException ||
          error is http.ClientException) {
        _showTerminalUnavailableDialog(overrideReason: friendly);
        return;
      }
      _showTerminalStatus(
        title: 'Payment Failed',
        message: 'Failed to start payment: $friendly',
        isError: true,
      );
      debugPrint('[RYFT] Payment start failed: $error');
    }
  }

  Future<void> _checkPaymentStatus() async {
    final paymentSessionId = _paymentSessionId;
    if (paymentSessionId == null || paymentSessionId.isEmpty) {
      _showValidationSnack('No payment session found to check.');
      return;
    }

    final terminalId = _terminalIdController.text.trim();
    setState(() {
      _isSubmitting = true;
      _terminalActionLive = true;
      _voidButtonVisible = false;
      _isCancelling = false;
      _isError = false;
      _statusMessage = 'Checking payment status...';
    });

    _restartVoidButtonTimer();
    _restartAutoVoidTimer();

    await _pollPaymentStatus(paymentSessionId, terminalId);
  }

  Future<Map<String, dynamic>?> _postCancelTerminal({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final terminalId = _terminalIdController.text.trim();
    if (terminalId.isEmpty) return null;
    final response = await http
        .post(
          Uri.parse(
            '$_apiBaseUrl/in-person/terminals/'
            '${Uri.encodeComponent(terminalId)}/cancel-action',
          ),
          headers: _ryftHeaders,
        )
        .timeout(timeout);
    final prettyResponse = _formatResponse(response.body);
    final dynamic decoded = response.body.isEmpty
        ? null
        : jsonDecode(response.body);
    debugPrint(
      '[RYFT] Cancel response: statusCode=${response.statusCode}, body=$prettyResponse',
    );
    if (!mounted) {
      return null;
    }
    setState(() {
      _responseOutput = prettyResponse;
    });
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(_extractErrorMessage(decoded));
    }
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  Future<void> _cancelTerminalAction({bool silent = false}) async {
    final terminalId = _terminalIdController.text.trim();
    final hadLiveTerminalAction =
        _terminalActionLive &&
        terminalId.isNotEmpty &&
        _paymentSessionId != null;
    setState(() {
      _isCancelling = true;
      _isSubmitting = false;
      _terminalActionLive = false;
      _statusMessage = silent
          ? _statusMessage
          : hadLiveTerminalAction
          ? 'Cancelling terminal action...'
          : 'Cancelling payment request...';
    });
    _cancelVoidButtonTimer();
    _cancelAutoVoidTimer();
    try {
      if (hadLiveTerminalAction) {
        debugPrint('[RYFT] Cancelling terminal action for $terminalId');
        await _postCancelTerminal();
      } else {
        debugPrint('[RYFT] Cancelling payment before terminal action started.');
      }
      if (!mounted) return;
      if (silent) {
        setState(() {
          _isCancelling = false;
          _isSubmitting = false;
          _terminalActionLive = false;
        });
        return;
      }
      _isCancelling = false;
      _isSubmitting = false;
      _terminalActionLive = false;
      if (hadLiveTerminalAction) {
        _paymentStatusRaw = 'Cancelled';
        _showTerminalStatus(
          title: 'Payment Cancelled',
          message: 'Payment was cancelled on the terminal.',
          isError: true,
        );
      } else {
        _showValidationSnack(
          'Payment cancelled before terminal action started.',
          isError: false,
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isCancelling = false;
        _isSubmitting = false;
        _terminalActionLive = false;
      });
      if (silent) {
        debugPrint('[RYFT] Silent cancel failed (ignored): $error');
        return;
      }
      if (hadLiveTerminalAction) {
        _showTerminalStatus(
          title: 'Cancel Failed',
          message: 'Failed to cancel terminal action: $error',
          isError: true,
        );
        debugPrint('[RYFT] Cancel failed: $error');
      } else {
        _showValidationSnack('Payment cancelled.', isError: false);
      }
    }
  }

  Future<void> _cancelCurrentAction() async {
    await _cancelTerminalAction(silent: false);
  }

  Future<void> _resetTerminalAction() async {
    final terminalId = _terminalIdController.text.trim();
    if (terminalId.isEmpty) {
      _showValidationSnack('No terminal ID configured. Please check Settings.');
      return;
    }
    var didClearAction = true;
    try {
      debugPrint('[RYFT] Reset terminal (cancel-action) for $terminalId');
      await _postCancelTerminal();
    } catch (error) {
      didClearAction = false;
      debugPrint(
        '[RYFT] Reset terminal cancel-action rejected (treated as no-op): $error',
      );
    }
    if (!mounted) return;
    _showValidationSnack(
      didClearAction
          ? 'Terminal reset. Any active card-machine action has been cleared.'
          : 'Terminal reset. No pending card-machine action to clear.',
      isError: false,
    );
  }

  Future<JoopayTerminalDevice?> _showChangeDevicePicker() async {
    final session = _merchantSession;
    if (session == null || session.terminals.isEmpty) {
      _showValidationSnack(
        'No terminals available for this account. Please login again.',
      );
      return null;
    }
    if (session.terminals.length == 1) return session.terminals.first;
    final currentId = _terminalIdController.text.trim();
    final selectedIndexValue = ValueNotifier<int>(
      session.terminals
          .indexWhere((t) => t.id == currentId)
          .clamp(0, session.terminals.length - 1),
    );
    if (!mounted) return null;
    return showDialog<JoopayTerminalDevice>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: AppColors.surfaceCardAlt,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: AppColors.borderPurple, width: 1.3),
          ),
          title: Row(
            children: [
              const Icon(
                Icons.swap_horiz_rounded,
                color: AppColors.primaryPurple,
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: GradientText(
                  'Change Card Machine',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: ValueListenableBuilder<int>(
              valueListenable: selectedIndexValue,
              builder: (ctx, selectedIdx, _) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        'Select which card machine (terminal) this POS will use from now on.',
                        style: TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    ...List.generate(session.terminals.length, (idx) {
                      final t = session.terminals[idx];
                      final isSelected = idx == selectedIdx;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: () => selectedIndexValue.value = idx,
                            borderRadius: BorderRadius.circular(14),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 120),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 14,
                              ),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? AppColors.primaryPurple.withOpacity(0.16)
                                    : Colors.white.withOpacity(0.03),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isSelected
                                      ? AppColors.primaryPurple
                                      : Colors.white.withOpacity(0.08),
                                  width: 1.2,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 20,
                                    height: 20,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: isSelected
                                          ? AppColors.primaryPurple
                                          : Colors.transparent,
                                      border: Border.all(
                                        color: isSelected
                                            ? AppColors.primaryPurple
                                            : AppColors.textMuted,
                                        width: 1.6,
                                      ),
                                    ),
                                    child: isSelected
                                        ? const Icon(
                                            Icons.check_rounded,
                                            color: Colors.white,
                                            size: 14,
                                          )
                                        : null,
                                  ),
                                  const SizedBox(width: 12),
                                  Icon(
                                    Icons.credit_card,
                                    color: isSelected
                                        ? AppColors.primaryPurple
                                        : AppColors.textMuted,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          t.deviceType.isEmpty
                                              ? 'Card Machine'
                                              : t.deviceType,
                                          style: TextStyle(
                                            color: AppColors.textPrimary,
                                            fontWeight: FontWeight.w800,
                                            fontSize: 14,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'S/N  ${t.serialNumber.isEmpty ? '—' : t.serialNumber}',
                                          style: TextStyle(
                                            color: AppColors.textMuted,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            fontFamily: 'monospace',
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.textMuted,
                textStyle: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
              child: const Text('Cancel'),
            ),
            ValueListenableBuilder<int>(
              valueListenable: selectedIndexValue,
              builder: (ctx, idx, _) {
                return Container(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [AppColors.primaryPurple, AppColors.accentPink],
                    ),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: FilledButton.icon(
                    onPressed: idx >= 0 && idx < session.terminals.length
                        ? () => Navigator.of(ctx).pop(session.terminals[idx])
                        : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      shadowColor: Colors.transparent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      textStyle: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                    icon: const Icon(Icons.check_circle_outline, size: 18),
                    label: const Text('Use This Device'),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }

  Future<void> _onChangeDeviceFromMenu() async {
    final picked = await _showChangeDevicePicker();
    if (!mounted) return;
    if (picked == null) return;
    final session = _merchantSession;
    final updated = session?.copyWith(selectedTerminalId: picked.id);
    if (updated != null) {
      _merchantSession = updated;
      await JoopayAuthService.saveSession(updated);
    }
    setState(() {
      _terminalIdController.text = picked.id;
      _currentTerminalLabel = picked.displayLabel;
      _terminalDeviceType = picked.deviceType;
      _terminalSerialNumber = picked.serialNumber;
      _terminalAvailable = false;
      _terminalName = null;
      _terminalLastCheckedAt = DateTime.now();
    });
    await _loadTerminalDetails();
    if (!mounted) return;
    _showValidationSnack('Switched to ${picked.displayLabel}.', isError: false);
  }

  void _openSimplePos() {
    if (_isSubmitting) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SimplePosModuleScreen(
          terminalId: _terminalIdController.text.trim(),
          subAccountId: _subAccountIdController.text.trim(),
          apiKey: _apiKey,
          platformFeePercent: _platformFeePercent,
          terminalLabel: _currentTerminalLabel.isNotEmpty
              ? _currentTerminalLabel
              : (_terminalName ?? _terminalIdController.text.trim()),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canPay =
        _amountInCents > 0 && (_amountInCents ~/ 100) <= _maxAmountGbp;

    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        final close = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: const Row(
              children: [
                Icon(
                  Icons.exit_to_app_outlined,
                  color: AppColors.primaryPurple,
                ),
                SizedBox(width: 10),
                Expanded(
                  child: GradientText(
                    'Close Application',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            content: const Text(
              'Do you want to close the app?',
              style: TextStyle(fontSize: 14.5),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: const BorderSide(color: AppColors.borderPurple, width: 1.3),
            ),
            backgroundColor: AppColors.surfaceCardAlt,
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.textMuted,
                  textStyle: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                child: const Text('Cancel'),
              ),
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [AppColors.primaryPurple, AppColors.accentPink],
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: FilledButton.icon(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.transparent,
                    shadowColor: Colors.transparent,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    textStyle: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                    ),
                  ),
                  icon: const Icon(Icons.check_circle_outlined, size: 18),
                  label: const Text('OK'),
                ),
              ),
            ],
          ),
        );
        if (close == true) {
          await SystemNavigator.pop();
          if (mounted) {
            navigator.pop();
          }
        }
      },
      child: Scaffold(
        body: GradientBackground(
          child: SafeArea(
            child: Stack(
              children: [
                AbsorbPointer(
                  absorbing: _isSubmitting,
                  child: Opacity(
                    opacity: _isSubmitting ? 0.72 : 1.0,
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 8, 20, 0),
                          child: Row(
                            children: [
                              Container(
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceCard.withOpacity(0.6),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: AppColors.borderPurple,
                                  ),
                                ),
                                child: IconButton(
                                  icon: const Icon(
                                    Icons.menu,
                                    size: 28,
                                    color: AppColors.textPrimary,
                                  ),
                                  onPressed: () {
                                    if (_isSubmitting) return;
                                    setState(() => _showMenu = true);
                                  },
                                ),
                              ),
                              const SizedBox(width: 12),
                              Image(
                                image: const ResizeImage(
                                  kLogoAsset,
                                  height: kLogoCacheHeight,
                                ),
                                height: 44,
                                gaplessPlayback: true,
                                fit: BoxFit.contain,
                              ),
                              const Spacer(),
                              Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: _isSubmitting ? null : _openSimplePos,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        colors: [
                                          Color(0xFF9B5CFF),
                                          Color(0xFFEC4899),
                                          Color(0xFFFF7A59),
                                        ],
                                      ),
                                      borderRadius: BorderRadius.circular(14),
                                      boxShadow: [
                                        BoxShadow(
                                          color: const Color(0xFF9B5CFF)
                                              .withOpacity(0.35),
                                          blurRadius: 12,
                                          offset: const Offset(0, 4),
                                        ),
                                      ],
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.point_of_sale_rounded,
                                          color: Colors.white,
                                          size: 18,
                                        ),
                                        SizedBox(width: 6),
                                        Text(
                                          'Open POS',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 14,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const SizedBox(height: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                    vertical: 28,
                                  ),
                                  decoration: BoxDecoration(
                                    gradient: AppGradients.cardSurfaceGradient,
                                    borderRadius: BorderRadius.circular(24),
                                    border: Border.all(
                                      color: AppColors.primaryPurpleDark
                                          .withOpacity(0.5),
                                      width: 1.2,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppColors.primaryPurple
                                            .withOpacity(0.2),
                                        blurRadius: 24,
                                        offset: const Offset(0, 10),
                                      ),
                                      BoxShadow(
                                        color: Colors.black.withOpacity(0.3),
                                        blurRadius: 16,
                                        offset: const Offset(0, 6),
                                      ),
                                    ],
                                  ),
                                  child: Column(
                                    children: [
                                      _buildTerminalStatusPill(),
                                      const SizedBox(height: 10),
                                      const Text(
                                        'Amount (GBP)',
                                        style: TextStyle(
                                          color: AppColors.textMuted,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          letterSpacing: 0.5,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Text(
                                              '£',
                                              style: TextStyle(
                                                fontSize: 48,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.textMuted,
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            GradientText(
                                              _formattedAmount,
                                              style: const TextStyle(
                                                fontSize: 72,
                                                fontWeight: FontWeight.w900,
                                                letterSpacing: 1,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 22),
                                Expanded(
                                  child: Column(
                                    children: [
                                      Expanded(
                                        child: Row(
                                          children: [
                                            _KeypadButton(
                                              label: '1',
                                              onTap: () => _addDigit(1),
                                            ),
                                            const SizedBox(width: 12),
                                            _KeypadButton(
                                              label: '2',
                                              onTap: () => _addDigit(2),
                                            ),
                                            const SizedBox(width: 12),
                                            _KeypadButton(
                                              label: '3',
                                              onTap: () => _addDigit(3),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      Expanded(
                                        child: Row(
                                          children: [
                                            _KeypadButton(
                                              label: '4',
                                              onTap: () => _addDigit(4),
                                            ),
                                            const SizedBox(width: 12),
                                            _KeypadButton(
                                              label: '5',
                                              onTap: () => _addDigit(5),
                                            ),
                                            const SizedBox(width: 12),
                                            _KeypadButton(
                                              label: '6',
                                              onTap: () => _addDigit(6),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      Expanded(
                                        child: Row(
                                          children: [
                                            _KeypadButton(
                                              label: '7',
                                              onTap: () => _addDigit(7),
                                            ),
                                            const SizedBox(width: 12),
                                            _KeypadButton(
                                              label: '8',
                                              onTap: () => _addDigit(8),
                                            ),
                                            const SizedBox(width: 12),
                                            _KeypadButton(
                                              label: '9',
                                              onTap: () => _addDigit(9),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      Expanded(
                                        child: Row(
                                          children: [
                                            _KeypadButton(
                                              label: 'C',
                                              onTap: _clear,
                                              foregroundColor:
                                                  AppColors.dangerRed,
                                              backgroundColor: AppColors
                                                  .dangerRed
                                                  .withOpacity(0.15),
                                              borderColor: AppColors.dangerRed
                                                  .withOpacity(0.3),
                                            ),
                                            const SizedBox(width: 12),
                                            _KeypadButton(
                                              label: '0',
                                              onTap: () => _addDigit(0),
                                            ),
                                            const SizedBox(width: 12),
                                            _KeypadButton(
                                              icon: Icons.backspace_outlined,
                                              onTap: _backspace,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 18),
                                const SizedBox(height: 16),
                                SizedBox(
                                  height: 62,
                                  width: double.infinity,
                                  child: GradientElevatedButton(
                                    onPressed:
                                        canPay &&
                                            !_isSubmitting &&
                                            !_isCancelling
                                        ? _initiatePayment
                                        : null,
                                    borderRadius: 18,
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppColors.primaryPurple
                                            .withOpacity(0.4),
                                        blurRadius: 20,
                                        offset: const Offset(0, 8),
                                      ),
                                      BoxShadow(
                                        color: AppColors.accentOrange
                                            .withOpacity(0.2),
                                        blurRadius: 16,
                                        offset: const Offset(0, 6),
                                      ),
                                    ],
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.payment, size: 22),
                                        const SizedBox(width: 10),
                                        Text(
                                          canPay
                                              ? 'Pay £$_formattedAmount'
                                              : 'Pay',
                                          style: const TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (_paymentFailed) const SizedBox(height: 8),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_isSubmitting) _ProcessingLockOverlay(),
                if (_isSubmitting && _voidButtonVisible)
                  Positioned(
                    bottom: 30,
                    left: 24,
                    right: 24,
                    child: OutlinedButton.icon(
                      onPressed: _isCancelling ? null : _cancelCurrentAction,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        backgroundColor: AppColors.surfaceCardAlt.withOpacity(
                          0.96,
                        ),
                        side: const BorderSide(
                          color: AppColors.textPrimary,
                          width: 1.4,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                        ),
                      ),
                      icon: _isCancelling
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.dangerRed,
                              ),
                            )
                          : const Icon(
                              Icons.close,
                              size: 22,
                              color: AppColors.dangerRed,
                            ),
                      label: Text(
                        _isCancelling ? 'Cancelling...' : 'Void Current Action',
                        style: const TextStyle(
                          fontSize: 15,
                          color: AppColors.dangerRed,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                if (_showMenu && !_isSubmitting)
                  _MenuOverlay(
                    onClose: () => setState(() => _showMenu = false),
                    token: widget.token,
                    onMaxAmountUpdated: (v) =>
                        setState(() => _maxAmountGbp = v),
                    onResetTerminal: _resetTerminalAction,
                    onChangeTerminalDevice: _onChangeDeviceFromMenu,
                    onOpenSimplePos: _openSimplePos,
                    currentTerminalLabel: _currentTerminalLabel,
                  ),
                if (_showStatusOverlay)
                  _StatusOverlay(
                    title: _statusOverlayTitle,
                    message: _statusOverlayMessage,
                    isError: _statusOverlayIsError,
                    onDismiss: _dismissStatusAndReset,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TerminalOfflineDialog extends StatefulWidget {
  final String initialReason;
  final Future<void> Function() onTryConnect;
  final bool Function() watchIsRefreshing;
  final bool Function() watchIsOnline;
  const _TerminalOfflineDialog({
    required this.initialReason,
    required this.onTryConnect,
    required this.watchIsRefreshing,
    required this.watchIsOnline,
  });

  @override
  State<_TerminalOfflineDialog> createState() => _TerminalOfflineDialogState();
}

class _TerminalOfflineDialogState extends State<_TerminalOfflineDialog> {
  Timer? _poller;
  bool _localTrying = false;

  @override
  void initState() {
    super.initState();
    _poller = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!mounted) return;
      final isOnline = widget.watchIsOnline();
      if (isOnline && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'Card machine is now online. Ready to take payments.',
            ),
            backgroundColor: const Color(0xFF2E7D32),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
        return;
      }
      final nowTrying = widget.watchIsRefreshing() || _localTrying;
      if (nowTrying != _localTrying) {
        setState(() {
          _localTrying = nowTrying;
        });
      }
    });
  }

  @override
  void dispose() {
    _poller?.cancel();
    _poller = null;
    super.dispose();
  }

  Future<void> _onRetry() async {
    if (_localTrying) return;
    setState(() {
      _localTrying = true;
    });
    try {
      await widget.onTryConnect();
    } finally {
      if (mounted) {
        setState(() {
          _localTrying = widget.watchIsRefreshing();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isTrying = _localTrying;
    return AlertDialog(
      title: Row(
        children: [
          Icon(
            isTrying
                ? Icons.wifi_tethering_rounded
                : Icons.portable_wifi_off_rounded,
            color: isTrying ? AppColors.primaryPurple : AppColors.dangerRed,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: GradientText(
              isTrying ? 'Connecting to Card Machine…' : 'Card Machine Offline',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.initialReason, style: const TextStyle(fontSize: 14.3)),
          const SizedBox(height: 14),
          const Text(
            'Please verify:',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '• Card machine is powered ON\n'
            '• It is connected to Wi-Fi / Ethernet\n'
            '• Its serial number is registered in Ryft',
            style: TextStyle(fontSize: 13.9),
          ),
          if (isTrying) ...[
            const SizedBox(height: 16),
            Row(
              children: const [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      AppColors.primaryPurple,
                    ),
                  ),
                ),
                SizedBox(width: 10),
                Text(
                  'Checking connection…',
                  style: TextStyle(
                    color: AppColors.primaryPurple,
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppColors.borderPurple, width: 1.3),
      ),
      backgroundColor: AppColors.surfaceCardAlt,
      actions: [
        TextButton(
          onPressed: isTrying
              ? null
              : () {
                  if (Navigator.of(context).canPop()) {
                    Navigator.of(context).pop();
                  }
                },
          child: Text(
            'Close',
            style: TextStyle(
              color: isTrying ? AppColors.textMuted : AppColors.primaryPurple,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            gradient: isTrying
                ? null
                : const LinearGradient(
                    colors: [AppColors.primaryPurple, AppColors.accentPink],
                  ),
            color: isTrying ? AppColors.primaryPurple.withOpacity(0.15) : null,
            borderRadius: BorderRadius.circular(14),
          ),
          child: FilledButton.icon(
            onPressed: isTrying ? null : _onRetry,
            style: FilledButton.styleFrom(
              backgroundColor: Colors.transparent,
              shadowColor: Colors.transparent,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              textStyle: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 14,
              ),
            ),
            icon: Icon(
              isTrying ? Icons.hourglass_empty_rounded : Icons.refresh_rounded,
              size: 18,
            ),
            label: Text(isTrying ? 'Trying…' : 'Try Connect'),
          ),
        ),
      ],
    );
  }
}

class _ProcessingLockOverlay extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: Container(
          color: Colors.black.withOpacity(0.06),
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
              decoration: BoxDecoration(
                gradient: AppGradients.cardSurfaceGradient,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: AppColors.borderPurple.withOpacity(0.7),
                  width: 1.4,
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primaryPurple.withOpacity(0.22),
                    blurRadius: 30,
                    offset: const Offset(0, 14),
                  ),
                  BoxShadow(
                    color: Colors.black.withOpacity(0.28),
                    blurRadius: 22,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        AppColors.textPrimary.withOpacity(0.92),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  const GradientText(
                    'Processing Payment…',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusOverlay extends StatelessWidget {
  final String title;
  final String message;
  final bool isError;
  final VoidCallback onDismiss;
  const _StatusOverlay({
    required this.title,
    required this.message,
    required this.isError,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final accentColor = isError ? AppColors.dangerRed : AppColors.successGreen;
    final icon = isError
        ? (title.contains('Cancelled') || title.contains('Voided')
              ? Icons.cancel_outlined
              : Icons.error_outline)
        : Icons.check_circle_outline;

    return GestureDetector(
      onTap: onDismiss,
      behavior: HitTestBehavior.opaque,
      child: Container(
        color: Colors.black.withOpacity(0.65),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Container(
                decoration: BoxDecoration(
                  gradient: AppGradients.cardSurfaceGradient,
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(
                    color: accentColor.withOpacity(0.5),
                    width: 1.4,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: accentColor.withOpacity(0.25),
                      blurRadius: 40,
                      offset: const Offset(0, 16),
                    ),
                    BoxShadow(
                      color: Colors.black.withOpacity(0.4),
                      blurRadius: 28,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 84,
                        height: 84,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            colors: [
                              accentColor.withOpacity(0.2),
                              accentColor.withOpacity(0.05),
                            ],
                          ),
                          border: Border.all(
                            color: accentColor.withOpacity(0.4),
                            width: 2,
                          ),
                        ),
                        child: Icon(icon, size: 48, color: accentColor),
                      ),
                      const SizedBox(height: 22),
                      GradientText(
                        title,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 15,
                          height: 1.4,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 28),
                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: FilledButton(
                          onPressed: onDismiss,
                          style: FilledButton.styleFrom(
                            backgroundColor: accentColor,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          child: const Text(
                            'OK',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuOverlay extends StatelessWidget {
  final VoidCallback onClose;
  final String token;
  final ValueChanged<int> onMaxAmountUpdated;
  final Future<void> Function() onResetTerminal;
  final Future<void> Function() onChangeTerminalDevice;
  final VoidCallback onOpenSimplePos;
  final String currentTerminalLabel;
  const _MenuOverlay({
    required this.onClose,
    required this.token,
    required this.onMaxAmountUpdated,
    required this.onResetTerminal,
    required this.onChangeTerminalDevice,
    required this.onOpenSimplePos,
    required this.currentTerminalLabel,
  });

  static void _showInfo(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppColors.primaryPurple,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final navigator = Navigator.of(context);
    final items = [
      _MenuItem('Open POS', Icons.storefront_rounded, () {
        onClose();
        onOpenSimplePos();
      }),
      _MenuItem('Sale', Icons.point_of_sale, () {
        onClose();
      }),
      _MenuItem('Pay By Link', Icons.link_rounded, () {
        onClose();
        navigator.push(
          MaterialPageRoute(
            builder: (_) => PayByLinkScreen(token: token),
          ),
        );
      }),
      _MenuItem('Transaction', Icons.account_balance, () {
        onClose();
        navigator.push(
          MaterialPageRoute(builder: (_) => const SettlementScreen()),
        );
      }),
      _MenuItem('Report', Icons.bar_chart, () {
        onClose();
        navigator.push(MaterialPageRoute(builder: (_) => const ReportScreen()));
      }),
      _MenuItem('Settings', Icons.settings, () {
        onClose();
        navigator
            .push(MaterialPageRoute(builder: (_) => const SettingsScreen()))
            .then((_) async {
              final refreshed = await SettingsScreen.readMaxAmountGbp();
              onMaxAmountUpdated(refreshed);
            });
      }),
      _MenuItem(
        currentTerminalLabel.isEmpty
            ? 'Change Terminal Device'
            : 'Change Device',
        // : 'Device: $currentTerminalLabel',
        Icons.devices_rounded,
        () async {
          onClose();
          await Future.delayed(const Duration(milliseconds: 60));
          await onChangeTerminalDevice();
        },
      ),
      _MenuItem('Reset Terminal', Icons.restart_alt, () async {
        onClose();
        await Future.delayed(const Duration(milliseconds: 60));
        await onResetTerminal();
      }),
      _MenuItem('Logout', Icons.logout, () async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('access_token');
        await prefs.remove('user_email');
        await prefs.remove('user_name');
        await prefs.remove('pay_by_link_recent_v1');
        await PayByLinkScreen.clearRecentCache();
        await JoopayAuthService.clearSession();
        onClose();
        await Future.delayed(const Duration(milliseconds: 60));
        navigator.pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const LoginScreen()),
          (_) => false,
        );
      }),
      _MenuItem('Close Application', Icons.close, () async {
        onClose();
        await Future.delayed(const Duration(milliseconds: 100));
        SystemNavigator.pop();
      }),
    ];

    return GestureDetector(
      onTap: onClose,
      child: Container(
        color: Colors.black.withOpacity(0.6),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Container(
                decoration: BoxDecoration(
                  gradient: AppGradients.cardSurfaceGradient,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: AppColors.borderPurple, width: 1.2),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primaryPurple.withOpacity(0.25),
                      blurRadius: 32,
                      offset: const Offset(0, 12),
                    ),
                    BoxShadow(
                      color: Colors.black.withOpacity(0.5),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(
                              color: AppColors.borderPurple,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      GradientText(
                        'Menu',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 16),
                      ...items.map(
                        (item) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: _MenuTile(item: item),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuItem {
  final String title;
  final IconData icon;
  final VoidCallback onTap;
  _MenuItem(this.title, this.icon, this.onTap);
}

class _MenuTile extends StatelessWidget {
  final _MenuItem item;
  const _MenuTile({required this.item});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: item.onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: AppColors.surfaceCard.withOpacity(0.4),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.borderPurple.withOpacity(0.5)),
          ),
          child: Row(
            children: [
              Icon(item.icon, color: AppColors.primaryPurple, size: 24),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  item.title,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Icon(
                Icons.arrow_forward_ios,
                size: 16,
                color: AppColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KeypadButton extends StatelessWidget {
  const _KeypadButton({
    this.label,
    this.icon,
    required this.onTap,
    this.foregroundColor = AppColors.textPrimary,
    this.backgroundColor = AppColors.keypadLight,
    this.borderColor,
  }) : assert(label != null || icon != null);

  final String? label;
  final IconData? icon;
  final VoidCallback onTap;
  final Color foregroundColor;
  final Color backgroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [backgroundColor, AppColors.keypadAlt],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: (borderColor ?? AppColors.borderPurple.withOpacity(0.4)),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.25),
              blurRadius: 8,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(22),
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onTap,
            child: Center(
              child: label != null
                  ? Text(
                      label!,
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    )
                  : Icon(icon, size: 28, color: foregroundColor),
            ),
          ),
        ),
      ),
    );
  }
}

class _TerminalActionSnapshot {
  final String? actionId;
  final String status;
  final int? amountRequested;
  final int? amountAuthorised;
  final String? paymentSessionId;
  final String? reason;

  const _TerminalActionSnapshot({
    required this.actionId,
    required this.status,
    required this.amountRequested,
    required this.amountAuthorised,
    required this.paymentSessionId,
    required this.reason,
  });
}
