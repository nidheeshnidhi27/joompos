import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../shared/models/models.dart';
import '../services/joopay_service.dart';
import '../services/pos_auth_api_service.dart';
import '../services/pos_business_api_service.dart';
import '../services/pos_category_api_service.dart';
import '../services/pos_dashboard_api_service.dart';
import '../services/pos_item_api_service.dart';
import '../services/pos_order_api_service.dart';
import '../services/pos_report_api_service.dart';
import '../services/printer_service.dart';
import '../storage/database_helper.dart';
import '../storage/pos_repository.dart';

// =============================================================================
// INFRASTRUCTURE PROVIDERS
// =============================================================================

/// Optional callback supplied when Simple POS is embedded inside JOOPAY,
/// allowing staff to jump back to JOOPAY's standalone keypad.
final posExitToJoopayProvider = StateProvider<VoidCallback?>((ref) => null);

/// Optional live JOOPAY bridge injected when Simple POS is launched from JOOPAY.
final joopayServiceOverrideProvider =
    StateProvider<JoopayService?>((ref) => null);

final databaseHelperProvider = Provider<DatabaseHelper>((ref) {
  return DatabaseHelper();
});

final posRepositoryProvider = Provider<PosRepository>((ref) {
  return PosRepository(ref.watch(databaseHelperProvider));
});

final posAuthApiServiceProvider = Provider<PosAuthApiService>((ref) {
  return PosAuthApiService();
});

final posBusinessApiServiceProvider = Provider<PosBusinessApiService>((ref) {
  return PosBusinessApiService();
});

final posCategoryApiServiceProvider = Provider<PosCategoryApiService>((ref) {
  return PosCategoryApiService();
});

final posItemApiServiceProvider = Provider<PosItemApiService>((ref) {
  return PosItemApiService();
});

final posOrderApiServiceProvider = Provider<PosOrderApiService>((ref) {
  return PosOrderApiService();
});

final posDashboardApiServiceProvider = Provider<PosDashboardApiService>((ref) {
  return PosDashboardApiService();
});

final posReportApiServiceProvider = Provider<PosReportApiService>((ref) {
  return PosReportApiService();
});

final joopayServiceProvider = Provider<JoopayService>((ref) {
  return ref.watch(joopayServiceOverrideProvider) ?? JoopayService();
});

final printerServiceProvider =
    Provider<PrinterService>((ref) => PrinterService());

// =============================================================================
// AUTH & SESSION STATE
// =============================================================================

class AuthState {
  final bool initialized;
  final AppUser? currentUser;
  final Business? currentBusiness;
  final bool hasRegisteredBusinesses;
  final String? accessToken;
  final int? lastBusinessId;
  final String? lastBusinessName;
  final String? lastError;

  const AuthState({
    this.initialized = false,
    this.currentUser,
    this.currentBusiness,
    this.hasRegisteredBusinesses = false,
    this.accessToken,
    this.lastBusinessId,
    this.lastBusinessName,
    this.lastError,
  });

  bool get isAuthenticated => currentUser != null && currentBusiness != null;

