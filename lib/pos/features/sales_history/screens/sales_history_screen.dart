import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/pos_auth_api_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/models/models.dart';
import '../../printing/screens/receipt_screen.dart';

enum DateFilterPreset { today, yesterday, last7Days, all, custom }

class SalesHistoryScreen extends ConsumerStatefulWidget {
  const SalesHistoryScreen({super.key});

  @override
  ConsumerState<SalesHistoryScreen> createState() => _SalesHistoryScreenState();
}

class _SalesHistoryScreenState extends ConsumerState<SalesHistoryScreen> {
  DateFilterPreset _datePreset = DateFilterPreset.today;
  DateTimeRange? _customRange;
  PaymentMethodType? _paymentFilter;
  String _statusFilter = 'all';
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';

  List<OrderRecord> _orders = [];
  bool _loading = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _loadOrders();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  (DateTime?, DateTime?) _resolveDateRange() {
    final now = DateTime.now();
    final startToday = DateTime(now.year, now.month, now.day);
    final endToday = DateTime(now.year, now.month, now.day, 23, 59, 59);
    switch (_datePreset) {
      case DateFilterPreset.today:
        return (startToday, endToday);
      case DateFilterPreset.yesterday:
        final y = startToday.subtract(const Duration(days: 1));
        return (y, DateTime(y.year, y.month, y.day, 23, 59, 59));
      case DateFilterPreset.last7Days:
        return (startToday.subtract(const Duration(days: 6)), endToday);
      case DateFilterPreset.custom:
        if (_customRange == null) return (null, null);
        final end = DateTime(
          _customRange!.end.year,
          _customRange!.end.month,
          _customRange!.end.day,
          23,
          59,
          59,
        );
        return (_customRange!.start, end);
      case DateFilterPreset.all:
        return (null, null);
    }
  }

  Future<void> _loadOrders() async {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz?.id == null) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    final (start, end) = _resolveDateRange();

    try {
      final remote = await ref.read(authProvider.notifier).runWithFreshToken(
            (token) => ref.read(posOrderApiServiceProvider).listOrders(
                  accessToken: token,
                  businessId: biz!.id!,
                  startDate: start,
                  endDate: end,
                  status: _statusFilter,
                  paymentMethod: _paymentFilter,
                  search: _searchQuery,
                  page: 1,
                  limit: 50,
                ),
          );
      if (!mounted) return;
      setState(() {
        _orders = remote;
        _loading = false;
      });
      return;
    } on PosApiException catch (e) {
      if (!e.isNetworkError) {
        if (!mounted) return;
        setState(() {
          _loadError = e.message;
          _loading = false;
        });
        return;
      }
      debugPrint('[POS-ORDER] Sales history offline fallback: ${e.message}');
    } catch (e) {
      debugPrint('[POS-ORDER] Sales history fallback error: $e');
    }

