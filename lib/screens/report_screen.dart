import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard_screen.dart';
import '../main.dart';
import '../services/joopay_auth_service.dart';

class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key});

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

enum _ReportDatePreset { today, yesterday, custom }

class _ReportScreenState extends State<ReportScreen> {
  static const String _ryftApiKey =
      'sk_ZB+BsSsD4jo4wiZZ+mvvFvVzVMeFTN7/ZnoS2ozUzZTbvnvsPaO4jAnnNVcAofWB';
  static const String _hardcodedAccountId =
      'ac_c8ed2d76-8390-447f-9880-8daa9f8c6f6a';
  static const String _hardcodedTerminalId = 'tml_01M1B3Z0B7GT3J8WY7QXYZEMVD';
  static const String _apiBaseUrl = 'https://api.ryftpay.com/v1';
  static const int _pageLimit = 50;
  static const int _maxLoaded = 200;

  final List<_PaymentSessionItem> _transactions = [];
  bool _isLoading = true;
  String? _error;
  String _currency = 'GBP';
  String _ryftAccountId = _hardcodedAccountId;
  String? _ryftTerminalId;

  _ReportDatePreset _preset = _ReportDatePreset.today;
  DateTime? _customStartDate;
  DateTime? _customEndDate;

  int _totalCapturedCents = 0;
  int _totalRefundedCents = 0;
  int _netCapturedCents = 0;
  int _totalCount = 0;
  int _capturedCount = 0;
  int _pendingCount = 0;
  int _refundedCount = 0;
  int _failedCount = 0;

  Map<String, int> _amountByStatus = <String, int>{};

  Map<String, String> get _headers => {
    'Authorization': _ryftApiKey,
    'Account': _ryftAccountId.trim().isEmpty
        ? _hardcodedAccountId
        : _ryftAccountId.trim(),
    'Accept': 'application/json',
  };

  static DateTime _startOfDay(DateTime date) =>
      DateTime(date.year, date.month, date.day, 0, 0, 0, 0, 0);

  static DateTime _endOfDay(DateTime date) =>
      DateTime(date.year, date.month, date.day, 23, 59, 59, 999, 999);

  static String _formatDate(DateTime date) {
    const months = <int, String>{
      1: 'Jan',
      2: 'Feb',
      3: 'Mar',
      4: 'Apr',
      5: 'May',
      6: 'Jun',
      7: 'Jul',
      8: 'Aug',
      9: 'Sep',
      10: 'Oct',
      11: 'Nov',
      12: 'Dec',
    };
    return '${date.day.toString().padLeft(2, '0')} ${months[date.month]} ${date.year}';
  }

  (int startTimestamp, int endTimestamp) _computeTimestamps() {
    final now = DateTime.now();
    switch (_preset) {
      case _ReportDatePreset.today:
        final start = _startOfDay(now);
        return (
          start.millisecondsSinceEpoch ~/ 1000,
          now.millisecondsSinceEpoch ~/ 1000,
        );
      case _ReportDatePreset.yesterday:
        final yesterday = now.subtract(const Duration(days: 1));
        final start = _startOfDay(yesterday);
        final end = _endOfDay(yesterday);
        return (
          start.millisecondsSinceEpoch ~/ 1000,
          end.millisecondsSinceEpoch ~/ 1000,
        );
      case _ReportDatePreset.custom:
        final s = _customStartDate ?? now;
        final e = _customEndDate ?? now;
        final start = _startOfDay(s);
        final end = _endOfDay(e.isBefore(start) ? s : e);
        return (
          start.millisecondsSinceEpoch ~/ 1000,
          end.millisecondsSinceEpoch ~/ 1000,
        );
    }
  }

  String _rangeLabel() {
    final ts = _computeTimestamps();
    final start = DateTime.fromMillisecondsSinceEpoch(ts.$1 * 1000);
    final end = DateTime.fromMillisecondsSinceEpoch(ts.$2 * 1000);
    switch (_preset) {
      case _ReportDatePreset.today:
        return 'Today  ·  ${_formatDate(start)}';
      case _ReportDatePreset.yesterday:
        return 'Yesterday  ·  ${_formatDate(start)}';
      case _ReportDatePreset.custom:
        if (_customStartDate == null || _customEndDate == null) {
          return 'Custom  ·  ${_formatDate(start)}';
        }
        final sameDay = DateUtils.isSameDay(start, end);
        if (sameDay) return 'Custom  ·  ${_formatDate(start)}';
        return 'Custom  ·  ${_formatDate(start)} → ${_formatDate(end)}';
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_applyStoredSessionThenLoad());
  }