  AuthState copyWith({
    bool? initialized,
    AppUser? currentUser,
    bool clearUser = false,
    Business? currentBusiness,
    bool clearBusiness = false,
    bool? hasRegisteredBusinesses,
    String? accessToken,
    bool clearAccessToken = false,
    int? lastBusinessId,
    String? lastBusinessName,
    String? lastError,
    bool clearError = false,
  }) {
    return AuthState(
      initialized: initialized ?? this.initialized,
      currentUser: clearUser ? null : (currentUser ?? this.currentUser),
      currentBusiness:
          clearBusiness ? null : (currentBusiness ?? this.currentBusiness),
      hasRegisteredBusinesses:
          hasRegisteredBusinesses ?? this.hasRegisteredBusinesses,
      accessToken:
          clearAccessToken ? null : (accessToken ?? this.accessToken),
      lastBusinessId: lastBusinessId ?? this.lastBusinessId,
      lastBusinessName: lastBusinessName ?? this.lastBusinessName,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

class AuthNotifier extends StateNotifier<AuthState> {
  final PosRepository _repo;
  final PosAuthApiService _authApi;
  final PosBusinessApiService _businessApi;
  Future<String?>? _activeRefreshFuture;

  static const _kLastUserId = 'simple_pos_last_user_id';
  static const _kLastBusinessId = 'simple_pos_last_business_id';
  static const _kAccessToken = 'simple_pos_access_token';
  static const _kRefreshToken = 'simple_pos_refresh_token';
  static const _kRemoteBusinessId = 'simple_pos_remote_business_id';
  static const _kRemoteBusinessName = 'simple_pos_remote_business_name';

  AuthNotifier(this._repo, this._authApi, this._businessApi)
      : super(const AuthState());

  /// Resolves the live Bearer `access_token` from state or SharedPreferences.
  Future<String?> resolveAccessToken() async {
    final inMemory = state.accessToken?.trim();
    if (inMemory != null && inMemory.isNotEmpty) return inMemory;
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_kAccessToken)?.trim();
    if (stored != null && stored.isNotEmpty) {
      state = state.copyWith(accessToken: stored);
      return stored;
    }
    return null;
  }

  /// Calls public `POST /api/v1/auth/refresh?business_id=<id>` (no Authorization header)
  /// to exchange the stored `refresh_token` for a fresh `access_token` + rotated `refresh_token`.
  /// Coalesces concurrent refresh requests so token rotation never races.
  Future<String?> refreshSessionToken() {
    final inFlight = _activeRefreshFuture;
    if (inFlight != null) return inFlight;

    final future = _performTokenRefresh();
    _activeRefreshFuture = future;
    return future.whenComplete(() {
      if (identical(_activeRefreshFuture, future)) {
        _activeRefreshFuture = null;
      }
    });
  }

  Future<String?> _performTokenRefresh() async {
    final prefs = await SharedPreferences.getInstance();
    final savedRefresh = prefs.getString(_kRefreshToken)?.trim();
    if (savedRefresh == null || savedRefresh.isEmpty) return null;

    final bizId = state.currentBusiness?.id ??
        state.lastBusinessId ??
        prefs.getInt(_kRemoteBusinessId) ??
        prefs.getInt(_kLastBusinessId);

    try {
      final refreshed = await _authApi.refreshAccessToken(
        refreshToken: savedRefresh,
        businessId: bizId,
      );

      Business resolvedBusiness = refreshed.business;
      bool mergePartial = !refreshed.hasFullBusinessProfile;
      final effectiveBizId =
          refreshed.business.id ?? refreshed.user.businessId;
      if (effectiveBizId > 0) {
        try {
          resolvedBusiness = await _businessApi.getBusiness(
            accessToken: refreshed.accessToken,
            businessId: effectiveBizId,
            fallback: resolvedBusiness,
          );
          mergePartial = false;
        } catch (e) {
          debugPrint('[POS-AUTH] Post-refresh /business hydration skipped: $e');
        }
      }

      final synced = await _repo.upsertRemoteSession(
        business: resolvedBusiness,
        user: refreshed.user,
        mergePartialBusiness: mergePartial,
      );
      await _persistSession(
        synced.owner,
        synced.business,
        accessToken: refreshed.accessToken,
        refreshToken: refreshed.refreshToken ?? savedRefresh,
      );
      return refreshed.accessToken;
    } on PosApiException catch (e) {
      debugPrint('[POS-AUTH] Token refresh failed (${e.statusCode}): ${e.message}');
      if (e.isUnauthorized) {
        final businesses = await _repo.getAllBusinesses();
        final lastBizName = state.currentBusiness?.name ??
            state.lastBusinessName ??
            prefs.getString(_kRemoteBusinessName) ??
            (businesses.isNotEmpty ? businesses.first.name : null);
        await _clearStoredAuthTokens(prefs);
        state = AuthState(
          initialized: true,
          currentUser: null,
          currentBusiness: null,
          hasRegisteredBusinesses: businesses.isNotEmpty || bizId != null,
          accessToken: null,
          lastBusinessId: bizId,
          lastBusinessName: lastBizName,
        );
      }
      return null;
    } catch (e) {
      debugPrint('[POS-AUTH] Token refresh unexpected error: $e');
      return null;
    }
  }

  /// Executes an authenticated API call with the live Bearer token.
  /// If the server responds with `401 Unauthorized`, automatically calls
  /// `POST /api/v1/auth/refresh` once and retries the action with the new token.
  Future<T> runWithFreshToken<T>(Future<T> Function(String token) action) async {
    var token = await resolveAccessToken();
    token ??= await refreshSessionToken();
    if (token == null || token.isEmpty) {
      throw const PosApiException(
        statusCode: 401,
        message: 'Session expired. Please sign in with your PIN.',
      );
    }

    try {
      return await action(token);
    } on PosApiException catch (e) {
      if (e.isUnauthorized) {
        final fresh = await refreshSessionToken();
        if (fresh != null && fresh.isNotEmpty) {
          return await action(fresh);
        }
      }
      rethrow;
    }
  }

  Future<void> restoreSession() async {
    final businesses = await _repo.getAllBusinesses();
    final prefs = await SharedPreferences.getInstance();
    final savedToken = prefs.getString(_kAccessToken)?.trim();
    final savedRefresh = prefs.getString(_kRefreshToken)?.trim();
    final savedUserId = prefs.getInt(_kLastUserId);
    final savedBizId = prefs.getInt(_kLastBusinessId);
    final savedRemoteBizId = prefs.getInt(_kRemoteBusinessId) ??
        savedBizId ??
        (businesses.isNotEmpty ? businesses.first.id : null);
    final savedRemoteBizName = prefs.getString(_kRemoteBusinessName) ??
        (businesses.isNotEmpty ? businesses.first.name : null);

    // 1. Validate live Bearer token via GET /api/v1/auth/me?business_id=<id> when present
    if (savedToken != null && savedToken.isNotEmpty) {
      try {
        final me = await _authApi.getMe(
          savedToken,
          businessId: savedRemoteBizId,
        );
        Business resolvedBusiness = me.business;
        final effectiveBizId = me.business.id ?? savedRemoteBizId;
        if (effectiveBizId != null && effectiveBizId > 0) {
          try {
            resolvedBusiness = await _businessApi.getBusiness(
              accessToken: savedToken,
              businessId: effectiveBizId,
              fallback: me.business,
            );
          } catch (e) {
            debugPrint('[POS-AUTH] restoreSession /business skipped: $e');
          }
        }
        final synced = await _repo.upsertRemoteSession(
          business: resolvedBusiness,
          user: me.user,
        );
        await _persistSession(
          synced.owner,
          synced.business,
          accessToken: savedToken,
          refreshToken: savedRefresh,
        );
        return;
      } on PosApiException catch (e) {
        if (e.isUnauthorized) {
          // Try rotating access_token via public POST /api/v1/auth/refresh before signing out
          final rotated = await refreshSessionToken();
          if (rotated != null && rotated.isNotEmpty) {
            return;
          }
          await _clearStoredAuthTokens(prefs);
          state = AuthState(
            initialized: true,
            currentUser: null,
            currentBusiness: null,
            hasRegisteredBusinesses:
                businesses.isNotEmpty || savedRemoteBizId != null,
            lastBusinessId: savedRemoteBizId,
            lastBusinessName: savedRemoteBizName,
          );
          return;
        }
        // Offline / transient network error — fall back to cached local session below
        debugPrint('[POS-AUTH] /auth/me offline fallback: ${e.message}');
      }
    } else if (savedRefresh != null && savedRefresh.isNotEmpty) {
      final rotated = await refreshSessionToken();
      if (rotated != null && rotated.isNotEmpty) {
        return;
      }
    }

    // 2. Fallback to cached local SQLite session if token existed (offline) or local-only
    AppUser? user;
    Business? biz;
    if (savedToken != null &&
        savedToken.isNotEmpty &&
        savedUserId != null &&
        savedBizId != null) {
      user = await _repo.getUserById(savedUserId);
      biz = await _repo.getBusinessById(savedBizId);
      if (user == null || !user.isActive || biz == null || user.businessId != biz.id) {
        user = null;
        biz = null;
      }
    }

    state = AuthState(
      initialized: true,
      currentUser: user,
      currentBusiness: biz,
      hasRegisteredBusinesses:
          businesses.isNotEmpty || savedRemoteBizId != null,
      accessToken: (user != null && biz != null) ? savedToken : null,
      lastBusinessId: biz?.id ?? savedRemoteBizId,
      lastBusinessName: biz?.name ?? savedRemoteBizName,
    );
  }

  Future<void> _clearStoredAuthTokens(SharedPreferences prefs) async {
    await prefs.remove(_kAccessToken);
    await prefs.remove(_kRefreshToken);
    await prefs.remove(_kLastUserId);
    await prefs.remove(_kLastBusinessId);
  }

  Future<void> _persistSession(
    AppUser user,
    Business business, {
    String? accessToken,
    String? refreshToken,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (user.id != null) {
      await prefs.setInt(_kLastUserId, user.id!);
    }
    if (business.id != null) {
      await prefs.setInt(_kLastBusinessId, business.id!);
      await prefs.setInt(_kRemoteBusinessId, business.id!);
    }
    await prefs.setString(_kRemoteBusinessName, business.name);
    if (accessToken != null && accessToken.isNotEmpty) {
      await prefs.setString(_kAccessToken, accessToken);
    }
    if (refreshToken != null && refreshToken.isNotEmpty) {
      await prefs.setString(_kRefreshToken, refreshToken);
    }
    state = AuthState(
      initialized: true,
      currentUser: user,
      currentBusiness: business,
      hasRegisteredBusinesses: true,
      accessToken: accessToken ?? state.accessToken,
      lastBusinessId: business.id,
      lastBusinessName: business.name,
      lastError: null,
    );
  }

  Future<void> register({
    required Business business,
    required String ownerName,
    required String mobile,
    required String email,
    required String password,
    required String pin,
    String defaultPrinterType = 'pax_builtin',
    String defaultPrinterName = 'PAX Built-in Thermal Printer',
    String defaultPrinterAddress = '',
    bool seedSampleMenu = false,
  }) async {
    final paperWidthMm = (defaultPrinterType == 'pax_builtin' ||
            defaultPrinterType == 'sunmi_builtin')
        ? 58
        : 80;

    final session = await _authApi.register(
      business: business,
      ownerName: ownerName,
      mobile: mobile,
      email: email,
      password: password,
      pin: pin,
      defaultPrinterType: defaultPrinterType,
      defaultPrinterName: defaultPrinterName,
      defaultPrinterAddress: defaultPrinterAddress,
      defaultPrinterPaperWidthMm: paperWidthMm,
      seedSampleMenu: seedSampleMenu,
    );

    final synced = await _repo.upsertRemoteSession(
      business: session.business,
      user: session.user,
      defaultPrinter: session.defaultPrinter ??
          PrinterConfig(
            businessId: session.business.id ?? 0,
            name: defaultPrinterName,
            printerType: defaultPrinterType,
            role: 'both',
            address: defaultPrinterAddress,
            paperWidthMm: paperWidthMm,
            isDefault: true,
          ),
      rawPassword: password,
      rawPin: pin,
    );

    await _persistSession(
      synced.owner,
      synced.business,
      accessToken: session.accessToken,
      refreshToken: session.refreshToken,
    );
  }

  Future<bool> loginEmailPassword(
    String email,
    String password, {
    int? businessId,
  }) async {
    state = state.copyWith(clearError: true);
    final prefs = await SharedPreferences.getInstance();
    final effectiveBusinessId =
        businessId ?? state.lastBusinessId ?? prefs.getInt(_kRemoteBusinessId);
    try {
      final session = await _authApi.loginWithEmail(
        email: email,
        password: password,
        businessId: effectiveBusinessId,
      );
      return await _completeRemoteLogin(session, rawPassword: password);
    } on PosApiException catch (e) {
      // If backend doesn't expose /auth/login or device is offline, fallback to local SQLite
      if (e.isNetworkError || e.statusCode == 404 || e.statusCode == 405) {
        final user = await _repo.loginWithEmailPassword(email, password);
        if (user == null) {
          state = state.copyWith(lastError: 'Invalid email or password.');
          return false;
        }
        final biz = await _repo.getBusinessById(user.businessId);
        if (biz == null) return false;
        await _persistSession(user, biz);
        return true;
      }
      state = state.copyWith(lastError: e.message);
      return false;
    }
  }

  Future<bool> loginByMobileOtpVerified(String mobile) async {
    final user = await _repo.findActiveUserByMobile(mobile);
    if (user == null) return false;
    final biz = await _repo.getBusinessById(user.businessId);
    if (biz == null) return false;
    await _persistSession(user, biz);
    return true;
  }

  Future<bool> loginWithPin(String pin, {int? businessId}) async {
    state = state.copyWith(clearError: true);
    final prefs = await SharedPreferences.getInstance();
    final businesses = await _repo.getAllBusinesses();
    final effectiveBusinessId = businessId ??
        state.currentBusiness?.id ??
        state.lastBusinessId ??
        prefs.getInt(_kRemoteBusinessId) ??
        (businesses.isNotEmpty ? businesses.first.id : null);

    if (effectiveBusinessId == null || effectiveBusinessId <= 0) {
      state = state.copyWith(
        lastError: 'Please enter your Business ID to sign in with PIN.',
      );
      return false;
    }

    try {
      final session = await _authApi.loginWithPin(
        businessId: effectiveBusinessId,
        pin: pin,
      );
      return await _completeRemoteLogin(session, rawPin: pin);
    } on PosApiException catch (e) {
      if (e.isNetworkError) {
        // Offline-first fallback: check locally cached PIN
        final localUser =
            await _repo.loginWithPin(pin, businessId: effectiveBusinessId);
        if (localUser != null) {
          final biz = await _repo.getBusinessById(localUser.businessId);
          if (biz != null) {
            await _persistSession(localUser, biz);
            return true;
          }
        }
      }
      state = state.copyWith(lastError: e.message);
      return false;
    }
  }

  Future<bool> _completeRemoteLogin(
    PosAuthSessionPayload session, {
    String? rawPassword,
    String? rawPin,
  }) async {
    Business resolvedBusiness = session.business;
    AppUser resolvedUser = session.user;
    bool mergePartial = !session.hasFullBusinessProfile;

    // Hydrate full Business & User profile via GET /api/v1/auth/me and GET /api/v1/business
    final effectiveBizId = session.business.id ?? session.user.businessId;
    if (!session.hasFullBusinessProfile) {
      try {
        final me = await _authApi.getMe(
          session.accessToken,
          businessId: effectiveBizId,
        );
        resolvedBusiness = me.business;
        resolvedUser = me.user;
        mergePartial = false;
      } catch (e) {
        debugPrint('[POS-AUTH] /auth/me hydration skipped: $e');
      }
    }

    if (effectiveBizId > 0) {
      try {
        resolvedBusiness = await _businessApi.getBusiness(
          accessToken: session.accessToken,
          businessId: effectiveBizId,
          fallback: resolvedBusiness,
        );
        mergePartial = false;
      } catch (e) {
        debugPrint('[POS-AUTH] /business hydration skipped: $e');
      }
    }

    final synced = await _repo.upsertRemoteSession(
      business: resolvedBusiness,
      user: resolvedUser,
      defaultPrinter: session.defaultPrinter,
      rawPassword: rawPassword,
      rawPin: rawPin,
      mergePartialBusiness: mergePartial,
    );

    await _persistSession(
      synced.owner,
      synced.business,
      accessToken: session.accessToken,
      refreshToken: session.refreshToken,
    );
    return true;
  }

  /// Fetches the latest Business profile & settings from
  /// `GET /api/v1/business?business_id=<id>` and syncs it to local SQLite & state.
  Future<Business?> fetchBusinessProfile() async {
    final currentBiz = state.currentBusiness;
    final bizId = currentBiz?.id ?? state.lastBusinessId;
    if (bizId == null || bizId <= 0) return currentBiz;

    final fresh = await runWithFreshToken(
      (token) => _businessApi.getBusiness(
        accessToken: token,
        businessId: bizId,
        fallback: currentBiz,
      ),
    );
    final saved = await _repo.updateBusiness(fresh);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kRemoteBusinessName, saved.name);
    state = state.copyWith(
      currentBusiness: saved,
      lastBusinessId: saved.id,
      lastBusinessName: saved.name,
    );
    return saved;
  }

  /// Updates Business profile & settings via `PATCH /api/v1/business?business_id=<id>`
  /// (supports partial or full update) and persists the server response locally.
  Future<Business> updateBusiness(
    Business updated, {
    Map<String, dynamic>? partialFields,
  }) async {
    final bizId = updated.id ?? state.currentBusiness?.id;
    Business effective = updated;

    if (bizId != null && bizId > 0) {
      final fields = partialFields ??
          <String, dynamic>{
            'name': updated.name.trim(),
            'business_type': updated.businessType.value,
            'address': updated.address.trim(),
            'country': updated.country.trim(),
            'currency_code': updated.currencyCode,
            'currency_symbol': updated.currencySymbol,
            'timezone': updated.timezone.trim().isNotEmpty
                ? updated.timezone.trim()
                : 'Europe/London',
            'vat_number': updated.vatNumber.trim(),
            'default_tax_rate': updated.defaultTaxRate,
            'tips_enabled': updated.tipsEnabled,
            'default_discount_type': updated.defaultDiscountType,
            'default_discount_value': updated.defaultDiscountType != null
                ? updated.defaultDiscountValue
                : 0.0,
            'kot_enabled': updated.kotEnabled,
            'kot_before_payment': updated.kotBeforePayment,
            'cash_enabled': updated.cashEnabled,
            'card_enabled': updated.cardEnabled,
            'split_enabled': updated.splitEnabled,
            'receipt_header': updated.receiptHeader.trim(),
            'receipt_footer': updated.receiptFooter.trim(),
          };

      effective = await runWithFreshToken(
        (token) => _businessApi.updateBusiness(
          accessToken: token,
          businessId: bizId,
          fields: fields,
          fallback: updated,
        ),
      );
    }

    final saved = await _repo.updateBusiness(effective);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kRemoteBusinessName, saved.name);
    state = state.copyWith(
      currentBusiness: saved,
      lastBusinessName: saved.name,
    );
    return saved;
  }

  /// Updates the Owner's 4-digit PIN via `PUT /api/v1/auth/pin?business_id=<id>`
  /// using either `currentPin` or `password`, and updates the cached local PIN hash.
  Future<String> changeOwnerPin({
    required String newPin,
    String? currentPin,
    String? password,
  }) async {
    final bizId = state.currentBusiness?.id ?? state.lastBusinessId;
    if (bizId == null || bizId <= 0) {
      throw const PosApiException(
        message: 'Active business session is required to change PIN.',
      );
    }

    final msg = await runWithFreshToken(
      (token) => _authApi.changeOwnerPin(
        accessToken: token,
        businessId: bizId,
        newPin: newPin,
        currentPin: currentPin,
        password: password,
      ),
    );

    final user = state.currentUser;
    if (user?.id != null) {
      try {
        await _repo.updateStaffPin(
          businessId: bizId,
          userId: user!.id!,
          newPin: newPin,
        );
      } catch (e) {
        debugPrint('[POS-AUTH] Local PIN cache sync warning: $e');
      }
    }

    return msg;
  }

  Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();
    final token =
        state.accessToken ?? prefs.getString(_kAccessToken)?.trim() ?? '';
    final lastBizId =
        state.currentBusiness?.id ?? prefs.getInt(_kRemoteBusinessId);
    final lastBizName =
        state.currentBusiness?.name ?? prefs.getString(_kRemoteBusinessName);

    // Call POST /api/v1/auth/logout?business_id=<id> with Authorization: Bearer <access_token>
    if (token.isNotEmpty) {
      await _authApi.logout(token, businessId: lastBizId);
    }

    await _clearStoredAuthTokens(prefs);
    final businesses = await _repo.getAllBusinesses();
    state = AuthState(
      initialized: true,
      currentUser: null,
      currentBusiness: null,
      hasRegisteredBusinesses: businesses.isNotEmpty || lastBizId != null,
      accessToken: null,
      lastBusinessId: lastBizId,
      lastBusinessName: lastBizName,
      lastError: null,
    );
  }
}

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  return AuthNotifier(
    ref.watch(posRepositoryProvider),
    ref.watch(posAuthApiServiceProvider),
    ref.watch(posBusinessApiServiceProvider),
  );
});

