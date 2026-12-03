import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../shared/models/models.dart';
import '../services/joopay_service.dart';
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

  const AuthState({
    this.initialized = false,
    this.currentUser,
    this.currentBusiness,
    this.hasRegisteredBusinesses = false,
  });

  bool get isAuthenticated => currentUser != null && currentBusiness != null;

  AuthState copyWith({
    bool? initialized,
    AppUser? currentUser,
    bool clearUser = false,
    Business? currentBusiness,
    bool clearBusiness = false,
    bool? hasRegisteredBusinesses,
  }) {
    return AuthState(
      initialized: initialized ?? this.initialized,
      currentUser: clearUser ? null : (currentUser ?? this.currentUser),
      currentBusiness:
          clearBusiness ? null : (currentBusiness ?? this.currentBusiness),
      hasRegisteredBusinesses:
          hasRegisteredBusinesses ?? this.hasRegisteredBusinesses,
    );
  }
}

class AuthNotifier extends StateNotifier<AuthState> {
  final PosRepository _repo;
  static const _kLastUserId = 'simple_pos_last_user_id';
  static const _kLastBusinessId = 'simple_pos_last_business_id';

  AuthNotifier(this._repo) : super(const AuthState());

  Future<void> restoreSession() async {
    final businesses = await _repo.getAllBusinesses();
    final prefs = await SharedPreferences.getInstance();
    final savedUserId = prefs.getInt(_kLastUserId);
    final savedBizId = prefs.getInt(_kLastBusinessId);

    AppUser? user;
    Business? biz;
    if (savedUserId != null && savedBizId != null) {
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
      hasRegisteredBusinesses: businesses.isNotEmpty,
    );
  }

  Future<void> _persistSession(AppUser user, Business business) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kLastUserId, user.id!);
    await prefs.setInt(_kLastBusinessId, business.id!);
    state = AuthState(
      initialized: true,
      currentUser: user,
      currentBusiness: business,
      hasRegisteredBusinesses: true,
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
  }) async {
    final res = await _repo.registerBusinessAndOwner(
      business: business,
      ownerName: ownerName,
      mobile: mobile,
      email: email,
      password: password,
      pin: pin,
      defaultPrinterType: defaultPrinterType,
      defaultPrinterName: defaultPrinterName,
      defaultPrinterAddress: defaultPrinterAddress,
    );
    await _persistSession(res.owner, res.business);
  }

  Future<bool> loginEmailPassword(String email, String password) async {
    final user = await _repo.loginWithEmailPassword(email, password);
    if (user == null) return false;
    final biz = await _repo.getBusinessById(user.businessId);
    if (biz == null) return false;
    await _persistSession(user, biz);
    return true;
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
    final user = await _repo.loginWithPin(pin, businessId: businessId);
    if (user == null) return false;
    final biz = await _repo.getBusinessById(user.businessId);
    if (biz == null) return false;
    await _persistSession(user, biz);
    return true;
  }

  Future<void> updateBusiness(Business updated) async {
    final saved = await _repo.updateBusiness(updated);
    state = state.copyWith(currentBusiness: saved);
  }

  Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kLastUserId);
    await prefs.remove(_kLastBusinessId);
    final businesses = await _repo.getAllBusinesses();
    state = AuthState(
      initialized: true,
      currentUser: null,
      currentBusiness: null,
      hasRegisteredBusinesses: businesses.isNotEmpty,
    );
  }
}

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  return AuthNotifier(ref.watch(posRepositoryProvider));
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

final categoriesFutureProvider = FutureProvider<List<CategoryModel>>((ref) async {
  ref.watch(dataRefreshCounterProvider);
  final biz = ref.watch(authProvider).currentBusiness;
  if (biz?.id == null) return [];
  return ref.watch(posRepositoryProvider).getCategories(biz!.id!);
});

final itemsFutureProvider = FutureProvider<List<PosItem>>((ref) async {
  ref.watch(dataRefreshCounterProvider);
  final biz = ref.watch(authProvider).currentBusiness;
  if (biz?.id == null) return [];
  return ref.watch(posRepositoryProvider).getItems(biz!.id!);
});

final pendingSyncCountProvider = FutureProvider<int>((ref) async {
  ref.watch(dataRefreshCounterProvider);
  final biz = ref.watch(authProvider).currentBusiness;
  if (biz?.id == null) return 0;
  return ref.watch(posRepositoryProvider).getPendingSyncCount(biz!.id!);
});

final todayReportProvider = FutureProvider<ReportSummary?>((ref) async {
  ref.watch(dataRefreshCounterProvider);
  final biz = ref.watch(authProvider).currentBusiness;
  if (biz?.id == null) return null;
  final now = DateTime.now();
  final startOfDay = DateTime(now.year, now.month, now.day);
  return ref
      .watch(posRepositoryProvider)
      .getReportSummary(biz!.id!, startDate: startOfDay);
});