  Future<void> _applyStoredSessionThenLoad() async {
    try {
      final session = await JoopayAuthService.loadSession();
      if (mounted && session != null) {
        final accountId = session.joopayAccountId.trim();
        final terminalId = session.selectedTerminalId.trim().isEmpty
            ? (session.terminals.isNotEmpty
                  ? session.terminals.first.id.trim()
                  : '')
            : session.selectedTerminalId.trim();
        setState(() {
          if (accountId.isNotEmpty) _ryftAccountId = accountId;
          if (terminalId.isNotEmpty) _ryftTerminalId = terminalId;
        });
      }
    } catch (e) {
      debugPrint('[REPORT] Failed to apply joopay session: $e');
    }
    if (!mounted) return;
    await _loadReport();
  }

  Future<void> _loadReport() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final range = _computeTimestamps();
      final startTs = range.$1;
      final endTs = range.$2;
      String? paginationToken;
      final List<_PaymentSessionItem> loaded = [];

      do {
        final query = <String, String>{
          'startTimestamp': '$startTs',
          'endTimestamp': '$endTs',
          'limit': '$_pageLimit',
          'ascending': 'false',
          if (paginationToken != null && paginationToken.isNotEmpty)
            'startsAfter': paginationToken,
        };

        final uri = Uri.parse(
          '$_apiBaseUrl/payment-sessions',
        ).replace(queryParameters: query);
        debugPrint('[REPORT] Load transactions: $uri');

        final response = await http.get(uri, headers: _headers);
        debugPrint(
          '[REPORT] Load transactions response: status=${response.statusCode}',
        );

        final dynamic body = response.body.isEmpty
            ? null
            : jsonDecode(response.body);

        if (response.statusCode < 200 || response.statusCode >= 300) {
          final dynamic message = body is Map<String, dynamic>
              ? (body['errorMessage'] ??
                    body['message'] ??
                    'Failed to load report.')
              : 'Failed to load report.';
          throw Exception(message.toString());
        }

        final map = body is Map<String, dynamic> ? body : <String, dynamic>{};
        final items = (map['items'] as List? ?? [])
            .map((e) => _PaymentSessionItem.fromJson(e as Map<String, dynamic>))
            .toList();
        loaded.addAll(items);
        paginationToken = map['paginationToken']?.toString();
      } while (paginationToken != null &&
          paginationToken.isNotEmpty &&
          loaded.length < _maxLoaded);

      if (!mounted) return;

      int capturedCents = 0;
      int refundedCents = 0;
      int capturedCount = 0;
      int pendingCount = 0;
      int refundedCount = 0;
      int failedCount = 0;
      String currency = 'GBP';
      final Map<String, int> byStatus = <String, int>{};