// =============================================================================
// CART & HELD CARTS STATE (POS)
// =============================================================================

class HeldCart {
  final String id;
  final String label;
  final List<CartLine> lines;
  final String tableNumber;
  final double orderDiscountValue;
  final DiscountType orderDiscountType;
  final DateTime heldAt;

  const HeldCart({
    required this.id,
    required this.label,
    required this.lines,
    this.tableNumber = '',
    this.orderDiscountValue = 0,
    this.orderDiscountType = DiscountType.fixed,
    required this.heldAt,
  });
}

class CartState {
  final List<CartLine> lines;
  final double orderDiscountValue;
  final DiscountType orderDiscountType;
  final String tableNumber;
  final String orderNotes;
  final bool kotSent;
  final List<HeldCart> heldCarts;

  const CartState({
    this.lines = const [],
    this.orderDiscountValue = 0.0,
    this.orderDiscountType = DiscountType.fixed,
    this.tableNumber = '',
    this.orderNotes = '',
    this.kotSent = false,
    this.heldCarts = const [],
  });

  bool get isEmpty => lines.isEmpty;
  int get totalItemCount => lines.fold<int>(0, (s, l) => s + l.quantity);

  double get subtotal => lines.fold<double>(0.0, (s, l) => s + l.grossAmount);

