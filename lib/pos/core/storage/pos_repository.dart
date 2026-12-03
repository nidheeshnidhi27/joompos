import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../shared/models/models.dart';
import '../utils/security_utils.dart';
import 'database_helper.dart';

class RegistrationResult {
  final Business business;
  final AppUser owner;
  const RegistrationResult({required this.business, required this.owner});
}

class DeleteOutcome {
  final bool hardDeleted;
  final String message;
  const DeleteOutcome({required this.hardDeleted, required this.message});
}

class PosRepository {
  final DatabaseHelper _dbHelper;
  static const Uuid _uuid = Uuid();

  PosRepository(this._dbHelper);

  Future<Database> get _db => _dbHelper.database;

  // ===========================================================================
  // AUTHENTICATION & REGISTRATION
  // ===========================================================================

  Future<bool> isMobileRegistered(String mobile) async {
    final db = await _db;
    final rows = await db.query(
      'users',
      where: 'LOWER(mobile) = ?',
      whereArgs: [mobile.trim().toLowerCase()],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<bool> isEmailRegistered(String email) async {
    if (email.trim().isEmpty) return false;
    final db = await _db;
    final rows = await db.query(
      'users',
      where: 'LOWER(email) = ?',
      whereArgs: [email.trim().toLowerCase()],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// Atomically creates a new Business, Owner Account (with salted password & PIN hashes),
  /// default Printer config, and audit entry.
  Future<RegistrationResult> registerBusinessAndOwner({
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
    final db = await _db;
    final cleanMobile = mobile.trim();
    final cleanEmail = email.trim().toLowerCase();

    if (await isMobileRegistered(cleanMobile)) {
      throw StateError('This mobile number is already registered.');
    }
    if (cleanEmail.isNotEmpty && await isEmailRegistered(cleanEmail)) {
      throw StateError('This email address is already registered.');
    }

    return db.transaction((txn) async {
      final bizId = await txn.insert('businesses', business.toMap());
      final savedBusiness = business.copyWith(id: bizId);

      final owner = AppUser(
        businessId: bizId,
        name: ownerName.trim(),
        mobile: cleanMobile,
        email: cleanEmail,
        passwordHash: SecurityUtils.hashSecret(password),
        pinHash: SecurityUtils.hashSecret(pin),
        role: UserRole.owner,
        isActive: true,
        createdAt: DateTime.now(),
      );
      final userId = await txn.insert('users', owner.toMap());
      final savedOwner = owner.copyWith(id: userId);

      // Default printer
      final printer = PrinterConfig(
        businessId: bizId,
        name: defaultPrinterName,
        printerType: defaultPrinterType,
        role: 'both',
        address: defaultPrinterAddress,
        paperWidthMm: (defaultPrinterType == 'pax_builtin' ||
                defaultPrinterType == 'sunmi_builtin')
            ? 58
            : 80,
        isDefault: true,
      );
      await txn.insert('printers', printer.toMap());

      await txn.insert('audit_logs', {
        'business_id': bizId,
        'user_id': userId,
        'action': 'BUSINESS_REGISTERED',
        'details': 'Registered ${savedBusiness.name} (${savedBusiness.businessType.value})',
        'created_at': DateTime.now().toIso8601String(),
      });

      return RegistrationResult(business: savedBusiness, owner: savedOwner);
    });
  }

  Future<AppUser?> loginWithEmailPassword(String email, String password) async {
    final db = await _db;
    final rows = await db.query(
      'users',
      where: 'LOWER(email) = ? AND is_active = 1',
      whereArgs: [email.trim().toLowerCase()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final user = AppUser.fromMap(rows.first);
    if (!SecurityUtils.verifySecret(password, user.passwordHash)) return null;
    return user;
  }

  Future<AppUser?> findActiveUserByMobile(String mobile) async {
    final db = await _db;
    final rows = await db.query(
      'users',
      where: 'LOWER(mobile) = ? AND is_active = 1',
      whereArgs: [mobile.trim().toLowerCase()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return AppUser.fromMap(rows.first);
  }

  /// Quick PIN login — checks active users (optionally scoped to a business).
  Future<AppUser?> loginWithPin(String pin, {int? businessId}) async {
    final cleanPin = pin.trim();
    if (cleanPin.isEmpty) return null;
    final db = await _db;
    final rows = await db.query(
      'users',
      where: businessId != null ? 'business_id = ? AND is_active = 1' : 'is_active = 1',
      whereArgs: businessId != null ? [businessId] : null,
    );
    for (final row in rows) {
      final user = AppUser.fromMap(row);
      if (user.pinHash.isNotEmpty &&
          SecurityUtils.verifySecret(cleanPin, user.pinHash)) {
        return user;
      }
    }
    return null;
  }

  Future<void> updateStaffPin({
    required int businessId,
    required int userId,
    required String newPin,
  }) async {
    final cleanPin = newPin.trim();
    final db = await _db;
    final existingStaff = await getStaffForBusiness(businessId);
    for (final u in existingStaff) {
      if (u.id != userId &&
          u.isActive &&
          u.pinHash.isNotEmpty &&
          SecurityUtils.verifySecret(cleanPin, u.pinHash)) {
        throw StateError('Another active staff member already uses this PIN.');
      }
    }
    await db.update(
      'users',
      {'pin_hash': SecurityUtils.hashSecret(cleanPin)},
      where: 'id = ? AND business_id = ?',
      whereArgs: [userId, businessId],
    );
  }

  Future<AppUser?> getUserById(int id) async {
    final db = await _db;
    final rows = await db.query('users', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return AppUser.fromMap(rows.first);
  }

  Future<List<Business>> getAllBusinesses() async {
    final db = await _db;
    final rows = await db.query('businesses', orderBy: 'created_at DESC');
    return rows.map(Business.fromMap).toList();
  }

  Future<Business?> getBusinessById(int id) async {
    final db = await _db;
    final rows = await db.query('businesses', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return Business.fromMap(rows.first);
  }

  Future<Business> updateBusiness(Business business) async {
    final db = await _db;
    await db.update(
      'businesses',
      business.toMap(),
      where: 'id = ?',
      whereArgs: [business.id],
    );
    return business;
  }

  // ===========================================================================
  // STAFF / USER MANAGEMENT (Business-Scoped)
  // ===========================================================================

  Future<List<AppUser>> getStaffForBusiness(int businessId) async {
    final db = await _db;
    final rows = await db.query(
      'users',
      where: 'business_id = ?',
      whereArgs: [businessId],
      orderBy: 'role ASC, name ASC',
    );
    return rows.map(AppUser.fromMap).toList();
  }

  Future<AppUser> createStaffMember({
    required int businessId,
    required String name,
    required String mobile,
    String email = '',
    String password = '',
    required String pin,
    required UserRole role,
  }) async {
    final db = await _db;
    // Prevent duplicate PIN within the same business
    final existingStaff = await getStaffForBusiness(businessId);
    for (final u in existingStaff) {
      if (u.isActive && u.pinHash.isNotEmpty && SecurityUtils.verifySecret(pin, u.pinHash)) {
        throw StateError('Another active staff member already uses this PIN.');
      }
    }
    final staff = AppUser(
      businessId: businessId,
      name: name.trim(),
      mobile: mobile.trim(),
      email: email.trim().toLowerCase(),
      passwordHash: password.isNotEmpty ? SecurityUtils.hashSecret(password) : '',
      pinHash: SecurityUtils.hashSecret(pin),
      role: role,
      isActive: true,
      createdAt: DateTime.now(),
    );
    final id = await db.insert('users', staff.toMap());
    return staff.copyWith(id: id);
  }

  Future<void> toggleStaffActive(int businessId, int userId, bool isActive) async {
    final db = await _db;
    await db.update(
      'users',
      {'is_active': isActive ? 1 : 0},
      where: 'id = ? AND business_id = ? AND role != ?',
      whereArgs: [userId, businessId, UserRole.owner.value],
    );
  }

  // ===========================================================================
  // CATEGORIES (Business-Scoped, Dynamic)
  // ===========================================================================

  Future<List<CategoryModel>> getCategories(int businessId, {bool activeOnly = false}) async {
    final db = await _db;
    final rows = await db.query(
      'categories',
      where: activeOnly ? 'business_id = ? AND is_active = 1' : 'business_id = ?',
      whereArgs: [businessId],
      orderBy: 'sort_order ASC, name ASC',
    );
    return rows.map(CategoryModel.fromMap).toList();
  }

  Future<CategoryModel> createCategory(CategoryModel category) async {
    final db = await _db;
    final id = await db.insert('categories', category.toMap());
    return category.copyWith(id: id);
  }

  Future<CategoryModel> updateCategory(CategoryModel category) async {
    final db = await _db;
    await db.update(
      'categories',
      category.toMap(),
      where: 'id = ? AND business_id = ?',
      whereArgs: [category.id, category.businessId],
    );
    return category;
  }

  /// Prevents destructive deletion if items or historical orders reference this category.
  Future<DeleteOutcome> deleteOrDeactivateCategory(int businessId, int categoryId) async {
    final db = await _db;
    final itemsCount = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM items WHERE business_id = ? AND category_id = ?',
            [businessId, categoryId],
          ),
        ) ??
        0;

    if (itemsCount > 0) {
      await db.update(
        'categories',
        {'is_active': 0},
        where: 'id = ? AND business_id = ?',
        whereArgs: [categoryId, businessId],
      );
      return const DeleteOutcome(
        hardDeleted: false,
        message: 'Category has linked items, so it was deactivated to preserve history.',
      );
    }

    await db.delete(
      'categories',
      where: 'id = ? AND business_id = ?',
      whereArgs: [categoryId, businessId],
    );
    return const DeleteOutcome(
      hardDeleted: true,
      message: 'Category deleted.',
    );
  }

  // ===========================================================================
  // ITEMS (Business-Scoped, Dynamic)
  // ===========================================================================

  Future<List<PosItem>> getItems(
    int businessId, {
    int? categoryId,
    bool activeOnly = false,
    String searchQuery = '',
  }) async {
    final db = await _db;
    final whereParts = <String>['business_id = ?'];
    final args = <Object?>[businessId];

    if (categoryId != null) {
      whereParts.add('category_id = ?');
      args.add(categoryId);
    }
    if (activeOnly) {
      whereParts.add('is_active = 1');
    }
    if (searchQuery.trim().isNotEmpty) {
      final q = '%${searchQuery.trim().toLowerCase()}%';
      whereParts.add('(LOWER(name) LIKE ? OR LOWER(sku_barcode) LIKE ?)');
      args.addAll([q, q]);
    }

    final rows = await db.query(
      'items',
      where: whereParts.join(' AND '),
      whereArgs: args,
      orderBy: 'name ASC',
    );
    return rows.map(PosItem.fromMap).toList();
  }

  Future<PosItem> createItem(PosItem item) async {
    final db = await _db;
    if (item.skuBarcode.trim().isNotEmpty) {
      final dup = await db.query(
        'items',
        where: 'business_id = ? AND LOWER(sku_barcode) = ?',
        whereArgs: [item.businessId, item.skuBarcode.trim().toLowerCase()],
        limit: 1,
      );
      if (dup.isNotEmpty) {
        throw StateError('SKU / Barcode "${item.skuBarcode}" is already used by another product.');
      }
    }
    final id = await db.insert('items', item.toMap());
    return item.copyWith(id: id);
  }

  Future<PosItem> updateItem(PosItem item) async {
    final db = await _db;
    if (item.skuBarcode.trim().isNotEmpty) {
      final dup = await db.query(
        'items',
        where: 'business_id = ? AND LOWER(sku_barcode) = ? AND id != ?',
        whereArgs: [item.businessId, item.skuBarcode.trim().toLowerCase(), item.id],
        limit: 1,
      );
      if (dup.isNotEmpty) {
        throw StateError('SKU / Barcode "${item.skuBarcode}" is already used by another product.');
      }
    }
    await db.update(
      'items',
      item.toMap(),
      where: 'id = ? AND business_id = ?',
      whereArgs: [item.id, item.businessId],
    );
    return item;
  }

  Future<DeleteOutcome> deleteOrDeactivateItem(int businessId, int itemId) async {
    final db = await _db;
    final usedCount = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM order_items WHERE item_id = ?',
            [itemId],
          ),
        ) ??
        0;

    if (usedCount > 0) {
      await db.update(
        'items',
        {'is_active': 0},
        where: 'id = ? AND business_id = ?',
        whereArgs: [itemId, businessId],
      );
      return const DeleteOutcome(
        hardDeleted: false,
        message: 'Item appears in past sales, so it was deactivated to protect order history.',
      );
    }

    await db.delete(
      'items',
      where: 'id = ? AND business_id = ?',
      whereArgs: [itemId, businessId],
    );
    return const DeleteOutcome(hardDeleted: true, message: 'Item deleted.');
  }

  /// Optional helper invoked ONLY when the user explicitly clicks "Load Sample Catalogue".
  Future<void> seedSampleCatalogueForBusiness(Business business) async {
    final existing = await getCategories(business.id!);
    if (existing.isNotEmpty) return;

    final now = DateTime.now();
    final tax = business.defaultTaxRate;

    if (business.businessType == BusinessType.restaurant ||
        business.businessType == BusinessType.cafe) {
      final food = await createCategory(CategoryModel(
        businessId: business.id!,
        name: 'Food',
        description: 'Freshly prepared dishes',
        colorValue: 0xFFE67E22,
        iconName: 'restaurant',
        sortOrder: 1,
        createdAt: now,
      ));
      final drinks = await createCategory(CategoryModel(
        businessId: business.id!,
        name: 'Drinks',
        description: 'Hot & cold beverages',
        colorValue: 0xFF00B894,
        iconName: 'local_cafe',
        sortOrder: 2,
        createdAt: now,
      ));
      final sides = await createCategory(CategoryModel(
        businessId: business.id!,
        name: 'Sides & Desserts',
        description: 'Extras and sweet treats',
        colorValue: 0xFF8E44AD,
        iconName: 'bakery_dining',
        sortOrder: 3,
        createdAt: now,
      ));

      final samples = [
        PosItem(businessId: business.id!, categoryId: food.id!, name: 'Classic Burger', skuBarcode: 'FD-001', sellingPrice: 8.50, taxRate: tax, colorValue: 0xFFE67E22, createdAt: now),
        PosItem(businessId: business.id!, categoryId: food.id!, name: 'Margherita Pizza', skuBarcode: 'FD-002', sellingPrice: 11.00, taxRate: tax, colorValue: 0xFFD35400, createdAt: now),
        PosItem(businessId: business.id!, categoryId: food.id!, name: 'Club Sandwich', skuBarcode: 'FD-003', sellingPrice: 6.75, taxRate: tax, colorValue: 0xFFE67E22, createdAt: now),
        PosItem(businessId: business.id!, categoryId: drinks.id!, name: 'Fresh Orange Juice', skuBarcode: 'DR-001', sellingPrice: 3.50, taxRate: tax, colorValue: 0xFF00B894, createdAt: now),
        PosItem(businessId: business.id!, categoryId: drinks.id!, name: 'Flat White Coffee', skuBarcode: 'DR-002', sellingPrice: 3.20, taxRate: tax, colorValue: 0xFF0984E3, createdAt: now),
        PosItem(businessId: business.id!, categoryId: drinks.id!, name: 'English Breakfast Tea', skuBarcode: 'DR-003', sellingPrice: 2.50, taxRate: tax, colorValue: 0xFF00B894, createdAt: now),
        PosItem(businessId: business.id!, categoryId: sides.id!, name: 'Seasoned Fries', skuBarcode: 'SD-001', sellingPrice: 3.00, taxRate: tax, colorValue: 0xFF8E44AD, createdAt: now),
        PosItem(businessId: business.id!, categoryId: sides.id!, name: 'Chocolate Brownie', skuBarcode: 'SD-002', sellingPrice: 4.25, taxRate: tax, colorValue: 0xFF6C5CE7, createdAt: now),
      ];
      for (final item in samples) {
        await createItem(item);
      }
    } else if (business.businessType == BusinessType.grocery) {
      final staples = await createCategory(CategoryModel(
        businessId: business.id!,
        name: 'Grocery Staples',
        description: 'Everyday essentials',
        colorValue: 0xFF00B894,
        iconName: 'shopping_basket',
        sortOrder: 1,
        createdAt: now,
      ));
      final drinks = await createCategory(CategoryModel(
        businessId: business.id!,
        name: 'Beverages',
        description: 'Juices, milk & soft drinks',
        colorValue: 0xFF0984E3,
        iconName: 'local_drink',
        sortOrder: 2,
        createdAt: now,
      ));

      final samples = [
        PosItem(businessId: business.id!, categoryId: staples.id!, name: 'Basmati Rice 2kg', skuBarcode: 'GR-101', sellingPrice: 4.99, taxRate: tax, stockQuantity: 40, colorValue: 0xFF00B894, createdAt: now),
        PosItem(businessId: business.id!, categoryId: staples.id!, name: 'Granulated Sugar 1kg', skuBarcode: 'GR-102', sellingPrice: 1.45, taxRate: tax, stockQuantity: 55, colorValue: 0xFF00B894, createdAt: now),
        PosItem(businessId: business.id!, categoryId: staples.id!, name: 'Sunflower Oil 1L', skuBarcode: 'GR-103', sellingPrice: 2.80, taxRate: tax, stockQuantity: 30, colorValue: 0xFF00B894, createdAt: now),
        PosItem(businessId: business.id!, categoryId: drinks.id!, name: 'Whole Milk 2L', skuBarcode: 'BV-201', sellingPrice: 1.65, taxRate: tax, stockQuantity: 24, colorValue: 0xFF0984E3, createdAt: now),
        PosItem(businessId: business.id!, categoryId: drinks.id!, name: 'Apple Juice 1L', skuBarcode: 'BV-202', sellingPrice: 1.95, taxRate: tax, stockQuantity: 18, colorValue: 0xFF0984E3, createdAt: now),
      ];
      for (final item in samples) {
        await createItem(item);
      }
    } else {
      final accessories = await createCategory(CategoryModel(
        businessId: business.id!,
        name: 'Accessories',
        description: 'Everyday retail accessories',
        colorValue: 0xFF2341A8,
        iconName: 'shopping_bag',
        sortOrder: 1,
        createdAt: now,
      ));
      final essentials = await createCategory(CategoryModel(
        businessId: business.id!,
        name: 'Essentials',
        description: 'Popular store products',
        colorValue: 0xFF6C5CE7,
        iconName: 'storefront',
        sortOrder: 2,
        createdAt: now,
      ));

      final samples = [
        PosItem(businessId: business.id!, categoryId: accessories.id!, name: 'Leather Belt', skuBarcode: 'AC-001', sellingPrice: 19.99, taxRate: tax, stockQuantity: 15, colorValue: 0xFF2341A8, createdAt: now),
        PosItem(businessId: business.id!, categoryId: accessories.id!, name: 'Classic Watch', skuBarcode: 'AC-002', sellingPrice: 49.00, taxRate: tax, stockQuantity: 10, colorValue: 0xFF2341A8, createdAt: now),
        PosItem(businessId: business.id!, categoryId: accessories.id!, name: 'Canvas Tote Bag', skuBarcode: 'AC-003', sellingPrice: 14.50, taxRate: tax, stockQuantity: 25, colorValue: 0xFF2341A8, createdAt: now),
        PosItem(businessId: business.id!, categoryId: essentials.id!, name: 'Gift Card Box', skuBarcode: 'ES-001', sellingPrice: 5.00, taxRate: tax, stockQuantity: 50, colorValue: 0xFF6C5CE7, createdAt: now),
      ];
      for (final item in samples) {
        await createItem(item);
      }
    }
  }

  // ===========================================================================
  // ORDERS, PAYMENTS, SPLIT ALLOCATIONS & OFFLINE SYNC QUEUE
  // ===========================================================================

  Future<String> _generateNextOrderNumber(Transaction txn, int businessId) async {
    final count = Sqflite.firstIntValue(
          await txn.rawQuery(
            'SELECT COUNT(*) FROM orders WHERE business_id = ?',
            [businessId],
          ),
        ) ??
        0;
    final seq = (count + 1).toString().padLeft(4, '0');
    return 'ORD-$seq';
  }

  /// Atomically persists a completed sale (Order + OrderItems + Payment + PaymentAllocations
  /// + Stock decrements + Offline SyncQueue entry). Enforces idempotency via [idempotencyKey].
  Future<OrderRecord> createCompletedOrder({
    required int businessId,
    required AppUser cashier,
    required List<CartLine> cartLines,
    required double orderDiscountAmount,
    required PaymentMethodType paymentMethod,
    required double amountTendered,
    required double changeDue,
    required String idempotencyKey,
    required List<PaymentAllocation> allocations,
    String? providerRef,
    String tableNumber = '',
    String notes = '',
    bool kotPrinted = false,
  }) async {
    if (cartLines.isEmpty) {
      throw StateError('Cannot create an order with an empty cart.');
    }

    final db = await _db;

    // Prevent duplicate payment/order submission using idempotency key
    final existingPay = await db.query(
      'payments',
      where: 'idempotency_key = ? AND business_id = ?',
      whereArgs: [idempotencyKey, businessId],
      limit: 1,
    );
    if (existingPay.isNotEmpty) {
      final existingOrderId = existingPay.first['order_id'] as int;
      final existingOrder = await getOrderDetail(businessId, existingOrderId);
      if (existingOrder != null) return existingOrder;
    }

    // Calculate consistent subtotal, discounts, tax and grand total
    final rawSubtotal = cartLines.fold<double>(0.0, (sum, l) => sum + l.grossAmount);
    final itemDiscounts =
        cartLines.fold<double>(0.0, (sum, l) => sum + l.itemDiscountAmount);
    final afterItemDiscount = (rawSubtotal - itemDiscounts).clamp(0.0, double.infinity);
    final safeOrderDiscount = orderDiscountAmount.clamp(0.0, afterItemDiscount);
    final totalDiscounts = itemDiscounts + safeOrderDiscount;

    // Distribute order-level discount proportionally before tax
    final orderDiscountRatio =
        afterItemDiscount > 0 ? (safeOrderDiscount / afterItemDiscount) : 0.0;

    final orderItems = <OrderItemRecord>[];
    double taxTotal = 0.0;
    double grandTotal = 0.0;

    for (final line in cartLines) {
      final lineNetAfterOrderDisc =
          line.netBeforeTax * (1.0 - orderDiscountRatio);
      final lineTax = lineNetAfterOrderDisc * (line.item.taxRate / 100.0);
      final lineTotal = lineNetAfterOrderDisc + lineTax;
      taxTotal += lineTax;
      grandTotal += lineTotal;

      orderItems.add(OrderItemRecord(
        itemId: line.item.id,
        itemNameSnapshot: line.item.name,
        unitPriceSnapshot: line.item.sellingPrice,
        taxRateSnapshot: line.item.taxRate,
        quantity: line.quantity,
        itemDiscount: line.itemDiscountAmount,
        lineTax: lineTax,
        lineTotal: lineTotal,
        notes: line.specialInstructions,
      ));
    }

    // Round totals to 2 decimal places
    final roundedSubtotal = double.parse(rawSubtotal.toStringAsFixed(2));
    final roundedDiscounts = double.parse(totalDiscounts.toStringAsFixed(2));
    final roundedTax = double.parse(taxTotal.toStringAsFixed(2));
    final roundedGrand = double.parse(grandTotal.toStringAsFixed(2));

    // Validate split/payment allocations cover the grand total
    final allocatedSum = allocations.fold<double>(0.0, (s, a) => s + a.amount);
    if ((allocatedSum - roundedGrand).abs() > 0.02) {
      throw StateError(
        'Payment allocations (${allocatedSum.toStringAsFixed(2)}) do not match order total (${roundedGrand.toStringAsFixed(2)}).',
      );
    }

    final now = DateTime.now();
    final clientUuid = _uuid.v4();
    final txRef = 'TXN-${now.millisecondsSinceEpoch}-${clientUuid.substring(0, 6).toUpperCase()}';

    return db.transaction((txn) async {
      final orderNumber = await _generateNextOrderNumber(txn, businessId);
      final receiptNumber = 'RCP-${orderNumber.substring(4)}';

      final order = OrderRecord(
        clientUuid: clientUuid,
        businessId: businessId,
        orderNumber: orderNumber,
        receiptNumber: receiptNumber,
        cashierId: cashier.id,
        cashierName: cashier.name,
        tableNumber: tableNumber.trim(),
        subtotal: roundedSubtotal,
        discountTotal: roundedDiscounts,
        taxTotal: roundedTax,
        grandTotal: roundedGrand,
        paymentMethod: paymentMethod,
        paymentStatus: 'paid',
        orderStatus: 'completed',
        kotPrinted: kotPrinted,
        syncStatus: 'pending',
        notes: notes.trim(),
        createdAt: now,
      );

      final orderId = await txn.insert('orders', order.toMap());

      final savedItems = <OrderItemRecord>[];
      for (final itemRec in orderItems) {
        final itemRowId = await txn.insert('order_items', itemRec.toMap(orderId));
        savedItems.add(OrderItemRecord(
          id: itemRowId,
          orderId: orderId,
          itemId: itemRec.itemId,
          itemNameSnapshot: itemRec.itemNameSnapshot,
          unitPriceSnapshot: itemRec.unitPriceSnapshot,
          taxRateSnapshot: itemRec.taxRateSnapshot,
          quantity: itemRec.quantity,
          itemDiscount: itemRec.itemDiscount,
          lineTax: itemRec.lineTax,
          lineTotal: itemRec.lineTotal,
          notes: itemRec.notes,
        ));

        // Decrement tracked stock if stock_quantity is not null
        if (itemRec.itemId != null) {
          await txn.rawUpdate(
            '''
            UPDATE items
            SET stock_quantity = CASE
              WHEN stock_quantity IS NULL THEN NULL
              WHEN stock_quantity - ? < 0 THEN 0
              ELSE stock_quantity - ?
            END
            WHERE id = ? AND business_id = ?
            ''',
            [itemRec.quantity, itemRec.quantity, itemRec.itemId, businessId],
          );
        }
      }

      final payment = PaymentRecord(
        orderId: orderId,
        businessId: businessId,
        transactionRef: txRef,
        idempotencyKey: idempotencyKey,
        paymentMethod: paymentMethod,
        totalAmount: roundedGrand,
        amountTendered: double.parse(amountTendered.toStringAsFixed(2)),
        changeDue: double.parse(changeDue.toStringAsFixed(2)),
        status: 'verified',
        providerRef: providerRef,
        createdAt: now,
      );
      final paymentId = await txn.insert('payments', payment.toMap(orderId));

      final savedAllocations = <PaymentAllocation>[];
      for (final alloc in allocations) {
        final allocId = await txn.insert(
          'payment_allocations',
          alloc.toMap(paymentId, orderId),
        );
        savedAllocations.add(PaymentAllocation(
          id: allocId,
          paymentId: paymentId,
          orderId: orderId,
          tenderType: alloc.tenderType,
          amount: alloc.amount,
          status: alloc.status,
          providerRef: alloc.providerRef,
          createdAt: alloc.createdAt,
        ));
      }

      // Queue for offline synchronization
      final payload = jsonEncode({
        'client_uuid': clientUuid,
        'order_number': orderNumber,
        'receipt_number': receiptNumber,
        'grand_total': roundedGrand,
        'payment_method': paymentMethod.value,
        'transaction_ref': txRef,
        'items_count': savedItems.length,
      });
      await txn.insert('sync_queue', {
        'business_id': businessId,
        'entity_type': 'order',
        'entity_id': orderId,
        'client_uuid': clientUuid,
        'payload_json': payload,
        'status': 'pending',
        'retry_count': 0,
        'created_at': now.toIso8601String(),
      });

      return OrderRecord(
        id: orderId,
        clientUuid: clientUuid,
        businessId: businessId,
        orderNumber: orderNumber,
        receiptNumber: receiptNumber,
        cashierId: cashier.id,
        cashierName: cashier.name,
        tableNumber: tableNumber.trim(),
        subtotal: roundedSubtotal,
        discountTotal: roundedDiscounts,
        taxTotal: roundedTax,
        grandTotal: roundedGrand,
        paymentMethod: paymentMethod,
        paymentStatus: 'paid',
        orderStatus: 'completed',
        kotPrinted: kotPrinted,
        syncStatus: 'pending',
        notes: notes.trim(),
        createdAt: now,
        items: savedItems,
        payment: PaymentRecord(
          id: paymentId,
          orderId: orderId,
          businessId: businessId,
          transactionRef: txRef,
          idempotencyKey: idempotencyKey,
          paymentMethod: paymentMethod,
          totalAmount: roundedGrand,
          amountTendered: payment.amountTendered,
          changeDue: payment.changeDue,
          status: 'verified',
          providerRef: providerRef,
          createdAt: now,
          allocations: savedAllocations,
        ),
      );
    });
  }

  Future<void> markKotPrinted(int businessId, int orderId) async {
    final db = await _db;
    await db.update(
      'orders',
      {'kot_printed': 1},
      where: 'id = ? AND business_id = ?',
      whereArgs: [orderId, businessId],
    );
  }

  Future<void> refundOrder(int businessId, int orderId, int? userId) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.update(
        'orders',
        {'order_status': 'refunded', 'payment_status': 'refunded'},
        where: 'id = ? AND business_id = ?',
        whereArgs: [orderId, businessId],
      );
      await txn.update(
        'payments',
        {'status': 'refunded'},
        where: 'order_id = ? AND business_id = ?',
        whereArgs: [orderId, businessId],
      );
      await txn.insert('audit_logs', {
        'business_id': businessId,
        'user_id': userId,
        'action': 'ORDER_REFUNDED',
        'details': 'Refunded order #$orderId',
        'created_at': DateTime.now().toIso8601String(),
      });
    });
  }

  Future<OrderRecord?> getOrderDetail(int businessId, int orderId) async {
    final db = await _db;
    final rows = await db.query(
      'orders',
      where: 'id = ? AND business_id = ?',
      whereArgs: [orderId, businessId],
      limit: 1,
    );
    if (rows.isEmpty) return null;

    final itemRows = await db.query(
      'order_items',
      where: 'order_id = ?',
      whereArgs: [orderId],
    );
    final payRows = await db.query(
      'payments',
      where: 'order_id = ? AND business_id = ?',
      whereArgs: [orderId, businessId],
      limit: 1,
    );

    PaymentRecord? payment;
    if (payRows.isNotEmpty) {
      final payId = payRows.first['id'] as int;
      final allocRows = await db.query(
        'payment_allocations',
        where: 'payment_id = ?',
        whereArgs: [payId],
      );
      payment = PaymentRecord.fromMap(
        payRows.first,
        allocations: allocRows.map(PaymentAllocation.fromMap).toList(),
      );
    }

    return OrderRecord.fromMap(
      rows.first,
      items: itemRows.map(OrderItemRecord.fromMap).toList(),
      payment: payment,
    );
  }

  Future<List<OrderRecord>> getSalesHistory(
    int businessId, {
    DateTime? startDate,
    DateTime? endDate,
    PaymentMethodType? paymentMethod,
    String? status,
    String searchQuery = '',
  }) async {
    final db = await _db;
    final whereParts = <String>['business_id = ?'];
    final args = <Object?>[businessId];

    if (startDate != null) {
      whereParts.add('created_at >= ?');
      args.add(startDate.toIso8601String());
    }
    if (endDate != null) {
      whereParts.add('created_at <= ?');
      args.add(endDate.toIso8601String());
    }
    if (paymentMethod != null) {
      whereParts.add('payment_method = ?');
      args.add(paymentMethod.value);
    }
    if (status != null && status.isNotEmpty && status != 'all') {
      whereParts.add('order_status = ?');
      args.add(status);
    }
    if (searchQuery.trim().isNotEmpty) {
      final q = '%${searchQuery.trim().toLowerCase()}%';
      whereParts.add(
        '(LOWER(order_number) LIKE ? OR LOWER(receipt_number) LIKE ? OR LOWER(cashier_name) LIKE ?)',
      );
      args.addAll([q, q, q]);
    }

    final rows = await db.query(
      'orders',
      where: whereParts.join(' AND '),
      whereArgs: args,
      orderBy: 'created_at DESC',
    );

    final results = <OrderRecord>[];
    for (final row in rows) {
      final oid = row['id'] as int;
      final itemRows = await db.query(
        'order_items',
        where: 'order_id = ?',
        whereArgs: [oid],
      );
      results.add(OrderRecord.fromMap(
        row,
        items: itemRows.map(OrderItemRecord.fromMap).toList(),
      ));
    }
    return results;
  }

  // ===========================================================================
  // REPORTS (Business-Scoped Aggregations)
  // ===========================================================================

  Future<ReportSummary> getReportSummary(
    int businessId, {
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    final db = await _db;
    final dateFilter = StringBuffer('business_id = ?');
    final args = <Object?>[businessId];
    if (startDate != null) {
      dateFilter.write(' AND created_at >= ?');
      args.add(startDate.toIso8601String());
    }
    if (endDate != null) {
      dateFilter.write(' AND created_at <= ?');
      args.add(endDate.toIso8601String());
    }

    final orders = await db.query(
      'orders',
      where: dateFilter.toString(),
      whereArgs: args,
    );

    double grossSales = 0;
    double totalDiscounts = 0;
    double netSales = 0;
    double taxCollected = 0;
    int completedOrders = 0;
    int refundedOrders = 0;
    double splitOrderTotal = 0;
    int splitOrderCount = 0;
    final completedOrderIds = <int>[];
    final cashierMap = <String, _CashierAgg>{};

    for (final o in orders) {
      final status = o['order_status'] as String;
      if (status == 'refunded') {
        refundedOrders++;
        continue;
      }
      if (status != 'completed') continue;

      completedOrders++;
      final oid = o['id'] as int;
      completedOrderIds.add(oid);
      final sub = (o['subtotal'] as num).toDouble();
      final disc = (o['discount_total'] as num).toDouble();
      final tax = (o['tax_total'] as num).toDouble();
      final grand = (o['grand_total'] as num).toDouble();
      final method = o['payment_method'] as String;
      final cashierName = (o['cashier_name'] as String?) ?? 'Cashier';

      grossSales += sub;
      totalDiscounts += disc;
      taxCollected += tax;
      netSales += grand;

      if (method == 'split') {
        splitOrderCount++;
        splitOrderTotal += grand;
      }

      final agg = cashierMap.putIfAbsent(cashierName, () => _CashierAgg());
      agg.count++;
      agg.total += grand;
    }

    double cashTotal = 0;
    double cardTotal = 0;
    final topItems = <ItemSalesSummary>[];

    if (completedOrderIds.isNotEmpty) {
      final placeholders = List.filled(completedOrderIds.length, '?').join(',');

      final allocRows = await db.rawQuery(
        '''
        SELECT tender_type, SUM(amount) as total
        FROM payment_allocations
        WHERE order_id IN ($placeholders) AND status = 'verified'
        GROUP BY tender_type
        ''',
        completedOrderIds,
      );
      for (final r in allocRows) {
        final type = r['tender_type'] as String;
        final total = (r['total'] as num?)?.toDouble() ?? 0.0;
        if (type == 'cash') cashTotal += total;
        if (type == 'card') cardTotal += total;
      }

      final itemRows = await db.rawQuery(
        '''
        SELECT item_name_snapshot, SUM(quantity) as qty, SUM(line_total) as rev
        FROM order_items
        WHERE order_id IN ($placeholders)
        GROUP BY item_name_snapshot
        ORDER BY rev DESC
        LIMIT 15
        ''',
        completedOrderIds,
      );
      for (final r in itemRows) {
        topItems.add(ItemSalesSummary(
          itemName: r['item_name_snapshot'] as String,
          quantitySold: (r['qty'] as num?)?.toInt() ?? 0,
          revenue: (r['rev'] as num?)?.toDouble() ?? 0.0,
        ));
      }
    }

    final cashierSales = cashierMap.entries
        .map((e) => CashierSalesSummary(
              cashierName: e.key,
              orderCount: e.value.count,
              totalSales: e.value.total,
            ))
        .toList()
      ..sort((a, b) => b.totalSales.compareTo(a.totalSales));

    return ReportSummary(
      grossSales: grossSales,
      totalDiscounts: totalDiscounts,
      netSales: netSales,
      taxCollected: taxCollected,
      completedOrders: completedOrders,
      refundedOrders: refundedOrders,
      cashTotal: cashTotal,
      cardTotal: cardTotal,
      splitOrderTotal: splitOrderTotal,
      splitOrderCount: splitOrderCount,
      topItems: topItems,
      cashierSales: cashierSales,
    );
  }

  // ===========================================================================
  // PRINTERS & OFFLINE SYNC QUEUE
  // ===========================================================================

  Future<List<PrinterConfig>> getPrinters(int businessId) async {
    final db = await _db;
    final rows = await db.query(
      'printers',
      where: 'business_id = ?',
      whereArgs: [businessId],
      orderBy: 'is_default DESC, name ASC',
    );
    return rows.map(PrinterConfig.fromMap).toList();
  }

  Future<PrinterConfig> savePrinter(PrinterConfig printer) async {
    final db = await _db;
    return db.transaction((txn) async {
      if (printer.isDefault) {
        await txn.update(
          'printers',
          {'is_default': 0},
          where: 'business_id = ?',
          whereArgs: [printer.businessId],
        );
      }
      if (printer.id == null) {
        final id = await txn.insert('printers', printer.toMap());
        return PrinterConfig(
          id: id,
          businessId: printer.businessId,
          name: printer.name,
          printerType: printer.printerType,
          role: printer.role,
          address: printer.address,
          paperWidthMm: printer.paperWidthMm,
          isDefault: printer.isDefault,
          isActive: printer.isActive,
        );
      } else {
        await txn.update(
          'printers',
          printer.toMap(),
          where: 'id = ? AND business_id = ?',
          whereArgs: [printer.id, printer.businessId],
        );
        return printer;
      }
    });
  }

  Future<void> deletePrinter(int businessId, int printerId) async {
    final db = await _db;
    await db.delete(
      'printers',
      where: 'id = ? AND business_id = ?',
      whereArgs: [printerId, businessId],
    );
  }

  Future<List<SyncQueueItem>> getSyncQueue(int businessId) async {
    final db = await _db;
    final rows = await db.query(
      'sync_queue',
      where: 'business_id = ?',
      whereArgs: [businessId],
      orderBy: 'created_at DESC',
    );
    return rows.map(SyncQueueItem.fromMap).toList();
  }

  Future<int> getPendingSyncCount(int businessId) async {
    final db = await _db;
    return Sqflite.firstIntValue(
          await db.rawQuery(
            "SELECT COUNT(*) FROM sync_queue WHERE business_id = ? AND status = 'pending'",
            [businessId],
          ),
        ) ??
        0;
  }

  /// Marks pending queue entries and corresponding orders as synced (simulating backend /sync upload).
  Future<int> markPendingQueueSynced(int businessId) async {
    final db = await _db;
    return db.transaction((txn) async {
      final pending = await txn.query(
        'sync_queue',
        where: "business_id = ? AND status = 'pending'",
        whereArgs: [businessId],
      );
      if (pending.isEmpty) return 0;

      for (final row in pending) {
        await txn.update(
          'sync_queue',
          {'status': 'synced'},
          where: 'id = ?',
          whereArgs: [row['id']],
        );
        if (row['entity_type'] == 'order') {
          await txn.update(
            'orders',
            {'sync_status': 'synced'},
            where: 'id = ? AND business_id = ?',
            whereArgs: [row['entity_id'], businessId],
          );
        }
      }
      return pending.length;
    });
  }
}

class _CashierAgg {
  int count = 0;
  double total = 0;
}
