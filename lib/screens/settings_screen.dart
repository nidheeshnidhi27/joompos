import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../evo_home.dart';
import '../main.dart';

class SettingsScreen extends StatefulWidget {
  final bool requireCompletion;

  static const String kMaxAmountPrefKey = 'max_amount_entered_gbp';
  static const String kAllowPartialRefundsPrefKey = 'allow_partial_refunds';
  static const String kTerminalReceiptPrefKey =
      'terminal_receipt_print_enabled';
  static const int kDefaultMaxAmountGbp = 1000;
  static const bool kDefaultAllowPartialRefunds = false;
  static const bool kDefaultTerminalReceipt = false;
  static const List<int> kAllowedAmounts = <int>[1000, 2000, 5000, 10000];

  static Future<int> readMaxAmountGbp() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getInt(kMaxAmountPrefKey);
    if (stored == null) return kDefaultMaxAmountGbp;
    if (kAllowedAmounts.contains(stored)) return stored;
    return kDefaultMaxAmountGbp;
  }

  static Future<void> writeMaxAmountGbp(int gbp) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(kMaxAmountPrefKey, gbp);
  }

  static Future<bool> readAllowPartialRefunds() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getBool(kAllowPartialRefundsPrefKey);
    if (stored == null) return kDefaultAllowPartialRefunds;
    return stored;
  }

  static Future<void> writeAllowPartialRefunds(bool allow) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kAllowPartialRefundsPrefKey, allow);
  }

  /// When `true` the card machine shows its own receipt-print prompt and does
  /// the printing. When `false` (default) the POS suppresses that prompt.
  static Future<bool> readTerminalReceipt() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getBool(kTerminalReceiptPrefKey);
    if (stored == null) return kDefaultTerminalReceipt;
    return stored;
  }

  static Future<void> writeTerminalReceipt(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kTerminalReceiptPrefKey, enabled);
  }

  const SettingsScreen({Key? key, this.requireCompletion = false})
    : super(key: key);

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _loading = true;
  bool _saving = false;
  double _sliderValue = 1000;
  bool _allowPartialRefunds = SettingsScreen.kDefaultAllowPartialRefunds;
  bool _terminalReceipt = SettingsScreen.kDefaultTerminalReceipt;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final futures = await Future.wait(<Future<Object?>>[
      SettingsScreen.readMaxAmountGbp(),
      SettingsScreen.readAllowPartialRefunds(),
      SettingsScreen.readTerminalReceipt(),
    ]);
    if (!mounted) return;
    setState(() {
      _sliderValue = (futures[0] as int).toDouble();
      _allowPartialRefunds = futures[1] as bool;
      _terminalReceipt = futures[2] as bool;
      _loading = false;
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final rounded = _roundToAllowed(_sliderValue);
    await Future.wait(<Future<void>>[
      SettingsScreen.writeMaxAmountGbp(rounded),
      SettingsScreen.writeAllowPartialRefunds(_allowPartialRefunds),
      SettingsScreen.writeTerminalReceipt(_terminalReceipt),
    ]);
    if (!mounted) {
      setState(() => _saving = false);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.successGreen.withOpacity(0.94),
        content: Text(
          'Saved: max quick-entry £$rounded | partial refunds: ${_allowPartialRefunds ? 'Allowed' : 'Disabled'} | terminal receipt print: ${_terminalReceipt ? 'On' : 'Off'}',
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
    await Future.delayed(const Duration(milliseconds: 250));
    if (!mounted) {
      setState(() => _saving = false);
      return;
    }
    setState(() => _saving = false);
    if (widget.requireCompletion) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const EvoHome(token: '')),
      );
      return;
    }
  }

  int _roundToAllowed(double v) {
    int best = SettingsScreen.kAllowedAmounts.first;
    int bestDist = (v - best).abs().toInt();
    for (final amt in SettingsScreen.kAllowedAmounts) {
      final dist = (v - amt).abs().toInt();
      if (dist < bestDist || (dist == bestDist && amt < best)) {
        best = amt;
        bestDist = dist;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final rounded = _roundToAllowed(_sliderValue);
    final savedRounded = _loading
        ? SettingsScreen.kDefaultMaxAmountGbp
        : rounded;
    final dividerThickness = 2.0;
    return WillPopScope(
      onWillPop: () async => !widget.requireCompletion && !_saving,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: !widget.requireCompletion,
          title: GradientText(
            'Settings',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
        ),
        body: GradientBackground(
          showGlow: true,
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : SafeArea(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
                          decoration: BoxDecoration(
                            gradient: AppGradients.cardSurfaceGradient,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: AppColors.primaryPurpleDark.withOpacity(
                                0.55,
                              ),
                              width: 1.2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: AppColors.primaryPurple.withOpacity(
                                  0.22,
                                ),
                                blurRadius: 24,
                                offset: const Offset(0, 10),
                              ),
                              BoxShadow(
                                color: Colors.black.withOpacity(0.3),
                                blurRadius: 16,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [
                                          AppColors.primaryPurple,
                                          AppColors.accentPink,
                                        ],
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Icon(
                                      Icons.tune_outlined,
                                      color: Colors.white,
                                      size: 22,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        GradientText(
                                          'Max Quick-Entry Amount',
                                          style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        const Text(
                                          'Prevent amounts larger than this being keyed-in on the pay screen.',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: AppColors.textMuted,
                                            height: 1.35,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 26),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text(
                                    'Maximum allowed',
                                    style: TextStyle(
                                      color: AppColors.textSecondary,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      const Text(
                                        'GBP',
                                        style: TextStyle(
                                          color: AppColors.textMuted,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.8,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      GradientText(
                                        '$savedRounded',
                                        style: const TextStyle(
                                          fontSize: 32,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 0.6,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              SliderTheme(
                                data: SliderThemeData(
                                  activeTrackColor: AppColors.primaryPurple,
                                  inactiveTrackColor: AppColors.keypadLight,
                                  trackHeight: 6,
                                  thumbColor: Colors.white,
                                  overlayColor: AppColors.primaryPurple
                                      .withOpacity(0.2),
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 11,
                                    elevation: 4,
                                  ),
                                  tickMarkShape: RoundSliderTickMarkShape(
                                    tickMarkRadius: 3.4,
                                  ),
                                  valueIndicatorShape:
                                      PaddleSliderValueIndicatorShape(),
                                  valueIndicatorColor:
                                      AppColors.primaryPurpleDark,
                                  valueIndicatorTextStyle: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                  disabledActiveTickMarkColor:
                                      AppColors.borderPurple,
                                  disabledInactiveTickMarkColor: AppColors
                                      .borderPurple
                                      .withOpacity(0.35),
                                  activeTickMarkColor: Colors.white.withOpacity(
                                    0.9,
                                  ),
                                  inactiveTickMarkColor: AppColors.borderPurple
                                      .withOpacity(0.45),
                                  showValueIndicator: ShowValueIndicator.always,
                                ),
                                child: Slider(
                                  value: _sliderValue,
                                  min: 0,
                                  max: 10000,
                                  divisions: 10,
                                  label: '£${_roundToAllowed(_sliderValue)}',
                                  onChanged: (v) =>
                                      setState(() => _sliderValue = v),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Container(
                                height: dividerThickness,
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      AppColors.primaryPurple,
                                      AppColors.accentPink,
                                    ],
                                  ),
                                  borderRadius: BorderRadius.circular(100),
                                ),
                              ),
                              const SizedBox(height: 14),
                              Row(
                                children: [
                                  for (
                                    int i = 0;
                                    i < SettingsScreen.kAllowedAmounts.length;
                                    i++
                                  ) ...[
                                    Expanded(
                                      child: _AmountSnapChip(
                                        amount:
                                            SettingsScreen.kAllowedAmounts[i],
                                        selected:
                                            savedRounded ==
                                            SettingsScreen.kAllowedAmounts[i],
                                        onTap: () => setState(
                                          () => _sliderValue = SettingsScreen
                                              .kAllowedAmounts[i]
                                              .toDouble(),
                                        ),
                                      ),
                                    ),
                                    if (i !=
                                        SettingsScreen.kAllowedAmounts.length -
                                            1)
                                      const SizedBox(width: 7),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 14),
                              Container(
                                height: dividerThickness,
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      AppColors.primaryPurple,
                                      AppColors.accentPink,
                                    ],
                                  ),
                                  borderRadius: BorderRadius.circular(100),
                                ),
                              ),
                              const SizedBox(height: 18),
                              Row(
                                children: [
                                  Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [
                                          AppColors.primaryPurple.withOpacity(
                                            0.92,
                                          ),
                                          AppColors.accentPink.withOpacity(0.9),
                                        ],
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Icon(
                                      Icons.receipt_long_outlined,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  const Expanded(
                                    child: GradientText(
                                      'Partial Refunds',
                                      style: TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  Transform.scale(
                                    scale: 0.95,
                                    child: Switch(
                                      value: _allowPartialRefunds,
                                      onChanged: _saving
                                          ? null
                                          : (v) => setState(
                                              () => _allowPartialRefunds = v,
                                            ),
                                      activeTrackColor: AppColors
                                          .primaryPurpleDark
                                          .withOpacity(0.5),
                                      activeThumbColor: AppColors.accentPink,
                                      inactiveThumbColor: AppColors.textMuted
                                          .withOpacity(0.8),
                                      inactiveTrackColor: AppColors.keypadLight
                                          .withOpacity(0.55),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 18),
                              Container(
                                height: dividerThickness,
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      AppColors.primaryPurple,
                                      AppColors.accentPink,
                                    ],
                                  ),
                                  borderRadius: BorderRadius.circular(100),
                                ),
                              ),
                              const SizedBox(height: 18),
                              Row(
                                children: [
                                  Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [
                                          AppColors.primaryPurple.withOpacity(
                                            0.92,
                                          ),
                                          AppColors.accentPink.withOpacity(0.9),
                                        ],
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Icon(
                                      Icons.print_outlined,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  const Expanded(
                                    child: GradientText(
                                      'Print Receipt',
                                      style: TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  Transform.scale(
                                    scale: 0.95,
                                    child: Switch(
                                      value: _terminalReceipt,
                                      onChanged: _saving
                                          ? null
                                          : (v) => setState(
                                              () => _terminalReceipt = v,
                                            ),
                                      activeTrackColor: AppColors
                                          .primaryPurpleDark
                                          .withOpacity(0.5),
                                      activeThumbColor: AppColors.accentPink,
                                      inactiveThumbColor: AppColors.textMuted
                                          .withOpacity(0.8),
                                      inactiveTrackColor: AppColors.keypadLight
                                          .withOpacity(0.55),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 26),
                              SizedBox(
                                height: 54,
                                width: double.infinity,
                                child: GradientElevatedButton(
                                  onPressed: _saving ? null : _save,
                                  borderRadius: 16,
                                  boxShadow: [
                                    BoxShadow(
                                      color: AppColors.primaryPurple
                                          .withOpacity(0.4),
                                      blurRadius: 20,
                                      offset: const Offset(0, 8),
                                    ),
                                    BoxShadow(
                                      color: AppColors.accentPink.withOpacity(
                                        0.18,
                                      ),
                                      blurRadius: 16,
                                      offset: const Offset(0, 6),
                                    ),
                                  ],
                                  child: _saving
                                      ? const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            SizedBox(
                                              width: 20,
                                              height: 20,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2.5,
                                                color: Colors.white,
                                              ),
                                            ),
                                            SizedBox(width: 12),
                                            Text(
                                              'Saving...',
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ],
                                        )
                                      : Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.save_outlined,
                                              size: 20,
                                            ),
                                            const SizedBox(width: 10),
                                            const Text(
                                              'Save Settings',
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ],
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
      ),
    );
  }
}

class _AmountSnapChip extends StatelessWidget {
  final int amount;
  final bool selected;
  final VoidCallback onTap;

  const _AmountSnapChip({
    required this.amount,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(14);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        decoration: BoxDecoration(
          gradient: selected
              ? LinearGradient(
                  colors: [AppColors.primaryPurple, AppColors.accentPink],
                )
              : null,
          color: selected ? null : AppColors.surfaceCardAlt,
          border: Border.all(
            color: selected
                ? Colors.transparent
                : AppColors.borderPurple.withOpacity(0.55),
            width: 1.1,
          ),
          borderRadius: radius,
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: AppColors.primaryPurple.withOpacity(0.38),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ]
              : null,
        ),
        child: Text(
          '£$amount',
          style: TextStyle(
            color: selected ? Colors.white : AppColors.textSecondary,
            fontWeight: FontWeight.w800,
            fontSize: 13,
          ),
        ),
      ),
    );
  }
}
