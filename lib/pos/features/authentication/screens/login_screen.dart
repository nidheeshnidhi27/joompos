import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/theme/app_theme.dart';
import 'register_wizard_screen.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  static const int _pinLength = 4;

  String _pinInput = '';
  final _businessIdCtrl = TextEditingController();
  bool _hasEditedBusinessId = false;

  bool _isLoading = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final savedBizId = ref.read(authProvider).lastBusinessId;
    if (savedBizId != null) {
      _businessIdCtrl.text = savedBizId.toString();
    }
  }

  @override
  void dispose() {
    _businessIdCtrl.dispose();
    super.dispose();
  }

  void _onPinDigit(String digit) {
    FocusScope.of(context).unfocus();
    if (_isLoading || _pinInput.length >= _pinLength) return;
    setState(() {
      _errorText = null;
      _pinInput += digit;
    });
    if (_pinInput.length == _pinLength) {
      _submitPin();
    }
  }

  Future<void> _submitPin() async {
    FocusScope.of(context).unfocus();
    if (_pinInput.length < _pinLength) {
      setState(() => _errorText = 'Enter your $_pinLength-digit PIN.');
      return;
    }
    final rawBizId = _businessIdCtrl.text.trim();
    final parsedBizId = rawBizId.isNotEmpty
        ? int.tryParse(rawBizId)
        : ref.read(authProvider).lastBusinessId;
    if (parsedBizId == null || parsedBizId <= 0) {
      setState(() {
        _errorText = 'Please enter a valid numeric Business ID.';
        _pinInput = '';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorText = null;
    });
    final ok = await ref
        .read(authProvider.notifier)
        .loginWithPin(_pinInput, businessId: parsedBizId);
    if (!mounted) return;
    setState(() => _isLoading = false);
    if (!ok) {
      final serverErr = ref.read(authProvider).lastError;
      setState(() {
        _errorText = (serverErr != null && serverErr.isNotEmpty)
            ? serverErr
            : 'Invalid PIN or inactive staff account.';
        _pinInput = '';
      });
    }
  }

  void _openRegisterWizard() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const RegisterWizardScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final exitToJoopay = ref.watch(posExitToJoopayProvider);
    final savedBizId = authState.lastBusinessId;
    final savedBizName = authState.lastBusinessName;
    if (!_hasEditedBusinessId &&
        _businessIdCtrl.text.isEmpty &&
        savedBizId != null) {
      _businessIdCtrl.text = savedBizId.toString();
    }

    return Scaffold(
      backgroundColor: AppTheme.surfaceBg,
      resizeToAvoidBottomInset: false,
      appBar: exitToJoopay != null
          ? AppBar(
              leading: IconButton(
                tooltip: 'Open JOOPAY',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: exitToJoopay,
              ),
              title: const Text('JOOMPOS'),
              actions: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 12,
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: exitToJoopay,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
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
                          SizedBox(width: 6),
                          Text(
                            'Open JOOPAY',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            )
          : null,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Compact Brand Header
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      gradient: AppTheme.heroCardGradient,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: AppTheme.borderColor,
                        width: 1.2,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            gradient: AppTheme.accentGradient,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(
                            Icons.point_of_sale_rounded,
                            color: Colors.white,
                            size: 24,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AppTheme.gradientText(
                                'JOOMPOS',
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                savedBizName != null && savedBizName.isNotEmpty
                                    ? savedBizName
                                    : 'Multi-business POS • JOOPAY Ready',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppTheme.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Main Single-Screen Quick PIN Card
                  Expanded(
                    child: Card(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              controller: _businessIdCtrl,
                              keyboardType: TextInputType.number,
                              onChanged: (_) => _hasEditedBusinessId = true,
                              decoration: const InputDecoration(
                                labelText: 'Business ID *',
                                hintText: 'Enter Business ID (e.g. 1)',
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                prefixIcon: Icon(
                                  Icons.store_rounded,
                                  size: 20,
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),

                            if (_errorText != null) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                margin: const EdgeInsets.only(bottom: 8),
                                decoration: BoxDecoration(
                                  color: AppTheme.dangerRed
                                      .withValues(alpha: 0.09),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: AppTheme.dangerRed
                                        .withValues(alpha: 0.3),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.error_outline,
                                      color: AppTheme.dangerRed,
                                      size: 16,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _errorText!,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: AppTheme.dangerRed,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],

                            const Text(
                              'Enter 4-Digit Staff PIN',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 8),

                            // 4-digit PIN boxes
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: List.generate(_pinLength, (idx) {
                                final filled = idx < _pinInput.length;
                                return Container(
                                  width: 44,
                                  height: 44,
                                  margin:
                                      const EdgeInsets.symmetric(horizontal: 5),
                                  decoration: BoxDecoration(
                                    color: filled
                                        ? AppTheme.primaryBlue
                                            .withValues(alpha: 0.08)
                                        : AppTheme.surfaceBg,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: filled
                                          ? AppTheme.primaryBlue
                                          : AppTheme.borderColor,
                                      width: filled ? 2 : 1.2,
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: filled
                                      ? Container(
                                          width: 11,
                                          height: 11,
                                          decoration: const BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: AppTheme.primaryBlue,
                                          ),
                                        )
                                      : null,
                                );
                              }),
                            ),
                            const SizedBox(height: 10),

                            // Flexible 4-row PIN Keypad (fills remaining height cleanly)
                            Expanded(
                              child: Column(
                                children: [
                                  Expanded(child: _pinRow(['1', '2', '3'])),
                                  const SizedBox(height: 8),
                                  Expanded(child: _pinRow(['4', '5', '6'])),
                                  const SizedBox(height: 8),
                                  Expanded(child: _pinRow(['7', '8', '9'])),
                                  const SizedBox(height: 8),
                                  Expanded(
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(
                                          child: _pinKey(
                                            'CLR',
                                            () => setState(() {
                                              _pinInput = '';
                                              _errorText = null;
                                            }),
                                            isAction: true,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: _pinKey(
                                            '0',
                                            () => _onPinDigit('0'),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: _pinKey(
                                            '⌫',
                                            () {
                                              if (_pinInput.isNotEmpty) {
                                                setState(() {
                                                  _pinInput =
                                                      _pinInput.substring(
                                                    0,
                                                    _pinInput.length - 1,
                                                  );
                                                  _errorText = null;
                                                });
                                              }
                                            },
                                            isAction: true,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),

                            SizedBox(
                              height: 46,
                              child: ElevatedButton(
                                onPressed: _isLoading ? null : _submitPin,
                                child: _isLoading
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Text('Unlock POS'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  SizedBox(
                    height: 44,
                    child: OutlinedButton.icon(
                      onPressed: _openRegisterWizard,
                      icon: const Icon(Icons.add_business_rounded, size: 18),
                      label: const Text('Register New Business'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _pinRow(List<String> digits) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < digits.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: _pinKey(digits[i], () => _onPinDigit(digits[i]))),
        ],
      ],
    );
  }

  Widget _pinKey(String label, VoidCallback onTap, {bool isAction = false}) {
    final isClear = label.toLowerCase() == 'clr' || label == 'C';
    return Material(
      color: isClear ? AppTheme.dangerSurface : AppTheme.surfaceElevated,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isClear ? AppTheme.dangerBorder : AppTheme.borderColor,
              width: 1.1,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: isAction ? 14 : 21,
              fontWeight: FontWeight.w700,
              color: isClear
                  ? Colors.white
                  : (isAction ? AppTheme.textSecondary : AppTheme.textPrimary),
            ),
          ),
        ),
      ),
    );
  }
}
