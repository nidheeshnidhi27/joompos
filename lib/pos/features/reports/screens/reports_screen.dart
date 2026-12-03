import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/models/models.dart';

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  String _range = 'today'; // today, 7d, 30d, all
  ReportSummary? _summary;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadReport();
  }

  Future<void> _loadReport() async {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz?.id == null) return;
    setState(() => _loading = true);

    final now = DateTime.now();
    final startToday = DateTime(now.year, now.month, now.day);
    DateTime? start;
    if (_range == 'today') {
      start = startToday;
    } else if (_range == '7d') {
      start = startToday.subtract(const Duration(days: 6));
    } else if (_range == '30d') {
      start = startToday.subtract(const Duration(days: 29));
    }

    final report = await ref
        .read(posRepositoryProvider)
        .getReportSummary(biz!.id!, startDate: start);

    if (!mounted) return;
    setState(() {
      _summary = report;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final biz = ref.watch(authProvider).currentBusiness;
    if (biz == null) return const SizedBox.shrink();
    final sym = biz.currencySymbol;
    final s = _summary;

    return Scaffold(
      appBar: AppBar(title: const Text('Sales Reports')),
      body: Column(
        children: [
          Container(
            color: AppTheme.primaryNavy,
            padding: const EdgeInsets.all(12),
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'today', label: Text('Today')),
                ButtonSegment(value: '7d', label: Text('7 Days')),
                ButtonSegment(value: '30d', label: Text('30 Days')),
                ButtonSegment(value: 'all', label: Text('All Time')),
              ],
              selected: {_range},
              onSelectionChanged: (sel) {
                setState(() => _range = sel.first);
                _loadReport();
              },
            ),
          ),
          Expanded(
            child: _loading || s == null
                ? const Center(child: CircularProgressIndicator())
                : SingleChildScrollView(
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
                                  _metricRow('Gross Sales',
                                      Formatters.currency(s.grossSales, symbol: sym)),
                                  _metricRow('Discounts',
                                      '-${Formatters.currency(s.totalDiscounts, symbol: sym)}'),
                                  _metricRow('Tax Collected',
                                      Formatters.currency(s.taxCollected, symbol: sym)),
                                  const Divider(),
                                  _metricRow(
                                    'Net Sales Total',
                                    Formatters.currency(s.netSales, symbol: sym),
                                    highlight: true,
                                  ),
                                  _metricRow('Completed Orders', '${s.completedOrders}'),
                                  if (s.refundedOrders > 0)
                                    _metricRow('Refunded Orders', '${s.refundedOrders}'),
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
                                    s.netSales,
                                    AppTheme.accentTeal,
                                    sym,
                                  ),
                                  const SizedBox(height: 12),
                                  _paymentBar(
                                    'Card Payments (JOOPAY)',
                                    s.cardTotal,
                                    s.netSales,
                                    AppTheme.primaryBlue,
                                    sym,
                                  ),
                                  if (s.splitOrderCount > 0) ...[
                                    const Divider(height: 20),
                                    _metricRow(
                                      'Split Payment Orders (${s.splitOrderCount})',
                                      Formatters.currency(s.splitOrderTotal,
                                          symbol: sym),
                                    ),
                                  ],
                                ],
                              ),
                            ),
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
                                                  Formatters.currency(item.revenue,
                                                      symbol: sym),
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
                                                  Formatters.currency(c.totalSales,
                                                      symbol: sym),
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
