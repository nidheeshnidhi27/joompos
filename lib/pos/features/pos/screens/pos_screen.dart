import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/models/models.dart';
import '../../../shared/widgets/item_image_widget.dart';
import '../../dashboard/screens/dashboard_screen.dart';
import '../../items/screens/items_screen.dart';
import '../../payment/screens/payment_screen.dart';

class PosScreen extends ConsumerStatefulWidget {
  const PosScreen({super.key});

  @override
  ConsumerState<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends ConsumerState<PosScreen> {
  int? _selectedCategoryId;
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _editCartLineDialog(CartLine line, String sym) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _CartLineEditDialog(line: line, sym: sym),
    );
  }

  Future<void> _editOrderDiscountDialog(CartState cart, String sym) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _OrderDiscountDialog(cart: cart, sym: sym),
    );
  }

  Future<void> _showHeldCartsSheet() async {
    final cart = ref.read(cartProvider);
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Held Draft Orders',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              if (cart.heldCarts.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                    'No held drafts.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                )
              else
                ...cart.heldCarts.map((held) {
                  final qty = held.lines.fold<int>(0, (s, l) => s + l.quantity);
                  return ListTile(
                    title: Text(held.label,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(
                        '$qty items • Held at ${Formatters.timeOnly(held.heldAt)}'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          onPressed: () {
                            ref
                                .read(cartProvider.notifier)
                                .recallHeldCart(held.id);
                            Navigator.pop(ctx);
                          },
                          child: const Text('Recall'),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline,
                              color: AppTheme.dangerRed),
                          onPressed: () {
                            ref
                                .read(cartProvider.notifier)
                                .deleteHeldCart(held.id);
                            Navigator.pop(ctx);
                          },
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _sendPrePaymentKot(Business business, CartState cart) async {
    final user = ref.read(authProvider).currentUser;
    if (user == null || cart.isEmpty) return;

    final draftOrder = OrderRecord(
      clientUuid: 'DRAFT-KOT',
      businessId: business.id!,
      orderNumber: 'DRAFT-${DateTime.now().millisecondsSinceEpoch % 10000}',
      receiptNumber: 'DRAFT',
      cashierId: user.id,
      cashierName: user.name,
      tableNumber: cart.tableNumber,
      subtotal: cart.subtotal,
      discountTotal: cart.totalDiscounts,
      taxTotal: cart.taxTotal,
      grandTotal: cart.grandTotal,
      paymentMethod: PaymentMethodType.cash,
      paymentStatus: 'pending',
      orderStatus: 'held',
      createdAt: DateTime.now(),
      items: cart.lines
          .map((l) => OrderItemRecord(
                itemId: l.item.id,
                itemNameSnapshot: l.item.name,
                unitPriceSnapshot: l.item.sellingPrice,
                taxRateSnapshot: l.item.taxRate,
                quantity: l.quantity,
                itemDiscount: l.itemDiscountAmount,
                lineTax: l.taxAmount,
                lineTotal: l.lineTotal,
                notes: l.specialInstructions,
              ))
          .toList(),
    );

    final printerService = ref.read(printerServiceProvider);
    final printers =
        await ref.read(posRepositoryProvider).getPrinters(business.id!);
    final targetPrinter = printerService.selectPrinterForJob(printers, 'kot');
    final kotText = printerService.buildKotText(
      business: business,
      order: draftOrder,
      lineWidth: targetPrinter?.lineWidth ?? 32,
    );
    final result = await printerService.printText(
      content: kotText,
      jobType: 'kot',
      printer: targetPrinter,
    );
    if (result.success) {
      ref.read(cartProvider.notifier).markKotSent();
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.message),
        backgroundColor: result.success ? null : AppTheme.dangerRed,
      ),
    );
  }

  void _proceedToPayment() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const PaymentScreen()),
    );
  }

  void _openMobileCartSheet(Business business) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.88,
        minChildSize: 0.5,
        maxChildSize: 0.96,
        builder: (ctx, scrollCtrl) => Consumer(
          builder: (ctx, modalRef, _) {
            final cart = modalRef.watch(cartProvider);
            return _buildCartPanel(
              business: business,
              cart: cart,
              scrollController: scrollCtrl,
              isBottomSheet: true,
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final business = ref.watch(authProvider).currentBusiness;
    if (business == null) return const SizedBox.shrink();

    final categoriesAsync = ref.watch(activeCategoriesFutureProvider);
    final itemsAsync = ref.watch(activeItemsFutureProvider);
    final cart = ref.watch(cartProvider);
    final sym = business.currencySymbol;

    final activeCategories = (categoriesAsync.valueOrNull ?? [])
        .where((c) => c.isActive)
        .toList();
    final activeItems = (itemsAsync.valueOrNull ?? [])
        .where((i) => i.isActive)
        .toList();

    final filteredItems = activeItems.where((item) {
      if (_selectedCategoryId != null &&
          item.categoryId != _selectedCategoryId) {
        return false;
      }
      if (_searchQuery.isNotEmpty) {
        final matchName = item.name.toLowerCase().contains(_searchQuery);
        final matchSku = item.skuBarcode.toLowerCase().contains(_searchQuery);
        if (!matchName && !matchSku) return false;
      }
      return true;
    }).toList();

    final qtyByItemId = {
      for (final line in cart.lines) line.item.id: line.quantity,
    };
    final exitToJoopay = ref.watch(posExitToJoopayProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sale'),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const DashboardScreen()),
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.borderColor),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.dashboard_rounded,
                      color: Colors.white,
                      size: 16,
                    ),
                    SizedBox(width: 5),
                    Text(
                      'Dashboard',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (exitToJoopay != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: exitToJoopay,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    gradient: AppTheme.accentGradient,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.payment_rounded,
                        color: Colors.white,
                        size: 16,
                      ),
                      SizedBox(width: 5),
                      Text(
                        'Open JOOPAY',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (cart.heldCarts.isNotEmpty)
            TextButton.icon(
              onPressed: _showHeldCartsSheet,
              icon: const Icon(Icons.pause_circle_outline, color: Colors.white),
              label: Text(
                'Held (${cart.heldCarts.length})',
                style: const TextStyle(color: Colors.white),
              ),
            ),
          if (!cart.isEmpty)
            IconButton(
              tooltip: 'Hold Current Order',
              icon: const Icon(Icons.bookmark_add_outlined),
              onPressed: () {
                ref.read(cartProvider.notifier).holdCurrentCart();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Order placed on hold.')),
                );
              },
            ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 740;
          final productSection = _buildProductSection(
            business: business,
            categories: activeCategories,
            items: filteredItems,
            allActiveItemsCount: activeItems.length,
            isLoadingItems: itemsAsync.isLoading && activeItems.isEmpty,
            loadError: (itemsAsync.hasError && activeItems.isEmpty)
                ? itemsAsync.error.toString()
                : null,
            qtyByItemId: qtyByItemId,
            isWide: isWide,
            sym: sym,
          );

          if (isWide) {
            return Row(
              children: [
                Expanded(child: productSection),
                Container(
                  width: 370,
                  decoration: const BoxDecoration(
                    color: AppTheme.cardWhite,
                    border: Border(left: BorderSide(color: AppTheme.borderColor)),
                  ),
                  child: _buildCartPanel(
                    business: business,
                    cart: cart,
                    isBottomSheet: false,
                  ),
                ),
              ],
            );
          }

          // Compact layout for PAX Android terminals & mobile phones
          return Column(
            children: [
              Expanded(child: productSection),
              if (!cart.isEmpty)
                SafeArea(
                  top: false,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    decoration: const BoxDecoration(
                      color: AppTheme.primaryNavy,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black26,
                          blurRadius: 8,
                          offset: Offset(0, -2),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () => _openMobileCartSheet(business),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    '${cart.totalItemCount} items',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      Formatters.currency(cart.grandTotal,
                                          symbol: sym),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const Text(
                                      'Tap to review cart',
                                      style: TextStyle(
                                        color: Colors.white70,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                        ElevatedButton(
                          onPressed: _proceedToPayment,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.accentTeal,
                            foregroundColor: const Color(0xFF0A1F1C),
                          ),
                          child: const Text('Charge'),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildProductSection({
    required Business business,
    required List<CategoryModel> categories,
    required List<PosItem> items,
    required int allActiveItemsCount,
    required bool isLoadingItems,
    required String? loadError,
    required Map<int?, int> qtyByItemId,
    required bool isWide,
    required String sym,
  }) {
    return Column(
      children: [
        // Search & Category Tabs
        Container(
          color: AppTheme.primaryNavy,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            children: [
              TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: 'Search products or scan SKU/barcode...',
                  prefixIcon: const Icon(Icons.search_rounded),
                  isDense: true,
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                ),
                onChanged: (v) =>
                    setState(() => _searchQuery = v.trim().toLowerCase()),
              ),
              if (categories.isNotEmpty) ...[
                const SizedBox(height: 8),
                SizedBox(
                  height: 38,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: const Text('All'),
                          selected: _selectedCategoryId == null,
                          labelStyle: TextStyle(
                            color: _selectedCategoryId == null
                                ? Colors.white
                                : AppTheme.textPrimary,
                          ),
                          onSelected: (_) =>
                              setState(() => _selectedCategoryId = null),
                        ),
                      ),
                      ...categories.map((cat) {
                        final selected = _selectedCategoryId == cat.id;
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            avatar: Icon(
                              iconForName(cat.iconName),
                              size: 16,
                              color: selected ? Colors.white : cat.color,
                            ),
                            label: Text(cat.name),
                            selected: selected,
                            labelStyle: TextStyle(
                              color: selected
                                  ? Colors.white
                                  : AppTheme.textPrimary,
                            ),
                            onSelected: (_) =>
                                setState(() => _selectedCategoryId = cat.id),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),

        // Product Grid
        Expanded(
          child: isLoadingItems
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 12),
                      Text(
                        'Loading products...',
                        style: TextStyle(
                          color: AppTheme.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                )
              : loadError != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.cloud_off_rounded,
                              size: 48,
                              color: AppTheme.dangerRed,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              loadError,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: AppTheme.dangerRed),
                            ),
                            const SizedBox(height: 14),
                            ElevatedButton.icon(
                              onPressed: () => triggerDataRefresh(ref),
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : allActiveItemsCount == 0
                      ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.store_mall_directory_outlined,
                            size: 54, color: AppTheme.textSecondary),
                        const SizedBox(height: 10),
                        const Text(
                          'No Active Products Available',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Add products in Items & Menu to start selling.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 14),
                        ElevatedButton.icon(
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const ItemsScreen(),
                            ),
                          ),
                          icon: const Icon(Icons.add),
                          label: const Text('Go to Items & Menu'),
                        ),
                      ],
                    ),
                  ),
                )
              : items.isEmpty
                  ? const Center(child: Text('No products found.'))
                  : GridView.builder(
                      padding: const EdgeInsets.all(12),
                      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: isWide ? 190 : 175,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 1.05,
                      ),
                      itemCount: items.length,
                      itemBuilder: (ctx, idx) {
                        final item = items[idx];
                        final qtyInCart = qtyByItemId[item.id] ?? 0;
                        final outOfStock = item.stockQuantity != null &&
                            item.stockQuantity! <= 0;

                        final hasPhoto = hasValidItemImage(item.imagePath);
                        return Card(
                          clipBehavior: Clip.antiAlias,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(
                              color: qtyInCart > 0
                                  ? AppTheme.primaryBlue
                                  : AppTheme.borderColor,
                              width: qtyInCart > 0 ? 2 : 1,
                            ),
                          ),
                          child: InkWell(
                            onTap: outOfStock
                                ? null
                                : () =>
                                    ref.read(cartProvider.notifier).addItem(item),
                            child: Stack(
                              children: [
                                if (hasPhoto)
                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        child: ItemImageView(
                                          imagePath: item.imagePath!,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_) => Container(
                                            color: Color(item.colorValue)
                                                .withValues(alpha: 0.14),
                                            alignment: Alignment.center,
                                            child: Icon(
                                              Icons.image_not_supported_outlined,
                                              color: Color(item.colorValue),
                                            ),
                                          ),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                            10, 8, 10, 8),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              item.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 13,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Row(
                                              mainAxisAlignment:
                                                  MainAxisAlignment
                                                      .spaceBetween,
                                              children: [
                                                Text(
                                                  Formatters.currency(
                                                    item.sellingPrice,
                                                    symbol: sym,
                                                  ),
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w800,
                                                    color: AppTheme.primaryBlue,
                                                    fontSize: 14,
                                                  ),
                                                ),
                                                if (item.stockQuantity != null)
                                                  Text(
                                                    outOfStock
                                                        ? 'Out'
                                                        : '${item.stockQuantity} left',
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: outOfStock
                                                          ? AppTheme.dangerRed
                                                          : AppTheme
                                                              .textSecondary,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  )
                                else
                                  Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Container(
                                          width: 38,
                                          height: 38,
                                          decoration: BoxDecoration(
                                            color: Color(item.colorValue)
                                                .withValues(alpha: 0.14),
                                            borderRadius:
                                                BorderRadius.circular(10),
                                          ),
                                          alignment: Alignment.center,
                                          child: Text(
                                            item.name.isNotEmpty
                                                ? item.name
                                                    .substring(0, 1)
                                                    .toUpperCase()
                                                : '?',
                                            style: TextStyle(
                                              fontSize: 18,
                                              fontWeight: FontWeight.w800,
                                              color: Color(item.colorValue),
                                            ),
                                          ),
                                        ),
                                        const Spacer(),
                                        Text(
                                          item.name,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 14,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(
                                              Formatters.currency(
                                                item.sellingPrice,
                                                symbol: sym,
                                              ),
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w800,
                                                color: AppTheme.primaryBlue,
                                                fontSize: 15,
                                              ),
                                            ),
                                            if (item.stockQuantity != null)
                                              Text(
                                                outOfStock
                                                    ? 'Out'
                                                    : '${item.stockQuantity} left',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: outOfStock
                                                      ? AppTheme.dangerRed
                                                      : AppTheme.textSecondary,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                if (qtyInCart > 0)
                                  Positioned(
                                    top: 8,
                                    right: 8,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppTheme.primaryBlue,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        'x$qtyInCart',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Widget _buildCartPanel({
    required Business business,
    required CartState cart,
    ScrollController? scrollController,
    required bool isBottomSheet,
  }) {
    final sym = business.currencySymbol;
    return Column(
      children: [
        // Cart Header
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppTheme.borderColor)),
          ),
          child: Row(
            children: [
              const Icon(Icons.shopping_cart_outlined,
                  color: AppTheme.accentViolet, size: 20),
              const SizedBox(width: 8),
              Text(
                'Cart (${cart.totalItemCount})',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                ),
              ),
              const Spacer(),
              if (!cart.isEmpty)
                TextButton(
                  onPressed: () => ref.read(cartProvider.notifier).clearCart(),
                  child: const Text(
                    'Clear',
                    style: TextStyle(color: AppTheme.dangerRed),
                  ),
                ),
              if (isBottomSheet)
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
            ],
          ),
        ),

        // Optional Restaurant Table Number input
        if (business.kotEnabled)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
            child: TextFormField(
              initialValue: cart.tableNumber,
              decoration: const InputDecoration(
                labelText: 'Table / Order Ref (Optional)',
                prefixIcon: Icon(Icons.table_restaurant_outlined, size: 18),
                isDense: true,
              ),
              onChanged: (v) =>
                  ref.read(cartProvider.notifier).setTableNumber(v),
            ),
          ),

        // Cart Items List
        Expanded(
          child: cart.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_shopping_cart_rounded,
                            size: 46, color: AppTheme.borderColor),
                        SizedBox(height: 8),
                        Text(
                          'Tap products to add them to the cart',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  controller: scrollController,
                  padding: const EdgeInsets.all(12),
                  itemCount: cart.lines.length,
                  separatorBuilder: (_, _) => const Divider(height: 14),
                  itemBuilder: (ctx, idx) {
                    final line = cart.lines[idx];
                    return InkWell(
                      onTap: () => _editCartLineDialog(line, sym),
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    line.item.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14,
                                    ),
                                  ),
                                  Text(
                                    '${Formatters.currency(line.item.sellingPrice, symbol: sym)} each',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                  if (line.itemDiscountAmount > 0)
                                    Text(
                                      'Disc: -${Formatters.currency(line.itemDiscountAmount, symbol: sym)}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: AppTheme.accentTeal,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  if (line.specialInstructions.isNotEmpty)
                                    Text(
                                      'Note: ${line.specialInstructions}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: AppTheme.accentAmber,
                                        fontStyle: FontStyle.italic,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _qtyBtn(
                                  Icons.remove,
                                  () => ref
                                      .read(cartProvider.notifier)
                                      .decrementQuantity(line.item.id!),
                                ),
                                Padding(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 8),
                                  child: Text(
                                    '${line.quantity}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 15,
                                    ),
                                  ),
                                ),
                                _qtyBtn(
                                  Icons.add,
                                  () => ref
                                      .read(cartProvider.notifier)
                                      .incrementQuantity(line.item.id!),
                                ),
                              ],
                            ),
                            const SizedBox(width: 10),
                            SizedBox(
                              width: 68,
                              child: Text(
                                Formatters.currency(line.lineTotal, symbol: sym),
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),

        // Totals & Actions Footer
        Container(
          padding: const EdgeInsets.all(14),
          decoration: const BoxDecoration(
            color: AppTheme.surfaceBg,
            border: Border(top: BorderSide(color: AppTheme.borderColor)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Subtotal',
                      style: TextStyle(color: AppTheme.textSecondary)),
                  Text(Formatters.currency(cart.subtotal, symbol: sym)),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  InkWell(
                    onTap: cart.isEmpty
                        ? null
                        : () => _editOrderDiscountDialog(cart, sym),
                    child: const Row(
                      children: [
                        Text(
                          'Discounts ',
                          style: TextStyle(color: AppTheme.primaryBlue),
                        ),
                        Icon(Icons.edit_outlined,
                            size: 14, color: AppTheme.primaryBlue),
                      ],
                    ),
                  ),
                  Text(
                    '-${Formatters.currency(cart.totalDiscounts, symbol: sym)}',
                    style: const TextStyle(color: AppTheme.accentTeal),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Tax',
                      style: TextStyle(color: AppTheme.textSecondary)),
                  Text(Formatters.currency(cart.taxTotal, symbol: sym)),
                ],
              ),
              const Divider(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Total',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  AppTheme.gradientText(
                    Formatters.currency(cart.grandTotal, symbol: sym),
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (business.kotEnabled && business.kotBeforePayment && !cart.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: OutlinedButton.icon(
                    onPressed: () => _sendPrePaymentKot(business, cart),
                    icon: const Icon(Icons.kitchen_rounded),
                    label: Text(
                      cart.kotSent ? 'Reprint Pre-Payment KOT' : 'Send KOT to Kitchen',
                    ),
                  ),
                ),
              ElevatedButton.icon(
                onPressed: cart.isEmpty
                    ? null
                    : () {
                        if (isBottomSheet) Navigator.pop(context);
                        _proceedToPayment();
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryBlue,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(double.infinity, 52),
                ),
                icon: const Icon(Icons.payment_rounded),
                label: Text(
                  'Proceed to Payment • ${Formatters.currency(cart.grandTotal, symbol: sym)}',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _qtyBtn(IconData icon, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.borderColor),
        ),
        child: Icon(icon, size: 16, color: AppTheme.textPrimary),
      ),
    );
  }
}

class _CartLineEditDialog extends ConsumerStatefulWidget {
  final CartLine line;
  final String sym;

  const _CartLineEditDialog({required this.line, required this.sym});

  @override
  ConsumerState<_CartLineEditDialog> createState() =>
      _CartLineEditDialogState();
}

class _CartLineEditDialogState extends ConsumerState<_CartLineEditDialog> {
  late final TextEditingController _discCtrl;
  late final TextEditingController _noteCtrl;
  late DiscountType _discType;

  @override
  void initState() {
    super.initState();
    _discCtrl = TextEditingController(
      text: widget.line.discountValue > 0
          ? widget.line.discountValue.toString()
          : '',
    );
    _noteCtrl = TextEditingController(text: widget.line.specialInstructions);
    _discType = widget.line.discountType;
  }

  @override
  void dispose() {
    _discCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.line.item.name),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<DiscountType>(
            segments: [
              ButtonSegment(
                value: DiscountType.fixed,
                label: Text('Flat (${widget.sym})'),
              ),
              const ButtonSegment(
                value: DiscountType.percent,
                label: Text('Percent (%)'),
              ),
            ],
            selected: {_discType},
            onSelectionChanged: (s) => setState(() => _discType = s.first),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _discCtrl,
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: _discType == DiscountType.percent
                  ? 'Item Discount (%)'
                  : 'Item Discount (${widget.sym})',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(
              labelText: 'Special Instructions / Kitchen Note',
              hintText: 'e.g. No onions, extra hot',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () {
            final val = double.tryParse(_discCtrl.text.trim()) ?? 0.0;
            ref.read(cartProvider.notifier).updateLineDetails(
                  widget.line.item.id!,
                  discountValue: val < 0 ? 0 : val,
                  discountType: _discType,
                  specialInstructions: _noteCtrl.text.trim(),
                );
            Navigator.pop(context);
          },
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

class _OrderDiscountDialog extends ConsumerStatefulWidget {
  final CartState cart;
  final String sym;

  const _OrderDiscountDialog({required this.cart, required this.sym});

  @override
  ConsumerState<_OrderDiscountDialog> createState() =>
      _OrderDiscountDialogState();
}

class _OrderDiscountDialogState extends ConsumerState<_OrderDiscountDialog> {
  late final TextEditingController _discCtrl;
  late DiscountType _discType;

  @override
  void initState() {
    super.initState();
    _discCtrl = TextEditingController(
      text: widget.cart.orderDiscountValue > 0
          ? widget.cart.orderDiscountValue.toString()
          : '',
    );
    _discType = widget.cart.orderDiscountType;
  }

  @override
  void dispose() {
    _discCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Order-Level Discount'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<DiscountType>(
            segments: [
              ButtonSegment(
                value: DiscountType.fixed,
                label: Text('Flat (${widget.sym})'),
              ),
              const ButtonSegment(
                value: DiscountType.percent,
                label: Text('Percent (%)'),
              ),
            ],
            selected: {_discType},
            onSelectionChanged: (s) => setState(() => _discType = s.first),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _discCtrl,
            autofocus: true,
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: _discType == DiscountType.percent
                  ? 'Order Discount (%)'
                  : 'Order Discount (${widget.sym})',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            ref
                .read(cartProvider.notifier)
                .setOrderDiscount(0, DiscountType.fixed);
            Navigator.pop(context);
          },
          child: const Text('Clear'),
        ),
        ElevatedButton(
          onPressed: () {
            final val = double.tryParse(_discCtrl.text.trim()) ?? 0.0;
            ref.read(cartProvider.notifier).setOrderDiscount(val, _discType);
            Navigator.pop(context);
          },
          child: const Text('Apply'),
        ),
      ],
    );
  }
}
