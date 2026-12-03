import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../main.dart';
import '../screens/settings_screen.dart';
import '../services/joopay_auth_service.dart';
import '../utils/app_tone.dart';

class SettlementScreen extends StatefulWidget {
  const SettlementScreen({Key? key}) : super(key: key);

  @override
  State<SettlementScreen> createState() => _SettlementScreenState();
}

class _SettlementScreenState extends State<SettlementScreen> {
  static const String _ryftApiKey =
      'sk_ZB+BsSsD4jo4wiZZ+mvvFvVzVMeFTN7/ZnoS2ozUzZTbvnvsPaO4jAnnNVcAofWB';
  static const String _ryftAccountId =
      'ac_c8ed2d76-8390-447f-9880-8daa9f8c6f6a';
  static const String _apiBaseUrl = 'https://api.ryftpay.com/v1';

  final List<_PaymentSessionItem> _transactions = [];
  final Map<String, _RefundStatusInfo> _refundStatusByPaymentId =
      <String, _RefundStatusInfo>{};
  final Set<String> _pendingRefundPaymentIds = <String>{};
  String? _settingsTerminalId;
  String? _settingsApiKey;
  String? _settingsAccountId;
  bool _isLoading = true;
  bool _isLoadingMore = false;
  String? _error;
  String? _paginationToken;
  int _pageSize = 10;
  String? _refundingPaymentId;
  String? _armedRefundPaymentId;
  String? _cancellingRefundTerminalId;
  String? _activeRefundTerminalId;
  String? _activeRefundPaymentId;
  int? _activeRefundRequestedCents;

  bool _allowPartialRefunds = SettingsScreen.kDefaultAllowPartialRefunds;
  bool _refundSettingsLoaded = false;

  bool _showRefundProcessing = false;
  bool _showRefundStatusOverlay = false;
  String _refundStatusTitle = '';
  String _refundStatusMessage = '';
  bool _refundStatusIsError = false;

  void _showRefundStatus({
    required String title,
    required String message,
    required bool isError,
  }) {
    if (!mounted) return;
    setState(() {
      _showRefundProcessing = false;
      _showRefundStatusOverlay = true;
      _refundStatusTitle = title;
      _refundStatusMessage = message;
      _refundStatusIsError = isError;
    });
  }

  void _dismissRefundStatusOverlay() {
    if (!mounted) return;
    setState(() {
      _showRefundStatusOverlay = false;
      _armedRefundPaymentId = null;
    });
  }

  Map<String, String> get _headers => {
    'Authorization': (_settingsApiKey?.trim().isNotEmpty ?? false)
        ? _settingsApiKey!.trim()
        : _ryftApiKey,
    'Account': (_settingsAccountId?.trim().isNotEmpty ?? false)
        ? _settingsAccountId!.trim()
        : _ryftAccountId,
    'Accept': 'application/json',
  };

  Map<String, String> get _jsonHeaders => {
    ..._headers,
    'Content-Type': 'application/json',
  };

  @override
  void initState() {
    super.initState();
    _initHardcodedSettings();
    unawaited(_applyStoredJoopaySession());
  }

  Future<void> _applyStoredJoopaySession() async {
    try {
      final session = await JoopayAuthService.loadSession();
      if (!mounted || session == null) return;
      final accountId = session.joopayAccountId.trim();
      final terminalId = session.selectedTerminalId.trim().isEmpty
          ? (session.terminals.isNotEmpty
                ? session.terminals.first.id.trim()
                : '')
          : session.selectedTerminalId.trim();
      setState(() {
        if (accountId.isNotEmpty) {
          _settingsAccountId = accountId;
        }
        if (terminalId.isNotEmpty) {
          _settingsTerminalId = terminalId;
        }
      });
      debugPrint(
        '[REFUND] Applied joopay session: terminalId=$_settingsTerminalId accountId=$_settingsAccountId',
      );
    } catch (e) {
      debugPrint('[REFUND] Failed to apply joopay session: $e');
    }
    if (!mounted) return;
    try {
      final allowPartial = await SettingsScreen.readAllowPartialRefunds();
      if (mounted) {
        setState(() {
          _allowPartialRefunds = allowPartial;
          _refundSettingsLoaded = true;
        });
      }
    } catch (e) {
      debugPrint('[REFUND] Failed to load refund settings: $e');
      if (mounted) {
        setState(() => _refundSettingsLoaded = true);
      }
    }
    if (!mounted) return;
    await _loadTransactions();
  }

  void _initHardcodedSettings() {
    const hardcodedTerminalId = 'tml_01M1B3Z0B7GT3J8WY7QXYZEMVD';
    const hardcodedApiKey =
        'sk_ZB+BsSsD4jo4wiZZ+mvvFvVzVMeFTN7/ZnoS2ozUzZTbvnvsPaO4jAnnNVcAofWB';
    const hardcodedSubAccountId = 'ac_c8ed2d76-8390-447f-9880-8daa9f8c6f6a';

    _settingsTerminalId = hardcodedTerminalId.trim().isEmpty
        ? null
        : hardcodedTerminalId.trim();
    _settingsApiKey = hardcodedApiKey.trim().isEmpty
        ? null
        : hardcodedApiKey.trim();
    _settingsAccountId = hardcodedSubAccountId.trim().isEmpty
        ? null
        : hardcodedSubAccountId.trim();

    debugPrint(
      '[REFUND] Settings initialized: terminalId=$_settingsTerminalId accountId=$_settingsAccountId',
    );
  }

  Future<Map<String, dynamic>?> _fetchPaymentSessions({
    String? startsAfter,
    required int limit,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final query = <String, String>{
      'startTimestamp': '0',
      'endTimestamp': '$now',
      'limit': '$limit',
      'ascending': 'false',
      if (startsAfter != null && startsAfter.isNotEmpty)
        'startsAfter': startsAfter,
    };

    final uri = Uri.parse(
      '$_apiBaseUrl/payment-sessions',
    ).replace(queryParameters: query);
    debugPrint('[REFUND] Load transactions: $uri');

    final response = await http.get(uri, headers: _headers);
    debugPrint(
      '[REFUND] Load transactions response: status=${response.statusCode}',
    );

    final dynamic body = response.body.isEmpty
        ? null
        : jsonDecode(response.body);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(_extractMessage(body, 'Failed to load transactions.'));
    }

    final map = body is Map<String, dynamic> ? body : <String, dynamic>{};
    return map;
  }