  double get itemDiscountsTotal =>
      lines.fold<double>(0.0, (s, l) => s + l.itemDiscountAmount);

  double get afterItemDiscounts =>
      (subtotal - itemDiscountsTotal).clamp(0.0, double.infinity);

  double get orderDiscountAmount {
    if (orderDiscountValue <= 0) return 0.0;
    final raw = orderDiscountType == DiscountType.percent
        ? afterItemDiscounts * (orderDiscountValue.clamp(0, 100) / 100.0)
        : orderDiscountValue;
    return raw.clamp(0.0, afterItemDiscounts);
  }

  double get totalDiscounts => itemDiscountsTotal + orderDiscountAmount;

  double get taxTotal {
    final ratio =
        afterItemDiscounts > 0 ? (orderDiscountAmount / afterItemDiscounts) : 0.0;
    double tax = 0.0;
    for (final line in lines) {
      final net = line.netBeforeTax * (1.0 - ratio);
      tax += net * (line.item.taxRate / 100.0);
    }
    return tax;
  }

  double get grandTotal => (afterItemDiscounts - orderDiscountAmount) + taxTotal;

  CartState copyWith({
    List<CartLine>? lines,
    double? orderDiscountValue,
    DiscountType? orderDiscountType,
    String? tableNumber,
    String? orderNotes,
    bool? kotSent,
    List<HeldCart>? heldCarts,
  }) {
    return CartState(
      lines: lines ?? this.lines,
      orderDiscountValue: orderDiscountValue ?? this.orderDiscountValue,
      orderDiscountType: orderDiscountType ?? this.orderDiscountType,
      tableNumber: tableNumber ?? this.tableNumber,
      orderNotes: orderNotes ?? this.orderNotes,
      kotSent: kotSent ?? this.kotSent,
      heldCarts: heldCarts ?? this.heldCarts,
    );
  }
}

