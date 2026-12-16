import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/pos_auth_api_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/models/models.dart';

class ReceiptScreen extends ConsumerStatefulWidget {
  final OrderRecord order;
  final bool isNewSale;
  final bool isReprint;

  const ReceiptScreen({
    super.key,
    required this.order,
    this.isNewSale = false,
    this.isReprint = false,
  });

  @override
  ConsumerState<ReceiptScreen> createState() => _ReceiptScreenState();
}

class _ReceiptScreenState extends ConsumerState<ReceiptScreen> {
  bool _showingKot = false;
  bool _isPrinting = false;
  bool _markingKot = false;
  late bool _kotPrinted;
  List<PrinterConfig> _printers = [];
  int? _selectedPrinterId;

  @override
  void initState() {
    super.initState();
    _kotPrinted = widget.order.kotPrinted;
    _loadPrinters();
  }

  Future<void> _syncKotPrintedOnServer(Business biz, {bool showFeedback = false}) async {
    if (widget.order.id == null) return;
    if (showFeedback && mounted) setState(() => _markingKot = true);
    try {
      await ref.read(authProvider.notifier).runWithFreshToken(
            (token) => ref.read(posOrderApiServiceProvider).markKotPrinted(
                  accessToken: token,
                  businessId: biz.id!,
                  orderId: widget.order.id!,
                ),
          );
      await ref
          .read(posRepositoryProvider)
          .markKotPrinted(biz.id!, widget.order.id!);
      triggerDataRefresh(ref);
      if (!mounted) return;
      setState(() {
        _kotPrinted = true;
        _markingKot = false;
      });
      if (showFeedback) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Order marked as KOT printed.')),
        );
      }
    } on PosApiException catch (e) {
      if (e.isNetworkError) {
        await ref
            .read(posRepositoryProvider)
            .markKotPrinted(biz.id!, widget.order.id!);
        triggerDataRefresh(ref);
        if (mounted) {
          setState(() {
            _kotPrinted = true;
            _markingKot = false;
          });
        }
        return;
      }
      if (!mounted) return;
      setState(() => _markingKot = false);
      if (showFeedback) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message),
            backgroundColor: AppTheme.dangerRed,
          ),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _markingKot = false);
    }
  }

  Future<void> _loadPrinters() async {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz?.id == null) return;
    final printers = await ref.read(posRepositoryProvider).getPrinters(biz!.id!);
    if (!mounted) return;
    final active = printers.where((p) => p.isActive).toList();
    final defaultTarget = ref
        .read(printerServiceProvider)
        .selectPrinterForJob(active, _showingKot ? 'kot' : 'receipt');
    setState(() {
      _printers = active;
      _selectedPrinterId = defaultTarget?.id;
    });
  }

  PrinterConfig? _resolveTargetPrinter() {
    if (_printers.isEmpty) return null;
    if (_selectedPrinterId != null) {
      final match =
          _printers.where((p) => p.id == _selectedPrinterId).firstOrNull;
      if (match != null) return match;
    }
    return ref
        .read(printerServiceProvider)
        .selectPrinterForJob(_printers, _showingKot ? 'kot' : 'receipt');
  }

  Future<void> _printCurrent({bool reprint = false}) async {
    final biz = ref.read(authProvider).currentBusiness;
    if (biz == null) return;

    setState(() => _isPrinting = true);
    final printerService = ref.read(printerServiceProvider);
    final jobType = _showingKot ? 'kot' : 'receipt';
    final targetPrinter = _resolveTargetPrinter() ??
        printerService.selectPrinterForJob(
          await ref.read(posRepositoryProvider).getPrinters(biz.id!),
          jobType,
        );
    final lineWidth = targetPrinter?.lineWidth ?? 32;

    final content = _showingKot
        ? printerService.buildKotText(
            business: biz,
            order: widget.order,
            isReprint: reprint || widget.isReprint,
            lineWidth: lineWidth,
          )
        : printerService.buildCustomerReceiptText(
            business: biz,
            order: widget.order,
            isReprint: reprint || widget.isReprint,
            lineWidth: lineWidth,
          );

    final result = await printerService.printText(
      content: content,
      jobType: jobType,
      printer: targetPrinter,
    );

    if (_showingKot && result.success && widget.order.id != null) {
      await _syncKotPrintedOnServer(biz);
    }

    if (!mounted) return;
    setState(() => _isPrinting = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.message),
        backgroundColor: result.success ? null : AppTheme.dangerRed,
      ),
    );
  }

  Future<void> _shareOrCopyText(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Receipt text copied to clipboard for sharing.'),
      ),
    );
  }

  String _printerOptionLabel(PrinterConfig p) {
    final addr = p.address.isNotEmpty ? ' • ${p.address}' : '';
    return '${p.name} (${p.displayTypeLabel}$addr)';
  }

  @override
  Widget build(BuildContext context) {
    final biz = ref.watch(authProvider).currentBusiness;
    if (biz == null) return const SizedBox.shrink();

    final printerService = ref.watch(printerServiceProvider);
    final targetPrinter = _resolveTargetPrinter();
    final previewWidth = targetPrinter?.lineWidth ?? 32;

    final receiptText = printerService.buildCustomerReceiptText(
      business: biz,
      order: widget.order,
      isReprint: widget.isReprint,
      lineWidth: previewWidth,
    );
    final kotText = printerService.buildKotText(
      business: biz,
      order: widget.order,
      isReprint: widget.isReprint,
      lineWidth: previewWidth,
    );

    final activeText = _showingKot ? kotText : receiptText;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNewSale ? 'Payment Successful' : 'Receipt & Print'),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_showingKot && !_kotPrinted && widget.order.id != null) ...[
                  OutlinedButton.icon(
                    onPressed: _markingKot
                        ? null
                        : () => _syncKotPrintedOnServer(biz, showFeedback: true),
                    icon: _markingKot
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_circle_outline_rounded),
                    label: const Text('Mark KOT Printed'),
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.isNewSale) ...[
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: AppTheme.accentTeal.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: AppTheme.accentTeal.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Column(
                      children: [
                        const Icon(
                          Icons.check_circle_rounded,
                          color: AppTheme.accentTeal,
                          size: 48,
                        ),
                        const SizedBox(height: 8),
                        AppTheme.gradientText(
                          'Paid ${Formatters.currency(widget.order.grandTotal, symbol: biz.currencySymbol)}',
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${widget.order.receiptNumber} • ${widget.order.paymentMethod.label}',
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (widget.order.payment != null &&
                            widget.order.payment!.changeDue > 0) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Change Due: ${Formatters.currency(widget.order.payment!.changeDue, symbol: biz.currencySymbol)}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: AppTheme.accentTeal,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                // Toggle between Customer Receipt and optional Restaurant KOT
                if (biz.kotEnabled) ...[
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(
                        value: false,
                        label: Text('Customer Receipt'),
                        icon: Icon(Icons.receipt_long_rounded),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text('Kitchen Order (KOT)'),
                        icon: Icon(Icons.kitchen_rounded),
                      ),
                    ],
                    selected: {_showingKot},
                    onSelectionChanged: (s) {
                      final showKot = s.first;
                      final suggested = printerService.selectPrinterForJob(
                        _printers,
                        showKot ? 'kot' : 'receipt',
                      );
                      setState(() {
                        _showingKot = showKot;
                        _selectedPrinterId = suggested?.id;
                      });
                    },
                  ),
                  const SizedBox(height: 14),
                ],

                // Active Printer Selector
                if (_printers.isNotEmpty) ...[
                  DropdownButtonFormField<int>(
                    key: ValueKey(_selectedPrinterId),
                    initialValue: targetPrinter?.id,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Target Printer',
                      prefixIcon: Icon(Icons.print_rounded),
                    ),
                    items: _printers
                        .where((p) => p.id != null)
                        .map(
                          (p) => DropdownMenuItem<int>(
                            value: p.id!,
                            child: Text(
                              _printerOptionLabel(p),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (id) {
                      if (id != null) {
                        setState(() => _selectedPrinterId = id);
                      }
                    },
                  ),
                  const SizedBox(height: 14),
                ],

                // Thermal Paper Receipt Preview Card
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppTheme.borderColor),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x0A000000),
                        blurRadius: 10,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  child: SelectableText(
                    activeText,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      height: 1.4,
                      color: Color(0xFF111827),
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _isPrinting ? null : () => _printCurrent(),
                        icon: _isPrinting
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.print_rounded),
                        label: Text(
                          _showingKot ? 'Print KOT' : 'Print Receipt',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _shareOrCopyText(activeText),
                        icon: const Icon(Icons.share_outlined),
                        label: const Text('Copy / Share'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                if (_showingKot && !_kotPrinted && widget.order.id != null) ...[
                  OutlinedButton.icon(
                    onPressed: _markingKot
                        ? null
                        : () => _syncKotPrintedOnServer(biz, showFeedback: true),
                    icon: _markingKot
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_circle_outline_rounded),
                    label: const Text('Mark KOT Printed'),
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.isNewSale)
                  ElevatedButton.icon(
                    onPressed: () => Navigator.of(context).pop(),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.accentTeal,
                      foregroundColor: const Color(0xFF0A1F1C),
                    ),
                    icon: const Icon(Icons.add_shopping_cart_rounded),
                    label: const Text('Start Next Sale'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
