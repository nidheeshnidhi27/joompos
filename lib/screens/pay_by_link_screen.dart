import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../main.dart';
import '../services/joopay_auth_service.dart';
import '../services/joo_messaging_service.dart';
import '../services/pay_by_link_service.dart';
import 'settings_screen.dart';

String _pblSub(String s, int n) => s.length <= n ? s : s.substring(0, n);
String _pblLast(String s, int n) =>
    s.length <= n ? s : s.substring(s.length - n);

String _pblFmtDateShort(DateTime dt) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final y = dt.year;
  final m = months[dt.month - 1];
  final d = dt.day.toString().padLeft(2, '0');
  final h = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
  final mm = dt.minute.toString().padLeft(2, '0');
  final ap = dt.hour >= 12 ? 'PM' : 'AM';
  return '$d-$m-$y $h:$mm $ap';
}

class PayByLinkScreen extends StatefulWidget {
  static const String prefsRecentKey = 'pay_by_link_recent_v1';
  static const int kRecentCap = 20;
  final String token;
  const PayByLinkScreen({Key? key, required this.token}) : super(key: key);

  static Future<void> clearRecentCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(prefsRecentKey);
    } catch (_) {}
  }

  @override
  State<PayByLinkScreen> createState() => _PayByLinkScreenState();
}

class _PayByLinkScreenState extends State<PayByLinkScreen> {
  static const _emailRegex =
      r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$';

  int _amountInCents = 0;
  int _maxAmountGbp = SettingsScreen.kDefaultMaxAmountGbp;
  int? _lastExceedShownCents;
  bool _isGenerating = false;

  JoopayMerchantSession? _session;
  GenerateLinkResponse? _lastGenerated;
  List<_RecentLinkEntry> _recent = const [];
  final Set<int> _statusInFlightFor = {};
  final Set<int> _cancelInFlightFor = {};
  Timer? _uiCountdownTicker;