      for (final item in loaded) {
        if (currency == 'GBP' && item.currency.isNotEmpty) {
          currency = item.currency;
        }
        final amount = item.amount;
        final refundedAmt = item.refundedAmount;
        final bool fullyRefunded = amount > 0 && refundedAmt >= amount;
        final bool partiallyRefunded = !fullyRefunded && refundedAmt > 0;
        final bool isCaptured =
            partiallyRefunded ||
            <String>{'Captured', 'Approved', 'Succeeded'}.contains(item.status);
        if (isCaptured) {
          capturedCents += amount;
          capturedCount++;
        }
        if (fullyRefunded || partiallyRefunded) {
          refundedCount++;
          final label = fullyRefunded ? 'Refunded' : 'Partially Refunded';
          byStatus.update(label, (v) => v + amount, ifAbsent: () => amount);
          refundedCents += refundedAmt;
          continue;
        }
        switch (item.status) {
          case 'Captured':
          case 'Approved':
          case 'Succeeded':
            byStatus.update(
              'Captured',
              (v) => v + amount,
              ifAbsent: () => amount,
            );
            break;
          case 'Refunded':
          case 'Partially Refunded':
          case 'PartiallyRefunded':
            refundedCount++;
            byStatus.update(
              'Refunded',
              (v) => v + amount,
              ifAbsent: () => amount,
            );
            break;
          case 'Failed':
          case 'Cancelled':
          case 'Expired':
          case 'Voided':
          case 'VoidedPending':
            failedCount++;
            byStatus.update(
              'Failed/Voided',
              (v) => v + amount,
              ifAbsent: () => amount,
            );
            break;
          case 'PendingPayment':
          case 'PendingAction':
          case 'AwaitingCapture':
          case 'Pending':
          case 'InProgress':
          case 'AwaitingNextAction':
            pendingCount++;
            byStatus.update(
              'Pending',
              (v) => v + amount,
              ifAbsent: () => amount,
            );
            break;
          default:
            byStatus.update(
              item.status,
              (v) => v + amount,
              ifAbsent: () => amount,
            );
        }
      }

      final net = capturedCents - refundedCents;

