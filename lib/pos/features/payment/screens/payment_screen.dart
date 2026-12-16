import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/joopay_service.dart';
import '../../../core/services/pos_auth_api_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../joopay_live_bridge.dart';
import '../../../shared/models/models.dart';
import '../../printing/screens/receipt_screen.dart';

class PaymentScreen extends ConsumerStatefulWidget {
  const PaymentScreen({super.key});

  @override
  ConsumerState<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends ConsumerState<PaymentScreen> {
  static const Uuid _uuid = Uuid();

  late PaymentMethodType _method;
  late String _idempotencyKey;
  late String _clientUuid;

  // Cash & Tip controls
  final _cashTenderedCtrl = TextEditingController();
  final _tipCtrl = TextEditingController();

  // Split controls
  final _splitCashCtrl = TextEditingController();
  bool _splitCashCollected = false;

  // JOOPAY Card simulator selector (used when running without physical PAX SDK)
  JoopayOutcome _simOutcome = JoopayOutcome.approved;

  bool _isProcessing = false;
  String? _statusMessage;
  bool _isError = false;

  double _effectiveOrderDiscount(Business biz, CartState cart) {
    if (cart.orderDiscountValue > 0) return cart.orderDiscountAmount;
    final defType = biz.defaultDiscountType;
    final defVal = biz.defaultDiscountValue;
    if (defType == null || defVal <= 0) return 0.0;
    final raw = defType == 'percent'
        ? cart.afterItemDiscounts * (defVal.clamp(0, 100) / 100.0)
        : defVal;
    return raw.clamp(0.0, cart.afterItemDiscounts);
  }

  double _effectiveTaxTotal(Business biz, CartState cart) {
    final orderDisc = _effectiveOrderDiscount(biz, cart);
    final ratio = cart.afterItemDiscounts > 0
        ? (orderDisc / cart.afterItemDiscounts)
        : 0.0;
    double tax = 0.0;
    for (final line in cart.lines) {
      final net = line.netBeforeTax * (1.0 - ratio);
      tax += net * (line.item.taxRate / 100.0);
    }
    return tax;
  }

  double _effectiveBaseTotal(Business biz, CartState cart) {
    final orderDisc = _effectiveOrderDiscount(biz, cart);
    final tax = _effectiveTaxTotal(biz, cart);
    return (cart.afterItemDiscounts - orderDisc) + tax;
  }

  double _currentTip(Business biz) {
    if (!biz.tipsEnabled) return 0.0;
    final val = double.tryParse(_tipCtrl.text.trim()) ?? 0.0;
    return val < 0 ? 0.0 : double.parse(val.toStringAsFixed(2));
  }

  double _effectiveGrandTotal(Business biz, CartState cart) {
    return double.parse(
      (_effectiveBaseTotal(biz, cart) + _currentTip(biz)).toStringAsFixed(2),
    );
  }

  void _applyTipAmount(Business biz, CartState cart, double tip) {
    final oldGrand = _effectiveGrandTotal(biz, cart);
    final wasExact =
        ((double.tryParse(_cashTenderedCtrl.text.trim()) ?? -1) - oldGrand)
                .abs() <
            0.01;
    final cleanTip = tip <= 0 ? 0.0 : double.parse(tip.toStringAsFixed(2));
    _tipCtrl.text = cleanTip > 0 ? cleanTip.toStringAsFixed(2) : '';
    _idempotencyKey = _uuid.v4();
    final newGrand = _effectiveGrandTotal(biz, cart);
    if (wasExact || (double.tryParse(_cashTenderedCtrl.text.trim()) ?? 0) < newGrand) {
      _cashTenderedCtrl.text = newGrand.toStringAsFixed(2);
    }
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _idempotencyKey = _uuid.v4();
    _clientUuid = _uuid.v4();
    final biz = ref.read(authProvider).currentBusiness;
    if (biz?.cashEnabled == true) {
      _method = PaymentMethodType.cash;
    } else if (biz?.cardEnabled == true) {
      _method = PaymentMethodType.card;
    } else {
      _method = PaymentMethodType.split;
    }

    final cart = ref.read(cartProvider);
    final total = biz != null ? _effectiveGrandTotal(biz, cart) : cart.grandTotal;
    _cashTenderedCtrl.text = total.toStringAsFixed(2);
    _splitCashCtrl.text = (total / 2).toStringAsFixed(2);
  }

  @override
  void dispose() {
    _cashTenderedCtrl.dispose();
    _tipCtrl.dispose();
    _splitCashCtrl.dispose();
    super.dispose();
  }

  Future<void> _completeCashPayment(Business biz, AppUser user, CartState cart) async {
    final tip = _currentTip(biz);
    final grand = _effectiveGrandTotal(biz, cart);
    final tendered = double.tryParse(_cashTenderedCtrl.text.trim()) ?? 0.0;
    if (tendered + 0.001 < grand) {
      setState(() {
        _isError = true;
        _statusMessage = 'Received cash must be at least ${Formatters.currency(grand, symbol: biz.currencySymbol)}.';
      });
      return;
    }

    setState(() {
      _isProcessing = true;
      _isError = false;
      _statusMessage = 'Submitting cash order to server...';
    });

    final hasManualOrderDisc = cart.orderDiscountValue > 0;
    final effectiveOrderDisc = _effectiveOrderDiscount(biz, cart);

    try {
      final remoteOrder =
          await ref.read(authProvider.notifier).runWithFreshToken(
                (token) => ref.read(posOrderApiServiceProvider).createOrder(
                      accessToken: token,
                      businessId: biz.id!,
                      clientUuid: _clientUuid,
                      idempotencyKey: _idempotencyKey,
                      cartLines: cart.lines,
                      paymentMethod: 'cash',
                      amountTendered: tendered,
                      tableNumber: cart.tableNumber,
                      notes: cart.orderNotes,
                      kotPrinted: cart.kotSent,
                      includeOrderDiscount: hasManualOrderDisc,
                      orderDiscountType:
                          hasManualOrderDisc ? cart.orderDiscountType : null,
                      orderDiscountValue:
                          hasManualOrderDisc ? cart.orderDiscountValue : 0.0,
                      tipAmount: tip,
                      fallbackCashierId: user.id,
                      fallbackCashierName: user.name,
                    ),
              );
      final cached =
          await ref.read(posRepositoryProvider).upsertRemoteOrder(remoteOrder);
      _finishOrder(cached);
    } on PosApiException catch (e) {
      if (e.isNetworkError) {
        // Offline-first fallback: record locally in SQLite + sync_queue
        try {
          final change = (tendered - grand).clamp(0.0, double.infinity);
          final localOrder =
              await ref.read(posRepositoryProvider).createCompletedOrder(
                    businessId: biz.id!,
                    cashier: user,
                    cartLines: cart.lines,
                    orderDiscountAmount: effectiveOrderDisc,
                    paymentMethod: PaymentMethodType.cash,
                    amountTendered: tendered,
                    changeDue: change,
                    idempotencyKey: _idempotencyKey,
                    tipAmount: tip,
                    allocations: [
                      PaymentAllocation(
                        tenderType: 'cash',
                        amount: grand,
                        status: 'verified',
                        createdAt: DateTime.now(),
                      ),
                    ],
                    tableNumber: cart.tableNumber,
                    notes: cart.orderNotes,
                    kotPrinted: cart.kotSent,
                  );
          _finishOrder(localOrder);
          return;
        } catch (localErr) {
          if (!mounted) return;
          setState(() {
            _isProcessing = false;
            _isError = true;
            _statusMessage = localErr.toString().replaceFirst('Bad state: ', '');
          });
          return;
        }
      }

      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _isError = true;
        _statusMessage = e.message;
        // On 409 IDEMPOTENCY_CONFLICT rotate keys so next attempt is fresh
        if (e.statusCode == 409) {
          _idempotencyKey = _uuid.v4();
          _clientUuid = _uuid.v4();
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _isError = true;
        _statusMessage = e.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  Future<void> _completeCardPayment(Business biz, AppUser user, CartState cart) async {
    final tip = _currentTip(biz);
    final grand = _effectiveGrandTotal(biz, cart);
    final effectiveOrderDisc = _effectiveOrderDiscount(biz, cart);

    setState(() {
      _isProcessing = true;
      _isError = false;
      _statusMessage = 'Connecting to JOOPAY terminal & verifying transaction...';
    });

    final result = await ref.read(joopayServiceProvider).initiateCardPayment(
          amount: grand,
          currencyCode: biz.currencyCode,
          idempotencyKey: _idempotencyKey,
          simulatedOutcome: _simOutcome,
        );

    if (!mounted) return;

    if (!result.isVerifiedSuccess) {
      setState(() {
        _isProcessing = false;
        _isError = true;
        _statusMessage = result.message;
        // Generate fresh idempotency key for a clean retry after explicit failure
        _idempotencyKey = _uuid.v4();
      });
      return;
    }

    try {
      final order = await ref.read(posRepositoryProvider).createCompletedOrder(
            businessId: biz.id!,
            cashier: user,
            cartLines: cart.lines,
            orderDiscountAmount: effectiveOrderDisc,
            paymentMethod: PaymentMethodType.card,
            amountTendered: grand,
            changeDue: 0.0,
            idempotencyKey: _idempotencyKey,
            providerRef: result.providerRef,
            tipAmount: tip,
            allocations: [
              PaymentAllocation(
                tenderType: 'card',
                amount: grand,
                status: 'verified',
                providerRef: result.providerRef,
                createdAt: DateTime.now(),
              ),
            ],
            tableNumber: cart.tableNumber,
            notes: cart.orderNotes,
            kotPrinted: cart.kotSent,
          );
      _finishOrder(order);
    } catch (e) {
      setState(() {
        _isProcessing = false;
        _isError = true;
        _statusMessage = e.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  Future<void> _completeSplitPayment(Business biz, AppUser user, CartState cart) async {
    final tip = _currentTip(biz);
    final grand = _effectiveGrandTotal(biz, cart);
    final effectiveOrderDisc = _effectiveOrderDiscount(biz, cart);
    final cashPart = double.tryParse(_splitCashCtrl.text.trim()) ?? 0.0;
    final cardPart = double.parse((grand - cashPart).toStringAsFixed(2));

    if (cashPart <= 0 || cardPart <= 0) {
      setState(() {
        _isError = true;
        _statusMessage =
            'Split payment requires a Cash portion greater than 0 and less than the total.';
      });
      return;
    }

    setState(() {
      _splitCashCollected = true;
      _isProcessing = true;
      _isError = false;
      _statusMessage =
          'Cash ${Formatters.currency(cashPart, symbol: biz.currencySymbol)} allocated. Processing remaining ${Formatters.currency(cardPart, symbol: biz.currencySymbol)} on JOOPAY...';
    });

    final cardResult = await ref.read(joopayServiceProvider).initiateCardPayment(
          amount: cardPart,
          currencyCode: biz.currencyCode,
          idempotencyKey: _idempotencyKey,
          simulatedOutcome: _simOutcome,
        );

    if (!mounted) return;

    if (!cardResult.isVerifiedSuccess) {
      setState(() {
        _isProcessing = false;
        _isError = true;
        _statusMessage =
            'Card portion failed (${cardResult.message}). Cash allocation retained — retry Card or switch remaining balance to Cash.';
        _idempotencyKey = _uuid.v4();
      });
      return;
    }

    try {
      final now = DateTime.now();
      final order = await ref.read(posRepositoryProvider).createCompletedOrder(
            businessId: biz.id!,
            cashier: user,
            cartLines: cart.lines,
            orderDiscountAmount: effectiveOrderDisc,
            paymentMethod: PaymentMethodType.split,
            amountTendered: grand,
            changeDue: 0.0,
            idempotencyKey: _idempotencyKey,
            providerRef: cardResult.providerRef,
            tipAmount: tip,
            allocations: [
              PaymentAllocation(
                tenderType: 'cash',
                amount: cashPart,
                status: 'verified',
                createdAt: now,
              ),
              PaymentAllocation(
                tenderType: 'card',
                amount: cardPart,
                status: 'verified',
                providerRef: cardResult.providerRef,
                createdAt: now,
              ),
            ],
            tableNumber: cart.tableNumber,
            notes: cart.orderNotes,
            kotPrinted: cart.kotSent,
          );
      _finishOrder(order);
    } catch (e) {
      setState(() {
        _isProcessing = false;
        _isError = true;
        _statusMessage = e.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  void _finishOrder(OrderRecord order) {
    ref.read(cartProvider.notifier).clearCart();
    triggerDataRefresh(ref);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => ReceiptScreen(order: order, isNewSale: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final biz = auth.currentBusiness;
    final user = auth.currentUser;
    final cart = ref.watch(cartProvider);

    if (biz == null || user == null) return const SizedBox.shrink();
    final sym = biz.currencySymbol;
    final baseTotal = _effectiveBaseTotal(biz, cart);
    final tip = _currentTip(biz);
    final effectiveDiscounts =
        cart.itemDiscountsTotal + _effectiveOrderDiscount(biz, cart);
    final effectiveTax = _effectiveTaxTotal(biz, cart);
    final grand = _effectiveGrandTotal(biz, cart);
    final cashTendered = double.tryParse(_cashTenderedCtrl.text.trim()) ?? 0.0;
    final changeDue = (cashTendered - grand).clamp(0.0, double.infinity);

    final splitCash = double.tryParse(_splitCashCtrl.text.trim()) ?? 0.0;
    final splitCard = (grand - splitCash).clamp(0.0, grand);

    final availableMethods = <PaymentMethodType>[
      if (biz.cashEnabled) PaymentMethodType.cash,
      if (biz.cardEnabled) PaymentMethodType.card,
      if (biz.splitEnabled) PaymentMethodType.split,
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Checkout & Payment')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Order Total Card (JOOPAY Amount Display Aesthetic)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 24,
                  ),
                  decoration: BoxDecoration(
                    gradient: AppTheme.heroCardGradient,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: AppTheme.borderColor,
                      width: 1.3,
                    ),
                  ),
                  child: Column(
                    children: [
                      Text(
                        'Amount (${biz.currencyCode})',
                        style: const TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 13,
                          letterSpacing: 0.6,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            sym,
                            style: const TextStyle(
                              color: AppTheme.textSecondary,
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 4),
                          AppTheme.gradientText(
                            grand.toStringAsFixed(2),
                            style: const TextStyle(
                              fontSize: 42,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${cart.totalItemCount} items • Tax: ${Formatters.currency(effectiveTax, symbol: sym)} • Disc: ${Formatters.currency(effectiveDiscounts, symbol: sym)}${tip > 0 ? ' • Tip: ${Formatters.currency(tip, symbol: sym)}' : ''}',
                        style: const TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                      if (cart.orderDiscountValue <= 0 &&
                          biz.defaultDiscountType != null &&
                          biz.defaultDiscountValue > 0) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Business default discount applied (${biz.defaultDiscountType == 'percent' ? '${biz.defaultDiscountValue}%' : Formatters.currency(biz.defaultDiscountValue, symbol: sym)})',
                          style: const TextStyle(
                            color: AppTheme.accentTeal,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Optional Tip Selector (shown when tips_enabled is true in business settings)
                if (biz.tipsEnabled) ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Add Tip (Optional)',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                              if (tip > 0)
                                Text(
                                  Formatters.currency(tip, symbol: sym),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.accentTeal,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              ChoiceChip(
                                label: const Text('No Tip'),
                                selected: tip == 0,
                                onSelected: _isProcessing
                                    ? null
                                    : (_) => _applyTipAmount(biz, cart, 0.0),
                              ),
                              for (final pct in [5, 10, 15])
                                ChoiceChip(
                                  label: Text('$pct%'),
                                  selected: (tip - (baseTotal * pct / 100.0))
                                          .abs() <
                                      0.02 &&
                                      tip > 0,
                                  onSelected: _isProcessing
                                      ? null
                                      : (_) => _applyTipAmount(
                                            biz,
                                            cart,
                                            baseTotal * pct / 100.0,
                                          ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _tipCtrl,
                            enabled: !_isProcessing,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText: 'Custom Tip ($sym)',
                              hintText: '0.00',
                              isDense: true,
                              prefixIcon: const Icon(Icons.volunteer_activism_outlined),
                            ),
                            onChanged: (_) {
                              _idempotencyKey = _uuid.v4();
                              setState(() {});
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                // Payment Method Selector
                SegmentedButton<PaymentMethodType>(
                  segments: availableMethods
                      .map((m) => ButtonSegment(
                            value: m,
                            label: Text(m.label),
                            icon: Icon(switch (m) {
                              PaymentMethodType.cash => Icons.payments_outlined,
                              PaymentMethodType.card => Icons.credit_card_rounded,
                              PaymentMethodType.split => Icons.call_split_rounded,
                            }),
                          ))
                      .toList(),
                  selected: {_method},
                  onSelectionChanged: _isProcessing
                      ? null
                      : (s) => setState(() {
                            _method = s.first;
                            _statusMessage = null;
                            _isError = false;
                          }),
                ),
                const SizedBox(height: 16),

                if (_statusMessage != null)
                  Container(
                    padding: const EdgeInsets.all(12),
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: (_isError
                              ? AppTheme.dangerRed
                              : AppTheme.primaryBlue)
                          .withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: (_isError
                                ? AppTheme.dangerRed
                                : AppTheme.primaryBlue)
                            .withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      children: [
                        if (_isProcessing)
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else
                          Icon(
                            _isError ? Icons.error_outline : Icons.info_outline,
                            color: _isError
                                ? AppTheme.dangerRed
                                : AppTheme.primaryBlue,
                          ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _statusMessage!,
                            style: TextStyle(
                              color: _isError
                                  ? AppTheme.dangerRed
                                  : AppTheme.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                // Active Method Panel
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: switch (_method) {
                      PaymentMethodType.cash => _buildCashPanel(
                          biz, user, cart, grand, changeDue, sym),
                      PaymentMethodType.card =>
                        _buildCardPanel(biz, user, cart, grand, sym),
                      PaymentMethodType.split => _buildSplitPanel(
                          biz, user, cart, grand, splitCash, splitCard, sym),
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCashPanel(
    Business biz,
    AppUser user,
    CartState cart,
    double grand,
    double changeDue,
    String sym,
  ) {
    final quickAmounts = <double>{
      grand,
      ((grand / 5).ceil() * 5).toDouble(),
      ((grand / 10).ceil() * 10).toDouble(),
      ((grand / 20).ceil() * 20).toDouble(),
      ((grand / 50).ceil() * 50).toDouble(),
    }.toList()
      ..sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _cashTenderedCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          decoration: InputDecoration(
            labelText: 'Cash Received ($sym)',
            prefixIcon: const Icon(Icons.money_rounded),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: quickAmounts.map((amt) {
            return OutlinedButton(
              onPressed: () {
                _cashTenderedCtrl.text = amt.toStringAsFixed(2);
                setState(() {});
              },
              child: Text(
                amt == grand
                    ? 'Exact (${Formatters.currency(amt, symbol: sym)})'
                    : Formatters.currency(amt, symbol: sym),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppTheme.accentTeal.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Change Due',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              Text(
                Formatters.currency(changeDue, symbol: sym),
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.accentTeal,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        ElevatedButton.icon(
          onPressed: _isProcessing
              ? null
              : () => _completeCashPayment(biz, user, cart),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.accentTeal,
            foregroundColor: const Color(0xFF0A1F1C),
            minimumSize: const Size(double.infinity, 54),
          ),
          icon: const Icon(Icons.check_circle_outline),
          label: const Text('Complete Cash Sale'),
        ),
      ],
    );
  }

  Widget _buildCardPanel(
    Business biz,
    AppUser user,
    CartState cart,
    double grand,
    String sym,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Row(
          children: [
            Icon(Icons.contactless_rounded, color: AppTheme.primaryBlue, size: 28),
            SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'JOOPAY Card Terminal',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                  Text(
                    'Sale completes only after verified server confirmation. No raw card details are stored.',
                    style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _buildSimulatorSelector(),
        const SizedBox(height: 18),
        ElevatedButton.icon(
          onPressed: _isProcessing
              ? null
              : () => _completeCardPayment(biz, user, cart),
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(double.infinity, 54),
          ),
          icon: const Icon(Icons.credit_card_rounded),
          label: Text(
            'Charge ${Formatters.currency(grand, symbol: sym)} via JOOPAY',
          ),
        ),
      ],
    );
  }

  Widget _buildSplitPanel(
    Business biz,
    AppUser user,
    CartState cart,
    double grand,
    double splitCash,
    double splitCard,
    String sym,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _splitCashCtrl,
          enabled: !_isProcessing,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Cash Allocation ($sym)',
            prefixIcon: const Icon(Icons.money_rounded),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppTheme.surfaceBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.borderColor),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Cash Allocation'),
                  Text(
                    Formatters.currency(splitCash.clamp(0, grand), symbol: sym),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Remaining Card (JOOPAY)'),
                  Text(
                    Formatters.currency(splitCard, symbol: sym),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primaryBlue,
                      fontSize: 16,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _buildSimulatorSelector(),
        const SizedBox(height: 16),
        ElevatedButton.icon(
          onPressed: _isProcessing
              ? null
              : () => _completeSplitPayment(biz, user, cart),
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(double.infinity, 54),
          ),
          icon: const Icon(Icons.call_split_rounded),
          label: Text(
            'Collect Cash & Charge ${Formatters.currency(splitCard, symbol: sym)} Card',
          ),
        ),
        if (_splitCashCollected && _isError) ...[
          const SizedBox(height: 10),
          OutlinedButton(
            onPressed: () {
              setState(() {
                _method = PaymentMethodType.cash;
                _cashTenderedCtrl.text = grand.toStringAsFixed(2);
                _statusMessage = null;
                _isError = false;
              });
            },
            child: const Text('Switch Remaining Balance to Full Cash'),
          ),
        ],
      ],
    );
  }

  Widget _buildSimulatorSelector() {
    final joopayService = ref.watch(joopayServiceProvider);
    if (joopayService is LiveJoopayBridgeService) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.surfaceBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: AppTheme.accentTeal.withValues(alpha: 0.45),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.verified_rounded,
                  color: AppTheme.accentTeal,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Live JOOPAY Card Terminal Connected',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      if (joopayService.terminalLabel.isNotEmpty)
                        Text(
                          joopayService.terminalLabel,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (_isProcessing) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () async {
                  await joopayService.cancelActivePayment();
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.dangerRed,
                  side: BorderSide(
                    color: AppTheme.dangerRed.withValues(alpha: 0.7),
                  ),
                ),
                icon: const Icon(Icons.cancel_outlined, size: 18),
                label: const Text('Void / Cancel Terminal Action'),
              ),
            ],
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppTheme.surfaceBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Non-PAX Dev Simulator Outcome (ignored on live PAX SDK):',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: JoopayOutcome.values.map((o) {
              final selected = _simOutcome == o;
              return ChoiceChip(
                label: Text(o.name.toUpperCase()),
                selected: selected,
                labelStyle: TextStyle(
                  fontSize: 11,
                  color: selected ? Colors.white : AppTheme.textPrimary,
                ),
                onSelected: (_) => setState(() => _simOutcome = o),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}
