import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/pos_auth_api_service.dart';
import '../../../core/services/pos_report_api_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  String _range = 'today'; // today, 7d, 30d, custom
  DateTimeRange? _customRange;
  ReportSummaryResponse? _report;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadReport();
  }

  (DateTime?, DateTime?) _resolveRange() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_range == 'today') {
      // Today is the backend default when start_date & end_date are omitted
      return (null, null);
    } else if (_range == '7d') {
      return (today.subtract(const Duration(days: 6)), today);
    } else if (_range == '30d') {
      return (today.subtract(const Duration(days: 29)), today);
    } else if (_range == 'custom' && _customRange != null) {
      return (
        DateTime(
          _customRange!.start.year,
          _customRange!.start.month,
          _customRange!.start.day,
        ),
        DateTime(
          _customRange!.end.year,
          _customRange!.end.month,
          _customRange!.end.day,
        ),
      );
    }
    return (null, null);
  }

  Future<void> _pickCustomRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      initialDateRange: _customRange ??
          DateTimeRange(
            start: now.subtract(const Duration(days: 10)),
            end: now,
          ),
    );
    if (picked != null) {
      setState(() {
        _customRange = picked;
        _range = 'custom';
      });
      await _loadReport();
    }
  }

  Future<void> _loadReport() async {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz?.id == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });

    final (start, end) = _resolveRange();
    try {
      final remote = await ref.read(authProvider.notifier).runWithFreshToken(
            (token) => ref.read(posReportApiServiceProvider).getSummary(
                  accessToken: token,
                  businessId: biz!.id!,
                  startDate: start,
                  endDate: end,
                ),
          );
      if (!mounted) return;
      setState(() {
        _report = remote;
        _loading = false;
      });
      return;
    } on PosApiException catch (e) {
      if (!e.isNetworkError) {
        if (!mounted) return;
        setState(() {
          _error = e.message;
          _loading = false;
        });
        return;
      }
      debugPrint('[POS-REPORT] Offline fallback: ${e.message}');
    } catch (e) {
      debugPrint('[POS-REPORT] Fallback error: $e');
    }

    // Offline fallback to local SQLite summary
    final now = DateTime.now();
    final startToday = DateTime(now.year, now.month, now.day);
    final localStart = start ?? startToday;
    final localEnd = end != null
        ? DateTime(end.year, end.month, end.day, 23, 59, 59)
        : DateTime(now.year, now.month, now.day, 23, 59, 59);
    final localSummary = await ref.read(posRepositoryProvider).getReportSummary(
          biz!.id!,
          startDate: localStart,
          endDate: localEnd,
        );

    if (!mounted) return;
    setState(() {
      _report = ReportSummaryResponse(summary: localSummary);
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final biz = ref.watch(authProvider).currentBusiness;
    if (biz == null) return const SizedBox.shrink();
    final report = _report;
    final s = report?.summary;
    final sym = (report?.currencySymbol != null &&
            report!.currencySymbol!.isNotEmpty)
        ? report.currencySymbol!
        : biz.currencySymbol;
    final totalSales = report?.totalSales ?? s?.netSales ?? 0.0;
    final tipsTotal = report?.tipsTotal ?? 0.0;
    final avgOrder = report?.averageOrderValue ?? 0.0;
    final breakdown = report?.dailyBreakdown ?? const [];
    final paymentDenom = totalSales > 0
        ? totalSales
        : ((s?.cashTotal ?? 0) + (s?.cardTotal ?? 0));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sales Reports'),
        actions: [
          IconButton(
            tooltip: 'Custom Date Range',
            icon: const Icon(Icons.date_range_rounded),
            onPressed: _pickCustomRange,
          ),
          IconButton(
            tooltip: 'Refresh Report',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loading ? null : _loadReport,
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            color: AppTheme.primaryNavy,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'today', label: Text('Today')),
                    ButtonSegment(value: '7d', label: Text('7 Days')),
                    ButtonSegment(value: '30d', label: Text('30 Days')),
                    ButtonSegment(value: 'custom', label: Text('Custom')),
                  ],
                  selected: {_range},
                  onSelectionChanged: (sel) {
                    final next = sel.first;
                    if (next == 'custom') {
                      _pickCustomRange();
                    } else {
                      setState(() => _range = next);
                      _loadReport();
                    }
                  },
                ),
                if (report?.startDate != null && report!.startDate!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    report.startDate == report.endDate
                        ? 'Period: ${report.startDate}'
                        : 'Period: ${report.startDate} to ${report.endDate ?? ''}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.error_outline_rounded,
                                size: 44,
                                color: AppTheme.dangerRed,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: AppTheme.dangerRed),
                              ),
                              const SizedBox(height: 14),
                              ElevatedButton.icon(
                                onPressed: _loadReport,
                                icon: const Icon(Icons.refresh_rounded),
                                label: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : s == null
                        ? const Center(child: Text('No report data available.'))
                        : RefreshIndicator(
                            onRefresh: _loadReport,
                            child: SingleChildScrollView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.all(16),
                              child: Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 820),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      // Daily Sales Overview
                                      _sectionCard(
                                        title: 'Sales & Tax Summary',
                                        icon: Icons.analytics_outlined,
                                        child: Column(
                                          children: [
                                            _metricRow(
                                              'Total Sales',
                                              Formatters.currency(totalSales, symbol: sym),
                                              highlight: true,
                                            ),
                                            const Divider(),
                                            _metricRow(
                                              'Net Sales',
                                              Formatters.currency(s.netSales, symbol: sym),
                                            ),
                                            _metricRow(
                                              'Discounts',
                                              '-${Formatters.currency(s.totalDiscounts, symbol: sym)}',
                                            ),
                                            _metricRow(
                                              'Tax Collected',
                                              Formatters.currency(s.taxCollected, symbol: sym),
                                            ),
                                            if (tipsTotal > 0)
                                              _metricRow(
                                                'Tips Collected',
                                                Formatters.currency(tipsTotal, symbol: sym),
                                              ),
                                            if (avgOrder > 0)
                                              _metricRow(
                                                'Average Order Value',
                                                Formatters.currency(avgOrder, symbol: sym),
                                              ),
                                            const Divider(),
                                            _metricRow(
                                              'Completed Orders',
                                              '${s.completedOrders}',
                                            ),
                                            if (s.refundedOrders > 0)
                                              _metricRow(
                                                'Refunded Orders',
                                                '${s.refundedOrders}',
                                              ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 14),

                                      // Payment Summary Breakdown
                                      _sectionCard(
                                        title: 'Payment Method Breakdown',
                                        icon: Icons.payments_outlined,
                                        child: Column(
                                          children: [
                                            _paymentBar(
                                              'Cash Payments',
                                              s.cashTotal,
                                              paymentDenom,
                                              AppTheme.accentTeal,
                                              sym,
                                            ),
                                            const SizedBox(height: 12),
                                            _paymentBar(
                                              'Card Payments (JOOPAY)',
                                              s.cardTotal,
                                              paymentDenom,
                                              AppTheme.primaryBlue,
                                              sym,
                                            ),
                                            if (s.splitOrderCount > 0 || s.splitOrderTotal > 0) ...[
                                              const Divider(height: 20),
                                              _metricRow(
                                                s.splitOrderCount > 0
                                                    ? 'Split Payment Orders (${s.splitOrderCount})'
                                                    : 'Split Payments',
                                                Formatters.currency(
                                                  s.splitOrderTotal,
                                                  symbol: sym,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      if (breakdown.isNotEmpty) ...[
                                        const SizedBox(height: 14),
                                        _sectionCard(
                                          title: 'Daily Breakdown',
                                          icon: Icons.calendar_today_rounded,
                                          child: Column(
                                            children: breakdown
                                                .map((day) => ListTile(
                                                      dense: true,
                                                      contentPadding: EdgeInsets.zero,
                                                      title: Text(
                                                        day.date,
                                                        style: const TextStyle(
                                                          fontWeight: FontWeight.w700,
                                                        ),
                                                      ),
                                                      subtitle: Text(
                                                        '${day.totalOrders} order(s) • Cash: ${Formatters.currency(day.cashAmount, symbol: sym)} • Card: ${Formatters.currency(day.cardAmount, symbol: sym)}',
                                                        style: const TextStyle(fontSize: 12),
                                                      ),
                                                      trailing: Text(
                                                        Formatters.currency(
                                                          day.totalSales,
                                                          symbol: sym,
                                                        ),
                                                        style: const TextStyle(
                                                          fontWeight: FontWeight.w800,
                                                          color: AppTheme.textPrimary,
                                                        ),
                                                      ),
                                                    ))
                                                .toList(),
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 14),

                                      // Best-Selling Items
                                      _sectionCard(
                                        title: 'Best-Selling Items',
                                        icon: Icons.star_outline_rounded,
                                        child: s.topItems.isEmpty
                                            ? const Text(
                                                'No item sales recorded in this period.',
                                                style: TextStyle(color: AppTheme.textSecondary),
                                              )
                                            : Column(
                                                children: s.topItems
                                                    .map((item) => ListTile(
                                                          dense: true,
                                                          contentPadding: EdgeInsets.zero,
                                                          title: Text(
                                                            item.itemName,
                                                            style: const TextStyle(
                                                              fontWeight: FontWeight.w600,
                                                            ),
                                                          ),
                                                          subtitle: Text(
                                                            'Qty sold: ${item.quantitySold}',
                                                          ),
                                                          trailing: Text(
                                                            Formatters.currency(
                                                              item.revenue,
                                                              symbol: sym,
                                                            ),
                                                            style: const TextStyle(
                                                              fontWeight: FontWeight.w700,
                                                              color: AppTheme.textPrimary,
                                                            ),
                                                          ),
                                                        ))
                                                    .toList(),
                                              ),
                                      ),
                                      const SizedBox(height: 14),

                                      // Cashier Summary
                                      _sectionCard(
                                        title: 'Sales by Staff / Cashier',
                                        icon: Icons.badge_outlined,
                                        child: s.cashierSales.isEmpty
                                            ? const Text(
                                                'No staff sales recorded in this period.',
                                                style: TextStyle(color: AppTheme.textSecondary),
                                              )
                                            : Column(
                                                children: s.cashierSales
                                                    .map((c) => ListTile(
                                                          dense: true,
                                                          contentPadding: EdgeInsets.zero,
                                                          title: Text(
                                                            c.cashierName,
                                                            style: const TextStyle(
                                                              fontWeight: FontWeight.w600,
                                                            ),
                                                          ),
                                                          subtitle: Text(
                                                            '${c.orderCount} completed order(s)',
                                                          ),
                                                          trailing: Text(
                                                            Formatters.currency(
                                                              c.totalSales,
                                                              symbol: sym,
                                                            ),
                                                            style: const TextStyle(
                                                              fontWeight: FontWeight.w700,
                                                            ),
                                                          ),
                                                        ))
                                                    .toList(),
                                              ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
          ),
        ],
      ),
    );
  }

  Widget _sectionCard({
    required String title,
    required IconData icon,
    required Widget child,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, color: AppTheme.primaryBlue, size: 20),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }

  Widget _metricRow(String label, String value, {bool highlight = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              color: highlight ? AppTheme.textPrimary : AppTheme.textSecondary,
              fontWeight: highlight ? FontWeight.w800 : FontWeight.w500,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: highlight ? 18 : 14,
              fontWeight: highlight ? FontWeight.w800 : FontWeight.w700,
              color: highlight ? AppTheme.primaryBlue : AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _paymentBar(
    String label,
    double amount,
    double total,
    Color color,
    String sym,
  ) {
    final ratio = total > 0 ? (amount / total).clamp(0.0, 1.0) : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(
              '${Formatters.currency(amount, symbol: sym)} (${(ratio * 100).toStringAsFixed(0)}%)',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 8,
            backgroundColor: AppTheme.borderColor,
            valueColor: AlwaysStoppedAnimation(color),
          ),
        ),
      ],
    );
  }
}