      setState(() {
        _transactions
          ..clear()
          ..addAll(loaded);
        _currency = currency;
        _totalCapturedCents = capturedCents;
        _totalRefundedCents = refundedCents;
        _netCapturedCents = net;
        _capturedCount = capturedCount;
        _pendingCount = pendingCount;
        _refundedCount = refundedCount;
        _failedCount = failedCount;
        _totalCount = loaded.length;
        _amountByStatus = byStatus;
      });
    } catch (error) {
      debugPrint('[REPORT] Load error: $error');
      if (!mounted) return;
      setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  String _formatAmount(int amount) {
    final major = amount ~/ 100;
    final minor = amount % 100;
    return '$_currency $major.${minor.toString().padLeft(2, '0')}';
  }

  String _formatTimestamp(int? epochSeconds) {
    if (epochSeconds == null || epochSeconds <= 0) return 'Unknown';
    final date = DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000);
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'Captured':
      case 'Approved':
      case 'Succeeded':
        return AppColors.successGreen;
      case 'Refunded':
      case 'Partially Refunded':
      case 'PartiallyRefunded':
        return AppColors.infoBlue;
      case 'Voided':
      case 'VoidedPending':
        return Colors.deepPurpleAccent;
      case 'Failed':
      case 'Cancelled':
      case 'Expired':
        return AppColors.dangerRed;
      default:
        return AppColors.warningYellow;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const GradientText(
          'Reports',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
      ),
      body: GradientBackground(
        child: _isLoading
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 34,
                      height: 34,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: AppColors.primaryPurple,
                      ),
                    ),
                    const SizedBox(height: 14),
                    const GradientText(
                      'Generating report…',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              )
            : RefreshIndicator(
                color: AppColors.primaryPurple,
                onRefresh: _loadReport,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                AppColors.dangerRed.withOpacity(0.15),
                                AppColors.dangerRed.withOpacity(0.08),
                              ],
                            ),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AppColors.dangerRed.withOpacity(0.35),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.error_outline,
                                color: AppColors.dangerRed,
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _error!,
                                  style: const TextStyle(
                                    color: AppColors.dangerRed,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    _DateRangeFilters(
                      preset: _preset,
                      customStartDate: _customStartDate,
                      customEndDate: _customEndDate,
                      rangeLabel: _rangeLabel(),
                      onSelectPreset: (preset) async {
                        if (preset == _ReportDatePreset.custom) {
                          final now = DateTime.now();
                          final first = DateTime(now.year - 1);
                          final last = DateTime(now.year + 1, 12, 31);
                          final initialStart =
                              _customStartDate ??
                              now.subtract(const Duration(days: 7));
                          final initialEnd = _customEndDate ?? now;
                          final picked = await showDateRangePicker(
                            context: context,
                            firstDate: first,
                            lastDate: last,
                            initialDateRange: DateTimeRange(
                              start: initialStart,
                              end: initialEnd.isBefore(initialStart)
                                  ? initialStart
                                  : initialEnd,
                            ),
                            helpText: 'Select Report Dates',
                            fieldStartHintText: 'Start Date',
                            fieldEndHintText: 'End Date',
                          );
                          if (picked != null) {
                            setState(() {
                              _preset = preset;
                              _customStartDate = picked.start;
                              _customEndDate = picked.end;
                            });
                            await _loadReport();
                          }
                          return;
                        }
                        setState(() {
                          _preset = preset;
                        });
                        await _loadReport();
                      },
                    ),
                    const SizedBox(height: 16),
                    _StatGrid(
                      currency: _currency,
                      netCapturedCents: _netCapturedCents,
                      totalRefundedCents: _totalRefundedCents,
                      pendingCount: _pendingCount,
                      totalCount: _totalCount,
                      capturedCount: _capturedCount,
                      refundedCount: _refundedCount,
                      failedCount: _failedCount,
                    ),
                    const SizedBox(height: 18),
                    _StatusBreakdownCard(
                      currency: _currency,
                      amountByStatus: _amountByStatus,
                      totalCapturedCents: _totalCapturedCents,
                      statusColor: _statusColor,
                      formatAmount: _formatAmount,
                    ),
                    const SizedBox(height: 18),
                    _RecentTransactionsCard(
                      transactions: _transactions,
                      statusColor: _statusColor,
                      formatAmount: _formatAmount,
                      formatTimestamp: _formatTimestamp,
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _StatGrid extends StatelessWidget {
  final String currency;
  final int netCapturedCents;
  final int totalRefundedCents;
  final int pendingCount;
  final int totalCount;
  final int capturedCount;
  final int refundedCount;
  final int failedCount;

  const _StatGrid({
    required this.currency,
    required this.netCapturedCents,
    required this.totalRefundedCents,
    required this.pendingCount,
    required this.totalCount,
    required this.capturedCount,
    required this.refundedCount,
    required this.failedCount,
  });

  String _fmt(int amount) {
    final major = amount ~/ 100;
    final minor = amount % 100;
    return '$currency $major.${minor.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final cards = <_StatCard>[
      _StatCard(
        label: 'Net Captured',
        value: _fmt(netCapturedCents),
        subtitle: 'Captured less refunds',
        icon: Icons.payments_outlined,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0EA572), Color(0xFF0A6649)],
        ),
        accent: const Color(0xFFFFFFFF),
      ),
      _StatCard(
        label: 'Total Refunded',
        value: _fmt(totalRefundedCents),
        subtitle: '$refundedCount refunded items',
        icon: Icons.undo,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFD97706), Color(0xFF9A3412)],
        ),
        accent: const Color(0xFFFFFFFF),
      ),
      _StatCard(
        label: 'Pending Count',
        value: '$pendingCount',
        subtitle: 'awaiting terminal/action',
        icon: Icons.pending_outlined,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFF59E0B), Color(0xFFB45309)],
        ),
        accent: const Color(0xFFFFFFFF),
      ),
      _StatCard(
        label: 'Total Transactions',
        value: '$totalCount',
        subtitle: 'Captured $capturedCount · Failed $failedCount',
        icon: Icons.receipt_long_outlined,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.primaryPurple, Color(0xFF6D28D9)],
        ),
        accent: const Color(0xFFFFFFFF),
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final useWide = width > 560;
        if (useWide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (int i = 0; i < cards.length; i++) ...[
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: i == 0 ? 0 : 6,
                      right: i == cards.length - 1 ? 0 : 6,
                    ),
                    child: cards[i],
                  ),
                ),
              ],
            ],
          );
        }
        return Column(
          children: [
            Row(
              children: [
                Expanded(child: cards[0]),
                const SizedBox(width: 12),
                Expanded(child: cards[1]),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: cards[2]),
                const SizedBox(width: 12),
                Expanded(child: cards[3]),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final String subtitle;
  final IconData icon;
  final Gradient gradient;
  final Color accent;

  const _StatCard({
    required this.label,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.gradient,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      decoration: BoxDecoration(
        gradient: gradient,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.22),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: accent.withOpacity(0.95), size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: accent.withOpacity(0.88),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: TextStyle(
              color: accent,
              fontSize: 22,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.4,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: TextStyle(
              color: accent.withOpacity(0.82),
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _StatusBreakdownCard extends StatelessWidget {
  final String currency;
  final Map<String, int> amountByStatus;
  final int totalCapturedCents;
  final Color Function(String status) statusColor;
  final String Function(int amount) formatAmount;

  const _StatusBreakdownCard({
    required this.currency,
    required this.amountByStatus,
    required this.totalCapturedCents,
    required this.statusColor,
    required this.formatAmount,
  });

  @override
  Widget build(BuildContext context) {
    final entries = amountByStatus.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final total = entries.isEmpty
        ? 1
        : entries.fold<int>(0, (sum, e) => sum + e.value);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: AppGradients.cardSurfaceGradient,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borderPurple),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.2),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.pie_chart_outline,
                color: AppColors.primaryPurple,
                size: 18,
              ),
              const SizedBox(width: 8),
              const GradientText(
                'Status Breakdown',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              ),
              const Spacer(),
              Text(
                'Captured total ${formatAmount(totalCapturedCents)}',
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: entries.isEmpty
                ? Container(
                    height: 14,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Color(0xFFE5E7EB), Color(0xFF9CA3AF)],
                      ),
                    ),
                  )
                : Row(
                    children: entries.map((e) {
                      final ratio = total == 0 ? 0.0 : e.value / total;
                      return Expanded(
                        flex: (ratio * 1000).round().clamp(1, 10000),
                        child: Container(height: 14, color: statusColor(e.key)),
                      );
                    }).toList(),
                  ),
          ),
          const SizedBox(height: 14),
          if (entries.isEmpty)
            const Text(
              'No data yet to show a status breakdown.',
              style: TextStyle(
                color: AppColors.textMuted,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            )
          else
            ...entries.map((e) {
              final ratio = total == 0 ? 0.0 : e.value / total;
              final percent = (ratio * 100).toStringAsFixed(1);
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: statusColor(e.key),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: Colors.black.withOpacity(0.08),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: Text(
                        e.key,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: Text(
                        formatAmount(e.value),
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 52,
                      child: Text(
                        '$percent%',
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _RecentTransactionsCard extends StatelessWidget {
  final List<_PaymentSessionItem> transactions;
  final Color Function(String status) statusColor;
  final String Function(int amount) formatAmount;
  final String Function(int? epochSeconds) formatTimestamp;

  const _RecentTransactionsCard({
    required this.transactions,
    required this.statusColor,
    required this.formatAmount,
    required this.formatTimestamp,
  });

  @override
  Widget build(BuildContext context) {
    final recent = transactions.take(5).toList();
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: AppGradients.cardSurfaceGradient,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borderPurple),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.2),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.list_alt_outlined,
                color: AppColors.primaryPurple,
                size: 18,
              ),
              const SizedBox(width: 8),
              const GradientText(
                'Recent Transactions',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              ),
              const Spacer(),
              Text(
                'showing last ${recent.length}',
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (recent.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 30),
              child: Center(
                child: Text(
                  'No recent transactions yet.',
                  style: TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            )
          else
            ...List.generate(recent.length, (idx) {
              final item = recent[idx];
              final color = statusColor(item.status);
              final refunded = item.refundedAmount;
              return Padding(
                padding: EdgeInsets.only(
                  bottom: idx == recent.length - 1 ? 0 : 10,
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.03),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white.withOpacity(0.05)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    formatAmount(item.amount),
                                    style: const TextStyle(
                                      color: AppColors.textPrimary,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ),
                                if (refunded > 0) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppColors.infoBlue.withOpacity(
                                        0.12,
                                      ),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: AppColors.infoBlue.withOpacity(
                                          0.35,
                                        ),
                                      ),
                                    ),
                                    child: Text(
                                      'refunded ${formatAmount(refunded)}',
                                      style: const TextStyle(
                                        color: AppColors.infoBlue,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              formatTimestamp(item.createdTimestamp),
                              style: const TextStyle(
                                color: AppColors.textMuted,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            if ((item.cardLast4 ?? '').isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  '•••• ${item.cardLast4} · ${(item.cardScheme ?? '').toUpperCase()}',
                                  style: const TextStyle(
                                    color: AppColors.textSecondary,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: color.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: color.withOpacity(0.35)),
                        ),
                        child: Text(
                          item.status,
                          style: TextStyle(
                            color: color,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _DateRangeFilters extends StatelessWidget {
  final _ReportDatePreset preset;
  final DateTime? customStartDate;
  final DateTime? customEndDate;
  final String rangeLabel;
  final Future<void> Function(_ReportDatePreset preset) onSelectPreset;

  const _DateRangeFilters({
    required this.preset,
    required this.customStartDate,
    required this.customEndDate,
    required this.rangeLabel,
    required this.onSelectPreset,
  });

  @override
  Widget build(BuildContext context) {
    Widget chip({
      required _ReportDatePreset value,
      required String label,
      required IconData icon,
    }) {
      final selected = preset == value;
      return Padding(
        padding: const EdgeInsets.only(right: 8, bottom: 6),
        child: FilterChip(
          avatar: Icon(
            icon,
            size: 16,
            color: selected
                ? Colors.white
                : AppColors.primaryPurple.withOpacity(0.85),
          ),
          label: Text(
            label,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 12.5,
              color: selected ? Colors.white : AppColors.textPrimary,
            ),
          ),
          selected: selected,
          onSelected: (_) => onSelectPreset(value),
          selectedColor: AppColors.primaryPurple,
          backgroundColor: Colors.white.withOpacity(0.04),
          shape: RoundedRectangleBorder(
            side: BorderSide(
              color: selected
                  ? AppColors.primaryPurple
                  : Colors.white.withOpacity(0.12),
              width: 1.3,
            ),
            borderRadius: BorderRadius.circular(24),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        gradient: AppGradients.cardSurfaceGradient,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borderPurple),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.18),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.date_range_outlined,
                color: AppColors.primaryPurple,
                size: 18,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: GradientText(
                  'Report Range',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
                ),
              ),
              Tooltip(
                message: 'Current range',
                child: Text(
                  rangeLabel,
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.start,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              chip(
                value: _ReportDatePreset.today,
                label: 'Today',
                icon: Icons.today_outlined,
              ),
              chip(
                value: _ReportDatePreset.yesterday,
                label: 'Yesterday',
                icon: Icons.event_available_outlined,
              ),
              chip(
                value: _ReportDatePreset.custom,
                label: 'Custom Range',
                icon: Icons.calendar_month_outlined,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PaymentSessionItem {
  final String id;
  final int amount;
  final String currency;
  final String status;
  final String? entryMode;
  final String? customerEmail;
  final int refundedAmount;
  final String? cardScheme;
  final String? cardLast4;
  final int? createdTimestamp;
  final String? terminalId;

  const _PaymentSessionItem({
    required this.id,
    required this.amount,
    required this.currency,
    required this.status,
    required this.entryMode,
    required this.customerEmail,
    required this.refundedAmount,
    required this.cardScheme,
    required this.cardLast4,
    required this.createdTimestamp,
    required this.terminalId,
  });

  factory _PaymentSessionItem.fromJson(Map<String, dynamic> json) {
    final paymentMethod = json['paymentMethod'] as Map<String, dynamic>?;
    final card = paymentMethod?['card'] as Map<String, dynamic>?;
    final inPersonDetail = json['inPersonDetail'] as Map<String, dynamic>?;
    final terminalDetail =
        inPersonDetail?['terminalDetail'] as Map<String, dynamic>?;

    return _PaymentSessionItem(
      id: json['id']?.toString() ?? '',
      amount: (json['amount'] as num?)?.toInt() ?? 0,
      currency: json['currency']?.toString() ?? 'GBP',
      status: json['status']?.toString() ?? 'Unknown',
      entryMode: json['entryMode']?.toString(),
      customerEmail: json['customerEmail']?.toString(),
      refundedAmount: (json['refundedAmount'] as num?)?.toInt() ?? 0,
      cardScheme: card?['scheme']?.toString(),
      cardLast4: card?['last4']?.toString(),
      createdTimestamp: (json['createdTimestamp'] as num?)?.toInt(),
      terminalId: terminalDetail?['id']?.toString(),
    );
  }
}