  @override
  void initState() {
    super.initState();
    unawaited(_bootstrap());
    _uiCountdownTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final pendingCountdownChanged = _recent
          .where(
            (r) =>
                r.status == 'pending' &&
                r.expiresAt != null &&
                DateTime.now().isAfter(r.expiresAt!),
          )
          .isNotEmpty;
      if (_lastGenerated?.status == 'pending' &&
          _lastGenerated?.expiresAt != null &&
          DateTime.now().isAfter(_lastGenerated!.expiresAt!)) {
        _lastGenerated = _lastGenerated?.copyWith(status: 'expired');
      }
      if (pendingCountdownChanged) {
        for (int i = 0; i < _recent.length; i++) {
          final r = _recent[i];
          if (r.status == 'pending' &&
              r.expiresAt != null &&
              DateTime.now().isAfter(r.expiresAt!)) {
            _recent[i] = r.copyWith(status: 'expired');
          }
        }
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _uiCountdownTicker?.cancel();
    _uiCountdownTicker = null;
    super.dispose();
  }

  Future<void> _bootstrap() async {
    final session = await JoopayAuthService.loadSession();
    final max = await SettingsScreen.readMaxAmountGbp();
    final recent = await _loadRecentFromPrefs();
    if (!mounted) return;
    setState(() {
      _session = session;
      _maxAmountGbp = max;
      _recent = recent;
    });
  }

  Future<List<_RecentLinkEntry>> _loadRecentFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(PayByLinkScreen.prefsRecentKey);
      if (raw == null || raw.isEmpty) return const [];
      final list = (jsonDecode(raw) as List?) ?? const [];
      return list
          .whereType<Map<String, dynamic>>()
          .map((e) => _RecentLinkEntry.fromJson(e))
          .toList(growable: true);
    } catch (_) {
      return const [];
    }
  }

  Future<void> _persistRecent() async {
    final capped = List<_RecentLinkEntry>.from(
      _recent,
    ).take(PayByLinkScreen.kRecentCap).toList();
    _recent = capped;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        PayByLinkScreen.prefsRecentKey,
        jsonEncode(capped.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  void _addDigit(int d) {
    if (_amountInCents > 99999999) return;
    final next = (_amountInCents * 10) + d;
    final pounds = next ~/ 100;
    if (pounds > _maxAmountGbp) {
      final clampedCents = _maxAmountGbp * 100;
      if (_lastExceedShownCents != clampedCents) {
        _lastExceedShownCents = clampedCents;
        _showExceedPopup(clampedCents);
      }
      setState(() => _amountInCents = clampedCents);
      return;
    }
    setState(() => _amountInCents = next);
  }

  void _backspace() {
    setState(() => _amountInCents = _amountInCents ~/ 10);
  }

  void _clear() {
    setState(() {
      _amountInCents = 0;
      _lastExceedShownCents = null;
    });
  }

  String get _formattedAmount {
    final pounds = _amountInCents ~/ 100;
    final cents = _amountInCents % 100;
    return '${pounds.toString()}.${cents.toString().padLeft(2, '0')}';
  }

  String _formatCents(int cents) {
    final pounds = cents ~/ 100;
    final c = cents % 100;
    return '${pounds.toString()}.${c.toString().padLeft(2, '0')}';
  }

  void _showExceedPopup(int clampedCents) {
    final requestedGbp = _amountInCents > 0
        ? ((_amountInCents * 10 + 0) ~/ 100)
        : _amountInCents;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Amount exceeds maximum'),
        content: Text(
          '£${_formatCents(requestedGbp * 100)} exceeds maximum allowed amount £${_maxAmountGbp.toStringAsFixed(2)}. Clamped to the limit.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  String _buildOrderId() {
    final now = DateTime.now();
    final ts =
        '${now.year.toString().substring(2)}${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}${now.hour.toString().padLeft(2, '0')}'
        '${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}'
        '${now.millisecond.toString().padLeft(3, '0')}';
    final rnd = Random().nextInt(9000) + 1000;
    return 'PBL-$ts-$rnd';
  }

  Future<void> _generateAndShow() async {
    final session = _session;
    if (session == null || session.joopayAccountId.isEmpty) {
      _showError('Login session missing. Please log out and back in.');
      return;
    }
    if (_isGenerating) return;
    if (_amountInCents <= 0) return;
    if ((_amountInCents ~/ 100) > _maxAmountGbp) return;
    setState(() => _isGenerating = true);
    final service = PayByLinkService();
    try {
      final orderId = _buildOrderId();
      final resp = await service.generateLink(
        GenerateLinkRequest(
          subMerchantId: session.joopayAccountId,
          amountCents: _amountInCents,
          currency: 'GBP',
          orderId: orderId,
          platformFeePercent: session.platformFeePercent,
          feeTierRules: session.feeTierRules,
        ),
      );
      if (!resp.success) {
        throw PayByLinkException(0, resp.message, resp.toString());
      }
      final entry = _RecentLinkEntry(
        token: resp.token,
        paymentUrl: resp.paymentUrl,
        amountCents: resp.amount,
        amountFormatted: resp.amountFormatted,
        currency: resp.currency,
        orderId: resp.orderId,
        merchantName: resp.merchantName,
        createdAt: DateTime.now(),
        expiresAt:
            resp.expiresAt ??
            DateTime.now().add(Duration(seconds: resp.expiresInSeconds)),
        status: resp.status,
      );
      final newRecent = List<_RecentLinkEntry>.from(_recent);
      newRecent.insert(0, entry);
      _recent = newRecent;
      await _persistRecent();
      if (!mounted) return;
      setState(() {
        _lastGenerated = resp;
        _amountInCents = 0;
      });
      unawaited(_showSuccessSheet(resp, entry));
    } on PayByLinkException catch (e) {
      if (!mounted) return;
      _showError(
        e.apiMessage.isNotEmpty
            ? e.apiMessage
            : 'Failed to generate link (${e.statusCode}): ${e.bodySnippet}',
      );
    } catch (e) {
      if (!mounted) return;
      _showError('Failed to generate link: ${_pblSub(e.toString(), 160)}');
    } finally {
      if (mounted) setState(() => _isGenerating = false);
    }
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: AppColors.dangerRed,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _showCancelSuccessPopup(_RecentLinkEntry entry) {
    final amountEsc = entry.amountFormatted;
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          backgroundColor: Colors.transparent,
          child: SingleChildScrollView(
            child: Container(
              width: 420,
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
              decoration: BoxDecoration(
                gradient: AppGradients.cardSurfaceGradient,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: AppColors.borderPurple.withOpacity(0.45),
                  width: 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.25),
                    blurRadius: 28,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      color: AppColors.successGreen.withOpacity(0.14),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppColors.successGreen.withOpacity(0.4),
                        width: 1.5,
                      ),
                    ),
                    child: const Icon(
                      Icons.check_circle_rounded,
                      size: 52,
                      color: AppColors.successGreen,
                    ),
                  ),
                  const SizedBox(height: 16),
                  const GradientText(
                    'Successfully Cancelled',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'This payment link has been cancelled '
                    'and can no longer be used.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13.5,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Container(
                    decoration: BoxDecoration(
                      color: AppColors.surfaceCardAlt.withOpacity(0.45),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: AppColors.borderPurple.withOpacity(0.3),
                        width: 1,
                      ),
                    ),
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.payments_outlined,
                              size: 16,
                              color: AppColors.textSecondary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Amount',
                              style: TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              '£$amountEsc',
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: GradientElevatedButton(
                      onPressed: () {
                        if (Navigator.canPop(ctx)) Navigator.pop(ctx);
                      },
                      gradient: AppGradients.menuButtonGradient,
                      borderRadius: 16,
                      child: const Text(
                        'OK, Got it',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _copyToClipboard(String text, {String? snack}) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(snack ?? 'Link copied to clipboard')),
      );
    }
  }

  Future<void> _shareLink(String url, {String? subject}) async {
    await Share.share(url, subject: subject ?? 'Payment request');
  }

  Future<void> _openLink(String url) async {
    try {
      final ok = await canLaunchUrlString(url);
      if (ok) {
        await launchUrlString(url, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (_) {}
    await _copyToClipboard(
      url,
      snack: 'Unable to open browser. Link copied to clipboard.',
    );
  }

  Future<void> _showSuccessSheet(
    GenerateLinkResponse resp,
    _RecentLinkEntry entry,
  ) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheet) => Container(
            decoration: const BoxDecoration(
              gradient: AppGradients.backgroundGradient,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 44,
                          height: 5,
                          decoration: BoxDecoration(
                            color: AppColors.borderPurple,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: GradientText(
                              'Payment Link Ready',
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          _statusPillFor(
                            status: resp.status,
                            amountCents: resp.amount,
                            amountFormatted: resp.amountFormatted,
                            remainingSeconds: _remainingSecondsFromExpiry(
                              resp.expiresAt,
                              resp.expiresInSeconds,
                            ),
                            paidAt: null,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _infoRow('Merchant', resp.merchantName),
                      _infoRow('Amount', '£${resp.amountFormatted}'),
                      _infoRow('Reference', '#${resp.orderId}'),
                      _CountdownChip(
                        expiresAt: resp.expiresAt,
                        initialSeconds: resp.expiresInSeconds,
                      ),
                      const SizedBox(height: 14),
                      _UrlBox(url: resp.paymentUrl),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  _copyToClipboard(resp.paymentUrl),
                              icon: const Icon(
                                Icons.copy_all_outlined,
                                size: 18,
                              ),
                              label: const Text('Copy'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => _shareLink(
                                resp.paymentUrl,
                                subject:
                                    'Payment request from ${resp.merchantName}',
                              ),
                              icon: const Icon(Icons.share_outlined, size: 18),
                              label: const Text('Share'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => _openLink(resp.paymentUrl),
                              icon: const Icon(
                                Icons.open_in_new_outlined,
                                size: 18,
                              ),
                              label: const Text('Open'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: GradientElevatedButton(
                              onPressed: () async {
                                Navigator.of(ctx).pop();
                                await _openEmailForm(resp);
                              },
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.email_outlined,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                  SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      'Send via Email',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: GradientElevatedButton(
                              gradient: const LinearGradient(
                                colors: [
                                  Color(0xFF0EA5E9),
                                  Color(0xFF38BDF8),
                                  Color(0xFF22C55E),
                                ],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              onPressed: () async {
                                Navigator.of(ctx).pop();
                                await _openSmsForm(resp);
                              },
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.sms_outlined,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                  SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      'Send via SMS',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                Navigator.of(ctx).pop();
                                await _performCheckStatusFor(
                                  entry,
                                  listIndex: 0,
                                );
                              },
                              icon: const Icon(
                                Icons.refresh_outlined,
                                size: 18,
                              ),
                              label: const Text('Check Status'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: (resp.status == 'pending')
                                  ? () async {
                                      Navigator.of(ctx).pop();
                                      await _performCancelFor(
                                        entry,
                                        listIndex: 0,
                                      );
                                    }
                                  : null,
                              icon: const Icon(Icons.cancel_outlined, size: 18),
                              label: const Text('Cancel Link'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: const TextStyle(
                color: AppColors.textMuted,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusPillFor({
    required String status,
    required int amountCents,
    required String amountFormatted,
    required int? remainingSeconds,
    required DateTime? paidAt,
  }) {
    Color bg;
    Color fg;
    String text;
    if (status == 'paid') {
      bg = AppColors.successGreen.withOpacity(0.18);
      fg = AppColors.successGreen;
      text = 'Paid £$amountFormatted';
    } else if (status == 'expired') {
      bg = AppColors.dangerRed.withOpacity(0.18);
      fg = AppColors.dangerRed;
      text = 'Expired';
    } else if (status == 'pending') {
      final mmss = _remainingMmss(remainingSeconds);
      bg = AppColors.warningYellow.withOpacity(0.18);
      fg = AppColors.warningYellow;
      text = 'Pending · $mmss';
    } else {
      bg = AppColors.infoBlue.withOpacity(0.18);
      fg = AppColors.infoBlue;
      text = 'Status: $status';
    }
    final sub = (status == 'paid' && paidAt != null)
        ? _formatLocalTime(paidAt)
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: fg.withOpacity(0.35)),
          ),
          child: Text(
            text,
            style: TextStyle(
              color: fg,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (sub != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, right: 4),
            child: Text(
              sub,
              style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
            ),
          ),
      ],
    );
  }

  int? _remainingSecondsFromExpiry(DateTime? expiresAt, int fallbackSeconds) {
    if (expiresAt == null) {
      return fallbackSeconds <= 0 ? null : fallbackSeconds;
    }
    final d = expiresAt.difference(DateTime.now()).inSeconds;
    return d < 0 ? 0 : d;
  }

  String _remainingMmss(int? totalSeconds) {
    final s = (totalSeconds ?? 0).clamp(0, 9999 * 60);
    final m = s ~/ 60;
    final sec = s % 60;
    return '${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }

  String _formatLocalTime(DateTime d) {
    final dt = d.toLocal();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return 'Paid at ${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} $hh:$mm';
  }

  bool _requireSdkKey({bool showAlert = true}) {
    final key = _session?.sdkKey ?? '';
    if (key.trim().isNotEmpty) return true;
    if (showAlert && mounted) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.key_off_outlined, color: AppColors.warningYellow),
              SizedBox(width: 10),
              Expanded(child: Text('SDK key missing')),
            ],
          ),
          content: const Text(
            'SDK key missing from login session. Please log out and back in.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    }
    return false;
  }

  Future<void> _openEmailForm(GenerateLinkResponse resp) async {
    if (!_requireSdkKey()) return;
    final toCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final subjCtrl = TextEditingController(
      text: 'Payment request from ${resp.merchantName}',
    );
    final err = ValueNotifier<String?>(null);
    bool sending = false;
    final formKey = GlobalKey<FormState>();
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        backgroundColor: AppColors.surfaceCard,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(20)),
          side: BorderSide(color: AppColors.borderPurple),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: StatefulBuilder(
                builder: (ctx, setD) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    GradientText(
                      'Send via Email',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'To: £${resp.amountFormatted} · #${resp.orderId}',
                      style: const TextStyle(color: AppColors.textMuted),
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: toCtrl,
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: const [AutofillHints.email],
                      decoration: const InputDecoration(
                        labelText: 'Recipient Email *',
                        prefixIcon: Icon(Icons.alternate_email_outlined),
                      ),
                      validator: (v) {
                        final s = (v ?? '').trim();
                        if (s.isEmpty) return 'Required';
                        if (!RegExp(_emailRegex).hasMatch(s)) {
                          return 'Enter a valid email';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Customer Name (optional)',
                        prefixIcon: Icon(Icons.person_outline),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: subjCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Subject',
                        prefixIcon: Icon(Icons.subject_outlined),
                      ),
                    ),
                    ValueListenableBuilder<String?>(
                      valueListenable: err,
                      builder: (ctx, msg, _) => msg == null
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AppColors.dangerRed.withOpacity(0.15),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: AppColors.dangerRed.withOpacity(
                                      0.35,
                                    ),
                                  ),
                                ),
                                child: Text(
                                  msg,
                                  style: const TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: sending
                                ? null
                                : () => Navigator.of(ctx).pop(),
                            child: const Text('Cancel'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: GradientElevatedButton(
                            onPressed: sending
                                ? null
                                : () async {
                                    if (!(formKey.currentState?.validate() ??
                                        false)) {
                                      return;
                                    }
                                    final sdkKey = _session?.sdkKey ?? '';
                                    if (sdkKey.isEmpty) {
                                      Navigator.of(ctx).pop();
                                      _requireSdkKey();
                                      return;
                                    }
                                    setD(() => sending = true);
                                    err.value = null;
                                    final to = toCtrl.text.trim();
                                    final toName = nameCtrl.text.trim().isEmpty
                                        ? 'Customer'
                                        : nameCtrl.text.trim();
                                    final from = (resp.merchantName.isEmpty
                                        ? 'rest'
                                        : resp.merchantName);
                                    final subject = subjCtrl.text.trim().isEmpty
                                        ? 'Payment request from ${resp.merchantName}'
                                        : subjCtrl.text.trim();
                                    final html = buildPaymentRequestEmailHtml(
                                      merchantName: resp.merchantName,
                                      paymentUrl: resp.paymentUrl,
                                      amountFormatted: resp.amountFormatted,
                                      orderId: resp.orderId,
                                      expiresInMinutes:
                                          (resp.expiresInSeconds ~/ 60).clamp(
                                            1,
                                            60,
                                          ),
                                    );
                                    try {
                                      await JooMessagingService.sendEmail(
                                        sdkKey: sdkKey,
                                        to: to,
                                        toName: toName,
                                        from: from,
                                        subject: subject,
                                        body: html,
                                      );
                                      if (ctx.mounted) {
                                        Navigator.of(ctx).pop();
                                      }
                                      if (mounted) {
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          SnackBar(
                                            content: Text('Email sent to $to'),
                                          ),
                                        );
                                      }
                                    } on JooMessagingException catch (e) {
                                      err.value = e.message.isNotEmpty
                                          ? e.message
                                          : 'Failed (${e.statusCode})';
                                    } catch (e) {
                                      err.value =
                                          'Send failed: ${_pblSub(e.toString(), 120)}';
                                    } finally {
                                      if (ctx.mounted) {
                                        setD(() => sending = false);
                                      }
                                    }
                                  },
                            child: sending
                                ? const SizedBox(
                                    height: 18,
                                    width: 18,
                                    child: CircularProgressIndicator.adaptive(
                                      strokeWidth: 2,
                                      valueColor: AlwaysStoppedAnimation(
                                        Colors.white,
                                      ),
                                    ),
                                  )
                                : const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.send_outlined,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                      SizedBox(width: 8),
                                      Text(
                                        'Send',
                                        style: TextStyle(color: Colors.white),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openSmsForm(GenerateLinkResponse resp) async {
    if (!_requireSdkKey()) return;
    final phoneCtrl = TextEditingController();
    final countryCtrl = TextEditingController(text: 'UK');
    final err = ValueNotifier<String?>(null);
    bool sending = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        backgroundColor: AppColors.surfaceCard,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(20)),
          side: BorderSide(color: AppColors.borderPurple),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (ctx, setD) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GradientText(
                    'Send via SMS',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Amount: £${resp.amountFormatted} · #${resp.orderId}',
                    style: const TextStyle(color: AppColors.textMuted),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Recipient Phone *',
                      prefixIcon: Icon(Icons.phone_iphone_outlined),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: countryCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Country',
                      prefixIcon: Icon(Icons.language_outlined),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceCardAlt,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.borderPurple),
                    ),
                    child: Text(
                      _buildSmsMessage(
                        merchantName: resp.merchantName,
                        amountFormatted: resp.amountFormatted,
                        url: resp.paymentUrl,
                      ),
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  ValueListenableBuilder<String?>(
                    valueListenable: err,
                    builder: (ctx, msg, _) => msg == null
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppColors.dangerRed.withOpacity(0.15),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: AppColors.dangerRed.withOpacity(0.35),
                                ),
                              ),
                              child: Text(
                                msg,
                                style: const TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: sending
                              ? null
                              : () => Navigator.of(ctx).pop(),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: GradientElevatedButton(
                          onPressed: sending
                              ? null
                              : () async {
                                  final sdkKey = _session?.sdkKey ?? '';
                                  if (sdkKey.isEmpty) {
                                    Navigator.of(ctx).pop();
                                    _requireSdkKey();
                                    return;
                                  }
                                  final cleaned = phoneCtrl.text.replaceAll(
                                    RegExp(r'[^0-9+]'),
                                    '',
                                  );
                                  if (cleaned.replaceAll('+', '').length < 7) {
                                    err.value =
                                        'Enter a valid recipient phone number';
                                    return;
                                  }
                                  final country =
                                      countryCtrl.text
                                          .trim()
                                          .toUpperCase()
                                          .isEmpty
                                      ? 'UK'
                                      : countryCtrl.text.trim().toUpperCase();
                                  String merchant = resp.merchantName
                                      .replaceAll(RegExp(r'[^A-Za-z0-9 ]'), '');
                                  merchant = merchant.toUpperCase();
                                  if (merchant.length > 11) {
                                    merchant = merchant.substring(0, 11);
                                  }
                                  merchant = merchant.isEmpty
                                      ? 'JOOPAY'
                                      : merchant;
                                  setD(() => sending = true);
                                  err.value = null;
                                  try {
                                    await JooMessagingService.sendSms(
                                      sdkKey: sdkKey,
                                      from: merchant,
                                      recipients: cleaned,
                                      message: _buildSmsMessage(
                                        merchantName: resp.merchantName,
                                        amountFormatted: resp.amountFormatted,
                                        url: resp.paymentUrl,
                                      ),
                                      country: country,
                                    );
                                    if (ctx.mounted) Navigator.of(ctx).pop();
                                    if (mounted) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text('SMS sent to $cleaned'),
                                        ),
                                      );
                                    }
                                  } on JooMessagingException catch (e) {
                                    err.value = e.message.isNotEmpty
                                        ? e.message
                                        : 'Failed (${e.statusCode})';
                                  } catch (e) {
                                    err.value =
                                        'Send failed: ${e.toString().characters.take(120).toString()}';
                                  } finally {
                                    if (ctx.mounted) {
                                      setD(() => sending = false);
                                    }
                                  }
                                },
                          child: sending
                              ? const SizedBox(
                                  height: 18,
                                  width: 18,
                                  child: CircularProgressIndicator.adaptive(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation(
                                      Colors.white,
                                    ),
                                  ),
                                )
                              : const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.send_outlined,
                                      color: Colors.white,
                                      size: 18,
                                    ),
                                    SizedBox(width: 8),
                                    Text(
                                      'Send',
                                      style: TextStyle(color: Colors.white),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _buildSmsMessage({
    required String merchantName,
    required String amountFormatted,
    required String url,
  }) {
    final name = merchantName.isEmpty ? 'JOOPAY' : merchantName;
    String displayName = name;
    if (displayName.length > 18) {
      displayName = '${displayName.substring(0, 18)}…';
    }
    final base = '$displayName payment request: £$amountFormatted. Pay here: ';
    final suffix = ' — expires in 10 minutes.';
    return '$base$url$suffix';
  }

  Future<void> _performCheckStatusFor(
    _RecentLinkEntry entry, {
    required int listIndex,
  }) async {
    if (_statusInFlightFor.contains(listIndex)) return;
    setState(() => _statusInFlightFor.add(listIndex));
    final service = PayByLinkService();
    try {
      final status = await service.checkStatus(entry.token);
      DateTime? paidAt = status.paidAt;
      _updateRecentStatus(listIndex, entry.copyWith(status: status.status));
      if (_lastGenerated != null && _lastGenerated!.token == entry.token) {
        setState(() {
          _lastGenerated = _lastGenerated!.copyWith(
            status: status.status,
            paidAt: paidAt ?? _lastGenerated!.paidAt,
          );
        });
      }
      if (!mounted) return;
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              _statusPillFor(
                status: status.status,
                amountCents: status.amount,
                amountFormatted: status.amountFormatted,
                remainingSeconds: status.remainingSeconds,
                paidAt: paidAt,
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _infoRow('Reference', '#${entry.orderId}'),
              _infoRow('Amount', '£${status.amountFormatted}'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } on PayByLinkException catch (e) {
      if (mounted) {
        _showError(
          'Check status failed: '
          '${e.apiMessage.isNotEmpty ? e.apiMessage : 'HTTP ${e.statusCode}'}',
        );
      }
    } catch (e) {
      if (mounted) {
        _showError('Check status failed: ${_pblSub(e.toString(), 160)}');
      }
    } finally {
      if (mounted) {
        setState(() => _statusInFlightFor.remove(listIndex));
      }
    }
  }

  Future<void> _performCancelFor(
    _RecentLinkEntry entry, {
    required int listIndex,
  }) async {
    if (_cancelInFlightFor.contains(listIndex)) return;
    setState(() => _cancelInFlightFor.add(listIndex));
    final service = PayByLinkService();
    try {
      await service.cancelLink(entry.token);
      final updated = entry.copyWith(status: 'expired');
      _updateRecentStatus(listIndex, updated);
      if (_lastGenerated != null && _lastGenerated!.token == entry.token) {
        setState(() {
          _lastGenerated = _lastGenerated!.copyWith(status: 'expired');
        });
      }
      if (mounted) {
        await _showCancelSuccessPopup(updated);
      }
    } on PayByLinkException catch (e) {
      if (mounted) {
        _showError(
          'Cancel failed: '
          '${e.apiMessage.isNotEmpty ? e.apiMessage : 'HTTP ${e.statusCode} ${_pblSub(e.bodySnippet, 120)}'}',
        );
      }
    } catch (e) {
      if (mounted) {
        _showError('Cancel failed: ${_pblSub(e.toString(), 160)}');
      }
    } finally {
      if (mounted) setState(() => _cancelInFlightFor.remove(listIndex));
    }
  }

  void _updateRecentStatus(int index, _RecentLinkEntry updated) {
    if (index < 0 || index >= _recent.length) return;
    setState(() {
      _recent[index] = updated;
    });
    unawaited(_persistRecent());
  }

  @override
  Widget build(BuildContext context) {
    final canSubmit =
        _amountInCents > 0 &&
        (_amountInCents ~/ 100) <= _maxAmountGbp &&
        !_isGenerating;
    return Scaffold(
      appBar: AppBar(
        title: GradientText(
          'Pay By Link',
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Recent links',
            onPressed: _openRecentLinksSheet,
            icon: const Icon(Icons.list_rounded, size: 26),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: GradientBackground(
        child: SafeArea(
          child: AbsorbPointer(
            absorbing: _isGenerating,
            child: Opacity(
              opacity: _isGenerating ? 0.7 : 1.0,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 4),
                    Expanded(
                      flex: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 20,
                        ),
                        decoration: BoxDecoration(
                          gradient: AppGradients.cardSurfaceGradient,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: AppColors.primaryPurpleDark.withOpacity(0.5),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.primaryPurple.withOpacity(0.2),
                              blurRadius: 22,
                              offset: const Offset(0, 9),
                            ),
                            BoxShadow(
                              color: Colors.black.withOpacity(0.26),
                              blurRadius: 14,
                              offset: const Offset(0, 5),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Text(
                              'Amount (GBP)',
                              style: TextStyle(
                                color: AppColors.textMuted,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.5,
                              ),
                            ),
                            const SizedBox(height: 12),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text(
                                    '£',
                                    style: TextStyle(
                                      fontSize: 44,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  GradientText(
                                    _formattedAmount,
                                    style: const TextStyle(
                                      fontSize: 64,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.8,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Expanded(flex: 19, child: _buildKeypad()),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 56,
                      child: GradientElevatedButton(
                        onPressed: canSubmit ? _generateAndShow : null,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.link_rounded,
                              color: Colors.white,
                              size: 22,
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                _isGenerating
                                    ? 'Generating link…'
                                    : 'Pay By Link',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openRecentLinksSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return DraggableScrollableSheet(
          minChildSize: 0.35,
          initialChildSize: 0.72,
          maxChildSize: 0.92,
          builder: (ctx, scrollCtrl) {
            return Container(
              decoration: const BoxDecoration(
                color: Color(0xFF0D0B1E),
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 52,
                          height: 5,
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.16),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Icon(
                            Icons.list_rounded,
                            color: AppColors.textMuted,
                            size: 22,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Recent links',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                                fontSize: 17,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.08),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${_recent.length}',
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: const Icon(
                              Icons.close_rounded,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: _recent.isEmpty
                            ? Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.link_off_outlined,
                                      color: Colors.white.withOpacity(0.35),
                                      size: 46,
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      'No recent links yet.\nGenerate a Pay By Link to see it here.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: Colors.white.withOpacity(0.55),
                                        fontSize: 13.5,
                                        height: 1.4,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : ListView.separated(
                                controller: scrollCtrl,
                                padding: const EdgeInsets.only(bottom: 18),
                                itemCount: _recent.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 10),
                                itemBuilder: (listCtx, i) {
                                  final r = _recent[i];
                                  final pending = r.status == 'pending';
                                  final statusBusy = _statusInFlightFor
                                      .contains(i);
                                  final cancelBusy = _cancelInFlightFor
                                      .contains(i);
                                  return Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 12,
                                    ),
                                    decoration: BoxDecoration(
                                      gradient:
                                          AppGradients.cardSurfaceGradient,
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(
                                        color: AppColors.borderPurple,
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                '#${r.orderId}',
                                                style: const TextStyle(
                                                  color: AppColors.textPrimary,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                            ),
                                            _statusPillFor(
                                              status: r.status,
                                              amountCents: r.amountCents,
                                              amountFormatted:
                                                  r.amountFormatted,
                                              remainingSeconds:
                                                  _remainingSecondsFromExpiry(
                                                    r.expiresAt,
                                                    0,
                                                  ),
                                              paidAt: null,
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                '£${r.amountFormatted}',
                                                style: const TextStyle(
                                                  color:
                                                      AppColors.textSecondary,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                            Text(
                                              _formatRowTime(r.createdAt),
                                              style: const TextStyle(
                                                color: AppColors.textMuted,
                                                fontSize: 11.5,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          r.paymentUrl,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: AppColors.textDim,
                                            fontSize: 12,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Wrap(
                                          runSpacing: 6,
                                          spacing: 8,
                                          children: [
                                            _RowChip(
                                              onTap: statusBusy
                                                  ? null
                                                  : () =>
                                                        _performCheckStatusFor(
                                                          r,
                                                          listIndex: i,
                                                        ),
                                              child: statusBusy
                                                  ? const SizedBox(
                                                      height: 14,
                                                      width: 14,
                                                      child: CircularProgressIndicator.adaptive(
                                                        strokeWidth: 2,
                                                        valueColor:
                                                            AlwaysStoppedAnimation(
                                                              AppColors
                                                                  .textSecondary,
                                                            ),
                                                      ),
                                                    )
                                                  : const Text('Check Status'),
                                            ),
                                            _RowChip(
                                              onTap: (pending && !cancelBusy)
                                                  ? () => _performCancelFor(
                                                      r,
                                                      listIndex: i,
                                                    )
                                                  : null,
                                              child: cancelBusy
                                                  ? const SizedBox(
                                                      height: 14,
                                                      width: 14,
                                                      child: CircularProgressIndicator.adaptive(
                                                        strokeWidth: 2,
                                                        valueColor:
                                                            AlwaysStoppedAnimation(
                                                              AppColors
                                                                  .textSecondary,
                                                            ),
                                                      ),
                                                    )
                                                  : const Text('Cancel Link'),
                                            ),
                                            _RowChip(
                                              onTap: () => _copyToClipboard(
                                                r.paymentUrl,
                                              ),
                                              child: const Text('Copy'),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  String _formatRowTime(DateTime d) {
    final l = d.toLocal();
    return '${l.day.toString().padLeft(2, '0')}/${l.month.toString().padLeft(2, '0')}/${l.year} ${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }

  Widget _buildKeypad() {
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final availH = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : 360.0;
        final gapsCount = 3;
        const gap = 12.0;
        final totalGaps = gapsCount * gap;
        final rowH = (availH - totalGaps) / 4.0;
        final keyH = rowH > 0 ? rowH : 72.0;
        return Column(
          children: [
            SizedBox(
              height: keyH,
              child: _kpadRow(
                ['1', '2', '3'],
                [() => _addDigit(1), () => _addDigit(2), () => _addDigit(3)],
                keyH,
              ),
            ),
            const SizedBox(height: gap),
            SizedBox(
              height: keyH,
              child: _kpadRow(
                ['4', '5', '6'],
                [() => _addDigit(4), () => _addDigit(5), () => _addDigit(6)],
                keyH,
              ),
            ),
            const SizedBox(height: gap),
            SizedBox(
              height: keyH,
              child: _kpadRow(
                ['7', '8', '9'],
                [() => _addDigit(7), () => _addDigit(8), () => _addDigit(9)],
                keyH,
              ),
            ),
            const SizedBox(height: gap),
            SizedBox(
              height: keyH,
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: keyH,
                      child: _KeypadBox(
                        keyHeight: keyH,
                        label: 'C',
                        onTap: _clear,
                        foregroundColor: AppColors.dangerRed,
                        backgroundColor: AppColors.dangerRed.withOpacity(0.15),
                        borderColor: AppColors.dangerRed.withOpacity(0.3),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: keyH,
                      child: _KeypadBox(
                        keyHeight: keyH,
                        label: '0',
                        onTap: () => _addDigit(0),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: keyH,
                      child: _KeypadBox.icon(
                        keyHeight: keyH,
                        icon: Icons.backspace_outlined,
                        onTap: _backspace,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _kpadRow(List<String> labels, List<VoidCallback> taps, double keyH) {
    return Row(
      children: List.generate(3, (i) {
        return Expanded(
          child: Padding(
            padding: EdgeInsets.only(
              left: i == 0 ? 0 : 6,
              right: i == 2 ? 0 : 6,
            ),
            child: SizedBox(
              height: keyH,
              child: _KeypadBox(
                keyHeight: keyH,
                label: labels[i],
                onTap: taps[i],
              ),
            ),
          ),
        );
      }),
    );
  }
}

class _KeypadBox extends StatelessWidget {
  final String? label;
  final IconData? icon;
  final VoidCallback? onTap;
  final Color foregroundColor;
  final Color backgroundColor;
  final Color? borderColor;
  final double keyHeight;

  const _KeypadBox({
    Key? key,
    this.label,
    this.icon,
    required this.onTap,
    required this.keyHeight,
    this.foregroundColor = AppColors.textPrimary,
    this.backgroundColor = AppColors.keypadLight,
    this.borderColor,
  }) : assert(label != null || icon != null),
       super(key: key);

  factory _KeypadBox.icon({
    Key? key,
    required IconData icon,
    required VoidCallback? onTap,
    required double keyHeight,
  }) => _KeypadBox(
    key: key,
    icon: icon,
    onTap: onTap,
    keyHeight: keyHeight,
    foregroundColor: AppColors.textPrimary,
  );

  @override
  Widget build(BuildContext context) {
    final border = borderColor ?? AppColors.borderPurple.withOpacity(0.4);
    return SizedBox(
      height: keyHeight <= 0 ? 72 : keyHeight,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [backgroundColor, AppColors.keypadAlt],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: border, width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.22),
              blurRadius: 7,
              offset: const Offset(0, 3),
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
                      style: TextStyle(
                        color: foregroundColor,
                        fontSize: 28,
                        fontWeight: FontWeight.w900,
                      ),
                    )
                  : Icon(icon, color: foregroundColor, size: 28),
            ),
          ),
        ),
      ),
    );
  }
}

class _UrlBox extends StatelessWidget {
  final String url;
  const _UrlBox({Key? key, required this.url}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceCardAlt,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderPurple),
      ),
      child: Row(
        children: [
          const Icon(Icons.link_outlined, color: AppColors.primaryPurple),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              url,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _CountdownChip extends StatefulWidget {
  final DateTime? expiresAt;
  final int initialSeconds;
  const _CountdownChip({Key? key, this.expiresAt, required this.initialSeconds})
    : super(key: key);

  @override
  State<_CountdownChip> createState() => _CountdownChipState();
}

class _CountdownChipState extends State<_CountdownChip> {
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    int remaining;
    if (widget.expiresAt == null) {
      remaining = widget.initialSeconds;
    } else {
      remaining = widget.expiresAt!.difference(DateTime.now()).inSeconds;
    }
    if (remaining < 0) remaining = 0;
    final mm = (remaining ~/ 60).toString().padLeft(2, '0');
    final ss = (remaining % 60).toString().padLeft(2, '0');
    final expired = remaining <= 0;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: (expired ? AppColors.dangerRed : AppColors.infoBlue)
                  .withOpacity(0.18),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: (expired ? AppColors.dangerRed : AppColors.infoBlue)
                    .withOpacity(0.4),
              ),
            ),
            child: Text(
              'Expires in $mm:$ss',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: expired ? AppColors.dangerRed : AppColors.infoBlue,
                fontSize: 12.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RowChip extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  const _RowChip({Key? key, required this.child, required this.onTap})
    : super(key: key);

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: disabled
                ? AppColors.surfaceCard.withOpacity(0.4)
                : AppColors.surfaceCardAlt,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: disabled
                  ? AppColors.borderPurple.withOpacity(0.3)
                  : AppColors.borderPurple,
            ),
          ),
          child: DefaultTextStyle(
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: disabled ? AppColors.textDim : AppColors.textSecondary,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _RecentLinkEntry {
  final String token;
  final String paymentUrl;
  final int amountCents;
  final String amountFormatted;
  final String currency;
  final String orderId;
  final String merchantName;
  final DateTime createdAt;
  final DateTime? expiresAt;
  final String status;

  const _RecentLinkEntry({
    required this.token,
    required this.paymentUrl,
    required this.amountCents,
    required this.amountFormatted,
    required this.currency,
    required this.orderId,
    required this.merchantName,
    required this.createdAt,
    required this.expiresAt,
    required this.status,
  });

  factory _RecentLinkEntry.fromJson(Map<String, dynamic> j) {
    DateTime? exp;
    try {
      final s = j['expiresAtIso'] as String?;
      if (s != null) exp = DateTime.parse(s);
    } catch (_) {}
    DateTime? ca;
    try {
      final s = j['createdAtIso'] as String?;
      if (s != null) ca = DateTime.parse(s);
    } catch (_) {}
    ca ??= DateTime.now();
    return _RecentLinkEntry(
      token: (j['token'] as String?)?.trim() ?? '',
      paymentUrl: (j['paymentUrl'] as String?)?.trim() ?? '',
      amountCents: (j['amountCents'] as num?)?.toInt() ?? 0,
      amountFormatted: (j['amountFormatted'] as String?)?.trim() ?? '0.00',
      currency: (j['currency'] as String?)?.trim() ?? 'GBP',
      orderId: (j['orderId'] as String?)?.trim() ?? '',
      merchantName: (j['merchantName'] as String?)?.trim() ?? '',
      createdAt: ca,
      expiresAt: exp,
      status: (j['status'] as String?)?.trim() ?? 'pending',
    );
  }

  Map<String, dynamic> toJson() => {
    'token': token,
    'paymentUrl': paymentUrl,
    'amountCents': amountCents,
    'amountFormatted': amountFormatted,
    'currency': currency,
    'orderId': orderId,
    'merchantName': merchantName,
    'createdAtIso': createdAt.toUtc().toIso8601String(),
    'expiresAtIso': expiresAt?.toUtc().toIso8601String(),
    'status': status,
  };

  _RecentLinkEntry copyWith({
    String? token,
    String? paymentUrl,
    int? amountCents,
    String? amountFormatted,
    String? currency,
    String? orderId,
    String? merchantName,
    DateTime? createdAt,
    DateTime? expiresAt,
    String? status,
  }) => _RecentLinkEntry(
    token: token ?? this.token,
    paymentUrl: paymentUrl ?? this.paymentUrl,
    amountCents: amountCents ?? this.amountCents,
    amountFormatted: amountFormatted ?? this.amountFormatted,
    currency: currency ?? this.currency,
    orderId: orderId ?? this.orderId,
    merchantName: merchantName ?? this.merchantName,
    createdAt: createdAt ?? this.createdAt,
    expiresAt: expiresAt ?? this.expiresAt,
    status: status ?? this.status,
  );
}