class CartNotifier extends StateNotifier<CartState> {
  CartNotifier() : super(const CartState());

  void addItem(PosItem item) {
    final idx = state.lines.indexWhere((l) => l.item.id == item.id);
    if (idx >= 0) {
      final updated = [...state.lines];
      updated[idx] = updated[idx].copyWith(quantity: updated[idx].quantity + 1);
      state = state.copyWith(lines: updated);
    } else {
      state = state.copyWith(lines: [...state.lines, CartLine(item: item)]);
    }
  }

  void incrementQuantity(int itemId) {
    final updated = state.lines.map((l) {
      if (l.item.id == itemId) return l.copyWith(quantity: l.quantity + 1);
      return l;
    }).toList();
    state = state.copyWith(lines: updated);
  }

  void decrementQuantity(int itemId) {
    final updated = <CartLine>[];
    for (final l in state.lines) {
      if (l.item.id == itemId) {
        if (l.quantity > 1) {
          updated.add(l.copyWith(quantity: l.quantity - 1));
        }
      } else {
        updated.add(l);
      }
    }
    state = state.copyWith(lines: updated);
  }

  void removeItem(int itemId) {
    state = state.copyWith(
      lines: state.lines.where((l) => l.item.id != itemId).toList(),
    );
  }

  void updateLineDetails(
    int itemId, {
    double? discountValue,
    DiscountType? discountType,
    String? specialInstructions,
  }) {
    final updated = state.lines.map((l) {
      if (l.item.id == itemId) {
        return l.copyWith(
          discountValue: discountValue ?? l.discountValue,
          discountType: discountType ?? l.discountType,
          specialInstructions: specialInstructions ?? l.specialInstructions,
        );
      }
      return l;
    }).toList();
    state = state.copyWith(lines: updated);
  }

