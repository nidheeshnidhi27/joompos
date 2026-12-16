import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../categories/screens/categories_screen.dart';
import '../../items/screens/items_screen.dart';
import '../../pos/screens/pos_screen.dart';
import '../../reports/screens/reports_screen.dart';
import '../../sales_history/screens/sales_history_screen.dart';
import '../../settings/screens/settings_screen.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  Future<void> _showQuickPinSwitch(BuildContext context, WidgetRef ref) async {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz?.id == null) return;

    final switched = await showDialog<bool>(
      context: context,
      builder: (_) => _QuickPinSwitchDialog(businessId: biz!.id!),
    );
    if (switched == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Switched active staff to ${ref.read(authProvider).currentUser?.name}',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final business = auth.currentBusiness;
    final user = auth.currentUser;
    if (business == null || user == null) {
      return const SizedBox.shrink();
    }

    final dashboardAsync = ref.watch(dashboardDataProvider);
    final pendingSyncAsync = ref.watch(pendingSyncCountProvider);
    final exitToJoopay = ref.watch(posExitToJoopayProvider);
    final sym = business.currencySymbol;

    final canPopToSale = Navigator.of(context).canPop();

    return Scaffold(
      appBar: AppBar(
        leading: canPopToSale
            ? IconButton(
                tooltip: 'Back to Sale',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => Navigator.of(context).pop(),
              )
            : (exitToJoopay != null
                ? IconButton(
                    tooltip: 'Back to JOOPAY',
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: exitToJoopay,
                  )
                : null),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(business.name),
            Text(
              'ID #${business.id ?? '-'} • ${user.name} (${user.role.label})',
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          // Offline sync indicator
          pendingSyncAsync.when(
            data: (count) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: InkWell(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const SettingsScreen(initialTab: 3),
                  ),
                ),
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: count > 0
                        ? AppTheme.accentAmber.withValues(alpha: 0.22)
                        : AppTheme.accentTeal.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        count > 0 ? Icons.cloud_upload_outlined : Icons.cloud_done_outlined,
                        size: 16,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        count > 0 ? '$count pending' : 'Synced',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            loading: () => const SizedBox.shrink(),
            error: (_, _) => const SizedBox.shrink(),
          ),
          IconButton(
            tooltip: 'Refresh Dashboard',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => triggerDataRefresh(ref),
          ),
          IconButton(
            tooltip: 'Switch Staff (PIN)',
            icon: const Icon(Icons.switch_account_rounded),
            onPressed: () => _showQuickPinSwitch(context, ref),
          ),
          IconButton(
            tooltip: 'Lock / Logout',
            icon: const Icon(Icons.logout_rounded),
            onPressed: () async {
              await ref.read(authProvider.notifier).logout();
              if (context.mounted) {
                Navigator.of(context).popUntil((route) => route.isFirst);
              }
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async => triggerDataRefresh(ref),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 700;
            return SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1040),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Primary New Sale Banner CTA
                      Material(
                        borderRadius: BorderRadius.circular(16),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () {
                            if (canPopToSale) {
                              Navigator.of(context).pop();
                            } else {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const PosScreen(),
                                ),
                              );
                            }
                          },
                          child: Ink(
                            padding: const EdgeInsets.all(20),
                            decoration: const BoxDecoration(
                              gradient: AppTheme.heroCardGradient,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 56,
                                  height: 56,
                                  decoration: BoxDecoration(
                                    gradient: AppTheme.accentGradient,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: const Icon(
                                    Icons.point_of_sale_rounded,
                                    color: Colors.white,
                                    size: 32,
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Start New Sale',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 20,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        business.kotEnabled
                                            ? 'Fast checkout • Cash, JOOPAY Card, Split & Kitchen KOT'
                                            : 'Fast checkout • Cash, JOOPAY Card & Split Payments',
                                        style: const TextStyle(
                                          color: Colors.white70,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(
                                  Icons.arrow_forward_ios_rounded,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      if (exitToJoopay != null) ...[
                        Material(
                          borderRadius: BorderRadius.circular(14),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: exitToJoopay,
                            child: Ink(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 14,
                              ),
                              decoration: BoxDecoration(
                                gradient: AppTheme.accentGradient,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: const Row(
                                children: [
                                  Icon(
                                    Icons.payment_rounded,
                                    color: Colors.white,
                                    size: 24,
                                  ),
                                  SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Open JOOPAY',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 16,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        SizedBox(height: 2),
                                        Text(
                                          'Return to JOOPAY standalone payment keypad',
                                          style: TextStyle(
                                            color: Colors.white70,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(
                                    Icons.open_in_new_rounded,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Today's KPI Summary Strip (from GET /api/v1/dashboard?business_id=<id>)
                      dashboardAsync.when(
                        data: (dash) {
                          final summary = dash?.summary;
                          final dashSym = (dash?.currencySymbol != null &&
                                  dash!.currencySymbol!.isNotEmpty)
                              ? dash.currencySymbol!
                              : sym;
                          final totalSales =
                              dash?.totalSales ?? summary?.netSales ?? 0;
                          final netSales = summary?.netSales ?? 0;
                          final avgOrder = dash?.averageOrderValue ?? 0;
                          final orders = summary?.completedOrders ?? 0;
                          final cash = summary?.cashTotal ?? 0;
                          final card = summary?.cardTotal ?? 0;
                          final tips = dash?.tipsTotal ?? 0;
                          final tax = summary?.taxCollected ?? 0;
                          final discounts = summary?.totalDiscounts ?? 0;
                          final refunded = summary?.refundedOrders ?? 0;
                          final lowStock = dash?.lowStockCount ?? 0;
                          final recent = dash?.recentOrders ?? const [];

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              GridView.count(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                crossAxisCount: isWide ? 4 : 2,
                                mainAxisSpacing: 10,
                                crossAxisSpacing: 10,
                                childAspectRatio: isWide ? 2.2 : 1.9,
                                children: [
                                  _kpiCard(
                                    'Today Sales',
                                    Formatters.currency(
                                      totalSales,
                                      symbol: dashSym,
                                    ),
                                    Icons.payments_outlined,
                                    AppTheme.primaryBlue,
                                  ),
                                  _kpiCard(
                                    'Daily Transactions',
                                    '$orders',
                                    Icons.receipt_long_rounded,
                                    AppTheme.accentTeal,
                                  ),
                                  _kpiCard(
                                    'Cash Received',
                                    Formatters.currency(cash, symbol: dashSym),
                                    Icons.money_rounded,
                                    const Color(0xFF16A085),
                                  ),
                                  _kpiCard(
                                    'Card (JOOPAY)',
                                    Formatters.currency(card, symbol: dashSym),
                                    Icons.credit_card_rounded,
                                    const Color(0xFF8E44AD),
                                  ),
                                ],
                              ),
                              if (netSales > 0 ||
                                  avgOrder > 0 ||
                                  tips > 0 ||
                                  tax > 0 ||
                                  discounts > 0 ||
                                  refunded > 0 ||
                                  lowStock > 0) ...[
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    if (netSales > 0 &&
                                        (netSales - totalSales).abs() > 0.005)
                                      Chip(
                                        visualDensity: VisualDensity.compact,
                                        label: Text(
                                          'Net: ${Formatters.currency(netSales, symbol: dashSym)}',
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    if (avgOrder > 0)
                                      Chip(
                                        visualDensity: VisualDensity.compact,
                                        label: Text(
                                          'Avg Order: ${Formatters.currency(avgOrder, symbol: dashSym)}',
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    if (tips > 0)
                                      Chip(
                                        visualDensity: VisualDensity.compact,
                                        avatar: const Icon(
                                          Icons.volunteer_activism_outlined,
                                          size: 16,
                                          color: AppTheme.accentTeal,
                                        ),
                                        label: Text(
                                          'Tips: ${Formatters.currency(tips, symbol: dashSym)}',
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    if (tax > 0)
                                      Chip(
                                        visualDensity: VisualDensity.compact,
                                        label: Text(
                                          'Tax: ${Formatters.currency(tax, symbol: dashSym)}',
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    if (discounts > 0)
                                      Chip(
                                        visualDensity: VisualDensity.compact,
                                        label: Text(
                                          'Discounts: ${Formatters.currency(discounts, symbol: dashSym)}',
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    if (refunded > 0)
                                      Chip(
                                        visualDensity: VisualDensity.compact,
                                        label: Text(
                                          'Refunds: $refunded',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: AppTheme.dangerRed,
                                          ),
                                        ),
                                      ),
                                    if (lowStock > 0)
                                      Chip(
                                        visualDensity: VisualDensity.compact,
                                        avatar: const Icon(
                                          Icons.warning_amber_rounded,
                                          size: 16,
                                          color: AppTheme.accentAmber,
                                        ),
                                        label: Text(
                                          'Low Stock: $lowStock',
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                              if (recent.isNotEmpty) ...[
                                const SizedBox(height: 14),
                                Card(
                                  child: Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            const Text(
                                              'Recent Daily Transactions',
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            TextButton(
                                              onPressed: () => Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      const SalesHistoryScreen(),
                                                ),
                                              ),
                                              child: const Text('View All'),
                                            ),
                                          ],
                                        ),
                                        const Divider(height: 8),
                                        ...recent.take(5).map(
                                              (o) => ListTile(
                                                dense: true,
                                                contentPadding: EdgeInsets.zero,
                                                title: Text(
                                                  '${o.receiptNumber} • ${o.paymentMethod.label}',
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 13,
                                                  ),
                                                ),
                                                subtitle: Text(
                                                  '${Formatters.dateTime(o.createdAt)} • ${o.cashierName}',
                                                  style: const TextStyle(
                                                    fontSize: 11.5,
                                                  ),
                                                ),
                                                trailing: Text(
                                                  Formatters.currency(
                                                    o.grandTotal,
                                                    symbol: sym,
                                                  ),
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w800,
                                                    fontSize: 13.5,
                                                  ),
                                                ),
                                              ),
                                            ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          );
                        },
                        loading: () => const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: LinearProgressIndicator(),
                        ),
                        error: (err, _) => Card(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.error_outline_rounded,
                                  color: AppTheme.dangerRed,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'Could not load dashboard: $err',
                                    style: const TextStyle(
                                      color: AppTheme.dangerRed,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () => triggerDataRefresh(ref),
                                  child: const Text('Retry'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),

                      const Text(
                        'Workspace Modules',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 12),

                      GridView.count(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisCount: isWide ? 3 : 2,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio: isWide ? 1.65 : 1.25,
                        children: [
                          _moduleTile(
                            context,
                            title: 'New Sale',
                            subtitle: 'POS terminal & cart',
                            icon: Icons.shopping_cart_checkout_rounded,
                            color: AppTheme.primaryBlue,
                            onTap: () {
                              if (canPopToSale) {
                                Navigator.of(context).pop();
                              } else {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const PosScreen(),
                                  ),
                                );
                              }
                            },
                          ),
                          _moduleTile(
                            context,
                            title: 'Items / Menu',
                            subtitle: 'Products, prices & tax',
                            icon: Icons.inventory_2_rounded,
                            color: AppTheme.accentTeal,
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const ItemsScreen()),
                            ),
                          ),
                          _moduleTile(
                            context,
                            title: 'Categories',
                            subtitle: 'Organize product tabs',
                            icon: Icons.category_rounded,
                            color: const Color(0xFFE67E22),
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const CategoriesScreen(),
                              ),
                            ),
                          ),
                          _moduleTile(
                            context,
                            title: 'Sales History',
                            subtitle: 'Receipts, filters & reprint',
                            icon: Icons.history_rounded,
                            color: const Color(0xFF0984E3),
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const SalesHistoryScreen(),
                              ),
                            ),
                          ),
                          _moduleTile(
                            context,
                            title: 'Reports',
                            subtitle: 'Daily, payment & tax',
                            icon: Icons.bar_chart_rounded,
                            color: const Color(0xFF8E44AD),
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const ReportsScreen()),
                            ),
                          ),
                          _moduleTile(
                            context,
                            title: 'Settings',
                            subtitle: 'Business, staff & printer',
                            icon: Icons.settings_rounded,
                            color: const Color(0xFF34495E),
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const SettingsScreen(),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _kpiCard(String label, String value, IconData icon, Color color) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                Icon(icon, size: 17, color: color),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _moduleTile(
    BuildContext context, {
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: color, size: 24),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickPinSwitchDialog extends ConsumerStatefulWidget {
  final int businessId;
  const _QuickPinSwitchDialog({required this.businessId});

  @override
  ConsumerState<_QuickPinSwitchDialog> createState() =>
      _QuickPinSwitchDialogState();
}

class _QuickPinSwitchDialogState extends ConsumerState<_QuickPinSwitchDialog> {
  final _pinCtrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _pinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Quick Cashier Switch (PIN)'),
      content: TextField(
        controller: _pinCtrl,
        autofocus: true,
        obscureText: true,
        keyboardType: TextInputType.number,
        maxLength: 4,
        decoration: InputDecoration(
          labelText: 'Enter 4-Digit Staff PIN',
          errorText: _error,
          counterText: '',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () async {
            final ok = await ref
                .read(authProvider.notifier)
                .loginWithPin(_pinCtrl.text.trim(), businessId: widget.businessId);
            if (!context.mounted) return;
            if (ok) {
              Navigator.pop(context, true);
            } else {
              final err = ref.read(authProvider).lastError;
              setState(
                () => _error = (err != null && err.isNotEmpty)
                    ? err
                    : 'Invalid PIN for this business.',
              );
            }
          },
          child: const Text('Switch'),
        ),
      ],
    );
  }
}
