import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/item_image_service.dart';
import '../../../core/services/pos_auth_api_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/models/models.dart';
import '../../../shared/widgets/item_image_widget.dart';
import '../../categories/screens/categories_screen.dart';

class ItemsScreen extends ConsumerStatefulWidget {
  const ItemsScreen({super.key});

  @override
  ConsumerState<ItemsScreen> createState() => _ItemsScreenState();
}

class _ItemsScreenState extends ConsumerState<ItemsScreen> {
  int? _selectedCategoryId;
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _openItemDialog({
    required List<CategoryModel> categories,
    PosItem? existing,
  }) async {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz?.id == null) return;

    if (categories.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please create at least one category before adding items.'),
        ),
      );
      return;
    }

    PosItem? target = existing;
    if (existing?.id != null) {
      try {
        final fetched =
            await ref.read(authProvider.notifier).runWithFreshToken<PosItem>(
                  (token) => ref.read(posItemApiServiceProvider).getItem(
                        accessToken: token,
                        businessId: biz!.id!,
                        itemId: existing!.id!,
                      ),
                );
        target = fetched;
        await ref.read(posRepositoryProvider).upsertItemCache(fetched);
      } on PosApiException catch (e) {
        if (!e.isNetworkError && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(e.message)),
          );
        }
      }
    }

    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _ItemFormDialog(
        business: biz!,
        categories: categories,
        existing: target,
      ),
    );
    if (saved == true) {
      triggerDataRefresh(ref);
    }
  }

  Future<void> _deleteItem(PosItem item) async {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz?.id == null || item.id == null) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove "${item.name}"?'),
        content: const Text(
          'If this item appears in past sales, it will be safely deactivated instead of deleted to protect order history.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.dangerRed),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      final outcome = await ref.read(authProvider.notifier).runWithFreshToken(
            (token) => ref.read(posItemApiServiceProvider).deleteItem(
                  accessToken: token,
                  businessId: biz!.id!,
                  itemId: item.id!,
                ),
          );
      await ref.read(posRepositoryProvider).applyRemoteItemDelete(
            biz!.id!,
            item.id!,
            hardDeleted: outcome.hardDeleted,
          );
      triggerDataRefresh(ref);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(outcome.message)));
      }
    } on PosApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message),
            backgroundColor: AppTheme.dangerRed,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final business = auth.currentBusiness;
    final canEdit = auth.currentUser?.role.canManageCatalog ?? false;
    final categoriesAsync = ref.watch(categoriesFutureProvider);
    final itemsAsync = ref.watch(itemsFutureProvider);

    if (business == null) return const SizedBox.shrink();
    final sym = business.currencySymbol;

    final categories = categoriesAsync.valueOrNull ?? [];
    final catMap = {for (final c in categories) c.id!: c};

    return Scaffold(
      appBar: AppBar(
        title: const Text('Items & Menu'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => triggerDataRefresh(ref),
          ),
          if (canEdit)
            IconButton(
              tooltip: 'Manage Categories',
              icon: const Icon(Icons.category_outlined),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const CategoriesScreen()),
              ),
            ),
        ],
      ),
      floatingActionButton: canEdit
          ? FloatingActionButton.extended(
              onPressed: () => _openItemDialog(categories: categories),
              backgroundColor: AppTheme.primaryBlue,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add),
              label: const Text('Add Item'),
            )
          : null,
      body: Column(
        children: [
          // Search + Category Filter Bar
          Container(
            color: AppTheme.primaryNavy,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              children: [
                TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: 'Search by item name or SKU / barcode...',
                    prefixIcon: const Icon(Icons.search_rounded),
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
                  const SizedBox(height: 10),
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

          Expanded(
            child: itemsAsync.when(
              data: (allItems) {
                final filtered = allItems.where((item) {
                  if (_selectedCategoryId != null &&
                      item.categoryId != _selectedCategoryId) {
                    return false;
                  }
                  if (_searchQuery.isNotEmpty) {
                    final matchName =
                        item.name.toLowerCase().contains(_searchQuery);
                    final matchSku =
                        item.skuBarcode.toLowerCase().contains(_searchQuery);
                    if (!matchName && !matchSku) return false;
                  }
                  return true;
                }).toList();

                if (allItems.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.inventory_2_outlined,
                              size: 56, color: AppTheme.textSecondary),
                          const SizedBox(height: 12),
                          const Text(
                            'Your Menu / Catalogue is Empty',
                            style: TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Add categories and products dynamically, or optionally load a starter catalogue for your business type.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppTheme.textSecondary),
                          ),
                          const SizedBox(height: 16),
                          if (canEdit)
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              alignment: WrapAlignment.center,
                              children: [
                                if (categories.isEmpty)
                                  ElevatedButton.icon(
                                    onPressed: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => const CategoriesScreen(),
                                      ),
                                    ),
                                    icon: const Icon(Icons.category_rounded),
                                    label: const Text('Create Categories'),
                                  )
                                else
                                  ElevatedButton.icon(
                                    onPressed: () =>
                                        _openItemDialog(categories: categories),
                                    icon: const Icon(Icons.add),
                                    label: const Text('Add First Item'),
                                  ),
                                OutlinedButton.icon(
                                  onPressed: () async {
                                    await ref
                                        .read(posRepositoryProvider)
                                        .seedSampleCatalogueForBusiness(business);
                                    triggerDataRefresh(ref);
                                  },
                                  icon: const Icon(Icons.auto_awesome_outlined),
                                  label: const Text('Load Sample Menu'),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  );
                }

                if (filtered.isEmpty) {
                  return const Center(
                    child: Text('No items match your current filter.'),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (ctx, index) {
                    final item = filtered[index];
                    final catName = catMap[item.categoryId]?.name ?? 'General';
                    return Card(
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        leading: ItemImageThumbnail(
                          imagePath: item.imagePath,
                          name: item.name,
                          colorValue: item.colorValue,
                          size: 46,
                          borderRadius: 12,
                          fontSize: 20,
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                item.name,
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                            Text(
                              Formatters.currency(item.sellingPrice, symbol: sym),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: AppTheme.accentCoral,
                                fontSize: 15,
                              ),
                            ),
                          ],
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              _pill(catName, AppTheme.primaryBlue),
                              if (item.skuBarcode.isNotEmpty)
                                _pill('SKU: ${item.skuBarcode}',
                                    AppTheme.textSecondary),
                              if (item.taxRate > 0)
                                _pill('Tax ${item.taxRate.toStringAsFixed(0)}%',
                                    AppTheme.accentAmber),
                              if (item.stockQuantity != null)
                                _pill(
                                  'Stock: ${item.stockQuantity}',
                                  item.stockQuantity! <= 5
                                      ? AppTheme.dangerRed
                                      : AppTheme.accentTeal,
                                ),
                              if (!item.isActive)
                                _pill('Inactive', AppTheme.dangerRed),
                            ],
                          ),
                        ),
                        trailing: canEdit
                            ? PopupMenuButton<String>(
                                onSelected: (action) {
                                  if (action == 'edit') {
                                    _openItemDialog(
                                      categories: categories,
                                      existing: item,
                                    );
                                  } else if (action == 'delete') {
                                    _deleteItem(item);
                                  }
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: 'edit',
                                    child: Text('Edit Item'),
                                  ),
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Text(
                                      'Delete / Deactivate',
                                      style: TextStyle(color: AppTheme.dangerRed),
                                    ),
                                  ),
                                ],
                              )
                            : null,
                      ),
                    );
                  },
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(child: Text('Error: $err')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _pill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _ItemFormDialog extends ConsumerStatefulWidget {
  final Business business;
  final List<CategoryModel> categories;
  final PosItem? existing;

  const _ItemFormDialog({
    required this.business,
    required this.categories,
    this.existing,
  });

  @override
  ConsumerState<_ItemFormDialog> createState() => _ItemFormDialogState();
}

class _ItemFormDialogState extends ConsumerState<_ItemFormDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _skuCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _costCtrl;
  late final TextEditingController _taxCtrl;
  late final TextEditingController _stockCtrl;

  late int _categoryId;
  late int _colorVal;
  late bool _isActive;
  late bool _sellingPriceIncludesTax;
  late bool _costPriceIncludesTax;
  String? _imagePath;
  final List<String> _newlyPickedPaths = [];
  bool _pickingImage = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _skuCtrl = TextEditingController(text: e?.skuBarcode ?? '');
    _priceCtrl = TextEditingController(
      text: e != null ? e.sellingPrice.toStringAsFixed(2) : '',
    );
    _costCtrl = TextEditingController(
      text: e?.costPrice != null ? e!.costPrice!.toStringAsFixed(2) : '',
    );
    _taxCtrl = TextEditingController(
      text: e != null ? e.taxRate.toString() : '',
    );
    _stockCtrl = TextEditingController(
      text: e?.stockQuantity?.toString() ?? '',
    );

    int initialCat = e?.categoryId ?? widget.categories.first.id!;
    if (!widget.categories.any((c) => c.id == initialCat)) {
      initialCat = widget.categories.first.id!;
    }
    _categoryId = initialCat;
    _colorVal = e?.colorValue ?? kCategoryColorPalette.first;
    _isActive = e?.isActive ?? true;
    _sellingPriceIncludesTax = e?.sellingPriceIncludesTax ?? false;
    _costPriceIncludesTax = e?.costPriceIncludesTax ?? false;
    _imagePath = e?.imagePath;
  }

  Future<void> _pickImage(ImageSource source) async {
    if (_pickingImage) return;
    setState(() {
      _pickingImage = true;
      _error = null;
    });
    try {
      final savedPath = await ItemImageService.pickAndSaveImage(source);
      if (!mounted) return;
      if (savedPath != null) {
        _newlyPickedPaths.add(savedPath);
        setState(() => _imagePath = savedPath);
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message ?? 'Could not access ${source == ImageSource.camera ? 'camera' : 'gallery'}.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Failed to select image: $e';
      });
    } finally {
      if (mounted) {
        setState(() => _pickingImage = false);
      }
    }
  }

  Future<void> _cleanupUnusedPickedImages({required String? keepPath}) async {
    for (final path in _newlyPickedPaths) {
      if (path != keepPath) {
        await ItemImageService.deleteManagedImage(path);
      }
    }
  }

  Future<void> _cancel() async {
    await _cleanupUnusedPickedImages(keepPath: widget.existing?.imagePath);
    if (mounted) Navigator.pop(context, false);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _skuCtrl.dispose();
    _priceCtrl.dispose();
    _costCtrl.dispose();
    _taxCtrl.dispose();
    _stockCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    final price = double.tryParse(_priceCtrl.text.trim());
    final rawTax = _taxCtrl.text.trim();
    final bool hasExplicitTax = rawTax.isNotEmpty;
    final parsedTax = hasExplicitTax ? double.tryParse(rawTax) : null;
    final cost = _costCtrl.text.trim().isEmpty
        ? null
        : double.tryParse(_costCtrl.text.trim());
    final stock = _stockCtrl.text.trim().isEmpty
        ? null
        : int.tryParse(_stockCtrl.text.trim());

    if (name.isEmpty) {
      setState(() => _error = 'Item name is required.');
      return;
    }
    if (price == null || price < 0) {
      setState(() => _error = 'Enter a valid selling price.');
      return;
    }
    if (hasExplicitTax && (parsedTax == null || parsedTax < 0 || parsedTax > 100)) {
      setState(() => _error = 'Enter a valid tax percentage (0 - 100).');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final repo = ref.read(posRepositoryProvider);
      final api = ref.read(posItemApiServiceProvider);
      final authNotifier = ref.read(authProvider.notifier);
      final businessId = widget.business.id!;
      final item = PosItem(
        id: widget.existing?.id,
        businessId: businessId,
        categoryId: _categoryId,
        name: name,
        skuBarcode: _skuCtrl.text.trim(),
        sellingPrice: price,
        costPrice: cost,
        taxRate: (parsedTax ?? widget.business.defaultTaxRate).clamp(0, 100),
        sellingPriceIncludesTax: _sellingPriceIncludesTax,
        costPriceIncludesTax: _costPriceIncludesTax,
        stockQuantity: stock,
        imagePath: _imagePath,
        colorValue: _colorVal,
        isActive: _isActive,
        createdAt: widget.existing?.createdAt ?? DateTime.now(),
      );

      PosItem saved = await authNotifier.runWithFreshToken(
        (token) => widget.existing == null
            ? api.createItem(
                accessToken: token,
                businessId: businessId,
                item: item,
                taxRateOverride: parsedTax?.clamp(0, 100),
                useExplicitTaxRate: hasExplicitTax,
              )
            : api.updateItem(
                accessToken: token,
                businessId: businessId,
                item: item,
                taxRateOverride: parsedTax?.clamp(0, 100),
                useExplicitTaxRate: hasExplicitTax,
              ),
      );

      // Sync item image with backend if newly picked or explicitly removed
      final pickedNewLocalImage = _imagePath != null &&
          !isRemoteImageUrl(_imagePath) &&
          _imagePath != widget.existing?.imagePath;
      final removedExistingImage =
          _imagePath == null && widget.existing?.imagePath != null;

      if (saved.id != null && pickedNewLocalImage) {
        final remoteUrl = await authNotifier.runWithFreshToken(
          (token) => api.uploadItemImage(
            accessToken: token,
            businessId: businessId,
            itemId: saved.id!,
            localFilePath: _imagePath!,
          ),
        );
        if (remoteUrl != null && remoteUrl.isNotEmpty) {
          saved = saved.copyWith(imagePath: remoteUrl);
        }
      } else if (saved.id != null && removedExistingImage) {
        await authNotifier.runWithFreshToken(
          (token) => api.deleteItemImage(
            accessToken: token,
            businessId: businessId,
            itemId: saved.id!,
          ),
        );
        saved = saved.copyWith(clearImagePath: true);
      }

      await repo.upsertItemCache(saved);

      await _cleanupUnusedPickedImages(
        keepPath: isRemoteImageUrl(saved.imagePath) ? null : saved.imagePath,
      );
      if (widget.existing?.imagePath != null &&
          !isRemoteImageUrl(widget.existing!.imagePath) &&
          widget.existing!.imagePath != saved.imagePath) {
        await ItemImageService.deleteManagedImage(widget.existing!.imagePath);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.existing == null ? 'Add Product / Menu Item' : 'Edit Item',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null) ...[
              Text(
                _error!,
                style: const TextStyle(
                  color: AppTheme.dangerRed,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
            ],
            // Item Image Picker (Gallery or Camera)
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.surfaceBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.borderColor),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: hasValidItemImage(_imagePath)
                        ? ItemImageView(
                            imagePath: _imagePath!,
                            width: 68,
                            height: 68,
                            fit: BoxFit.cover,
                            errorBuilder: (_) => Container(
                              width: 68,
                              height: 68,
                              color: Color(_colorVal).withValues(alpha: 0.14),
                              alignment: Alignment.center,
                              child: Icon(
                                Icons.broken_image_outlined,
                                size: 26,
                                color: Color(_colorVal),
                              ),
                            ),
                          )
                        : Container(
                            width: 68,
                            height: 68,
                            color: Color(_colorVal).withValues(alpha: 0.14),
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.add_a_photo_outlined,
                              size: 26,
                              color: Color(_colorVal),
                            ),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Item Image (optional)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _pickingImage
                                  ? null
                                  : () => _pickImage(ImageSource.gallery),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                visualDensity: VisualDensity.compact,
                              ),
                              icon: const Icon(
                                Icons.photo_library_outlined,
                                size: 16,
                              ),
                              label: const Text(
                                'Gallery',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: _pickingImage
                                  ? null
                                  : () => _pickImage(ImageSource.camera),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                visualDensity: VisualDensity.compact,
                              ),
                              icon: const Icon(
                                Icons.camera_alt_outlined,
                                size: 16,
                              ),
                              label: const Text(
                                'Camera',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                            if (_imagePath != null)
                              TextButton.icon(
                                onPressed: _pickingImage
                                    ? null
                                    : () => setState(() => _imagePath = null),
                                style: TextButton.styleFrom(
                                  foregroundColor: AppTheme.dangerRed,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.compact,
                                ),
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 16,
                                ),
                                label: const Text(
                                  'Remove',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameCtrl,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Item Name *',
                hintText: 'e.g. Classic Burger, Rice 2kg',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: _categoryId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Category *'),
              items: widget.categories
                  .map((c) => DropdownMenuItem(
                        value: c.id!,
                        child: Text(
                          c.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ))
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _categoryId = v);
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _priceCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText:
                          'Selling Price (${widget.business.currencySymbol}) *',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _taxCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Tax (%)',
                      hintText:
                          'Default (${widget.business.defaultTaxRate.toStringAsFixed(0)}%)',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _skuCtrl,
              decoration: const InputDecoration(
                labelText: 'SKU / Barcode (optional)',
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _costCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Cost Price (opt)',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _stockCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Stock Qty (opt)',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              'Tile Accent Color',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: kCategoryColorPalette.map((c) {
                final active = _colorVal == c;
                return GestureDetector(
                  onTap: () => setState(() => _colorVal = c),
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: Color(c),
                      shape: BoxShape.circle,
                      border: active
                          ? Border.all(color: Colors.white, width: 2.5)
                          : null,
                    ),
                    child: active
                        ? const Icon(Icons.check, size: 16, color: Colors.white)
                        : null,
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Selling Price Includes Tax'),
              value: _sellingPriceIncludesTax,
              onChanged: (v) => setState(() => _sellingPriceIncludesTax = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Cost Price Includes Tax'),
              value: _costPriceIncludesTax,
              onChanged: (v) => setState(() => _costPriceIncludesTax = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Active (available in POS)'),
              value: _isActive,
              onChanged: (v) => setState(() => _isActive = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : _cancel,
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: Text(widget.existing == null ? 'Add Item' : 'Save Changes'),
        ),
      ],
    );
  }
}