  void setOrderDiscount(double value, DiscountType type) {
    state = state.copyWith(
      orderDiscountValue: value < 0 ? 0 : value,
      orderDiscountType: type,
    );
  }

  void setTableNumber(String table) {
    state = state.copyWith(tableNumber: table);
  }

  void setOrderNotes(String notes) {
    state = state.copyWith(orderNotes: notes);
  }

  void markKotSent() {
    state = state.copyWith(kotSent: true);
  }

  void holdCurrentCart({String? label}) {
    if (state.isEmpty) return;
    final held = HeldCart(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      label: label?.trim().isNotEmpty == true
          ? label!.trim()
          : (state.tableNumber.isNotEmpty
              ? 'Table ${state.tableNumber}'
              : 'Draft #${state.heldCarts.length + 1}'),
      lines: List<CartLine>.from(state.lines),
      tableNumber: state.tableNumber,
      orderDiscountValue: state.orderDiscountValue,
      orderDiscountType: state.orderDiscountType,
      heldAt: DateTime.now(),
    );
    state = CartState(heldCarts: [...state.heldCarts, held]);
  }

  void recallHeldCart(String heldId) {
    final target = state.heldCarts.firstWhere((h) => h.id == heldId);
    final remaining = state.heldCarts.where((h) => h.id != heldId).toList();
    state = CartState(
      lines: target.lines,
      tableNumber: target.tableNumber,
      orderDiscountValue: target.orderDiscountValue,
      orderDiscountType: target.orderDiscountType,
      heldCarts: remaining,
    );
  }

