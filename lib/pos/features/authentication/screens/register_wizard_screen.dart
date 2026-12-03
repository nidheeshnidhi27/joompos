import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/models/models.dart';

class RegisterWizardScreen extends ConsumerStatefulWidget {
  const RegisterWizardScreen({super.key});

  @override
  ConsumerState<RegisterWizardScreen> createState() =>
      _RegisterWizardScreenState();
}

class _RegisterWizardScreenState extends ConsumerState<RegisterWizardScreen> {
  int _step = 0;
  bool _isSubmitting = false;
  String? _error;

  // Step 1: Owner Account
  final _mobileCtrl = TextEditingController();
  final _ownerNameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();

  // Step 2: Business Setup
  final _bizNameCtrl = TextEditingController();
  BusinessType _bizType = BusinessType.retail;
  final _addressCtrl = TextEditingController();
  final _countryCtrl = TextEditingController(text: 'United Kingdom');
  CurrencyOption _currency = CurrencyOption.defaults.first;
  final _taxCtrl = TextEditingController(text: '0');

  // Step 3: POS & Printer Settings
  bool _cashEnabled = true;
  bool _cardEnabled = true;
  bool _splitEnabled = true;
  bool _kotEnabled = false;
  bool _kotBeforePayment = false;
  String _printerType = 'pax_builtin';
  final _printerIpCtrl = TextEditingController(text: '192.168.1.101');
  final _printerPortCtrl = TextEditingController(text: '9100');
  final _receiptFooterCtrl =
      TextEditingController(text: 'Thank you for your business!');
  bool _seedSampleMenu = false;

  @override
  void dispose() {
    _mobileCtrl.dispose();
    _ownerNameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _pinCtrl.dispose();
    _bizNameCtrl.dispose();
    _addressCtrl.dispose();
    _countryCtrl.dispose();
    _taxCtrl.dispose();
    _printerIpCtrl.dispose();
    _printerPortCtrl.dispose();
    _receiptFooterCtrl.dispose();
    super.dispose();
  }

  Future<bool> _validateStep1() async {
    final mobile = _mobileCtrl.text.trim();
    if (mobile.length < 7) {
      setState(() => _error = 'Please enter a valid mobile number.');
      return false;
    }
    final exists =
        await ref.read(posRepositoryProvider).isMobileRegistered(mobile);
    if (!mounted) return false;
    if (exists) {
      setState(() => _error = 'This mobile number is already registered.');
      return false;
    }
    if (_ownerNameCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Please enter the owner name.');
      return false;
    }
    if (_emailCtrl.text.trim().isEmpty || !_emailCtrl.text.contains('@')) {
      setState(() => _error = 'Please enter a valid email address.');
      return false;
    }
    if (_passwordCtrl.text.length < 6) {
      setState(() => _error = 'Password must be at least 6 characters.');
      return false;
    }
    final pin = _pinCtrl.text.trim();
    if (pin.length != 4 || int.tryParse(pin) == null) {
      setState(() => _error = 'Quick POS PIN must be exactly 4 numeric digits.');
      return false;
    }
    return true;
  }

  bool _validateStep2() {
    if (_bizNameCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Please enter your business name.');
      return false;
    }
    final tax = double.tryParse(_taxCtrl.text.trim());
    if (tax == null || tax < 0 || tax > 100) {
      setState(() => _error = 'Enter a valid tax percentage (0 - 100).');
      return false;
    }
    return true;
  }

  Future<void> _nextStep() async {
    setState(() => _error = null);
    if (_step == 0 && !(await _validateStep1())) return;
    if (_step == 1 && !_validateStep2()) return;
    if (_step < 2) {
      setState(() => _step++);
    } else {
      await _completeRegistration();
    }
  }

