import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/pos_auth_api_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/models/models.dart';

class CategoriesScreen extends ConsumerWidget {
  const CategoriesScreen({super.key});

  Future<void> _openCategoryDialog(
    BuildContext context,
    WidgetRef ref, {
    CategoryModel? existing,
  }) async {
    final auth = ref.read(authProvider);
    final biz = auth.currentBusiness;
    if (biz?.id == null) return;

    CategoryModel? target = existing;
    if (existing?.id != null) {
      try {
        final fetched =
            await ref.read(authProvider.notifier).runWithFreshToken<CategoryModel>(
                  (token) => ref.read(posCategoryApiServiceProvider).getCategory(
                        accessToken: token,
                        businessId: biz!.id!,
                        categoryId: existing!.id!,
                      ),
                );
        target = fetched;
        await ref.read(posRepositoryProvider).upsertCategoryCache(fetched);
      } on PosApiException catch (e) {
        if (!e.isNetworkError && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(e.message)),
          );
        }
      }
    }

    if (!context.mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _CategoryFormDialog(
        businessId: biz!.id!,
        existing: target,
      ),
    );
    if (saved == true) {
      triggerDataRefresh(ref);
    }
  }

  Future<void> _deleteCategory(
    BuildContext context,
    WidgetRef ref,
    CategoryModel cat,
  ) async {
    final auth = ref.read(authProvider);
    final biz = auth.currentBusiness;
    if (biz?.id == null || cat.id == null) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove "${cat.name}"?'),
        content: const Text(
          'If this category has linked products, it will be safely deactivated instead of deleted to protect historical orders.',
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

    final repo = ref.read(posRepositoryProvider);
    try {
      final outcome = await ref.read(authProvider.notifier).runWithFreshToken(
            (token) => ref.read(posCategoryApiServiceProvider).deleteCategory(
                  accessToken: token,
                  businessId: biz!.id!,
                  categoryId: cat.id!,
                ),
          );
      await repo.applyRemoteCategoryDelete(
        biz!.id!,
        cat.id!,
        hardDeleted: outcome.hardDeleted,
      );
      triggerDataRefresh(ref);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(outcome.message)),
        );
      }
    } on PosApiException catch (e) {
      if (context.mounted) {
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
  Widget build(BuildContext context, WidgetRef ref) {
    final filterMode = ref.watch(categoryFilterModeProvider);
    final categoriesAsync = ref.watch(filteredCategoriesFutureProvider);
    final user = ref.watch(authProvider).currentUser;
    final canEdit = user?.role.canManageCatalog ?? false;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Categories'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => triggerDataRefresh(ref),
          ),
        ],
      ),
      floatingActionButton: canEdit
          ? FloatingActionButton.extended(
              onPressed: () => _openCategoryDialog(context, ref),
              backgroundColor: AppTheme.primaryBlue,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add),
              label: const Text('Add Category'),
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('All'),
                  selected: filterMode == CategoryFilterMode.all,
                  onSelected: (_) => ref
                      .read(categoryFilterModeProvider.notifier)
                      .state = CategoryFilterMode.all,
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Active'),
                  selected: filterMode == CategoryFilterMode.activeOnly,
                  onSelected: (_) => ref
                      .read(categoryFilterModeProvider.notifier)
                      .state = CategoryFilterMode.activeOnly,
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Inactive'),
                  selected: filterMode == CategoryFilterMode.inactiveOnly,
                  onSelected: (_) => ref
                      .read(categoryFilterModeProvider.notifier)
                      .state = CategoryFilterMode.inactiveOnly,
                ),
              ],
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async => triggerDataRefresh(ref),
              child: categoriesAsync.when(
                data: (categories) {
                  if (categories.isEmpty) {
                    return ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(36),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.category_outlined,
                                  size: 56, color: AppTheme.textSecondary),
                              const SizedBox(height: 12),
                              Text(
                                filterMode == CategoryFilterMode.inactiveOnly
                                    ? 'No Inactive Categories'
                                    : 'No Categories Yet',
                                style: const TextStyle(
                                    fontSize: 18, fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Create dynamic categories for your business (e.g. Food, Drinks, Grocery, Accessories).',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: AppTheme.textSecondary),
                              ),
                              if (canEdit &&
                                  filterMode !=
                                      CategoryFilterMode.inactiveOnly) ...[
                                const SizedBox(height: 16),
                                ElevatedButton.icon(
                                  onPressed: () =>
                                      _openCategoryDialog(context, ref),
                                  icon: const Icon(Icons.add),
                                  label: const Text('Create First Category'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    );
                  }

                  return ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
                    itemCount: categories.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (ctx, index) {
                      final cat = categories[index];
                      return Card(
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 6),
                          leading: Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: cat.color.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(iconForName(cat.iconName),
                                color: cat.color),
                          ),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  cat.name,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                              if (!cat.isActive)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AppTheme.borderColor,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Text(
                                    'Inactive',
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: AppTheme.textSecondary),
                                  ),
                                ),
                            ],
                          ),
                          subtitle: Text(
                            cat.description.isNotEmpty
                                ? cat.description
                                : 'Sort order: ${cat.sortOrder}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                          trailing: canEdit
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Edit',
                                      icon: const Icon(Icons.edit_outlined),
                                      onPressed: () => _openCategoryDialog(
                                        context,
                                        ref,
                                        existing: cat,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Delete / Deactivate',
                                      icon: const Icon(
                                        Icons.delete_outline,
                                        color: AppTheme.dangerRed,
                                      ),
                                      onPressed: () =>
                                          _deleteCategory(context, ref, cat),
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
                error: (err, _) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Error: $err',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: AppTheme.dangerRed),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: () => triggerDataRefresh(ref),
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Retry'),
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
}

class _CategoryFormDialog extends ConsumerStatefulWidget {
  final int businessId;
  final CategoryModel? existing;

  const _CategoryFormDialog({
    required this.businessId,
    this.existing,
  });

  @override
  ConsumerState<_CategoryFormDialog> createState() =>
      _CategoryFormDialogState();
}

class _CategoryFormDialogState extends ConsumerState<_CategoryFormDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _orderCtrl;
  late int _selectedColor;
  late String _selectedIcon;
  late bool _isActive;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _descCtrl = TextEditingController(text: e?.description ?? '');
    _orderCtrl = TextEditingController(text: (e?.sortOrder ?? 0).toString());
    _selectedColor = e?.colorValue ?? kCategoryColorPalette.first;
    _selectedIcon = e?.iconName ?? 'category';
    _isActive = e?.isActive ?? true;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _orderCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Category name is required.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final repo = ref.read(posRepositoryProvider);
      final model = CategoryModel(
        id: widget.existing?.id,
        businessId: widget.businessId,
        name: name,
        description: _descCtrl.text.trim(),
        colorValue: _selectedColor,
        iconName: _selectedIcon,
        sortOrder: int.tryParse(_orderCtrl.text.trim()) ?? 0,
        isActive: _isActive,
        createdAt: widget.existing?.createdAt ?? DateTime.now(),
      );
      final api = ref.read(posCategoryApiServiceProvider);
      final saved = await ref.read(authProvider.notifier).runWithFreshToken(
            (token) => widget.existing == null
                ? api.createCategory(
                    accessToken: token,
                    businessId: widget.businessId,
                    category: model,
                  )
                : api.updateCategory(
                    accessToken: token,
                    businessId: widget.businessId,
                    category: model,
                  ),
          );
      await repo.upsertCategoryCache(saved);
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
      title: Text(widget.existing == null ? 'Add Category' : 'Edit Category'),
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
            TextField(
              controller: _nameCtrl,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Category Name *',
                hintText: 'e.g. Food, Drinks, Grocery, Accessories',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _descCtrl,
              decoration: const InputDecoration(
                labelText: 'Description (optional)',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _orderCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Display Sort Order',
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Color',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: kCategoryColorPalette.map((colorVal) {
                final active = _selectedColor == colorVal;
                return GestureDetector(
                  onTap: () => setState(() => _selectedColor = colorVal),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: Color(colorVal),
                      shape: BoxShape.circle,
                      border: active
                          ? Border.all(color: Colors.white, width: 2.5)
                          : null,
                    ),
                    child: active
                        ? const Icon(Icons.check, color: Colors.white, size: 18)
                        : null,
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
            const Text(
              'Icon',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: kCategoryIcons.entries.map((entry) {
                final active = _selectedIcon == entry.key;
                return InkWell(
                  onTap: () => setState(() => _selectedIcon = entry.key),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: active
                          ? Color(_selectedColor).withValues(alpha: 0.16)
                          : AppTheme.surfaceBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: active
                            ? Color(_selectedColor)
                            : AppTheme.borderColor,
                      ),
                    ),
                    child: Icon(
                      entry.value,
                      size: 20,
                      color: active
                          ? Color(_selectedColor)
                          : AppTheme.textSecondary,
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Active in POS'),
              value: _isActive,
              onChanged: (v) => setState(() => _isActive = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: Text(widget.existing == null ? 'Create' : 'Save'),
        ),
      ],
    );
  }
}