  void deleteHeldCart(String heldId) {
    state = state.copyWith(
      heldCarts: state.heldCarts.where((h) => h.id != heldId).toList(),
    );
  }

  void clearCart() {
    state = CartState(heldCarts: state.heldCarts);
  }
}

final cartProvider = StateNotifierProvider<CartNotifier, CartState>((ref) {
  return CartNotifier();
});

// =============================================================================
// LIVE REACTIVE REFRESH TRIGGER FOR DATA PROVIDERS
// =============================================================================

final dataRefreshCounterProvider = StateProvider<int>((ref) => 0);

void triggerDataRefresh(WidgetRef ref) {
  ref.read(dataRefreshCounterProvider.notifier).state++;
}

enum CategoryFilterMode {
  all,
  activeOnly,
  inactiveOnly,
}

final categoryFilterModeProvider =
    StateProvider<CategoryFilterMode>((ref) => CategoryFilterMode.all);

final categoriesFutureProvider = FutureProvider<List<CategoryModel>>((ref) async {
  ref.watch(dataRefreshCounterProvider);
  final auth = ref.watch(authProvider);
  final biz = auth.currentBusiness;
  if (biz?.id == null) return [];

  final repo = ref.watch(posRepositoryProvider);
  final catApi = ref.watch(posCategoryApiServiceProvider);
  final authNotifier = ref.read(authProvider.notifier);
  final token = (auth.accessToken?.trim().isNotEmpty == true)
      ? auth.accessToken!.trim()
      : await authNotifier.resolveAccessToken();
  if (token != null && token.isNotEmpty) {
    try {
      final remote = await authNotifier.runWithFreshToken(
        (freshToken) => catApi.listCategories(
          accessToken: freshToken,
          businessId: biz!.id!,
        ),
      );
      await repo.replaceCategoriesCache(biz!.id!, remote);
      return remote;
    } on PosApiException catch (e) {
      if (!e.isNetworkError) rethrow;
      debugPrint('[POS-CAT] Offline fallback for categories list: ${e.message}');
    }
  }
  return repo.getCategories(biz!.id!);
});

final filteredCategoriesFutureProvider =
    FutureProvider<List<CategoryModel>>((ref) async {
  ref.watch(dataRefreshCounterProvider);
  final mode = ref.watch(categoryFilterModeProvider);
  final auth = ref.watch(authProvider);
  final biz = auth.currentBusiness;
  if (biz?.id == null) return [];

  final repo = ref.watch(posRepositoryProvider);
  final catApi = ref.watch(posCategoryApiServiceProvider);
  final authNotifier = ref.read(authProvider.notifier);
  final token = (auth.accessToken?.trim().isNotEmpty == true)
      ? auth.accessToken!.trim()
      : await authNotifier.resolveAccessToken();
  if (token != null && token.isNotEmpty) {
    try {
      final remote = await authNotifier.runWithFreshToken(
        (freshToken) => catApi.listCategories(
          accessToken: freshToken,
          businessId: biz!.id!,
          activeOnly: mode == CategoryFilterMode.activeOnly ? true : null,
          isActive: mode == CategoryFilterMode.inactiveOnly ? false : null,
        ),
      );
      if (mode == CategoryFilterMode.all) {
        await repo.replaceCategoriesCache(biz!.id!, remote);
      }
      return remote;
    } on PosApiException catch (e) {
      if (!e.isNetworkError) rethrow;
      debugPrint('[POS-CAT] Offline fallback for filtered categories: ${e.message}');
    }
  }

  final local = await repo.getCategories(biz!.id!);
  return switch (mode) {
    CategoryFilterMode.all => local,
    CategoryFilterMode.activeOnly => local.where((c) => c.isActive).toList(),
    CategoryFilterMode.inactiveOnly => local.where((c) => !c.isActive).toList(),
  };
});

final activeCategoriesFutureProvider =
    StreamProvider<List<CategoryModel>>((ref) async* {
  ref.watch(dataRefreshCounterProvider);
  final auth = ref.watch(authProvider);
  final biz = auth.currentBusiness;
  if (biz?.id == null) {
    yield [];
    return;
  }

  final repo = ref.watch(posRepositoryProvider);
  final catApi = ref.watch(posCategoryApiServiceProvider);
  final authNotifier = ref.read(authProvider.notifier);

  // Emit cached SQLite categories immediately if available so the Sale screen never flashes empty
  final local = await repo.getCategories(biz!.id!, activeOnly: true);
  if (local.isNotEmpty) {
    yield local;
  }

  final token = (auth.accessToken?.trim().isNotEmpty == true)
      ? auth.accessToken!.trim()
      : await authNotifier.resolveAccessToken();
  if (token != null && token.isNotEmpty) {
    try {
      final remote = await authNotifier.runWithFreshToken(
        (freshToken) => catApi.listCategories(
          accessToken: freshToken,
          businessId: biz.id!,
          activeOnly: true,
        ),
      );
      for (final cat in remote) {
        await repo.upsertCategoryCache(cat);
      }
      yield remote;
      return;
    } on PosApiException catch (e) {
      if (!e.isNetworkError && local.isEmpty) rethrow;
      debugPrint('[POS-CAT] Offline fallback for active categories: ${e.message}');
    }
  }
  if (local.isEmpty) {
    yield local;
  }
});