  Future<void> _completeRegistration() async {
    if (!_cashEnabled && !_cardEnabled) {
      setState(() => _error = 'Enable at least one payment method.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      final tax = double.tryParse(_taxCtrl.text.trim()) ?? 0.0;
      final biz = Business(
        name: _bizNameCtrl.text.trim(),
        businessType: _bizType,
        address: _addressCtrl.text.trim(),
        country: _countryCtrl.text.trim(),
        currencyCode: _currency.code,
        currencySymbol: _currency.symbol,
        defaultTaxRate: tax,
        kotEnabled: _kotEnabled,
        kotBeforePayment: _kotBeforePayment,
        cashEnabled: _cashEnabled,
        cardEnabled: _cardEnabled,
        splitEnabled: _splitEnabled,
        receiptFooter: _receiptFooterCtrl.text.trim(),
        createdAt: DateTime.now(),
      );

      String printerAddress = '';
      if (_printerType == 'lan') {
        final ip = _printerIpCtrl.text.trim();
        final port = int.tryParse(_printerPortCtrl.text.trim());
        if (ip.isEmpty || port == null || port < 1 || port > 65535) {
          setState(() {
            _error = 'Enter a valid Wi-Fi/LAN printer IP address and port (e.g. 192.168.1.101 and 9100).';
            _isSubmitting = false;
          });
          return;
        }
        printerAddress = '$ip:$port';
      }

      final printerName = switch (_printerType) {
        'sunmi_builtin' => 'Sunmi Built-in Thermal Printer',
        'lan' => 'Wi-Fi / LAN ESC-POS Printer',
        'usb' => 'External USB Thermal Printer',
        'bluetooth' => 'External Bluetooth Printer',
        _ => 'PAX Built-in Thermal Printer',
      };

      await ref.read(authProvider.notifier).register(
            business: biz,
            ownerName: _ownerNameCtrl.text.trim(),
            mobile: _mobileCtrl.text.trim(),
            email: _emailCtrl.text.trim(),
            password: _passwordCtrl.text,
            pin: _pinCtrl.text.trim(),
            defaultPrinterType: _printerType,
            defaultPrinterName: printerName,
            defaultPrinterAddress: printerAddress,
          );

      if (_seedSampleMenu) {
        final createdBiz = ref.read(authProvider).currentBusiness;
        if (createdBiz != null) {
          await ref
              .read(posRepositoryProvider)
              .seedSampleCatalogueForBusiness(createdBiz);
        }
      }

      triggerDataRefresh(ref);

      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Bad state: ', '');
        _isSubmitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final titles = [
      '1. Owner Account',
      '2. Business Setup',
      '3. Configure POS & Printer',
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Create Business Account'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              children: [
                // Step Indicator
                Container(
                  color: AppTheme.primaryNavy,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        titles[_step],
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: List.generate(3, (index) {
                          final active = index <= _step;
                          return Expanded(
                            child: Container(
                              height: 6,
                              margin: EdgeInsets.only(right: index < 2 ? 8 : 0),
                              decoration: BoxDecoration(
                                color: active
                                    ? AppTheme.primaryBlue
                                    : AppTheme.borderColor,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          );
                        }),
                      ),
                    ],
                  ),
                ),

                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_error != null) ...[
                              Container(
                                padding: const EdgeInsets.all(12),
                                margin: const EdgeInsets.only(bottom: 16),
                                decoration: BoxDecoration(
                                  color: AppTheme.dangerRed.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: AppTheme.dangerRed.withValues(alpha: 0.3),
                                  ),
                                ),
                                child: Text(
                                  _error!,
                                  style: const TextStyle(
                                    color: AppTheme.dangerRed,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                            if (_step == 0) _buildStep1Owner(),
                            if (_step == 1) _buildStep2Business(),
                            if (_step == 2) _buildStep3PosConfig(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // Bottom Navigation Bar
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: const BoxDecoration(
                    color: AppTheme.primaryNavy,
                    border: Border(top: BorderSide(color: AppTheme.borderColor)),
                  ),
                  child: Row(
                    children: [
                      if (_step > 0) ...[
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _isSubmitting
                                ? null
                                : () => setState(() {
                                      _error = null;
                                      _step--;
                                    }),
                            child: const Text('Back'),
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        flex: 2,
                        child: ElevatedButton(
                          onPressed: _isSubmitting ? null : _nextStep,
                          child: _isSubmitting
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(
                                  _step == 2
                                      ? 'Finish & Start Selling'
                                      : 'Continue',
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStep1Owner() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _mobileCtrl,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'Mobile Number *',
            hintText: '+44 7700 900123',
            prefixIcon: Icon(Icons.phone_android_rounded),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _ownerNameCtrl,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Owner Full Name *',
            prefixIcon: Icon(Icons.person_outline_rounded),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _emailCtrl,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(
            labelText: 'Owner Email *',
            hintText: 'owner@business.com',
            prefixIcon: Icon(Icons.email_outlined),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _passwordCtrl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Password (min 6 chars) *',
            prefixIcon: Icon(Icons.lock_outline_rounded),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _pinCtrl,
          keyboardType: TextInputType.number,
          maxLength: 4,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Quick POS PIN (4 digits) *',
            helperText: '4-digit PIN for fast touchscreen unlock; stored securely hashed.',
            prefixIcon: Icon(Icons.dialpad_rounded),
            counterText: '',
          ),
        ),
      ],
    );
  }

  Widget _buildStep2Business() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _bizNameCtrl,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Business Name *',
            hintText: 'e.g. Oak Street Cafe / Metro Mini-Mart',
            prefixIcon: Icon(Icons.store_rounded),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Business Type (controls optional features like KOT)',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: BusinessType.values.map((type) {
            final selected = _bizType == type;
            return ChoiceChip(
              label: Text(type.label),
              selected: selected,
              labelStyle: TextStyle(
                color: selected ? Colors.white : AppTheme.textPrimary,
                fontWeight: FontWeight.w600,
              ),
              onSelected: (_) {
                setState(() {
                  _bizType = type;
                  _kotEnabled = type.defaultKotEnabled;
                });
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _addressCtrl,
          decoration: const InputDecoration(
            labelText: 'Business Address',
            hintText: '12 High Street, London',
            prefixIcon: Icon(Icons.location_on_outlined),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _countryCtrl,
                decoration: const InputDecoration(
                  labelText: 'Country',
                  prefixIcon: Icon(Icons.public_rounded),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<CurrencyOption>(
                initialValue: _currency,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Currency',
                ),
                items: CurrencyOption.defaults
                    .map((c) => DropdownMenuItem(
                          value: c,
                          child: Text(
                            '${c.symbol.trim()} ${c.name.split(' ').first} (${c.code})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ))
                    .toList(),
                onChanged: (val) {
                  if (val != null) setState(() => _currency = val);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _taxCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Default Tax / VAT Rate (%)',
            hintText: 'e.g. 20 or 0',
            prefixIcon: Icon(Icons.percent_rounded),
          ),
        ),
      ],
    );
  }

  Widget _buildStep3PosConfig() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Payment Methods',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Cash Payments'),
          subtitle: const Text('Supports change calculation and offline cash sales'),
          value: _cashEnabled,
          onChanged: (v) => setState(() => _cashEnabled = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Card Payments (JOOPAY)'),
          subtitle: const Text('PAX terminal / JOOPAY SDK verified transactions'),
          value: _cardEnabled,
          onChanged: (v) => setState(() => _cardEnabled = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Split Payments (Cash + Card)'),
          value: _splitEnabled,
          onChanged: (v) => setState(() => _splitEnabled = v),
        ),
        const Divider(),
        const Text(
          'Kitchen Order Ticket (KOT)',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Enable Restaurant KOT Printing'),
          subtitle: Text(
            _kotEnabled
                ? 'Enabled for ${_bizType.label} — shows table numbers & KOT print.'
                : 'Disabled by default for retail/grocery shops.',
          ),
          value: _kotEnabled,
          onChanged: (v) => setState(() => _kotEnabled = v),
        ),
        if (_kotEnabled)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Allow KOT Before Payment'),
            value: _kotBeforePayment,
            onChanged: (v) => setState(() => _kotBeforePayment = v),
          ),
        const Divider(),
        const Text(
          'Default Printer',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: _printerType,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Printer Hardware'),
          items: const [
            DropdownMenuItem(
              value: 'sunmi_builtin',
              child: Text('Sunmi Built-in Thermal (58mm)',
                  overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(
              value: 'pax_builtin',
              child: Text('PAX Built-in Thermal (58mm)',
                  overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(
              value: 'lan',
              child: Text('Wi-Fi / LAN ESC-POS (80mm)',
                  overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(
              value: 'usb',
              child: Text('External USB Thermal (80mm)',
                  overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(
              value: 'bluetooth',
              child: Text('External Bluetooth (58mm/80mm)',
                  overflow: TextOverflow.ellipsis),
            ),
          ],
          onChanged: (v) {
            if (v != null) setState(() => _printerType = v);
          },
        ),
        if (_printerType == 'lan') ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _printerIpCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Printer IP Address *',
                    hintText: '192.168.1.101',
                    prefixIcon: Icon(Icons.wifi_rounded),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _printerPortCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Port *',
                    hintText: '9100',
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        TextField(
          controller: _receiptFooterCtrl,
          decoration: const InputDecoration(
            labelText: 'Customer Receipt Footer Message',
            prefixIcon: Icon(Icons.receipt_long_outlined),
          ),
        ),
        const SizedBox(height: 14),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _seedSampleMenu,
          onChanged: (v) => setState(() => _seedSampleMenu = v ?? false),
          title: const Text('Add optional starter categories & items'),
          subtitle: Text(
            'Optional demo items tailored to ${_bizType.label}. Leave unchecked to build your menu from scratch.',
          ),
        ),
      ],
    );
  }
}