  Future<void> _loadTransactions() async {
    setState(() {
      _isLoading = true;
      _error = null;
      _paginationToken = null;
    });

    try {
      final map = await _fetchPaymentSessions(limit: _pageSize);
      final items = (map?['items'] as List? ?? [])
          .map((e) => _PaymentSessionItem.fromJson(e as Map<String, dynamic>))
          .toList();
      final nextToken = map?['paginationToken']?.toString();

      if (!mounted) {
        return;
      }

      setState(() {
        _transactions
          ..clear()
          ..addAll(items);
        _paginationToken = nextToken;
      });
    } catch (error) {
      debugPrint('[REFUND] Load transactions error: $error');
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    if (_isLoadingMore) return;
    final nextToken = _paginationToken;
    if (nextToken == null || nextToken.isEmpty) return;

    setState(() {
      _isLoadingMore = true;
    });

    try {
      final map = await _fetchPaymentSessions(
        startsAfter: nextToken,
        limit: _pageSize,
      );
      final items = (map?['items'] as List? ?? [])
          .map((e) => _PaymentSessionItem.fromJson(e as Map<String, dynamic>))
          .toList();
      final updatedToken = map?['paginationToken']?.toString();

      if (!mounted) {
        return;
      }

      setState(() {
        _transactions.addAll(items);
        _paginationToken = updatedToken;
      });
    } catch (error) {
      debugPrint('[REFUND] Load more error: $error');
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingMore = false;
        });
      }
    }
  }

  void _toggleArmRefund(_PaymentSessionItem item) {
    final remainingAmount = item.amount - item.refundedAmount;
    if (remainingAmount <= 0) {
      _showSnack('This payment is already fully refunded.');
      return;
    }
    if (!_canRefund(item)) {
      return;
    }
    setState(() {
      _armedRefundPaymentId = item.id;
    });
  }

  void _cancelArmedRefund() {
    setState(() {
      _armedRefundPaymentId = null;
    });
  }

  Future<int?> _showPartialRefundAmountDialog(_PaymentSessionItem item) async {
    final remaining = item.amount - item.refundedAmount;
    if (remaining <= 0) return null;
    final maxMajor = remaining ~/ 100;
    final maxMinor = remaining % 100;
    final maxDisplay = '$maxMajor.${maxMinor.toString().padLeft(2, '0')}';
    final controller = TextEditingController(text: maxDisplay);
    final focusNode = FocusNode();
    final scrollController = ScrollController();
    final errorNotifier = ValueNotifier<String?>(null);
    int? confirmedValue;
    var controllerDisposed = false;
    var listenerRegistered = false;

    bool tryParseCents({
      required String raw,
      required void Function(String? error) setError,
      required void Function(int cents) onValid,
    }) {
      final text = raw.trim();
      if (text.isEmpty) {
        setError('Enter an amount');
        return false;
      }
      final parsed = double.tryParse(text);
      if (parsed == null || parsed <= 0) {
        setError('Enter a positive amount');
        return false;
      }
      final cents = (parsed * 100).round();
      if (cents <= 0) {
        setError('Enter a positive amount');
        return false;
      }
      if (cents > remaining) {
        setError('Cannot refund more than ${item.currency} $maxDisplay');
        return false;
      }
      setError(null);
      onValid(cents);
      return true;
    }

    try {
      if (!listenerRegistered) {
        listenerRegistered = true;
        controller.addListener(() {
          if (controllerDisposed) return;
          tryParseCents(
            raw: controller.text,
            setError: (e) {
              if (errorNotifier.value != e) errorNotifier.value = e;
            },
            onValid: (_) {},
          );
        });
      }

      confirmedValue = await showDialog<int>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) {
          var dialogActive = true;
          void close([int? value]) {
            if (!dialogActive) return;
            dialogActive = false;
            try {
              Navigator.of(dialogContext).pop(value);
            } catch (_) {}
          }

          void submit() {
            if (!dialogActive) return;
            var finalCents = -1;
            final ok = tryParseCents(
              raw: controller.text,
              setError: (e) {
                if (errorNotifier.value != e) errorNotifier.value = e;
              },
              onValid: (c) => finalCents = c,
            );
            if (!ok || finalCents <= 0) return;
            close(finalCents);
          }

          void setChipCents(int cents) {
            if (!dialogActive || controllerDisposed) return;
            final formatted = _formatCentsForInput(cents);
            controller.value = TextEditingValue(
              text: formatted,
              selection: TextSelection.collapsed(offset: formatted.length),
              composing: TextRange.empty,
            );
            tryParseCents(
              raw: formatted,
              setError: (e) {
                if (errorNotifier.value != e) errorNotifier.value = e;
              },
              onValid: (_) {},
            );
            Future<void>.microtask(() {
              try {
                if (focusNode.canRequestFocus) {
                  FocusScope.of(dialogContext).requestFocus(focusNode);
                }
              } catch (_) {}
            });
          }

          return Dialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 24,
              vertical: 48,
            ),
            backgroundColor: AppColors.surfaceCardAlt,
            shape: RoundedRectangleBorder(
              side: BorderSide(
                color: AppColors.borderPurple.withOpacity(0.5),
                width: 1.3,
              ),
              borderRadius: BorderRadius.circular(24),
            ),
            child: SingleChildScrollView(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: const [
                      Icon(
                        Icons.paid_outlined,
                        color: AppColors.primaryPurple,
                        size: 22,
                      ),
                      SizedBox(width: 10),
                      Expanded(
                        child: GradientText(
                          'Refund Amount',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Enter the refund amount. Maximum refundable for this payment is ${item.currency} $maxDisplay.',
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: controller,
                    focusNode: focusNode,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    textInputAction: TextInputAction.done,
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.allow(
                        RegExp(r'^\d*\.?\d{0,2}$'),
                      ),
                    ],
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.3,
                    ),
                    decoration: InputDecoration(
                      prefixText: '${item.currency}  ',
                      prefixStyle: TextStyle(
                        color: AppColors.primaryPurpleDark.withOpacity(0.9),
                        fontWeight: FontWeight.w800,
                      ),
                      hintText: maxDisplay,
                      filled: true,
                      fillColor: AppColors.keypadLight.withOpacity(0.4),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 16,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide(
                          color: AppColors.borderPurple.withOpacity(0.6),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide(
                          color: AppColors.borderPurple.withOpacity(0.5),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(
                          color: AppColors.primaryPurple,
                          width: 1.8,
                        ),
                      ),
                    ),
                    onFieldSubmitted: (_) => submit(),
                  ),
                  ValueListenableBuilder<String?>(
                    valueListenable: errorNotifier,
                    builder: (_, error, __) {
                      if (error == null || error.isEmpty) {
                        return const SizedBox(height: 8);
                      }
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                        child: Text(
                          error,
                          style: const TextStyle(
                            color: Color(0xFFD32F2F),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _buildQuickChip(
                        label: '100%',
                        onTap: () => setChipCents(remaining),
                      ),
                      _buildQuickChip(
                        label: '50%',
                        onTap: () => setChipCents((remaining * 0.5).round()),
                      ),
                      _buildQuickChip(
                        label: '10%',
                        onTap: () => setChipCents((remaining * 0.1).round()),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => close(null),
                        child: const Text(
                          'Cancel',
                          style: TextStyle(
                            color: AppColors.textMuted,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        height: 44,
                        child: GradientElevatedButton(
                          onPressed: submit,
                          borderRadius: 14,
                          child: const Text(
                            'Continue',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      );
    } finally {
      try {
        if (focusNode.canRequestFocus || focusNode.hasFocus) {
          focusNode.unfocus();
        }
      } catch (_) {}
      Future<void>.delayed(const Duration(milliseconds: 300), () {
        try {
          focusNode.dispose();
        } catch (_) {}
        try {
          scrollController.dispose();
        } catch (_) {}
        try {
          errorNotifier.dispose();
        } catch (_) {}
      });
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        try {
          if (!controllerDisposed) {
            controllerDisposed = true;
            controller.dispose();
          }
        } catch (_) {
          controllerDisposed = true;
        }
      });
    }
    return confirmedValue;
  }

  String _formatCentsForInput(int cents) {
    if (cents <= 0) return '0.00';
    final major = cents ~/ 100;
    final minor = cents % 100;
    return '$major.${minor.toString().padLeft(2, '0')}';
  }

  Widget _buildQuickChip({required String label, required VoidCallback onTap}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: AppColors.surfaceCardAlt.withOpacity(0.9),
          border: Border.all(color: AppColors.borderPurple.withOpacity(0.55)),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: AppColors.primaryPurple,
            fontWeight: FontWeight.w800,
            fontSize: 12,
          ),
        ),
      ),
    );
  }

  Future<void> _submitRefundPayment(_PaymentSessionItem item) async {
    final remainingAmount = item.amount - item.refundedAmount;
    if (remainingAmount <= 0) {
      _showSnack('This payment is already fully refunded.');
      setState(() {
        _armedRefundPaymentId = null;
      });
      return;
    }

    var requestedRefundCents = remainingAmount;
    var allowPartialLoaded = _refundSettingsLoaded;
    if (!allowPartialLoaded) {
      try {
        final allowPartial = await SettingsScreen.readAllowPartialRefunds();
        if (mounted) {
          setState(() {
            _allowPartialRefunds = allowPartial;
            _refundSettingsLoaded = true;
          });
        }
      } catch (_) {}
      allowPartialLoaded = true;
    }
    if (!mounted) return;

    if (_allowPartialRefunds) {
      final chosen = await _showPartialRefundAmountDialog(item);
      if (!mounted) return;
      if (chosen == null) {
        setState(() {
          _armedRefundPaymentId = null;
        });
        return;
      }
      if (chosen <= 0 || chosen > remainingAmount) {
        _showSnack('Invalid refund amount.');
        setState(() {
          _armedRefundPaymentId = null;
        });
        return;
      }
      requestedRefundCents = chosen;
    }

    setState(() {
      _armedRefundPaymentId = null;
      _refundingPaymentId = item.id;
      _activeRefundPaymentId = item.id;
      _activeRefundRequestedCents = requestedRefundCents;
      _error = null;
      _showRefundProcessing = true;
    });

    try {
      final refundTerminalId = _settingsTerminalId?.trim().isNotEmpty == true
          ? _settingsTerminalId!.trim()
          : item.terminalId;
      if (refundTerminalId == null || refundTerminalId.isEmpty) {
        throw Exception(
          'No terminal ID available for refund. Open Settings and save a terminal ID.',
        );
      }
      setState(() {
        _activeRefundTerminalId = refundTerminalId;
      });

      final uri = Uri.parse(
        '$_apiBaseUrl/in-person/terminals/${Uri.encodeComponent(refundTerminalId)}/refund',
      );
      final payload = <String, Object>{
        'paymentSession': <String, String>{'id': item.id},
        'amount': requestedRefundCents,
      };
      debugPrint(
        '[REFUND] Terminal refund start: paymentId=${item.id} terminalId=$refundTerminalId amount=$requestedRefundCents currency=${item.currency} uri=$uri payload=${jsonEncode(payload)}',
      );
      final response = await http
          .post(uri, headers: _jsonHeaders, body: jsonEncode(payload))
          .timeout(const Duration(seconds: 30));
      debugPrint(
        '[REFUND] Terminal refund response: paymentId=${item.id} status=${response.statusCode} body=${response.body}',
      );

      final dynamic body = response.body.isEmpty
          ? null
          : jsonDecode(response.body);

      if (response.statusCode < 200 || response.statusCode >= 299) {
        throw Exception(_extractMessage(body, 'Refund failed.'));
      }

      if (!mounted) {
        return;
      }

      final refundInfo = _RefundStatusInfo.tryParseTerminalResponse(
        terminalId: refundTerminalId,
        paymentId: item.id,
        body: body,
      );
      setState(() {
        _pendingRefundPaymentIds.add(item.id);
        if (refundInfo != null) {
          _refundStatusByPaymentId[item.id] = refundInfo;
        }
      });

      final shouldPollPaymentSession = await _pollTerminalRefundAction(
        item,
        refundTerminalId,
        refundInfo?.transactionId,
        requestedRefundCents,
      );
      if (!shouldPollPaymentSession || !mounted) {
        setState(() => _showRefundProcessing = false);
        return;
      }
      await _pollRefundUpdate(item, requestedRefundCents);
    } catch (error) {
      debugPrint('[REFUND] Refund error: paymentId=${item.id} error=$error');
      if (!mounted) {
        return;
      }
      final message = error.toString().replaceFirst('Exception: ', '');
      _showRefundStatus(
        title: 'Refund Failed',
        message: message,
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() {
          _refundingPaymentId = null;
          _activeRefundPaymentId = null;
          _activeRefundTerminalId = null;
          _activeRefundRequestedCents = null;
        });
      }
    }
  }

  Future<void> _cancelTerminalRefundAction() async {
    final terminalId = _activeRefundTerminalId;
    final paymentId = _activeRefundPaymentId;
    if (terminalId == null || terminalId.isEmpty || paymentId == null) {
      return;
    }
    setState(() {
      _cancellingRefundTerminalId = terminalId;
    });
    try {
      debugPrint(
        '[REFUND-CANCEL] Cancelling terminal refund action for terminal=$terminalId',
      );
      final response = await http
          .post(
            Uri.parse(
              '$_apiBaseUrl/in-person/terminals/${Uri.encodeComponent(terminalId)}/cancel-action',
            ),
            headers: _jsonHeaders,
          )
          .timeout(const Duration(seconds: 10));
      final dynamic body = response.body.isEmpty
          ? null
          : jsonDecode(response.body);
      debugPrint(
        '[REFUND-CANCEL] Cancel response: terminalId=$terminalId status=${response.statusCode} body=${response.body}',
      );
      if (!mounted) {
        return;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final message =
            'Could not cancel refund: ${_extractMessage(body, 'Cancel failed (HTTP ${response.statusCode})')}';
        _showSnack(message);
        _showRefundStatus(
          title: 'Cancel Failed',
          message: message,
          isError: true,
        );
        return;
      }
      _showRefundStatus(
        title: 'Refund Cancelled',
        message:
            'The refund request was cancelled on the terminal. No amount was refunded.',
        isError: true,
      );
      setState(() {
        _refundingPaymentId = null;
        _activeRefundPaymentId = null;
        _activeRefundTerminalId = null;
        _armedRefundPaymentId = null;
        _showRefundProcessing = false;
      });
    } catch (error) {
      debugPrint('[REFUND-CANCEL] error terminal=$terminalId error=$error');
      if (!mounted) {
        return;
      }
      _showRefundStatus(
        title: 'Cancel Failed',
        message: 'Cancel failed: $error',
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() => _cancellingRefundTerminalId = null);
      }
    }
  }

  Future<Map<String, dynamic>> _fetchTerminalById(String terminalId) async {
    final uri = Uri.parse(
      '$_apiBaseUrl/in-person/terminals/${Uri.encodeComponent(terminalId)}',
    );
    debugPrint('[REFUND] Refresh terminal: $uri');
    final response = await http.get(uri, headers: _headers);
    debugPrint(
      '[REFUND] Refresh terminal response: terminalId=$terminalId status=${response.statusCode} body=${response.body}',
    );
    final dynamic body = response.body.isEmpty
        ? null
        : jsonDecode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        _extractMessage(body, 'Failed to refresh terminal status.'),
      );
    }
    return body is Map<String, dynamic> ? body : <String, dynamic>{};
  }

  Future<bool> _pollTerminalRefundAction(
    _PaymentSessionItem item,
    String terminalId,
    String? actionId,
    int requestedCents,
  ) async {
    for (var attempt = 1; attempt <= 15; attempt++) {
      await Future.delayed(const Duration(seconds: 2));
      try {
        final terminal = await _fetchTerminalById(terminalId);
        if (!mounted) {
          return false;
        }
        final refundInfo = _RefundStatusInfo.tryParseTerminalResponse(
          terminalId: terminalId,
          paymentId: item.id,
          body: terminal,
          expectedActionId: actionId,
        );
        if (refundInfo == null) {
          continue;
        }
        setState(() {
          _refundStatusByPaymentId[item.id] = refundInfo;
        });

        if (refundInfo.isFailure) {
          setState(() {
            _pendingRefundPaymentIds.remove(item.id);
          });
          _showSnack(
            refundInfo.reason?.isNotEmpty == true
                ? refundInfo.reason!
                : 'Refund failed on terminal.',
          );
          return false;
        }

        if (!refundInfo.isInProgress) {
          _showSnack(
            'Terminal refund action ${refundInfo.status} for ${_formatAmount(requestedCents, item.currency)}. Waiting for Ryft payment update.',
          );
          return true;
        }
      } catch (error) {
        debugPrint(
          '[REFUND] Terminal action polling error: paymentId=${item.id} error=$error',
        );
      }
    }

    return true;
  }

  Future<_PaymentSessionItem> _fetchPaymentSessionById(String paymentId) async {
    final uri = Uri.parse('$_apiBaseUrl/payment-sessions/$paymentId');
    debugPrint('[REFUND] Refresh payment session: $uri');
    final response = await http.get(uri, headers: _headers);
    debugPrint(
      '[REFUND] Refresh payment session response: paymentId=$paymentId status=${response.statusCode} body=${response.body}',
    );
    final dynamic body = response.body.isEmpty
        ? null
        : jsonDecode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        _extractMessage(body, 'Failed to refresh refund status.'),
      );
    }
    final map = body is Map<String, dynamic> ? body : <String, dynamic>{};
    return _PaymentSessionItem.fromJson(map);
  }

  void _upsertTransaction(_PaymentSessionItem updated) {
    final index = _transactions.indexWhere((item) => item.id == updated.id);
    if (index >= 0) {
      _transactions[index] = updated;
    } else {
      _transactions.insert(0, updated);
    }
  }

  Future<void> _pollRefundUpdate(
    _PaymentSessionItem originalItem,
    int requestedCents,
  ) async {
    final originalRefundedAmount = originalItem.refundedAmount;

    for (var attempt = 1; attempt <= 10; attempt++) {
      await Future.delayed(const Duration(seconds: 2));

      try {
        final refreshed = await _fetchPaymentSessionById(originalItem.id);
        if (!mounted) {
          return;
        }

        setState(() {
          _upsertTransaction(refreshed);
        });

        final refundSettled =
            refreshed.refundedAmount > originalRefundedAmount ||
            refreshed.status == 'Refunded' ||
            refreshed.status == 'PartiallyRefunded';

        if (refundSettled) {
          final incrementCents =
              refreshed.refundedAmount > originalRefundedAmount
              ? refreshed.refundedAmount - originalRefundedAmount
              : requestedCents;
          setState(() {
            _pendingRefundPaymentIds.remove(originalItem.id);
            _refundStatusByPaymentId[originalItem.id] = _RefundStatusInfo(
              transactionId:
                  _refundStatusByPaymentId[originalItem.id]?.transactionId,
              status: refreshed.refundedAmount >= refreshed.amount
                  ? 'Refunded'
                  : 'Partially Refunded',
              amount: incrementCents > 0 ? incrementCents : requestedCents,
              createdTimestamp:
                  _refundStatusByPaymentId[originalItem.id]?.createdTimestamp,
              reason: _refundStatusByPaymentId[originalItem.id]?.reason,
              terminalId: _refundStatusByPaymentId[originalItem.id]?.terminalId,
            );
          });
          final fullRefund = refreshed.refundedAmount >= refreshed.amount;
          final message = fullRefund
              ? '${_formatAmount(refreshed.amount, refreshed.currency)} has been refunded successfully.'
              : '${_formatAmount(incrementCents > 0 ? incrementCents : requestedCents, refreshed.currency)} has been partially refunded successfully.';
          unawaited(AppTone.playSuccessTone());
          _showRefundStatus(
            title: fullRefund
                ? 'Refund Successful'
                : 'Partial Refund Successful',
            message: message,
            isError: false,
          );
          return;
        }
      } catch (error) {
        debugPrint(
          '[REFUND] Refresh polling error: paymentId=${originalItem.id} error=$error',
        );
      }
    }

    if (!mounted) {
      return;
    }

    await _loadTransactions();
    if (!mounted) {
      return;
    }

    final latest = _transactions
        .where((item) => item.id == originalItem.id)
        .cast<_PaymentSessionItem?>()
        .firstOrNull;
    final refundSettled =
        latest != null &&
        (latest.refundedAmount > originalRefundedAmount ||
            latest.status == 'Refunded' ||
            latest.status == 'PartiallyRefunded');

    setState(() {
      if (refundSettled) {
        final incrementCents = latest!.refundedAmount > originalRefundedAmount
            ? latest.refundedAmount - originalRefundedAmount
            : requestedCents;
        _pendingRefundPaymentIds.remove(originalItem.id);
        _refundStatusByPaymentId[originalItem.id] = _RefundStatusInfo(
          transactionId:
              _refundStatusByPaymentId[originalItem.id]?.transactionId,
          status: latest.refundedAmount >= latest.amount
              ? 'Refunded'
              : 'Partially Refunded',
          amount: incrementCents > 0 ? incrementCents : requestedCents,
          createdTimestamp:
              _refundStatusByPaymentId[originalItem.id]?.createdTimestamp,
          reason: _refundStatusByPaymentId[originalItem.id]?.reason,
          terminalId: _refundStatusByPaymentId[originalItem.id]?.terminalId,
        );
      }
    });

    if (refundSettled) {
      final incrementCents = latest!.refundedAmount > originalRefundedAmount
          ? latest.refundedAmount - originalRefundedAmount
          : requestedCents;
      final fullRefund = latest.refundedAmount >= latest.amount;
      final message = fullRefund
          ? '${_formatAmount(latest.amount, latest.currency)} has been refunded successfully.'
          : '${_formatAmount(incrementCents > 0 ? incrementCents : requestedCents, latest.currency)} has been partially refunded successfully.';
      unawaited(AppTone.playSuccessTone());
      _showRefundStatus(
        title: fullRefund ? 'Refund Successful' : 'Partial Refund Successful',
        message: message,
        isError: false,
      );
      return;
    }
    _showSnack(
      refundSettled
          ? 'Refund completed successfully.'
          : 'Refund is still pending in Ryft. Refresh again in a few seconds.',
    );
  }

  String _extractMessage(dynamic body, String fallback) {
    if (body is Map<String, dynamic>) {
      final errors = body['errors'];
      if (errors is List && errors.isNotEmpty) {
        final first = errors.first;
        if (first is Map<String, dynamic>) {
          return first['message']?.toString() ?? fallback;
        }
      }
      return body['message']?.toString() ??
          body['error']?.toString() ??
          fallback;
    }
    return fallback;
  }

  String _formatAmount(int amount, String currency) {
    final major = amount ~/ 100;
    final minor = amount % 100;
    return '$currency $major.${minor.toString().padLeft(2, '0')}';
  }

  String _formatTimestamp(int? epochSeconds) {
    if (epochSeconds == null || epochSeconds <= 0) {
      return 'Unknown time';
    }
    final date = DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000);
    final twoDigitMonth = date.month.toString().padLeft(2, '0');
    final twoDigitDay = date.day.toString().padLeft(2, '0');
    final twoDigitHour = date.hour.toString().padLeft(2, '0');
    final twoDigitMinute = date.minute.toString().padLeft(2, '0');
    return '${date.year}-$twoDigitMonth-$twoDigitDay $twoDigitHour:$twoDigitMinute';
  }

  bool _canRefund(_PaymentSessionItem item) {
    const capturedStatuses = <String>{'Captured', 'Approved', 'Succeeded'};
    return capturedStatuses.contains(item.status) &&
        item.refundedAmount < item.amount &&
        !_pendingRefundPaymentIds.contains(item.id);
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: GradientText(
          'Transaction',
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
      ),
      body: GradientBackground(
        child: Stack(
          children: [
            _isLoading
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 34,
                          height: 34,
                          child: CircularProgressIndicator(
                            strokeWidth: 3,
                            color: AppColors.primaryPurple,
                          ),
                        ),
                        const SizedBox(height: 14),
                        const GradientText(
                          'Loading settlement…',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  )
                : RefreshIndicator(
                    color: AppColors.primaryPurple,
                    onRefresh: _loadTransactions,
                    child: _transactions.isEmpty
                        ? ListView(
                            padding: const EdgeInsets.all(24),
                            children: [
                              if (_error != null)
                                Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        AppColors.dangerRed.withOpacity(0.15),
                                        AppColors.dangerRed.withOpacity(0.08),
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: AppColors.dangerRed.withOpacity(
                                        0.35,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.error_outline,
                                        color: AppColors.dangerRed,
                                        size: 20,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          _error!,
                                          style: const TextStyle(
                                            color: AppColors.dangerRed,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              else
                                const Center(
                                  child: Padding(
                                    padding: EdgeInsets.only(top: 60),
                                    child: Column(
                                      children: [
                                        Icon(
                                          Icons.receipt_long,
                                          size: 56,
                                          color: AppColors.textDim,
                                        ),
                                        SizedBox(height: 16),
                                        Text(
                                          'No transactions found.',
                                          style: TextStyle(
                                            color: AppColors.textMuted,
                                            fontSize: 15,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          )
                        : Builder(
                            builder: (context) {
                              final errorSlots = _error != null ? 1 : 0;
                              final moreSlots =
                                  (_paginationToken != null || _isLoadingMore)
                                  ? 1
                                  : 0;
                              return ListView.builder(
                                padding: const EdgeInsets.all(16),
                                itemCount:
                                    _transactions.length +
                                    errorSlots +
                                    moreSlots,
                                itemBuilder: (context, index) {
                                  if (_error != null && index == 0) {
                                    return Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 12,
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.all(14),
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            colors: [
                                              AppColors.dangerRed.withOpacity(
                                                0.15,
                                              ),
                                              AppColors.dangerRed.withOpacity(
                                                0.08,
                                              ),
                                            ],
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                          border: Border.all(
                                            color: AppColors.dangerRed
                                                .withOpacity(0.35),
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            const Icon(
                                              Icons.error_outline,
                                              color: AppColors.dangerRed,
                                              size: 20,
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Text(
                                                _error!,
                                                style: const TextStyle(
                                                  color: AppColors.dangerRed,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  }

                                  final moreIndex =
                                      _transactions.length + errorSlots;
                                  if (moreSlots > 0 && index == moreIndex) {
                                    return Padding(
                                      padding: const EdgeInsets.only(
                                        top: 4,
                                        bottom: 24,
                                      ),
                                      child: _isLoadingMore
                                          ? Center(
                                              child: SizedBox(
                                                width: 28,
                                                height: 28,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2.8,
                                                      color: AppColors
                                                          .primaryPurple,
                                                    ),
                                              ),
                                            )
                                          : SizedBox(
                                              width: double.infinity,
                                              height: 52,
                                              child: OutlinedButton.icon(
                                                style: OutlinedButton.styleFrom(
                                                  side: const BorderSide(
                                                    color:
                                                        AppColors.borderPurple,
                                                    width: 1.3,
                                                  ),
                                                  shape: RoundedRectangleBorder(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          14,
                                                        ),
                                                  ),
                                                  foregroundColor:
                                                      AppColors.primaryPurple,
                                                ),
                                                onPressed: _loadMore,
                                                icon: const Icon(
                                                  Icons
                                                      .keyboard_arrow_down_outlined,
                                                  size: 20,
                                                ),
                                                label: const Text(
                                                  'Load More Transactions',
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 14,
                                                  ),
                                                ),
                                              ),
                                            ),
                                    );
                                  }

                                  final item =
                                      _transactions[_error != null
                                          ? index - 1
                                          : index];
                                  final refunding =
                                      _refundingPaymentId == item.id;
                                  final refundInfo =
                                      _refundStatusByPaymentId[item.id];
                                  final refundPending = _pendingRefundPaymentIds
                                      .contains(item.id);
                                  final armed =
                                      _armedRefundPaymentId == item.id;
                                  final bool fullyRefunded =
                                      item.amount > 0 &&
                                      item.refundedAmount >= item.amount;
                                  final bool partiallyRefunded =
                                      !fullyRefunded && item.refundedAmount > 0;
                                  String displayStatus;
                                  Color statusColor;
                                  if (refundPending) {
                                    displayStatus = refundInfo == null
                                        ? 'Refund Pending'
                                        : 'Refund ${refundInfo.status}';
                                    statusColor = AppColors.warningYellow;
                                  } else if (fullyRefunded) {
                                    displayStatus = 'Refunded';
                                    statusColor = AppColors.infoBlue;
                                  } else if (partiallyRefunded) {
                                    displayStatus = 'Partially Refunded';
                                    statusColor = AppColors.infoBlue;
                                  } else {
                                    displayStatus = item.status;
                                    statusColor = _statusColor(item.status);
                                  }

                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 12),
                                    decoration: BoxDecoration(
                                      gradient:
                                          AppGradients.cardSurfaceGradient,
                                      borderRadius: BorderRadius.circular(18),
                                      border: Border.all(
                                        color: AppColors.borderPurple,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withOpacity(0.2),
                                          blurRadius: 10,
                                          offset: const Offset(0, 4),
                                        ),
                                      ],
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(18),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Expanded(
                                                child: GradientText(
                                                  _formatAmount(
                                                    item.amount,
                                                    item.currency,
                                                  ),
                                                  style: const TextStyle(
                                                    fontSize: 22,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                              ),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 7,
                                                    ),
                                                decoration: BoxDecoration(
                                                  gradient: LinearGradient(
                                                    colors: [
                                                      statusColor.withOpacity(
                                                        0.2,
                                                      ),
                                                      statusColor.withOpacity(
                                                        0.08,
                                                      ),
                                                    ],
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                        999,
                                                      ),
                                                  border: Border.all(
                                                    color: statusColor
                                                        .withOpacity(0.35),
                                                  ),
                                                ),
                                                child: Text(
                                                  displayStatus,
                                                  style: TextStyle(
                                                    color: statusColor,
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 14),
                                          AbsorbPointer(
                                            absorbing: refunding,
                                            child: AnimatedOpacity(
                                              duration: const Duration(
                                                milliseconds: 160,
                                              ),
                                              opacity: refunding ? 0.72 : 1.0,
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  _buildDetailRow(
                                                    'Payment ID',
                                                    item.id,
                                                    true,
                                                  ),
                                                  _buildDetailRow(
                                                    'Entry Mode',
                                                    item.entryMode ?? 'Unknown',
                                                  ),
                                                  _buildDetailRow(
                                                    'Card',
                                                    '${item.cardScheme ?? 'Card'} ${item.cardLast4 != null ? '**** ${item.cardLast4}' : ''}',
                                                  ),
                                                  _buildDetailRow(
                                                    'Created',
                                                    _formatTimestamp(
                                                      item.createdTimestamp,
                                                    ),
                                                  ),
                                                  _buildDetailRow(
                                                    'Refunded',
                                                    _formatAmount(
                                                      item.refundedAmount,
                                                      item.currency,
                                                    ),
                                                  ),
                                                  if (refundInfo != null)
                                                    _buildDetailRow(
                                                      'Refund Status',
                                                      refundInfo.status,
                                                    ),
                                                  if (refundInfo
                                                          ?.transactionId !=
                                                      null)
                                                    _buildDetailRow(
                                                      'Refund Tx ID',
                                                      refundInfo!
                                                          .transactionId!,
                                                      true,
                                                    ),
                                                  if (refundInfo?.amount !=
                                                      null)
                                                    _buildDetailRow(
                                                      'Refund Requested',
                                                      _formatAmount(
                                                        refundInfo!.amount!,
                                                        item.currency,
                                                      ),
                                                    ),
                                                  if ((refundInfo?.reason ?? '')
                                                      .isNotEmpty)
                                                    _buildDetailRow(
                                                      'Refund Reason',
                                                      refundInfo!.reason!,
                                                    ),
                                                  if (item.terminalId != null)
                                                    _buildDetailRow(
                                                      'Terminal ID',
                                                      item.terminalId!,
                                                      true,
                                                    ),
                                                  const SizedBox(height: 14),
                                                  if (!armed)
                                                    SizedBox(
                                                      width: double.infinity,
                                                      height: 48,
                                                      child:
                                                          (refunding ||
                                                              (_canRefund(
                                                                    item,
                                                                  ) &&
                                                                  !refundPending))
                                                          ? GradientElevatedButton(
                                                              onPressed:
                                                                  _canRefund(
                                                                        item,
                                                                      ) &&
                                                                      !refunding
                                                                  ? () =>
                                                                        _toggleArmRefund(
                                                                          item,
                                                                        )
                                                                  : null,
                                                              borderRadius: 12,
                                                              boxShadow: null,
                                                              gradient: LinearGradient(
                                                                colors: [
                                                                  AppColors
                                                                      .accentPink
                                                                      .withOpacity(
                                                                        0.9,
                                                                      ),
                                                                  AppColors
                                                                      .primaryPurpleDark
                                                                      .withOpacity(
                                                                        0.9,
                                                                      ),
                                                                ],
                                                              ),
                                                              child: Row(
                                                                mainAxisSize:
                                                                    MainAxisSize
                                                                        .min,
                                                                children: [
                                                                  Icon(
                                                                    refundPending
                                                                        ? Icons
                                                                              .pending_outlined
                                                                        : Icons
                                                                              .undo,
                                                                    size: 18,
                                                                  ),
                                                                  const SizedBox(
                                                                    width: 6,
                                                                  ),
                                                                  Text(
                                                                    refundPending
                                                                        ? 'Refund Pending'
                                                                        : _canRefund(
                                                                            item,
                                                                          )
                                                                        ? _allowPartialRefunds
                                                                              ? 'Refund Payment…'
                                                                              : 'Refund Payment'
                                                                        : 'Refund Not Available',
                                                                    style: const TextStyle(
                                                                      fontWeight:
                                                                          FontWeight
                                                                              .w700,
                                                                    ),
                                                                  ),
                                                                ],
                                                              ),
                                                            )
                                                          : OutlinedButton.icon(
                                                              onPressed: null,
                                                              icon: const Icon(
                                                                Icons.block,
                                                                size: 16,
                                                              ),
                                                              label: const Text(
                                                                'Refund Not Available',
                                                              ),
                                                            ),
                                                    )
                                                  else ...[
                                                    if (_armedRefundPaymentId ==
                                                            item.id &&
                                                        _allowPartialRefunds)
                                                      Padding(
                                                        padding:
                                                            const EdgeInsets.only(
                                                              bottom: 10,
                                                            ),
                                                        child: Container(
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                                horizontal: 14,
                                                                vertical: 12,
                                                              ),
                                                          decoration: BoxDecoration(
                                                            color: AppColors
                                                                .surfaceCardAlt
                                                                .withOpacity(
                                                                  0.96,
                                                                ),
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                  14,
                                                                ),
                                                            border: Border.all(
                                                              color: AppColors
                                                                  .primaryPurple
                                                                  .withOpacity(
                                                                    0.45,
                                                                  ),
                                                            ),
                                                          ),
                                                          child: Row(
                                                            children: [
                                                              const Icon(
                                                                Icons
                                                                    .info_outline,
                                                                size: 18,
                                                                color: AppColors
                                                                    .primaryPurple,
                                                              ),
                                                              const SizedBox(
                                                                width: 10,
                                                              ),
                                                              Expanded(
                                                                child: Text(
                                                                  _armedRefundPaymentId ==
                                                                          item.id
                                                                      ? (_activeRefundRequestedCents !=
                                                                                null
                                                                            ? 'Refunding ${_formatAmount(_activeRefundRequestedCents!, item.currency)} on terminal…'
                                                                            : 'Next step: choose the refund amount on the next screen.')
                                                                      : '',
                                                                  style: const TextStyle(
                                                                    color: AppColors
                                                                        .textSecondary,
                                                                    fontSize:
                                                                        13,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w600,
                                                                    height:
                                                                        1.35,
                                                                  ),
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                      ),
                                                    SizedBox(
                                                      width: double.infinity,
                                                      height: 48,
                                                      child: GradientElevatedButton(
                                                        onPressed: !refunding
                                                            ? () =>
                                                                  _submitRefundPayment(
                                                                    item,
                                                                  )
                                                            : null,
                                                        borderRadius: 12,
                                                        boxShadow: null,
                                                        gradient: LinearGradient(
                                                          colors: [
                                                            AppColors.accentPink
                                                                .withOpacity(
                                                                  0.9,
                                                                ),
                                                            AppColors
                                                                .primaryPurpleDark
                                                                .withOpacity(
                                                                  0.9,
                                                                ),
                                                          ],
                                                        ),
                                                        child: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Icon(
                                                              _allowPartialRefunds
                                                                  ? Icons
                                                                        .payments_outlined
                                                                  : Icons
                                                                        .check_circle,
                                                              size: 18,
                                                            ),
                                                            const SizedBox(
                                                              width: 6,
                                                            ),
                                                            Text(
                                                              _allowPartialRefunds
                                                                  ? 'Confirm & Choose Amount'
                                                                  : 'Confirm Refund',
                                                              style: const TextStyle(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w700,
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(height: 10),
                                                    SizedBox(
                                                      width: double.infinity,
                                                      height: 48,
                                                      child: GradientElevatedButton(
                                                        onPressed: !refunding
                                                            ? _cancelArmedRefund
                                                            : null,
                                                        borderRadius: 12,
                                                        boxShadow: null,
                                                        gradient: LinearGradient(
                                                          colors: [
                                                            Colors
                                                                .deepPurpleAccent
                                                                .withOpacity(
                                                                  0.95,
                                                                ),
                                                            AppColors.dangerRed
                                                                .withOpacity(
                                                                  0.92,
                                                                ),
                                                          ],
                                                        ),
                                                        child: const Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Icon(
                                                              Icons.close,
                                                              size: 18,
                                                            ),
                                                            SizedBox(width: 6),
                                                            Text(
                                                              'Void',
                                                              style: TextStyle(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w700,
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                          ),
                                          if (refunding &&
                                              _activeRefundTerminalId != null &&
                                              _activeRefundPaymentId !=
                                                  null) ...[
                                            const SizedBox(height: 16),
                                            SizedBox(
                                              width: double.infinity,
                                              height: 56,
                                              child: OutlinedButton.icon(
                                                onPressed:
                                                    (_cancellingRefundTerminalId !=
                                                            null &&
                                                        _cancellingRefundTerminalId!
                                                            .isNotEmpty)
                                                    ? null
                                                    : _cancelTerminalRefundAction,
                                                style: OutlinedButton.styleFrom(
                                                  backgroundColor: AppColors
                                                      .surfaceCardAlt
                                                      .withOpacity(0.96),
                                                  side: const BorderSide(
                                                    color: AppColors.dangerRed,
                                                    width: 1.4,
                                                  ),
                                                  shape: RoundedRectangleBorder(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          14,
                                                        ),
                                                  ),
                                                ),
                                                icon:
                                                    _cancellingRefundTerminalId !=
                                                            null &&
                                                        _cancellingRefundTerminalId!
                                                            .isNotEmpty
                                                    ? const SizedBox(
                                                        height: 18,
                                                        width: 18,
                                                        child:
                                                            CircularProgressIndicator(
                                                              strokeWidth: 2,
                                                              color: AppColors
                                                                  .dangerRed,
                                                            ),
                                                      )
                                                    : const Icon(
                                                        Icons.close,
                                                        size: 22,
                                                        color:
                                                            AppColors.dangerRed,
                                                      ),
                                                label: Text(
                                                  (_cancellingRefundTerminalId !=
                                                              null &&
                                                          _cancellingRefundTerminalId!
                                                              .isNotEmpty)
                                                      ? 'Cancelling…'
                                                      : 'Void Current Action',
                                                  style: const TextStyle(
                                                    fontSize: 14,
                                                    color: AppColors.dangerRed,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                  ),
            if (_showRefundProcessing) const _RefundProcessingLockOverlay(),
            if (_showRefundStatusOverlay)
              _RefundStatusOverlay(
                title: _refundStatusTitle,
                message: _refundStatusMessage,
                isError: _refundStatusIsError,
                onDismiss: _dismissRefundStatusOverlay,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailRow(String label, String value, [bool monospace = false]) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: const TextStyle(
                color: AppColors.textMuted,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13,
                fontFamily: monospace ? 'monospace' : null,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'Captured':
      case 'Approved':
      case 'Succeeded':
        return AppColors.successGreen;
      case 'Refunded':
      case 'Partially Refunded':
      case 'PartiallyRefunded':
        return AppColors.infoBlue;
      case 'Voided':
      case 'VoidedPending':
        return Colors.deepPurpleAccent;
      case 'Failed':
      case 'Cancelled':
      case 'Expired':
        return AppColors.dangerRed;
      default:
        return AppColors.warningYellow;
    }
  }
}

class _RefundProcessingLockOverlay extends StatelessWidget {
  const _RefundProcessingLockOverlay();

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: Container(
          color: Colors.black.withOpacity(0.06),
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
              decoration: BoxDecoration(
                gradient: AppGradients.cardSurfaceGradient,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: AppColors.borderPurple.withOpacity(0.7),
                  width: 1.4,
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primaryPurple.withOpacity(0.22),
                    blurRadius: 30,
                    offset: const Offset(0, 14),
                  ),
                  BoxShadow(
                    color: Colors.black.withOpacity(0.28),
                    blurRadius: 22,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        AppColors.textPrimary.withOpacity(0.92),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  const GradientText(
                    'Processing Refund…',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RefundStatusOverlay extends StatelessWidget {
  final String title;
  final String message;
  final bool isError;
  final VoidCallback onDismiss;

  const _RefundStatusOverlay({
    required this.title,
    required this.message,
    required this.isError,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final accentColor = isError ? AppColors.dangerRed : AppColors.successGreen;
    final icon = isError
        ? (title.contains('Cancelled') || title.contains('Voided')
              ? Icons.cancel_outlined
              : Icons.error_outline)
        : Icons.check_circle_outline;
    return GestureDetector(
      onTap: onDismiss,
      behavior: HitTestBehavior.opaque,
      child: Container(
        color: Colors.black.withOpacity(0.65),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Container(
                decoration: BoxDecoration(
                  gradient: AppGradients.cardSurfaceGradient,
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(
                    color: accentColor.withOpacity(0.5),
                    width: 1.4,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: accentColor.withOpacity(0.25),
                      blurRadius: 40,
                      offset: const Offset(0, 16),
                    ),
                    BoxShadow(
                      color: Colors.black.withOpacity(0.4),
                      blurRadius: 28,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 84,
                        height: 84,
                        decoration: BoxDecoration(
                          color: accentColor.withOpacity(0.12),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: accentColor.withOpacity(0.35),
                            width: 1.4,
                          ),
                        ),
                        child: Icon(icon, color: accentColor, size: 46),
                      ),
                      const SizedBox(height: 22),
                      GradientText(
                        title,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.5,
                          color: AppColors.textSecondary.withOpacity(0.92),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 26),
                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: GradientElevatedButton(
                          onPressed: onDismiss,
                          borderRadius: 16,
                          child: Text(
                            'OK',
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.98),
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PaymentSessionItem {
  final String id;
  final int amount;
  final String currency;
  final String status;
  final String? entryMode;
  final String? customerEmail;
  final int refundedAmount;
  final String? cardScheme;
  final String? cardLast4;
  final int? createdTimestamp;
  final String? terminalId;

  const _PaymentSessionItem({
    required this.id,
    required this.amount,
    required this.currency,
    required this.status,
    required this.entryMode,
    required this.customerEmail,
    required this.refundedAmount,
    required this.cardScheme,
    required this.cardLast4,
    required this.createdTimestamp,
    required this.terminalId,
  });

  factory _PaymentSessionItem.fromJson(Map<String, dynamic> json) {
    final paymentMethod = json['paymentMethod'] as Map<String, dynamic>?;
    final card = paymentMethod?['card'] as Map<String, dynamic>?;
    final inPersonDetail = json['inPersonDetail'] as Map<String, dynamic>?;
    final terminalDetail =
        inPersonDetail?['terminalDetail'] as Map<String, dynamic>?;

    return _PaymentSessionItem(
      id: json['id']?.toString() ?? '',
      amount: (json['amount'] as num?)?.toInt() ?? 0,
      currency: json['currency']?.toString() ?? 'GBP',
      status: json['status']?.toString() ?? 'Unknown',
      entryMode: json['entryMode']?.toString(),
      customerEmail: json['customerEmail']?.toString(),
      refundedAmount: (json['refundedAmount'] as num?)?.toInt() ?? 0,
      cardScheme: card?['scheme']?.toString(),
      cardLast4: card?['last4']?.toString(),
      createdTimestamp: (json['createdTimestamp'] as num?)?.toInt(),
      terminalId: terminalDetail?['id']?.toString(),
    );
  }
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

class _RefundStatusInfo {
  final String? transactionId;
  final String status;
  final int? amount;
  final int? createdTimestamp;
  final String? reason;
  final String? terminalId;

  const _RefundStatusInfo({
    required this.transactionId,
    required this.status,
    required this.amount,
    required this.createdTimestamp,
    required this.reason,
    required this.terminalId,
  });

  static _RefundStatusInfo? tryParseTerminalResponse({
    required String terminalId,
    required String paymentId,
    required dynamic body,
    String? expectedActionId,
  }) {
    if (body is! Map<String, dynamic>) {
      return null;
    }

    final action = body['action'];
    if (action is! Map<String, dynamic>) {
      return null;
    }

    final actionId = action['id']?.toString();
    if (expectedActionId != null &&
        expectedActionId.isNotEmpty &&
        actionId != expectedActionId) {
      return null;
    }

    final transaction = action['transaction'] as Map<String, dynamic>?;
    final actionPaymentId = transaction?['paymentSessionId']?.toString();
    if (actionPaymentId != null &&
        actionPaymentId.isNotEmpty &&
        actionPaymentId != paymentId) {
      return null;
    }

    final amounts = transaction?['amounts'] as Map<String, dynamic>?;
    final error = action['error'] as Map<String, dynamic>?;
    final errorCode = error?['code']?.toString();

    return _RefundStatusInfo(
      transactionId: actionId,
      status: action['status']?.toString() ?? 'InProgress',
      amount: (amounts?['requested'] as num?)?.toInt(),
      createdTimestamp: (action['createdTimestamp'] as num?)?.toInt(),
      reason: errorCode,
      terminalId: terminalId,
    );
  }

  bool get isInProgress =>
      const {'InProgress', 'Pending', 'PendingAction'}.contains(status);

  bool get isFailure =>
      const {'Failed', 'Declined', 'Cancelled', 'Error'}.contains(status) ||
      (reason?.isNotEmpty ?? false);
}