final itemsFutureProvider = FutureProvider<List<PosItem>>((ref) async {
  ref.watch(dataRefreshCounterProvider);
  final auth = ref.watch(authProvider);
  final biz = auth.currentBusiness;
  if (biz?.id == null) return [];

  final repo = ref.watch(posRepositoryProvider);
  final itemApi = ref.watch(posItemApiServiceProvider);
  final authNotifier = ref.read(authProvider.notifier);
  final token = (auth.accessToken?.trim().isNotEmpty == true)
      ? auth.accessToken!.trim()
      : await authNotifier.resolveAccessToken();
  if (token != null && token.isNotEmpty) {
    try {
      final remote = await authNotifier.runWithFreshToken(
        (freshToken) => itemApi.listItems(
          accessToken: freshToken,
          businessId: biz!.id!,
          limit: 100,
        ),
      );
      await repo.replaceItemsCache(biz!.id!, remote);
      return remote;
    } on PosApiException catch (e) {
      if (!e.isNetworkError) rethrow;
      debugPrint('[POS-ITEM] Offline fallback for items list: ${e.message}');
    }
  }
  return repo.getItems(biz!.id!);
});

final activeItemsFutureProvider = StreamProvider<List<PosItem>>((ref) async* {
  ref.watch(dataRefreshCounterProvider);
  final auth = ref.watch(authProvider);
  final biz = auth.currentBusiness;
  if (biz?.id == null) {
    yield [];
    return;
  }

  final repo = ref.watch(posRepositoryProvider);
  final itemApi = ref.watch(posItemApiServiceProvider);
  final authNotifier = ref.read(authProvider.notifier);

  // Emit cached SQLite items immediately if available so the Sale screen never flashes empty
  final local = await repo.getItems(biz!.id!, activeOnly: true);
  if (local.isNotEmpty) {
    yield local;
  }

  final token = (auth.accessToken?.trim().isNotEmpty == true)
      ? auth.accessToken!.trim()
      : await authNotifier.resolveAccessToken();
  if (token != null && token.isNotEmpty) {
    try {
      final remote = await authNotifier.runWithFreshToken(
        (freshToken) => itemApi.listItems(
          accessToken: freshToken,
          businessId: biz.id!,
          activeOnly: true,
          limit: 100,
        ),
      );
      for (final item in remote) {
        await repo.upsertItemCache(item);
      }
      yield remote;
      return;
    } on PosApiException catch (e) {
      if (!e.isNetworkError && local.isEmpty) rethrow;
      debugPrint('[POS-ITEM] Offline fallback for active items: ${e.message}');
    }
  }
  if (local.isEmpty) {
    yield local;
  }
});

final pendingSyncCountProvider = FutureProvider<int>((ref) async {
  ref.watch(dataRefreshCounterProvider);
  final biz = ref.watch(authProvider).currentBusiness;
  if (biz?.id == null) return 0;
  return ref.watch(posRepositoryProvider).getPendingSyncCount(biz!.id!);
});

final dashboardDataProvider = FutureProvider<DashboardData?>((ref) async {
  ref.watch(dataRefreshCounterProvider);
  final auth = ref.watch(authProvider);
  final biz = auth.currentBusiness;
  if (biz?.id == null) return null;

  final repo = ref.watch(posRepositoryProvider);
  final dashApi = ref.watch(posDashboardApiServiceProvider);
  final authNotifier = ref.read(authProvider.notifier);

  final token = (auth.accessToken?.trim().isNotEmpty == true)
      ? auth.accessToken!.trim()
      : await authNotifier.resolveAccessToken();
  if (token != null && token.isNotEmpty) {
    try {
      return await authNotifier.runWithFreshToken(
        (freshToken) => dashApi.getDashboard(
          accessToken: freshToken,
          businessId: biz!.id!,
        ),
      );
    } on PosApiException catch (e) {
      if (!e.isNetworkError) rethrow;
      debugPrint('[POS-DASH] Offline fallback for dashboard: ${e.message}');
    }
  }

  final now = DateTime.now();
  final startOfDay = DateTime(now.year, now.month, now.day);
  final localSummary = await repo.getReportSummary(
    biz!.id!,
    startDate: startOfDay,
  );
  return DashboardData(summary: localSummary);
});

final todayReportProvider = FutureProvider<ReportSummary?>((ref) async {
  final dash = await ref.watch(dashboardDataProvider.future);
  return dash?.summary;
});