    final list = await ref.read(posRepositoryProvider).getSalesHistory(
          biz!.id!,
          startDate: start,
          endDate: end,
          paymentMethod: _paymentFilter,
          status: _statusFilter,
          searchQuery: _searchQuery,
        );
    if (!mounted) return;
    setState(() {
      _orders = list;
      _loading = false;
    });
  }

  Future<void> _pickCustomDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      initialDateRange: _customRange ??
          DateTimeRange(
            start: now.subtract(const Duration(days: 7)),
            end: now,
          ),
    );
    if (picked != null) {
      setState(() {
        _customRange = picked;
        _datePreset = DateFilterPreset.custom;
      });
      await _loadOrders();
    }
  }

  Future<void> _openOrderDetails(OrderRecord summaryOrder) async {
    final biz = ref.read(authProvider).currentBusiness;
    final user = ref.read(authProvider).currentUser;
    if (biz?.id == null || summaryOrder.id == null) return;

    OrderRecord? fullOrder;
    try {
      final fetched = await ref.read(authProvider.notifier).runWithFreshToken(
            (token) => ref.read(posOrderApiServiceProvider).getOrder(
                  accessToken: token,
                  businessId: biz!.id!,
                  orderId: summaryOrder.id!,
                ),
          );
      fullOrder =
          await ref.read(posRepositoryProvider).upsertRemoteOrder(fetched);
    } on PosApiException catch (e) {
      if (!e.isNetworkError && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message),
            backgroundColor: AppTheme.dangerRed,
          ),
        );
      }
      fullOrder = await ref
              .read(posRepositoryProvider)
              .getOrderDetail(biz!.id!, summaryOrder.id!) ??
          summaryOrder;
    } catch (_) {
      fullOrder = await ref
              .read(posRepositoryProvider)
              .getOrderDetail(biz!.id!, summaryOrder.id!) ??
          summaryOrder;
    }
    if (!mounted) return;

    final sym = biz!.currencySymbol;
    OrderRecord currentOrder = fullOrder;
    bool markingKot = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.all(18),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${currentOrder.receiptNumber} (${currentOrder.orderNumber})',
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            '${Formatters.dateTime(currentOrder.createdAt)} • ${currentOrder.cashierName}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _statusChip(currentOrder.orderStatus),
                  ],
                ),
                const Divider(height: 20),
                ...currentOrder.items.map((item) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${item.quantity}x ${item.itemNameSnapshot}',
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          Text(
                            Formatters.currency(item.lineTotal, symbol: sym),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    )),
                const Divider(height: 20),
                _kvRow('Subtotal', Formatters.currency(currentOrder.subtotal, symbol: sym)),
                if (currentOrder.discountTotal > 0)
                  _kvRow('Discount',
                      '-${Formatters.currency(currentOrder.discountTotal, symbol: sym)}'),
                if (currentOrder.taxTotal > 0)
                  _kvRow('Tax', Formatters.currency(currentOrder.taxTotal, symbol: sym)),
                if (currentOrder.tipAmount > 0)
                  _kvRow('Tip', Formatters.currency(currentOrder.tipAmount, symbol: sym)),
                _kvRow(
                  'Grand Total',
                  Formatters.currency(currentOrder.grandTotal, symbol: sym),
                  bold: true,
                ),
                const SizedBox(height: 8),
                _kvRow('Payment Method', currentOrder.paymentMethod.label),
                if (currentOrder.payment != null) ...[
                  for (final alloc in currentOrder.payment!.allocations)
                    _kvRow(
                      '  • ${alloc.tenderType.toUpperCase()}',
                      Formatters.currency(alloc.amount, symbol: sym),
                    ),
                  if (currentOrder.payment!.changeDue > 0)
                    _kvRow(
                      'Change Due',
                      Formatters.currency(currentOrder.payment!.changeDue, symbol: sym),
                    ),
                  if (currentOrder.payment!.providerRef != null)
                    _kvRow('Provider Ref', currentOrder.payment!.providerRef!),
                ],
                if (biz.kotEnabled)
                  _kvRow(
                    'KOT Status',
                    currentOrder.kotPrinted ? 'PRINTED' : 'NOT PRINTED',
                  ),
                _kvRow('Sync Status', currentOrder.syncStatus.toUpperCase()),
                const SizedBox(height: 16),
                if (biz.kotEnabled && !currentOrder.kotPrinted) ...[
                  OutlinedButton.icon(
                    onPressed: markingKot
                        ? null
                        : () async {
                            setSheetState(() => markingKot = true);
                            try {
                              final updated = await ref
                                  .read(authProvider.notifier)
                                  .runWithFreshToken(
                                    (token) => ref
                                        .read(posOrderApiServiceProvider)
                                        .markKotPrinted(
                                          accessToken: token,
                                          businessId: biz.id!,
                                          orderId: currentOrder.id!,
                                        ),
                                  );
                              await ref
                                  .read(posRepositoryProvider)
                                  .markKotPrinted(biz.id!, currentOrder.id!);
                              setSheetState(() {
                                currentOrder = (updated ?? currentOrder)
                                    .copyWith(kotPrinted: true);
                                markingKot = false;
                              });
                              await _loadOrders();
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Order marked as KOT printed.'),
                                  ),
                                );
                              }
                            } on PosApiException catch (e) {
                              setSheetState(() => markingKot = false);
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(e.message),
                                    backgroundColor: AppTheme.dangerRed,
                                  ),
                                );
                              }
                            }
                          },
                    icon: markingKot
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.kitchen_rounded),
                    label: const Text('Mark KOT Printed'),
                  ),
                  const SizedBox(height: 10),
                ],
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ReceiptScreen(
                                order: currentOrder,
                                isReprint: true,
                              ),
                            ),
                          );
                        },
                        icon: const Icon(Icons.print_rounded),
                        label: const Text('View / Reprint'),
                      ),
                    ),
                    if ((user?.role.canRefund ?? false) &&
                        currentOrder.orderStatus == 'completed') ...[
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.dangerRed,
                          side: const BorderSide(color: AppTheme.dangerRed),
                        ),
                        onPressed: () async {
                          await ref.read(posRepositoryProvider).refundOrder(
                                biz.id!,
                                currentOrder.id!,
                                user?.id,
                              );
                          triggerDataRefresh(ref);
                          if (ctx.mounted) Navigator.pop(ctx);
                          await _loadOrders();
                        },
                        icon: const Icon(Icons.undo_rounded),
                        label: const Text('Refund'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final biz = ref.watch(authProvider).currentBusiness;
    if (biz == null) return const SizedBox.shrink();
    final sym = biz.currencySymbol;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sales History'),
        actions: [
          IconButton(
            tooltip: 'Refresh orders',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loading ? null : _loadOrders,
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            color: AppTheme.primaryNavy,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: 'Search receipt #, order # or cashier...',
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _searchQuery = '');
                              _loadOrders();
                            },
                          )
                        : null,
                  ),
                  onChanged: (v) {
                    _searchQuery = v.trim();
                    _loadOrders();
                  },
                ),
                const SizedBox(height: 8),
                // Date filter chips
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _dateChip('Today', DateFilterPreset.today),
                      _dateChip('Yesterday', DateFilterPreset.yesterday),
                      _dateChip('Last 7 Days', DateFilterPreset.last7Days),
                      _dateChip('All', DateFilterPreset.all),
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ActionChip(
                          avatar: const Icon(Icons.date_range, size: 16),
                          label: Text(
                            _datePreset == DateFilterPreset.custom &&
                                    _customRange != null
                                ? '${Formatters.shortDate(_customRange!.start)} - ${Formatters.shortDate(_customRange!.end)}'
                                : 'Custom',
                          ),
                          onPressed: _pickCustomDateRange,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                // Payment & Status chips
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _payChip('All Methods', null),
                      _payChip('Cash', PaymentMethodType.cash),
                      _payChip('Card', PaymentMethodType.card),
                      _payChip('Split', PaymentMethodType.split),
                      const SizedBox(width: 10),
                      _statusFilterChip('All Status', 'all'),
                      _statusFilterChip('Completed', 'completed'),
                      _statusFilterChip('Held', 'held'),
                      _statusFilterChip('Cancelled', 'cancelled'),
                      _statusFilterChip('Refunded', 'refunded'),
                    ],
                  ),
                ),
              ],
            ),
          ),

          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _loadError != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _loadError!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: AppTheme.dangerRed),
                              ),
                              const SizedBox(height: 12),
                              ElevatedButton.icon(
                                onPressed: _loadOrders,
                                icon: const Icon(Icons.refresh_rounded),
                                label: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : _orders.isEmpty
                    ? const Center(
                        child: Text(
                          'No transactions found for the selected filters.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(14),
                        itemCount: _orders.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (ctx, idx) {
                          final o = _orders[idx];
                          return Card(
                            child: ListTile(
                              onTap: () => _openOrderDetails(o),
                              leading: CircleAvatar(
                                backgroundColor:
                                    AppTheme.primaryBlue.withValues(alpha: 0.12),
                                child: Icon(
                                  switch (o.paymentMethod) {
                                    PaymentMethodType.cash => Icons.payments_outlined,
                                    PaymentMethodType.card => Icons.credit_card_rounded,
                                    PaymentMethodType.split => Icons.call_split_rounded,
                                  },
                                  color: AppTheme.primaryBlue,
                                  size: 20,
                                ),
                              ),
                              title: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      o.receiptNumber,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    Formatters.currency(o.grandTotal, symbol: sym),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 15,
                                      color: AppTheme.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                              subtitle: Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${Formatters.dateTime(o.createdAt)} • ${o.cashierName} • ${o.items.length} line(s)',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppTheme.textSecondary,
                                        ),
                                      ),
                                    ),
                                    _statusChip(o.orderStatus),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _dateChip(String label, DateFilterPreset preset) {
    final selected = _datePreset == preset;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        labelStyle: TextStyle(
          fontSize: 12,
          color: selected ? Colors.white : AppTheme.textPrimary,
        ),
        onSelected: (_) {
          setState(() => _datePreset = preset);
          _loadOrders();
        },
      ),
    );
  }

  Widget _payChip(String label, PaymentMethodType? method) {
    final selected = _paymentFilter == method;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        labelStyle: TextStyle(
          fontSize: 12,
          color: selected ? Colors.white : AppTheme.textPrimary,
        ),
        onSelected: (_) {
          setState(() => _paymentFilter = method);
          _loadOrders();
        },
      ),
    );
  }

  Widget _statusFilterChip(String label, String status) {
    final selected = _statusFilter == status;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        labelStyle: TextStyle(
          fontSize: 12,
          color: selected ? Colors.white : AppTheme.textPrimary,
        ),
        onSelected: (_) {
          setState(() => _statusFilter = status);
          _loadOrders();
        },
      ),
    );
  }

  Widget _statusChip(String status) {
    final color = switch (status) {
      'completed' => AppTheme.accentTeal,
      'refunded' => AppTheme.dangerRed,
      _ => AppTheme.accentAmber,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        status.toUpperCase(),
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  Widget _kvRow(String label, String value, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              color: bold ? AppTheme.textPrimary : AppTheme.textSecondary,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              fontSize: bold ? 16 : 14,
            ),
          ),
        ],
      ),
    );
  }
}
