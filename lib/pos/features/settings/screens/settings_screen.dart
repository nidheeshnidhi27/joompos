import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/pos_auth_api_service.dart';
import '../../../core/services/printer_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/models/models.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  final int initialTab;
  const SettingsScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // Business form controllers
  final _bizNameCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _countryCtrl = TextEditingController();
  final _timezoneCtrl = TextEditingController();
  final _vatNumberCtrl = TextEditingController();
  final _taxCtrl = TextEditingController();
  final _defaultDiscountValCtrl = TextEditingController();
  final _headerCtrl = TextEditingController();
  final _footerCtrl = TextEditingController();
  BusinessType _bizType = BusinessType.retail;
  CurrencyOption _currency = CurrencyOption.defaults.first;
  bool _tipsEnabled = false;
  String? _defaultDiscountType; // null | 'percent' | 'fixed'
  bool _kotEnabled = false;
  bool _kotBeforePayment = false;
  bool _cashEnabled = true;
  bool _cardEnabled = true;
  bool _splitEnabled = true;
  bool _loadingBusiness = false;
  bool _savingBusiness = false;

  List<AppUser> _staff = [];
  List<PrinterConfig> _printers = [];
  List<SyncQueueItem> _syncQueue = [];
  SunmiPrinterStatus? _sunmiStatus;
  int? _testingPrinterId;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 3),
    );
    _initBusinessForm();
    _refreshBusinessFromServer();
    _loadAuxData();
  }

  void _initBusinessForm() {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz == null) return;
    _bizNameCtrl.text = biz.name;
    _addressCtrl.text = biz.address;
    _countryCtrl.text = biz.country;
    _timezoneCtrl.text = biz.timezone;
    _vatNumberCtrl.text = biz.vatNumber;
    _taxCtrl.text = biz.defaultTaxRate.toString();
    _tipsEnabled = biz.tipsEnabled;
    _defaultDiscountType = (biz.defaultDiscountType == 'percent' ||
            biz.defaultDiscountType == 'fixed')
        ? biz.defaultDiscountType
        : null;
    _defaultDiscountValCtrl.text = biz.defaultDiscountValue > 0
        ? biz.defaultDiscountValue.toString()
        : '';
    _headerCtrl.text = biz.receiptHeader;
    _footerCtrl.text = biz.receiptFooter;
    _bizType = biz.businessType;
    _currency = CurrencyOption.defaults.firstWhere(
      (c) => c.code == biz.currencyCode,
      orElse: () => CurrencyOption(
        biz.currencyCode,
        biz.currencySymbol,
        biz.currencyCode,
      ),
    );
    _kotEnabled = biz.kotEnabled;
    _kotBeforePayment = biz.kotBeforePayment;
    _cashEnabled = biz.cashEnabled;
    _cardEnabled = biz.cardEnabled;
    _splitEnabled = biz.splitEnabled && biz.cashEnabled && biz.cardEnabled;
  }

  Future<void> _refreshBusinessFromServer({bool showMessage = false}) async {
    if (mounted) setState(() => _loadingBusiness = true);
    try {
      await ref.read(authProvider.notifier).fetchBusinessProfile();
      if (!mounted) return;
      setState(() {
        _initBusinessForm();
        _loadingBusiness = false;
      });
      if (showMessage) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Business profile refreshed from server.'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } on PosApiException catch (e) {
      if (!mounted) return;
      setState(() => _loadingBusiness = false);
      if (showMessage) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message),
            backgroundColor: AppTheme.dangerRed,
          ),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _loadingBusiness = false);
    }
  }

  Future<void> _loadAuxData() async {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz?.id == null) return;
    final repo = ref.read(posRepositoryProvider);
    final staff = await repo.getStaffForBusiness(biz!.id!);
    final printers = await repo.getPrinters(biz.id!);
    final queue = await repo.getSyncQueue(biz.id!);
    final sunmiStatus =
        await ref.read(printerServiceProvider).getSunmiPrinterStatus();
    if (!mounted) return;
    setState(() {
      _staff = staff;
      _printers = printers;
      _syncQueue = queue;
      _sunmiStatus = sunmiStatus;
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _bizNameCtrl.dispose();
    _addressCtrl.dispose();
    _countryCtrl.dispose();
    _timezoneCtrl.dispose();
    _vatNumberCtrl.dispose();
    _taxCtrl.dispose();
    _defaultDiscountValCtrl.dispose();
    _headerCtrl.dispose();
    _footerCtrl.dispose();
    super.dispose();
  }

  Future<void> _selectCurrency(CurrencyOption option) async {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz == null || _savingBusiness) return;
    final previous = _currency;
    setState(() {
      _currency = option;
      _savingBusiness = true;
    });
    final updated = biz.copyWith(
      currencyCode: option.code,
      currencySymbol: option.symbol,
    );
    try {
      await ref.read(authProvider.notifier).updateBusiness(
        updated,
        partialFields: {
          'currency_code': option.code,
          'currency_symbol': option.symbol,
        },
      );
      if (!mounted) return;
      setState(() {
        _initBusinessForm();
        _savingBusiness = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Currency updated to ${option.name} (${option.code}) across app & receipts.',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    } on PosApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _currency = previous;
        _savingBusiness = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppTheme.dangerRed,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _currency = previous;
        _savingBusiness = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to update currency: $e'),
          backgroundColor: AppTheme.dangerRed,
        ),
      );
    }
  }

  void _toggleCash(bool enabled) {
    if (!enabled && !_cardEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'At least one payment method (Cash or Card) must stay enabled.',
          ),
          backgroundColor: AppTheme.dangerRed,
        ),
      );
      return;
    }
    setState(() {
      _cashEnabled = enabled;
      if (!enabled) _splitEnabled = false;
    });
  }

  void _toggleCard(bool enabled) {
    if (!enabled && !_cashEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'At least one payment method (Cash or Card) must stay enabled.',
          ),
          backgroundColor: AppTheme.dangerRed,
        ),
      );
      return;
    }
    setState(() {
      _cardEnabled = enabled;
      if (!enabled) _splitEnabled = false;
    });
  }

  void _toggleSplit(bool enabled) {
    if (enabled && (!_cashEnabled || !_cardEnabled)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Split Payments require both Cash and Card to be enabled.',
          ),
          backgroundColor: AppTheme.dangerRed,
        ),
      );
      return;
    }
    setState(() => _splitEnabled = enabled);
  }

  Future<void> _saveBusinessSettings() async {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz == null || _savingBusiness) return;

    final name = _bizNameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Business name is required.'),
          backgroundColor: AppTheme.dangerRed,
        ),
      );
      return;
    }

    final parsedTax = double.tryParse(_taxCtrl.text.trim());
    if (parsedTax == null || parsedTax < 0 || parsedTax > 100) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Default tax must be a valid number between 0 and 100.'),
          backgroundColor: AppTheme.dangerRed,
        ),
      );
      return;
    }

    double parsedDefaultDiscount = 0.0;
    if (_defaultDiscountType != null) {
      final rawDisc = double.tryParse(_defaultDiscountValCtrl.text.trim());
      if (rawDisc == null || rawDisc < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Enter a valid non-negative default discount value.'),
            backgroundColor: AppTheme.dangerRed,
          ),
        );
        return;
      }
      if (_defaultDiscountType == 'percent' && rawDisc > 100) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Percentage default discount cannot exceed 100%.'),
            backgroundColor: AppTheme.dangerRed,
          ),
        );
        return;
      }
      parsedDefaultDiscount = rawDisc;
    }

    if (!_cashEnabled && !_cardEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'At least one of Cash or Card payments must remain enabled.',
          ),
          backgroundColor: AppTheme.dangerRed,
        ),
      );
      return;
    }

    final effectiveSplit = _splitEnabled && _cashEnabled && _cardEnabled;
    final updated = biz.copyWith(
      name: name,
      businessType: _bizType,
      address: _addressCtrl.text.trim(),
      country: _countryCtrl.text.trim().isNotEmpty
          ? _countryCtrl.text.trim()
          : 'United Kingdom',
      currencyCode: _currency.code,
      currencySymbol: _currency.symbol,
      timezone: _timezoneCtrl.text.trim().isNotEmpty
          ? _timezoneCtrl.text.trim()
          : 'Europe/London',
      vatNumber: _vatNumberCtrl.text.trim(),
      defaultTaxRate: parsedTax,
      tipsEnabled: _tipsEnabled,
      defaultDiscountType: _defaultDiscountType,
      clearDefaultDiscountType: _defaultDiscountType == null,
      defaultDiscountValue:
          _defaultDiscountType != null ? parsedDefaultDiscount : 0.0,
      kotEnabled: _kotEnabled,
      kotBeforePayment: _kotEnabled ? _kotBeforePayment : false,
      cashEnabled: _cashEnabled,
      cardEnabled: _cardEnabled,
      splitEnabled: effectiveSplit,
      receiptHeader: _headerCtrl.text.trim(),
      receiptFooter: _footerCtrl.text.trim(),
    );

    setState(() => _savingBusiness = true);
    try {
      await ref.read(authProvider.notifier).updateBusiness(updated);
      if (!mounted) return;
      setState(() {
        _initBusinessForm();
        _savingBusiness = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Business settings saved to server.')),
      );
    } on PosApiException catch (e) {
      if (!mounted) return;
      setState(() => _savingBusiness = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppTheme.dangerRed,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _savingBusiness = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to save business settings: $e'),
          backgroundColor: AppTheme.dangerRed,
        ),
      );
    }
  }

  Future<void> _addStaffDialog() async {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz?.id == null) return;
    final added = await showDialog<bool>(
      context: context,
      builder: (_) => _AddStaffDialog(businessId: biz!.id!),
    );
    if (added == true) {
      await _loadAuxData();
    }
  }

  Future<void> _addPrinterDialog({PrinterConfig? existing}) async {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz?.id == null) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _AddPrinterDialog(
        businessId: biz!.id!,
        sunmiDetected: _sunmiStatus?.available ?? false,
        existingPrinter: existing,
      ),
    );
    if (saved == true) {
      await _loadAuxData();
    }
  }

  Future<void> _quickAddSunmiPrinter() async {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz?.id == null) return;
    final paperMm = (_sunmiStatus?.paperSpec == '80mm') ? 80 : 58;
    final model = (_sunmiStatus?.printerModel.isNotEmpty ?? false)
        ? 'Sunmi ${_sunmiStatus!.printerModel} Built-in'
        : 'Sunmi Built-in Thermal Printer';
    await ref.read(posRepositoryProvider).savePrinter(
          PrinterConfig(
            businessId: biz!.id!,
            name: model,
            printerType: 'sunmi_builtin',
            role: 'both',
            paperWidthMm: paperMm,
            isDefault: true,
          ),
        );
    await _loadAuxData();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Added $model as default printer.')),
    );
  }

  Future<void> _testPrint(PrinterConfig printer) async {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz == null) return;
    setState(() => _testingPrinterId = printer.id);
    final printerService = ref.read(printerServiceProvider);
    final text = printerService.buildTestPrintText(
      business: biz,
      printer: printer,
    );
    final result = await printerService.printText(
      content: text,
      jobType: 'test',
      printer: printer,
    );
    if (!mounted) return;
    setState(() => _testingPrinterId = null);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.message),
        backgroundColor: result.success ? null : AppTheme.dangerRed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).currentUser;
    final biz = ref.watch(authProvider).currentBusiness;
    if (user == null || biz == null) return const SizedBox.shrink();

    final canManageBiz = user.role.canManageBusiness;
    final canManageStaff = user.role.canManageStaff;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        actions: [
          IconButton(
            tooltip: 'Refresh from server',
            icon: _loadingBusiness
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.refresh_rounded),
            onPressed: _loadingBusiness
                ? null
                : () async {
                    await _refreshBusinessFromServer(showMessage: true);
                    await _loadAuxData();
                  },
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: AppTheme.accentTeal,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          isScrollable: true,
          tabs: const [
            Tab(text: 'Business'),
            Tab(text: 'Staff & PINs'),
            Tab(text: 'Printers'),
            Tab(text: 'Offline Sync'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          // 1. Business Settings
          SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_loadingBusiness)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 12),
                            child: LinearProgressIndicator(minHeight: 3),
                          ),
                        TextField(
                          controller: _bizNameCtrl,
                          enabled: canManageBiz && !_savingBusiness,
                          decoration: const InputDecoration(labelText: 'Business Name *'),
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<BusinessType>(
                          initialValue: _bizType,
                          decoration: const InputDecoration(labelText: 'Business Type'),
                          items: BusinessType.values
                              .map((t) => DropdownMenuItem(value: t, child: Text(t.label)))
                              .toList(),
                          onChanged: (canManageBiz && !_savingBusiness)
                              ? (v) {
                                  if (v != null) {
                                    setState(() => _bizType = v);
                                  }
                                }
                              : null,
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _addressCtrl,
                          enabled: canManageBiz && !_savingBusiness,
                          decoration: const InputDecoration(labelText: 'Address'),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _countryCtrl,
                          enabled: canManageBiz && !_savingBusiness,
                          decoration: const InputDecoration(
                            labelText: 'Country',
                            hintText: 'e.g. United Kingdom',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _timezoneCtrl,
                          enabled: canManageBiz && !_savingBusiness,
                          decoration: const InputDecoration(
                            labelText: 'Timezone',
                            hintText: 'e.g. Europe/London',
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Currency Symbol (App & Receipts)',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: CurrencyOption.defaults.map((c) {
                            final selected = _currency.code == c.code;
                            return ChoiceChip(
                              label: Text(
                                '${c.symbol.trim()}  ${c.name.split(' ').first} (${c.code})',
                              ),
                              selected: selected,
                              labelStyle: TextStyle(
                                color: selected
                                    ? Colors.white
                                    : AppTheme.textPrimary,
                                fontWeight: FontWeight.w700,
                              ),
                              onSelected: (canManageBiz && !_savingBusiness)
                                  ? (_) => _selectCurrency(c)
                                  : null,
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: _taxCtrl,
                          enabled: canManageBiz && !_savingBusiness,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Default Tax (%)',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _vatNumberCtrl,
                          enabled: canManageBiz && !_savingBusiness,
                          decoration: const InputDecoration(
                            labelText: 'VAT Number',
                            hintText: 'e.g. GB123456789',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _headerCtrl,
                          enabled: canManageBiz && !_savingBusiness,
                          decoration: const InputDecoration(
                            labelText: 'Receipt Header',
                            hintText: 'e.g. Welcome!',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _footerCtrl,
                          enabled: canManageBiz && !_savingBusiness,
                          decoration: const InputDecoration(
                            labelText: 'Receipt Footer',
                            hintText: 'e.g. Thank you for your business!',
                          ),
                        ),
                        const Divider(height: 24),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Enable Tips on Checkout'),
                          subtitle: const Text(
                            'Allow cashiers to add customer tips on orders',
                          ),
                          value: _tipsEnabled,
                          onChanged: (canManageBiz && !_savingBusiness)
                              ? (v) => setState(() => _tipsEnabled = v)
                              : null,
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String?>(
                          key: ValueKey(_defaultDiscountType),
                          initialValue: _defaultDiscountType,
                          decoration: const InputDecoration(
                            labelText: 'Default Order Discount',
                          ),
                          items: const [
                            DropdownMenuItem<String?>(
                              value: null,
                              child: Text('None'),
                            ),
                            DropdownMenuItem<String?>(
                              value: 'percent',
                              child: Text('Percentage (%)'),
                            ),
                            DropdownMenuItem<String?>(
                              value: 'fixed',
                              child: Text('Fixed Amount'),
                            ),
                          ],
                          onChanged: (canManageBiz && !_savingBusiness)
                              ? (v) => setState(() {
                                    _defaultDiscountType = v;
                                    if (v == null) {
                                      _defaultDiscountValCtrl.clear();
                                    }
                                  })
                              : null,
                        ),
                        if (_defaultDiscountType != null) ...[
                          const SizedBox(height: 12),
                          TextField(
                            controller: _defaultDiscountValCtrl,
                            enabled: canManageBiz && !_savingBusiness,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText: _defaultDiscountType == 'percent'
                                  ? 'Default Discount Value (%)'
                                  : 'Default Discount Value (${_currency.symbol})',
                              hintText: _defaultDiscountType == 'percent'
                                  ? 'e.g. 5.0'
                                  : 'e.g. 2.00',
                            ),
                          ),
                        ],
                        const Divider(height: 24),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Enable Restaurant KOT Printing'),
                          subtitle: const Text(
                            'Shows table numbers and Kitchen Order Tickets',
                          ),
                          value: _kotEnabled,
                          onChanged: (canManageBiz && !_savingBusiness)
                              ? (v) => setState(() {
                                    _kotEnabled = v;
                                    if (!v) _kotBeforePayment = false;
                                  })
                              : null,
                        ),
                        if (_kotEnabled)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Allow KOT Before Payment'),
                            value: _kotBeforePayment,
                            onChanged: (canManageBiz && !_savingBusiness)
                                ? (v) => setState(() => _kotBeforePayment = v)
                                : null,
                          ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Cash Payments'),
                          value: _cashEnabled,
                          onChanged: (canManageBiz && !_savingBusiness)
                              ? _toggleCash
                              : null,
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Card Payments (JOOPAY)'),
                          value: _cardEnabled,
                          onChanged: (canManageBiz && !_savingBusiness)
                              ? _toggleCard
                              : null,
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Split Payments'),
                          subtitle: const Text(
                            'Requires both Cash and Card to be enabled',
                          ),
                          value: _splitEnabled,
                          onChanged: (canManageBiz && !_savingBusiness)
                              ? _toggleSplit
                              : null,
                        ),
                        const SizedBox(height: 14),
                        if (canManageBiz)
                          ElevatedButton.icon(
                            onPressed: _savingBusiness ? null : _saveBusinessSettings,
                            icon: _savingBusiness
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.save_rounded),
                            label: Text(
                              _savingBusiness
                                  ? 'Saving...'
                                  : 'Save Business Settings',
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),

          // 2. Staff & PINs
          Scaffold(
            floatingActionButton: canManageStaff
                ? FloatingActionButton.extended(
                    onPressed: _addStaffDialog,
                    backgroundColor: AppTheme.primaryBlue,
                    foregroundColor: Colors.white,
                    icon: const Icon(Icons.person_add_alt_1),
                    label: const Text('Add Staff'),
                  )
                : null,
            body: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
              itemCount: _staff.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final s = _staff[idx];
                return Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppTheme.primaryBlue.withValues(alpha: 0.12),
                      child: Text(
                        s.name.isNotEmpty ? s.name[0].toUpperCase() : '?',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryBlue,
                        ),
                      ),
                    ),
                    title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${s.role.label} • ${s.mobile} • PIN Protected'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (canManageStaff)
                          IconButton(
                            tooltip: s.role == UserRole.owner
                                ? 'Change Owner PIN'
                                : 'Reset 4-Digit PIN',
                            icon: const Icon(Icons.pin_outlined),
                            onPressed: () async {
                              final message = await showDialog<String>(
                                context: context,
                                builder: (_) => _ResetPinDialog(
                                  businessId: biz.id!,
                                  staff: s,
                                  isOwnerApiChange: s.role == UserRole.owner,
                                ),
                              );
                              if (message != null &&
                                  message.isNotEmpty &&
                                  context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(message)),
                                );
                              }
                            },
                          ),
                        if (s.role == UserRole.owner)
                          const Chip(label: Text('Owner'))
                        else
                          Switch(
                            value: s.isActive,
                            onChanged: canManageStaff
                                ? (v) async {
                                    await ref
                                        .read(posRepositoryProvider)
                                        .toggleStaffActive(biz.id!, s.id!, v);
                                    await _loadAuxData();
                                  }
                                : null,
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          // 3. Printers
          Scaffold(
            floatingActionButton: canManageBiz
                ? FloatingActionButton.extended(
                    onPressed: _addPrinterDialog,
                    backgroundColor: AppTheme.primaryBlue,
                    foregroundColor: Colors.white,
                    icon: const Icon(Icons.print_rounded),
                    label: const Text('Add Printer'),
                  )
                : null,
            body: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
              children: [
                if (_sunmiStatus?.available ?? false) ...[
                  Card(
                    color: _sunmiStatus!.isReady
                        ? AppTheme.accentTeal.withValues(alpha: 0.08)
                        : AppTheme.accentAmber.withValues(alpha: 0.10),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          Icon(
                            _sunmiStatus!.isReady
                                ? Icons.check_circle_outline_rounded
                                : Icons.warning_amber_rounded,
                            color: _sunmiStatus!.isReady
                                ? AppTheme.accentTeal
                                : AppTheme.accentAmber,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Sunmi Built-in Printer Detected${_sunmiStatus!.printerModel.isNotEmpty ? ' (${_sunmiStatus!.printerModel})' : ''}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${_sunmiStatus!.statusMessage}${_sunmiStatus!.paperSpec.isNotEmpty ? ' • ${_sunmiStatus!.paperSpec}' : ''}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (canManageBiz &&
                              !_printers
                                  .any((p) => p.printerType == 'sunmi_builtin'))
                            ElevatedButton(
                              onPressed: _quickAddSunmiPrinter,
                              child: const Text('Use Sunmi'),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                ..._printers.map((p) {
                  final isTesting = _testingPrinterId == p.id;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: (p.isDefault
                                            ? AppTheme.accentTeal
                                            : AppTheme.primaryBlue)
                                        .withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    p.printerType == 'lan'
                                        ? Icons.wifi_rounded
                                        : Icons.print_rounded,
                                    color: p.isDefault
                                        ? AppTheme.accentTeal
                                        : AppTheme.primaryBlue,
                                    size: 22,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            p.name,
                                            style: const TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w700,
                                              color: AppTheme.textPrimary,
                                            ),
                                          ),
                                          if (p.isDefault)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 8,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: AppTheme.accentTeal
                                                    .withValues(alpha: 0.14),
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                              child: const Text(
                                                'DEFAULT',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w800,
                                                  color: AppTheme.accentTeal,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '${p.displayTypeLabel} • ${p.paperWidthMm}mm • Role: ${p.role.toUpperCase()}',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: AppTheme.textSecondary,
                                        ),
                                      ),
                                      if (p.address.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          p.address,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: AppTheme.primaryBlue,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            const Divider(height: 1),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Expanded(
                                  child: Wrap(
                                    spacing: 4,
                                    runSpacing: 2,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      TextButton.icon(
                                        onPressed: isTesting
                                            ? null
                                            : () => _testPrint(p),
                                        style: TextButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          minimumSize: Size.zero,
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        icon: isTesting
                                            ? const SizedBox(
                                                width: 14,
                                                height: 14,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                ),
                                              )
                                            : const Icon(
                                                Icons.receipt_long_outlined,
                                                size: 16,
                                              ),
                                        label: const Text(
                                          'Test Print',
                                          style: TextStyle(fontSize: 13),
                                        ),
                                      ),
                                      if (canManageBiz && !p.isDefault)
                                        TextButton.icon(
                                          onPressed: () async {
                                            await ref
                                                .read(posRepositoryProvider)
                                                .savePrinter(
                                                    p.copyWith(isDefault: true));
                                            await _loadAuxData();
                                            if (!context.mounted) return;
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  '${p.name} set as default printer.',
                                                ),
                                              ),
                                            );
                                          },
                                          style: TextButton.styleFrom(
                                            foregroundColor:
                                                AppTheme.accentAmber,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 4,
                                            ),
                                            minimumSize: Size.zero,
                                            tapTargetSize: MaterialTapTargetSize
                                                .shrinkWrap,
                                            visualDensity:
                                                VisualDensity.compact,
                                          ),
                                          icon: const Icon(
                                            Icons.star_outline_rounded,
                                            size: 16,
                                          ),
                                          label: const Text(
                                            'Set Default',
                                            style: TextStyle(fontSize: 13),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                if (canManageBiz)
                                  IconButton(
                                    tooltip: 'Edit Printer',
                                    padding: const EdgeInsets.all(6),
                                    constraints: const BoxConstraints(),
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 20,
                                      color: AppTheme.textSecondary,
                                    ),
                                    onPressed: () =>
                                        _addPrinterDialog(existing: p),
                                  ),
                                if (canManageBiz) ...[
                                  const SizedBox(width: 4),
                                  IconButton(
                                    tooltip: 'Delete Printer',
                                    padding: const EdgeInsets.all(6),
                                    constraints: const BoxConstraints(),
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 20,
                                      color: AppTheme.dangerRed,
                                    ),
                                    onPressed: () async {
                                      await ref
                                          .read(posRepositoryProvider)
                                          .deletePrinter(biz.id!, p.id!);
                                      await _loadAuxData();
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),

          // 4. Offline Sync Queue
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Local Offline Queue (${_syncQueue.where((e) => e.status == 'pending').length} pending)',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: () async {
                        final count = await ref
                            .read(posRepositoryProvider)
                            .markPendingQueueSynced(biz.id!);
                        triggerDataRefresh(ref);
                        await _loadAuxData();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              count > 0
                                  ? 'Synced $count offline record(s) cleanly.'
                                  : 'All local records are already synced.',
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.sync_rounded),
                      label: const Text('Sync Now'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _syncQueue.isEmpty
                    ? const Center(
                        child: Text(
                          'No offline transactions queued yet.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
                        itemCount: _syncQueue.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (ctx, idx) {
                          final q = _syncQueue[idx];
                          final synced = q.status == 'synced';
                          return Card(
                            child: ListTile(
                              leading: Icon(
                                synced ? Icons.cloud_done : Icons.cloud_upload_outlined,
                                color: synced ? AppTheme.accentTeal : AppTheme.accentAmber,
                              ),
                              title: Text(
                                '${q.entityType.toUpperCase()} #${q.entityId}',
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                              subtitle: Text(
                                'UUID: ${q.clientUuid.substring(0, 13)}... • ${Formatters.dateTime(q.createdAt)}',
                                style: const TextStyle(fontSize: 12),
                              ),
                              trailing: Chip(
                                label: Text(
                                  q.status.toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: synced
                                        ? AppTheme.accentTeal
                                        : AppTheme.accentAmber,
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AddStaffDialog extends ConsumerStatefulWidget {
  final int businessId;
  const _AddStaffDialog({required this.businessId});

  @override
  ConsumerState<_AddStaffDialog> createState() => _AddStaffDialogState();
}

class _AddStaffDialogState extends ConsumerState<_AddStaffDialog> {
  final _nameCtrl = TextEditingController();
  final _mobileCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  UserRole _role = UserRole.cashier;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _mobileCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add Staff / Cashier'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(_error!,
                    style: const TextStyle(color: AppTheme.dangerRed)),
              ),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Staff Name *'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _mobileCtrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Mobile Number'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _pinCtrl,
              keyboardType: TextInputType.number,
              maxLength: 4,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Quick POS PIN (4 digits) *',
                counterText: '',
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<UserRole>(
              initialValue: _role,
              decoration: const InputDecoration(labelText: 'Role'),
              items: const [
                DropdownMenuItem(value: UserRole.cashier, child: Text('Cashier')),
                DropdownMenuItem(
                    value: UserRole.admin, child: Text('Admin / Manager')),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _role = v);
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () async {
            final pin = _pinCtrl.text.trim();
            if (_nameCtrl.text.trim().isEmpty) {
              setState(() => _error = 'Enter staff name.');
              return;
            }
            if (pin.length != 4 || int.tryParse(pin) == null) {
              setState(() => _error = 'PIN must be exactly 4 numeric digits.');
              return;
            }
            try {
              await ref.read(posRepositoryProvider).createStaffMember(
                    businessId: widget.businessId,
                    name: _nameCtrl.text.trim(),
                    mobile: _mobileCtrl.text.trim(),
                    pin: pin,
                    role: _role,
                  );
              if (context.mounted) Navigator.pop(context, true);
            } catch (e) {
              setState(
                () => _error = e.toString().replaceFirst('Bad state: ', ''),
              );
            }
          },
          child: const Text('Add Staff'),
        ),
      ],
    );
  }
}

class _AddPrinterDialog extends ConsumerStatefulWidget {
  final int businessId;
  final bool sunmiDetected;
  final PrinterConfig? existingPrinter;

  const _AddPrinterDialog({
    required this.businessId,
    this.sunmiDetected = false,
    this.existingPrinter,
  });

  @override
  ConsumerState<_AddPrinterDialog> createState() => _AddPrinterDialogState();
}

class _AddPrinterDialogState extends ConsumerState<_AddPrinterDialog> {
  final _nameCtrl = TextEditingController();
  final _ipCtrl = TextEditingController();
  final _portCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  late String _type;
  late String _role;
  late int _width;
  late bool _isDefault;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingPrinter;
    if (existing != null) {
      _nameCtrl.text = existing.name;
      _type = existing.printerType;
      _role = existing.role;
      _width = existing.paperWidthMm;
      _isDefault = existing.isDefault;
      if (existing.printerType == 'lan') {
        final parsed = PrinterService.parseNetworkAddress(existing.address);
        _ipCtrl.text = parsed?.host ?? existing.address;
        _portCtrl.text = (parsed?.port ?? PrinterService.defaultEscPosPort).toString();
      } else {
        _addressCtrl.text = existing.address;
        _ipCtrl.text = '192.168.1.101';
        _portCtrl.text = '9100';
      }
    } else {
      _type = widget.sunmiDetected ? 'sunmi_builtin' : 'lan';
      _role = 'both';
      _width = (_type == 'sunmi_builtin' || _type == 'pax_builtin') ? 58 : 80;
      _isDefault = true;
      _ipCtrl.text = '192.168.1.101';
      _portCtrl.text = '9100';
      if (widget.sunmiDetected) {
        _nameCtrl.text = 'Sunmi Built-in Thermal Printer';
      }
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _ipCtrl.dispose();
    _portCtrl.dispose();
    _addressCtrl.dispose();
    super.dispose();
  }

  bool get _isNetworkPrinter => _type == 'lan';
  bool get _needsGenericAddress => _type == 'usb' || _type == 'bluetooth';

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existingPrinter != null;
    return AlertDialog(
      title: Text(isEdit ? 'Edit Printer' : 'Add Printer'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_error != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: AppTheme.dangerRed.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    color: AppTheme.dangerRed,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Printer Name *',
                hintText: 'e.g. Wi-Fi Counter Printer / Sunmi Built-in',
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _type,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Connection Type'),
              items: const [
                DropdownMenuItem(
                    value: 'sunmi_builtin',
                    child: Text('Sunmi Built-in SDK',
                        overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(
                    value: 'pax_builtin',
                    child: Text('PAX Built-in SDK',
                        overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(
                    value: 'lan',
                    child: Text('Wi-Fi / LAN ESC-POS (IP)',
                        overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(
                    value: 'usb',
                    child:
                        Text('USB Thermal', overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(
                    value: 'bluetooth',
                    child: Text('Bluetooth', overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) {
                if (v != null) {
                  setState(() {
                    _type = v;
                    _error = null;
                    if (v == 'sunmi_builtin' || v == 'pax_builtin') {
                      _width = 58;
                    } else if (v == 'lan' || v == 'usb') {
                      _width = 80;
                      if (!isEdit &&
                          (_nameCtrl.text.trim().isEmpty ||
                              _nameCtrl.text.trim() ==
                                  'Sunmi Built-in Thermal Printer')) {
                        _nameCtrl.text = v == 'lan'
                            ? 'Wi-Fi ESC-POS Printer'
                            : 'USB Thermal Printer';
                      }
                    }
                  });
                }
              },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _role,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Print Role'),
              items: const [
                DropdownMenuItem(
                    value: 'receipt',
                    child: Text('Customer Receipts',
                        overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(
                    value: 'kot',
                    child: Text('Kitchen Orders (KOT)',
                        overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(
                    value: 'both',
                    child: Text('Both Receipt & KOT',
                        overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _role = v);
              },
            ),
            if (_isNetworkPrinter) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _ipCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Printer IP Address *',
                        hintText: '192.168.1.101',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _portCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Port *',
                        hintText: '9100',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Device and ESC-POS printer must be on the same Wi-Fi/LAN.',
                  style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                ),
              ),
            ],
            if (_needsGenericAddress) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _addressCtrl,
                decoration: InputDecoration(
                  labelText: _type == 'bluetooth'
                      ? 'Bluetooth MAC / Name (optional)'
                      : 'USB Device Path (optional)',
                  hintText: _type == 'bluetooth'
                      ? '00:11:22:33:44:55'
                      : 'USB001',
                ),
              ),
            ],
            const SizedBox(height: 10),
            DropdownButtonFormField<int>(
              initialValue: _width,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Paper Width'),
              items: const [
                DropdownMenuItem(
                    value: 58,
                    child: Text('58mm (Sunmi / PAX)',
                        overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(
                    value: 80,
                    child: Text('80mm (Counter / Wi-Fi)',
                        overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _width = v);
              },
            ),
            const SizedBox(height: 6),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _isDefault,
              onChanged: (v) => setState(() => _isDefault = v ?? true),
              title: const Text('Set as Default Printer'),
              controlAffinity: ListTileControlAffinity.leading,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () async {
            final name = _nameCtrl.text.trim();
            if (name.isEmpty) {
              setState(() => _error = 'Please enter a printer name.');
              return;
            }

            String address = '';
            if (_isNetworkPrinter) {
              final ip = _ipCtrl.text.trim();
              final port = int.tryParse(_portCtrl.text.trim());
              if (ip.isEmpty) {
                setState(() => _error = 'Please enter the printer IP address (e.g. 192.168.1.101).');
                return;
              }
              if (port == null || port < 1 || port > 65535) {
                setState(() => _error = 'Please enter a valid port number (default: 9100).');
                return;
              }
              address = '$ip:$port';
            } else if (_needsGenericAddress) {
              address = _addressCtrl.text.trim();
            }

            await ref.read(posRepositoryProvider).savePrinter(PrinterConfig(
                  id: widget.existingPrinter?.id,
                  businessId: widget.businessId,
                  name: name,
                  printerType: _type,
                  role: _role,
                  address: address,
                  paperWidthMm: _width,
                  isDefault: _isDefault,
                  isActive: widget.existingPrinter?.isActive ?? true,
                ));
            if (context.mounted) Navigator.pop(context, true);
          },
          child: Text(isEdit ? 'Update Printer' : 'Save Printer'),
        ),
      ],
    );
  }
}

class _ResetPinDialog extends ConsumerStatefulWidget {
  final int businessId;
  final AppUser staff;
  final bool isOwnerApiChange;

  const _ResetPinDialog({
    required this.businessId,
    required this.staff,
    this.isOwnerApiChange = false,
  });

  @override
  ConsumerState<_ResetPinDialog> createState() => _ResetPinDialogState();
}

class _ResetPinDialogState extends ConsumerState<_ResetPinDialog> {
  final _currentPinCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _newPinCtrl = TextEditingController();
  bool _usePassword = false;
  bool _obscurePassword = true;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _currentPinCtrl.dispose();
    _passwordCtrl.dispose();
    _newPinCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final newPin = _newPinCtrl.text.trim();
    if (newPin.length != 4 || int.tryParse(newPin) == null) {
      setState(() => _error = 'New PIN must be exactly 4 numeric digits.');
      return;
    }

    if (widget.isOwnerApiChange) {
      String? currentPin;
      String? password;
      if (_usePassword) {
        password = _passwordCtrl.text;
        if (password.isEmpty) {
          setState(() => _error = 'Enter your account password to verify.');
          return;
        }
      } else {
        currentPin = _currentPinCtrl.text.trim();
        if (currentPin.length != 4 || int.tryParse(currentPin) == null) {
          setState(() => _error = 'Enter your current 4-digit PIN.');
          return;
        }
      }

      setState(() {
        _submitting = true;
        _error = null;
      });
      try {
        final msg = await ref.read(authProvider.notifier).changeOwnerPin(
              newPin: newPin,
              currentPin: currentPin,
              password: password,
            );
        if (mounted) Navigator.pop(context, msg);
      } on PosApiException catch (e) {
        if (!mounted) return;
        setState(() {
          _submitting = false;
          _error = e.message;
        });
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _submitting = false;
          _error = e.toString().replaceFirst('Bad state: ', '');
        });
      }
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref.read(posRepositoryProvider).updateStaffPin(
            businessId: widget.businessId,
            userId: widget.staff.id!,
            newPin: newPin,
          );
      if (mounted) {
        Navigator.pop(context, 'Updated 4-digit PIN for ${widget.staff.name}.');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.isOwnerApiChange
            ? 'Change Owner PIN'
            : 'Reset PIN — ${widget.staff.name}',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null)
              Container(
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: AppTheme.dangerRed.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    color: AppTheme.dangerRed,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            if (widget.isOwnerApiChange) ...[
              const Text(
                'Verify Identity With',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Current PIN'),
                    selected: !_usePassword,
                    onSelected: _submitting
                        ? null
                        : (_) => setState(() {
                              _usePassword = false;
                              _error = null;
                            }),
                  ),
                  ChoiceChip(
                    label: const Text('Password'),
                    selected: _usePassword,
                    onSelected: _submitting
                        ? null
                        : (_) => setState(() {
                              _usePassword = true;
                              _error = null;
                            }),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (!_usePassword)
                TextField(
                  controller: _currentPinCtrl,
                  enabled: !_submitting,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Current 4-Digit PIN *',
                    counterText: '',
                  ),
                )
              else
                TextField(
                  controller: _passwordCtrl,
                  enabled: !_submitting,
                  autofocus: true,
                  obscureText: _obscurePassword,
                  decoration: InputDecoration(
                    labelText: 'Account Password *',
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () =>
                          setState(() => _obscurePassword = !_obscurePassword),
                    ),
                  ),
                ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _newPinCtrl,
              enabled: !_submitting,
              autofocus: !widget.isOwnerApiChange,
              keyboardType: TextInputType.number,
              maxLength: 4,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'New 4-Digit PIN *',
                counterText: '',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('Save PIN'),
        ),
      ],
    );
  }
}
