import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/providers/app_providers.dart';
import 'core/storage/database_helper.dart';
import 'core/theme/app_theme.dart';
import 'features/authentication/screens/login_screen.dart';
import 'features/dashboard/screens/dashboard_screen.dart';
import 'joopay_live_bridge.dart';

/// Self-contained embedded Simple POS module launched from JOOPAY.
///
/// Uses the root [ProviderScope] (wrapping `MyApp`) so every screen, modal,
/// and `showDialog` (even on the root Navigator) shares the exact same
/// Riverpod state, while wrapping a dedicated [AppTheme.darkTheme] and nested
/// [Navigator] for 1-tap return back to JOOPAY.
class SimplePosModuleScreen extends ConsumerStatefulWidget {
  final JoopayChargeHandler? onChargeCard;
  final Future<void> Function()? onCancelActivePayment;
  final String? terminalId;
  final String? subAccountId;
  final String? apiKey;
  final double? platformFeePercent;
  final String? terminalLabel;

  const SimplePosModuleScreen({
    super.key,
    this.onChargeCard,
    this.onCancelActivePayment,
    this.terminalId,
    this.subAccountId,
    this.apiKey,
    this.platformFeePercent,
    this.terminalLabel,
  });

  @override
  ConsumerState<SimplePosModuleScreen> createState() =>
      _SimplePosModuleScreenState();
}

class _SimplePosModuleScreenState extends ConsumerState<SimplePosModuleScreen> {
  final GlobalKey<NavigatorState> _posNavigatorKey =
      GlobalKey<NavigatorState>();
  late final LiveJoopayBridgeService _liveBridge;
  bool _isExiting = false;

  @override
  void initState() {
    super.initState();
    DatabaseHelper.ensureInitialized();

    if (widget.onChargeCard != null) {
      _liveBridge = LiveJoopayBridgeService(
        onChargeCard: widget.onChargeCard!,
        onCancelActivePayment: widget.onCancelActivePayment,
        terminalLabel: widget.terminalLabel ?? 'JOOPAY Terminal',
      );
    } else {
      final ryftBridge = JoopayRyftTerminalBridge(
        terminalIdOverride: widget.terminalId,
        subAccountIdOverride: widget.subAccountId,
        apiKeyOverride: widget.apiKey,
        platformFeePercentOverride: widget.platformFeePercent,
        terminalLabelOverride: widget.terminalLabel,
      );
      _liveBridge = LiveJoopayBridgeService(
        onChargeCard: ryftBridge.chargeCard,
        onCancelActivePayment: ryftBridge.cancelActivePayment,
        terminalLabel: ryftBridge.displayLabel,
      );
    }

    Future.microtask(() {
      if (!mounted) return;
      ref.read(joopayServiceOverrideProvider.notifier).state = _liveBridge;
      ref.read(posExitToJoopayProvider.notifier).state = _exitBackToJoopay;
    });
  }

  void _exitBackToJoopay() {
    if (!mounted || _isExiting) return;
    final rootNav = Navigator.of(context, rootNavigator: true);
    if (rootNav.canPop()) {
      _isExiting = true;
      rootNav.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final innerNav = _posNavigatorKey.currentState;
        if (innerNav != null && innerNav.canPop()) {
          innerNav.pop();
        } else {
          _exitBackToJoopay();
        }
      },
      child: Theme(
        data: AppTheme.darkTheme,
        child: Navigator(
          key: _posNavigatorKey,
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => const _PosSessionHost(),
          ),
        ),
      ),
    );
  }
}

class _PosSessionHost extends ConsumerStatefulWidget {
  const _PosSessionHost();

  @override
  ConsumerState<_PosSessionHost> createState() => _PosSessionHostState();
}

class _PosSessionHostState extends ConsumerState<_PosSessionHost> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(authProvider.notifier).restoreSession());
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);

    if (!auth.initialized) {
      return const Scaffold(
        backgroundColor: AppTheme.surfaceBg,
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return auth.isAuthenticated ? const DashboardScreen() : const LoginScreen();
  }
}
