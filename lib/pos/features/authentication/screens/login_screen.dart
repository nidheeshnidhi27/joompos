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
  int _selectedTab = 0; // 0 = Quick PIN, 1 = Email

  // PIN tab state (defaults to 4-digit PIN, optional toggle to 6-digit)
  String _pinInput = '';
  int _pinLength = 4;

  // Email Password tab state
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _obscurePassword = true;

  bool _isLoading = false;
  String? _errorText;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  void _onPinDigit(String digit) {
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
    if (_pinInput.length < _pinLength) {
      setState(() => _errorText = 'Enter your $_pinLength-digit PIN.');
      return;
    }
    setState(() {
      _isLoading = true;
      _errorText = null;
    });
    final ok = await ref.read(authProvider.notifier).loginWithPin(_pinInput);
    if (!mounted) return;
    setState(() => _isLoading = false);
    if (!ok) {
      setState(() {
        _errorText = 'Invalid PIN or inactive staff account.';
        _pinInput = '';
      });
    }
  }

  Future<void> _submitEmailPassword() async {
    final email = _emailCtrl.text.trim();
    final password = _passwordCtrl.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _errorText = 'Enter both email and password.');
      return;
    }
    setState(() {
      _isLoading = true;
      _errorText = null;
    });
    final ok = await ref
        .read(authProvider.notifier)
        .loginEmailPassword(email, password);
    if (!mounted) return;
    setState(() => _isLoading = false);
    if (!ok) {
      setState(() => _errorText = 'Invalid email or password.');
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

    return Scaffold(
      backgroundColor: AppTheme.surfaceBg,
      appBar: exitToJoopay != null
          ? AppBar(
              leading: IconButton(
                tooltip: 'Open JOOPAY',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: exitToJoopay,
              ),
              title: const Text('Simple POS'),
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
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Brand Header (JOOPAY aesthetic)
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      gradient: AppTheme.heroCardGradient,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppTheme.borderColor, width: 1.2),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 50,
                          height: 50,
                          decoration: BoxDecoration(
                            gradient: AppTheme.accentGradient,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(
                            Icons.point_of_sale_rounded,
                            color: Colors.white,
                            size: 28,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AppTheme.gradientText(
                                'Simple POS',
                                style: const TextStyle(
                                  fontSize: 23,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 2),
                              const Text(
                                'Multi-business POS • JOOPAY Ready',
                                style: TextStyle(
                                  color: AppTheme.textSecondary,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  if (!authState.hasRegisteredBusinesses) ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppTheme.accentTeal.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppTheme.accentTeal.withValues(alpha: 0.35),
                        ),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.storefront_rounded,
                              color: AppTheme.accentTeal),
                          SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'First time here? Register your business in 3 quick steps to start selling.',
                              style: TextStyle(
                                fontSize: 13,
                                color: AppTheme.textPrimary,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],

                  // Main Login Card
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Segmented Login Mode Bar
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: AppTheme.surfaceBg,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                _modeTab(0, 'Quick PIN'),
                                _modeTab(1, 'Email'),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),

                          if (_errorText != null) ...[
                            Container(
                              padding: const EdgeInsets.all(12),
                              margin: const EdgeInsets.only(bottom: 14),
                              decoration: BoxDecoration(
                                color: AppTheme.dangerRed.withValues(alpha: 0.09),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: AppTheme.dangerRed.withValues(alpha: 0.3),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.error_outline,
                                      color: AppTheme.dangerRed, size: 18),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _errorText!,
                                      style: const TextStyle(
                                        color: AppTheme.dangerRed,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],

                          if (_selectedTab == 0) _buildPinLoginTab(),
                          if (_selectedTab == 1) _buildEmailLoginTab(),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  OutlinedButton.icon(
                    onPressed: _openRegisterWizard,
                    icon: const Icon(Icons.add_business_rounded),
                    label: const Text('Register New Business'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _modeTab(int index, String label) {
    final active = _selectedTab == index;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() {
          _selectedTab = index;
          _errorText = null;
        }),
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: active ? AppTheme.primaryBlue : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: active ? Colors.white : AppTheme.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPinLoginTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Enter Owner or Cashier $_pinLength-Digit PIN',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 12),

        // Crisp 4-digit (or 6-digit) PIN boxes
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(_pinLength, (idx) {
            final filled = idx < _pinInput.length;
            return Container(
              width: _pinLength == 4 ? 46 : 36,
              height: 48,
              margin: const EdgeInsets.symmetric(horizontal: 5),
              decoration: BoxDecoration(
                color: filled
                    ? AppTheme.primaryBlue.withValues(alpha: 0.08)
                    : AppTheme.surfaceBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: filled ? AppTheme.primaryBlue : AppTheme.borderColor,
                  width: filled ? 2 : 1.2,
                ),
              ),
              alignment: Alignment.center,
              child: filled
                  ? Container(
                      width: 12,
                      height: 12,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppTheme.primaryBlue,
                      ),
                    )
                  : null,
            );
          }),
        ),
        const SizedBox(height: 14),

        // Fixed-height rows so CLR / 0 / Backspace never clip on compact terminals
        _pinRow(['1', '2', '3']),
        const SizedBox(height: 8),
        _pinRow(['4', '5', '6']),
        const SizedBox(height: 8),
        _pinRow(['7', '8', '9']),
        const SizedBox(height: 8),
        Row(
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
            Expanded(child: _pinKey('0', () => _onPinDigit('0'))),
            const SizedBox(width: 8),
            Expanded(
              child: _pinKey(
                '⌫',
                () {
                  if (_pinInput.isNotEmpty) {
                    setState(() {
                      _pinInput = _pinInput.substring(0, _pinInput.length - 1);
                      _errorText = null;
                    });
                  }
                },
                isAction: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        ElevatedButton(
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
        const SizedBox(height: 4),
        TextButton(
          onPressed: () => setState(() {
            _pinLength = _pinLength == 4 ? 6 : 4;
            _pinInput = '';
            _errorText = null;
          }),
          child: Text(
            _pinLength == 4 ? 'Use 6-digit PIN instead' : 'Use 4-digit PIN instead',
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    );
  }

  Widget _pinRow(List<String> digits) {
    return Row(
      children: [
        for (int i = 0; i < digits.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: _pinKey(digits[i], () => _onPinDigit(digits[i]))),
        ],
      ],
    );
  }

  Widget _pinKey(String label, VoidCallback onTap, {bool isAction = false}) {
    final isClear = label.toLowerCase() == 'clear' || label == 'C';
    return Material(
      color: isClear
          ? AppTheme.dangerSurface
          : AppTheme.surfaceElevated,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 50,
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

  Widget _buildEmailLoginTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _emailCtrl,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(
            labelText: 'Email Address',
            hintText: 'owner@myshop.com',
            prefixIcon: Icon(Icons.email_outlined),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _passwordCtrl,
          obscureText: _obscurePassword,
          decoration: InputDecoration(
            labelText: 'Password',
            prefixIcon: const Icon(Icons.lock_outline_rounded),
            suffixIcon: IconButton(
              icon: Icon(
                _obscurePassword ? Icons.visibility_off : Icons.visibility,
              ),
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
            ),
          ),
          onSubmitted: (_) => _submitEmailPassword(),
        ),
        const SizedBox(height: 18),
        ElevatedButton(
          onPressed: _isLoading ? null : _submitEmailPassword,
          child: const Text('Sign In with Email'),
        ),
      ],
    );
  }
}
