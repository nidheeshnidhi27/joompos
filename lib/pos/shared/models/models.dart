import 'package:flutter/material.dart';

enum BusinessType {
  restaurant('restaurant', 'Restaurant / Takeaway', true),
  cafe('cafe', 'Cafe / Bakery', true),
  retail('retail', 'Retail Shop', false),
  grocery('grocery', 'Grocery / Mini-Mart', false),
  other('other', 'General Business', false);

  const BusinessType(this.value, this.label, this.defaultKotEnabled);
  final String value;
  final String label;
  final bool defaultKotEnabled;

  static BusinessType fromString(String value) {
    return BusinessType.values.firstWhere(
      (e) => e.value == value,
      orElse: () => BusinessType.other,
    );
  }
}

enum UserRole {
  owner('owner', 'Owner'),
  admin('admin', 'Admin / Manager'),
  cashier('cashier', 'Cashier');

  const UserRole(this.value, this.label);
  final String value;
  final String label;

  bool get canManageBusiness => this == UserRole.owner || this == UserRole.admin;
  bool get canManageCatalog => this == UserRole.owner || this == UserRole.admin;
  bool get canManageStaff => this == UserRole.owner;
  bool get canRefund => this == UserRole.owner || this == UserRole.admin;

  static UserRole fromString(String value) {
    return UserRole.values.firstWhere(
      (e) => e.value == value,
      orElse: () => UserRole.cashier,
    );
  }
}

enum PaymentMethodType {
  cash('cash', 'Cash'),
  card('card', 'Card (JOOPAY)'),
  split('split', 'Split');

  const PaymentMethodType(this.value, this.label);
  final String value;
  final String label;

  static PaymentMethodType fromString(String value) {
    return PaymentMethodType.values.firstWhere(
      (e) => e.value == value,
      orElse: () => PaymentMethodType.cash,
    );
  }
}

enum DiscountType {
  percent('percent', '%'),
  fixed('fixed', 'Flat');

  const DiscountType(this.value, this.label);
  final String value;
  final String label;
}

class CurrencyOption {
  final String code;
  final String symbol;
  final String name;
  const CurrencyOption(this.code, this.symbol, this.name);

  static const List<CurrencyOption> defaults = [
    CurrencyOption('GBP', '£', 'Pound (£)'),
    CurrencyOption('USD', '\$', 'Dollar (\$)'),
    CurrencyOption('EUR', '€', 'Euro (€)'),
    CurrencyOption('INR', '₹', 'Rupees (₹)'),
    CurrencyOption('AED', 'AED ', 'Dirham (AED)'),
  ];

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is CurrencyOption && other.code == code);

  @override
  int get hashCode => code.hashCode;
}

class Business {
  final int? id;
  final String name;
  final BusinessType businessType;
  final String address;
  final String country;
  final String currencyCode;
  final String currencySymbol;
  final String timezone;
  final String vatNumber;
  final double defaultTaxRate;
  final bool tipsEnabled;
  final String? defaultDiscountType; // 'fixed' | 'percent' | null
  final double defaultDiscountValue;
  final bool kotEnabled;
  final bool kotBeforePayment;
  final bool cashEnabled;
  final bool cardEnabled;
  final bool splitEnabled;
  final String receiptHeader;
  final String receiptFooter;
  final DateTime createdAt;

  const Business({
    this.id,
    required this.name,
    required this.businessType,
    this.address = '',
    this.country = 'United Kingdom',
    this.currencyCode = 'GBP',
    this.currencySymbol = '£',
    this.timezone = 'Europe/London',
    this.vatNumber = '',
    this.defaultTaxRate = 0.0,
    this.tipsEnabled = false,
    this.defaultDiscountType,
    this.defaultDiscountValue = 0.0,
    this.kotEnabled = false,
    this.kotBeforePayment = false,
    this.cashEnabled = true,
    this.cardEnabled = true,
    this.splitEnabled = true,
    this.receiptHeader = '',
    this.receiptFooter = 'Thank you for your business!',
    required this.createdAt,
  });

  Business copyWith({
    int? id,
    String? name,
    BusinessType? businessType,
    String? address,
    String? country,
    String? currencyCode,
    String? currencySymbol,
    String? timezone,
    String? vatNumber,
    double? defaultTaxRate,
    bool? tipsEnabled,
    String? defaultDiscountType,
    bool clearDefaultDiscountType = false,
    double? defaultDiscountValue,
    bool? kotEnabled,
    bool? kotBeforePayment,
    bool? cashEnabled,
    bool? cardEnabled,
    bool? splitEnabled,
    String? receiptHeader,
    String? receiptFooter,
    DateTime? createdAt,
  }) {
    return Business(
      id: id ?? this.id,
      name: name ?? this.name,
      businessType: businessType ?? this.businessType,
      address: address ?? this.address,
      country: country ?? this.country,
      currencyCode: currencyCode ?? this.currencyCode,
      currencySymbol: currencySymbol ?? this.currencySymbol,
      timezone: timezone ?? this.timezone,
      vatNumber: vatNumber ?? this.vatNumber,
      defaultTaxRate: defaultTaxRate ?? this.defaultTaxRate,
      tipsEnabled: tipsEnabled ?? this.tipsEnabled,
      defaultDiscountType: clearDefaultDiscountType
          ? null
          : (defaultDiscountType ?? this.defaultDiscountType),
      defaultDiscountValue: defaultDiscountValue ?? this.defaultDiscountValue,
      kotEnabled: kotEnabled ?? this.kotEnabled,
      kotBeforePayment: kotBeforePayment ?? this.kotBeforePayment,
      cashEnabled: cashEnabled ?? this.cashEnabled,
      cardEnabled: cardEnabled ?? this.cardEnabled,
      splitEnabled: splitEnabled ?? this.splitEnabled,
      receiptHeader: receiptHeader ?? this.receiptHeader,
      receiptFooter: receiptFooter ?? this.receiptFooter,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'name': name,
        'business_type': businessType.value,
        'address': address,
        'country': country,
        'currency_code': currencyCode,
        'currency_symbol': currencySymbol,
        'timezone': timezone,
        'vat_number': vatNumber,
        'default_tax_rate': defaultTaxRate,
        'tips_enabled': tipsEnabled ? 1 : 0,
        'default_discount_type': defaultDiscountType,
        'default_discount_value': defaultDiscountValue,
        'kot_enabled': kotEnabled ? 1 : 0,
        'kot_before_payment': kotBeforePayment ? 1 : 0,
        'cash_enabled': cashEnabled ? 1 : 0,
        'card_enabled': cardEnabled ? 1 : 0,
        'split_enabled': splitEnabled ? 1 : 0,
        'receipt_header': receiptHeader,
        'receipt_footer': receiptFooter,
        'created_at': createdAt.toIso8601String(),
      };

  factory Business.fromMap(Map<String, dynamic> map) => Business(
        id: map['id'] as int?,
        name: map['name'] as String,
        businessType: BusinessType.fromString(map['business_type'] as String),
        address: (map['address'] as String?) ?? '',
        country: (map['country'] as String?) ?? 'United Kingdom',
        currencyCode: (map['currency_code'] as String?) ?? 'GBP',
        currencySymbol: (map['currency_symbol'] as String?) ?? '£',
        timezone: (map['timezone'] as String?) ?? 'Europe/London',
        vatNumber: (map['vat_number'] as String?) ?? '',
        defaultTaxRate: (map['default_tax_rate'] as num?)?.toDouble() ?? 0.0,
        tipsEnabled: (map['tips_enabled'] as int? ?? 0) == 1,
        defaultDiscountType: map['default_discount_type'] as String?,
        defaultDiscountValue:
            (map['default_discount_value'] as num?)?.toDouble() ?? 0.0,
        kotEnabled: (map['kot_enabled'] as int? ?? 0) == 1,
        kotBeforePayment: (map['kot_before_payment'] as int? ?? 0) == 1,
        cashEnabled: (map['cash_enabled'] as int? ?? 1) == 1,
        cardEnabled: (map['card_enabled'] as int? ?? 1) == 1,
        splitEnabled: (map['split_enabled'] as int? ?? 1) == 1,
        receiptHeader: (map['receipt_header'] as String?) ?? '',
        receiptFooter:
            (map['receipt_footer'] as String?) ?? 'Thank you for your business!',
        createdAt: DateTime.parse(map['created_at'] as String),
      );
}

class AppUser {
  final int? id;
  final int businessId;
  final String name;
  final String mobile;
  final String email;
  final String passwordHash;
  final String pinHash;
  final UserRole role;
  final bool isActive;
  final DateTime createdAt;

  const AppUser({
    this.id,
    required this.businessId,
    required this.name,
    required this.mobile,
    required this.email,
    required this.passwordHash,
    required this.pinHash,
    required this.role,
    this.isActive = true,
    required this.createdAt,
  });

  AppUser copyWith({
    int? id,
    int? businessId,
    String? name,
    String? mobile,
    String? email,
    String? passwordHash,
    String? pinHash,
    UserRole? role,
    bool? isActive,
    DateTime? createdAt,
  }) {
    return AppUser(
      id: id ?? this.id,
      businessId: businessId ?? this.businessId,
      name: name ?? this.name,
      mobile: mobile ?? this.mobile,
      email: email ?? this.email,
      passwordHash: passwordHash ?? this.passwordHash,
      pinHash: pinHash ?? this.pinHash,
      role: role ?? this.role,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'business_id': businessId,
        'name': name,
        'mobile': mobile,
        'email': email,
        'password_hash': passwordHash,
        'pin_hash': pinHash,
        'role': role.value,
        'is_active': isActive ? 1 : 0,
        'created_at': createdAt.toIso8601String(),
      };

  factory AppUser.fromMap(Map<String, dynamic> map) => AppUser(
        id: map['id'] as int?,
        businessId: map['business_id'] as int,
        name: map['name'] as String,
        mobile: (map['mobile'] as String?) ?? '',
        email: (map['email'] as String?) ?? '',
        passwordHash: (map['password_hash'] as String?) ?? '',
        pinHash: (map['pin_hash'] as String?) ?? '',
        role: UserRole.fromString(map['role'] as String),
        isActive: (map['is_active'] as int? ?? 1) == 1,
        createdAt: DateTime.parse(map['created_at'] as String),
      );
}

class CategoryModel {
  final int? id;
  final int businessId;
  final String name;
  final String description;
  final int colorValue;
  final String iconName;
  final int sortOrder;
  final bool isActive;
  final DateTime createdAt;

  const CategoryModel({
    this.id,
    required this.businessId,
    required this.name,
    this.description = '',
    this.colorValue = 0xFF2341A8,
    this.iconName = 'category',
    this.sortOrder = 0,
    this.isActive = true,
    required this.createdAt,
  });

  Color get color => Color(colorValue);

  CategoryModel copyWith({
    int? id,
    int? businessId,
    String? name,
    String? description,
    int? colorValue,
    String? iconName,
    int? sortOrder,
    bool? isActive,
    DateTime? createdAt,
  }) {
    return CategoryModel(
      id: id ?? this.id,
      businessId: businessId ?? this.businessId,
      name: name ?? this.name,
      description: description ?? this.description,
      colorValue: colorValue ?? this.colorValue,
      iconName: iconName ?? this.iconName,
      sortOrder: sortOrder ?? this.sortOrder,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'business_id': businessId,
        'name': name,
        'description': description,
        'color_value': colorValue,
        'icon_name': iconName,
        'sort_order': sortOrder,
        'is_active': isActive ? 1 : 0,
        'created_at': createdAt.toIso8601String(),
      };

  factory CategoryModel.fromMap(Map<String, dynamic> map) => CategoryModel(
        id: map['id'] as int?,
        businessId: map['business_id'] as int,
        name: map['name'] as String,
        description: (map['description'] as String?) ?? '',
        colorValue: (map['color_value'] as int?) ?? 0xFF2341A8,
        iconName: (map['icon_name'] as String?) ?? 'category',
        sortOrder: (map['sort_order'] as int?) ?? 0,
        isActive: (map['is_active'] as int? ?? 1) == 1,
        createdAt: DateTime.parse(map['created_at'] as String),
      );
}

class PosItem {
  final int? id;
  final int businessId;
  final int categoryId;
  final String name;
  final String skuBarcode;
  final double sellingPrice;
  final double? costPrice;
  final double taxRate;
  final bool sellingPriceIncludesTax;
  final bool costPriceIncludesTax;
  final int? stockQuantity;
  final String? imagePath;
  final int colorValue;
  final bool isActive;
  final DateTime createdAt;

  const PosItem({
    this.id,
    required this.businessId,
    required this.categoryId,
    required this.name,
    this.skuBarcode = '',
    required this.sellingPrice,
    this.costPrice,
    this.taxRate = 0.0,
    this.sellingPriceIncludesTax = false,
    this.costPriceIncludesTax = false,
    this.stockQuantity,
    this.imagePath,
    this.colorValue = 0xFF1A2B5F,
    this.isActive = true,
    required this.createdAt,
  });

  PosItem copyWith({
    int? id,
    int? businessId,
    int? categoryId,
    String? name,
    String? skuBarcode,
    double? sellingPrice,
    double? costPrice,
    bool clearCostPrice = false,
    double? taxRate,
    bool? sellingPriceIncludesTax,
    bool? costPriceIncludesTax,
    int? stockQuantity,
    bool clearStockQuantity = false,
    String? imagePath,
    bool clearImagePath = false,
    int? colorValue,
    bool? isActive,
    DateTime? createdAt,
  }) {
    return PosItem(
      id: id ?? this.id,
      businessId: businessId ?? this.businessId,
      categoryId: categoryId ?? this.categoryId,
      name: name ?? this.name,
      skuBarcode: skuBarcode ?? this.skuBarcode,
      sellingPrice: sellingPrice ?? this.sellingPrice,
      costPrice: clearCostPrice ? null : (costPrice ?? this.costPrice),
      taxRate: taxRate ?? this.taxRate,
      sellingPriceIncludesTax:
          sellingPriceIncludesTax ?? this.sellingPriceIncludesTax,
      costPriceIncludesTax: costPriceIncludesTax ?? this.costPriceIncludesTax,
      stockQuantity:
          clearStockQuantity ? null : (stockQuantity ?? this.stockQuantity),
      imagePath: clearImagePath ? null : (imagePath ?? this.imagePath),
      colorValue: colorValue ?? this.colorValue,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'business_id': businessId,
        'category_id': categoryId,
        'name': name,
        'sku_barcode': skuBarcode,
        'selling_price': sellingPrice,
        'cost_price': costPrice,
        'tax_rate': taxRate,
        'selling_price_includes_tax': sellingPriceIncludesTax ? 1 : 0,
        'cost_price_includes_tax': costPriceIncludesTax ? 1 : 0,
        'stock_quantity': stockQuantity,
        'image_path': imagePath,
        'color_value': colorValue,
        'is_active': isActive ? 1 : 0,
        'created_at': createdAt.toIso8601String(),
      };

  factory PosItem.fromMap(Map<String, dynamic> map) => PosItem(
        id: map['id'] as int?,
        businessId: map['business_id'] as int,
        categoryId: map['category_id'] as int,
        name: map['name'] as String,
        skuBarcode: (map['sku_barcode'] as String?) ?? '',
        sellingPrice: (map['selling_price'] as num).toDouble(),
        costPrice: (map['cost_price'] as num?)?.toDouble(),
        taxRate: (map['tax_rate'] as num?)?.toDouble() ?? 0.0,
        sellingPriceIncludesTax:
            (map['selling_price_includes_tax'] as int? ?? 0) == 1,
        costPriceIncludesTax:
            (map['cost_price_includes_tax'] as int? ?? 0) == 1,
        stockQuantity: map['stock_quantity'] as int?,
        imagePath: map['image_path'] as String?,
        colorValue: (map['color_value'] as int?) ?? 0xFF1A2B5F,
        isActive: (map['is_active'] as int? ?? 1) == 1,
        createdAt: DateTime.parse(map['created_at'] as String),
      );
}

class CartLine {
  final PosItem item;
  final int quantity;
  final double discountValue;
  final DiscountType discountType;
  final String specialInstructions;

  const CartLine({
    required this.item,
    this.quantity = 1,
    this.discountValue = 0.0,
    this.discountType = DiscountType.fixed,
    this.specialInstructions = '',
  });

  double get grossAmount => item.sellingPrice * quantity;

  double get itemDiscountAmount {
    if (discountValue <= 0) return 0.0;
    final raw = discountType == DiscountType.percent
        ? grossAmount * (discountValue.clamp(0, 100) / 100.0)
        : discountValue;
    return raw.clamp(0.0, grossAmount);
  }

  double get netBeforeTax => (grossAmount - itemDiscountAmount).clamp(0.0, double.infinity);

  double get taxAmount => netBeforeTax * (item.taxRate / 100.0);

  double get lineTotal => netBeforeTax + taxAmount;

  CartLine copyWith({
    PosItem? item,
    int? quantity,
    double? discountValue,
    DiscountType? discountType,
    String? specialInstructions,
  }) {
    return CartLine(
      item: item ?? this.item,
      quantity: quantity ?? this.quantity,
      discountValue: discountValue ?? this.discountValue,
      discountType: discountType ?? this.discountType,
      specialInstructions: specialInstructions ?? this.specialInstructions,
    );
  }
}

class OrderItemRecord {
  final int? id;
  final int? orderId;
  final int? itemId;
  final String itemNameSnapshot;
  final double unitPriceSnapshot;
  final double taxRateSnapshot;
  final int quantity;
  final double itemDiscount;
  final double lineTax;
  final double lineTotal;
  final String notes;

  const OrderItemRecord({
    this.id,
    this.orderId,
    this.itemId,
    required this.itemNameSnapshot,
    required this.unitPriceSnapshot,
    required this.taxRateSnapshot,
    required this.quantity,
    required this.itemDiscount,
    required this.lineTax,
    required this.lineTotal,
    this.notes = '',
  });

  Map<String, dynamic> toMap(int parentOrderId) => {
        if (id != null) 'id': id,
        'order_id': parentOrderId,
        'item_id': itemId,
        'item_name_snapshot': itemNameSnapshot,
        'unit_price_snapshot': unitPriceSnapshot,
        'tax_rate_snapshot': taxRateSnapshot,
        'quantity': quantity,
        'item_discount': itemDiscount,
        'line_tax': lineTax,
        'line_total': lineTotal,
        'notes': notes,
      };

  factory OrderItemRecord.fromMap(Map<String, dynamic> map) => OrderItemRecord(
        id: map['id'] as int?,
        orderId: map['order_id'] as int?,
        itemId: map['item_id'] as int?,
        itemNameSnapshot: map['item_name_snapshot'] as String,
        unitPriceSnapshot: (map['unit_price_snapshot'] as num).toDouble(),
        taxRateSnapshot: (map['tax_rate_snapshot'] as num).toDouble(),
        quantity: map['quantity'] as int,
        itemDiscount: (map['item_discount'] as num).toDouble(),
        lineTax: (map['line_tax'] as num).toDouble(),
        lineTotal: (map['line_total'] as num).toDouble(),
        notes: (map['notes'] as String?) ?? '',
      );
}

class PaymentAllocation {
  final int? id;
  final int? paymentId;
  final int? orderId;
  final String tenderType; // 'cash' or 'card'
  final double amount;
  final String status; // 'verified', 'failed', 'cancelled'
  final String? providerRef;
  final DateTime createdAt;

  const PaymentAllocation({
    this.id,
    this.paymentId,
    this.orderId,
    required this.tenderType,
    required this.amount,
    this.status = 'verified',
    this.providerRef,
    required this.createdAt,
  });

  Map<String, dynamic> toMap(int parentPaymentId, int parentOrderId) => {
        if (id != null) 'id': id,
        'payment_id': parentPaymentId,
        'order_id': parentOrderId,
        'tender_type': tenderType,
        'amount': amount,
        'status': status,
        'provider_ref': providerRef,
        'created_at': createdAt.toIso8601String(),
      };

  factory PaymentAllocation.fromMap(Map<String, dynamic> map) =>
      PaymentAllocation(
        id: map['id'] as int?,
        paymentId: map['payment_id'] as int?,
        orderId: map['order_id'] as int?,
        tenderType: map['tender_type'] as String,
        amount: (map['amount'] as num).toDouble(),
        status: map['status'] as String,
        providerRef: map['provider_ref'] as String?,
        createdAt: DateTime.parse(map['created_at'] as String),
      );
}

class PaymentRecord {
  final int? id;
  final int? orderId;
  final int businessId;
  final String transactionRef;
  final String idempotencyKey;
  final PaymentMethodType paymentMethod;
  final double totalAmount;
  final double amountTendered;
  final double changeDue;
  final String status; // 'verified', 'failed', 'cancelled', 'refunded'
  final String? providerRef;
  final DateTime createdAt;
  final List<PaymentAllocation> allocations;

  const PaymentRecord({
    this.id,
    this.orderId,
    required this.businessId,
    required this.transactionRef,
    required this.idempotencyKey,
    required this.paymentMethod,
    required this.totalAmount,
    required this.amountTendered,
    required this.changeDue,
    required this.status,
    this.providerRef,
    required this.createdAt,
    this.allocations = const [],
  });

  Map<String, dynamic> toMap(int parentOrderId) => {
        if (id != null) 'id': id,
        'order_id': parentOrderId,
        'business_id': businessId,
        'transaction_ref': transactionRef,
        'idempotency_key': idempotencyKey,
        'payment_method': paymentMethod.value,
        'total_amount': totalAmount,
        'amount_tendered': amountTendered,
        'change_due': changeDue,
        'status': status,
        'provider_ref': providerRef,
        'created_at': createdAt.toIso8601String(),
      };

  factory PaymentRecord.fromMap(
    Map<String, dynamic> map, {
    List<PaymentAllocation> allocations = const [],
  }) =>
      PaymentRecord(
        id: map['id'] as int?,
        orderId: map['order_id'] as int?,
        businessId: map['business_id'] as int,
        transactionRef: map['transaction_ref'] as String,
        idempotencyKey: map['idempotency_key'] as String,
        paymentMethod:
            PaymentMethodType.fromString(map['payment_method'] as String),
        totalAmount: (map['total_amount'] as num).toDouble(),
        amountTendered: (map['amount_tendered'] as num).toDouble(),
        changeDue: (map['change_due'] as num).toDouble(),
        status: map['status'] as String,
        providerRef: map['provider_ref'] as String?,
        createdAt: DateTime.parse(map['created_at'] as String),
        allocations: allocations,
      );
}

class OrderRecord {
  final int? id;
  final String clientUuid;
  final int businessId;
  final String orderNumber;
  final String receiptNumber;
  final int? cashierId;
  final String cashierName;
  final String tableNumber;
  final double subtotal;
  final double discountTotal;
  final double taxTotal;
  final double tipAmount;
  final double grandTotal;
  final PaymentMethodType paymentMethod;
  final String paymentStatus; // 'paid', 'pending', 'failed', 'refunded'
  final String orderStatus; // 'completed', 'held', 'cancelled', 'refunded'
  final bool kotPrinted;
  final String syncStatus; // 'pending', 'synced', 'failed'
  final String notes;
  final DateTime createdAt;
  final List<OrderItemRecord> items;
  final PaymentRecord? payment;

  const OrderRecord({
    this.id,
    required this.clientUuid,
    required this.businessId,
    required this.orderNumber,
    required this.receiptNumber,
    this.cashierId,
    required this.cashierName,
    this.tableNumber = '',
    required this.subtotal,
    required this.discountTotal,
    required this.taxTotal,
    this.tipAmount = 0.0,
    required this.grandTotal,
    required this.paymentMethod,
    required this.paymentStatus,
    required this.orderStatus,
    this.kotPrinted = false,
    this.syncStatus = 'pending',
    this.notes = '',
    required this.createdAt,
    this.items = const [],
    this.payment,
  });

  OrderRecord copyWith({
    int? id,
    String? clientUuid,
    int? businessId,
    String? orderNumber,
    String? receiptNumber,
    int? cashierId,
    String? cashierName,
    String? tableNumber,
    double? subtotal,
    double? discountTotal,
    double? taxTotal,
    double? tipAmount,
    double? grandTotal,
    PaymentMethodType? paymentMethod,
    String? paymentStatus,
    String? orderStatus,
    bool? kotPrinted,
    String? syncStatus,
    String? notes,
    DateTime? createdAt,
    List<OrderItemRecord>? items,
    PaymentRecord? payment,
  }) {
    return OrderRecord(
      id: id ?? this.id,
      clientUuid: clientUuid ?? this.clientUuid,
      businessId: businessId ?? this.businessId,
      orderNumber: orderNumber ?? this.orderNumber,
      receiptNumber: receiptNumber ?? this.receiptNumber,
      cashierId: cashierId ?? this.cashierId,
      cashierName: cashierName ?? this.cashierName,
      tableNumber: tableNumber ?? this.tableNumber,
      subtotal: subtotal ?? this.subtotal,
      discountTotal: discountTotal ?? this.discountTotal,
      taxTotal: taxTotal ?? this.taxTotal,
      tipAmount: tipAmount ?? this.tipAmount,
      grandTotal: grandTotal ?? this.grandTotal,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      orderStatus: orderStatus ?? this.orderStatus,
      kotPrinted: kotPrinted ?? this.kotPrinted,
      syncStatus: syncStatus ?? this.syncStatus,
      notes: notes ?? this.notes,
      createdAt: createdAt ?? this.createdAt,
      items: items ?? this.items,
      payment: payment ?? this.payment,
    );
  }

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'client_uuid': clientUuid,
        'business_id': businessId,
        'order_number': orderNumber,
        'receipt_number': receiptNumber,
        'cashier_id': cashierId,
        'cashier_name': cashierName,
        'table_number': tableNumber,
        'subtotal': subtotal,
        'discount_total': discountTotal,
        'tax_total': taxTotal,
        'tip_amount': tipAmount,
        'grand_total': grandTotal,
        'payment_method': paymentMethod.value,
        'payment_status': paymentStatus,
        'order_status': orderStatus,
        'kot_printed': kotPrinted ? 1 : 0,
        'sync_status': syncStatus,
        'notes': notes,
        'created_at': createdAt.toIso8601String(),
      };

  factory OrderRecord.fromMap(
    Map<String, dynamic> map, {
    List<OrderItemRecord> items = const [],
    PaymentRecord? payment,
  }) =>
      OrderRecord(
        id: map['id'] as int?,
        clientUuid: map['client_uuid'] as String,
        businessId: map['business_id'] as int,
        orderNumber: map['order_number'] as String,
        receiptNumber: map['receipt_number'] as String,
        cashierId: map['cashier_id'] as int?,
        cashierName: (map['cashier_name'] as String?) ?? 'Cashier',
        tableNumber: (map['table_number'] as String?) ?? '',
        subtotal: (map['subtotal'] as num).toDouble(),
        discountTotal: (map['discount_total'] as num).toDouble(),
        taxTotal: (map['tax_total'] as num).toDouble(),
        tipAmount: (map['tip_amount'] as num?)?.toDouble() ?? 0.0,
        grandTotal: (map['grand_total'] as num).toDouble(),
        paymentMethod:
            PaymentMethodType.fromString(map['payment_method'] as String),
        paymentStatus: map['payment_status'] as String,
        orderStatus: map['order_status'] as String,
        kotPrinted: (map['kot_printed'] as int? ?? 0) == 1,
        syncStatus: (map['sync_status'] as String?) ?? 'pending',
        notes: (map['notes'] as String?) ?? '',
        createdAt: DateTime.parse(map['created_at'] as String),
        items: items,
        payment: payment,
      );
}

class PrinterConfig {
  final int? id;
  final int businessId;
  final String name;
  final String printerType; // 'sunmi_builtin', 'pax_builtin', 'lan', 'usb', 'bluetooth'
  final String role; // 'receipt', 'kot', 'both'
  final String address;
  final int paperWidthMm; // 58 or 80
  final bool isDefault;
  final bool isActive;

  const PrinterConfig({
    this.id,
    required this.businessId,
    required this.name,
    required this.printerType,
    this.role = 'both',
    this.address = '',
    this.paperWidthMm = 58,
    this.isDefault = false,
    this.isActive = true,
  });

  int get lineWidth => paperWidthMm >= 80 ? 48 : 32;

  String get displayTypeLabel => switch (printerType) {
        'sunmi_builtin' => 'Sunmi Built-in',
        'pax_builtin' => 'PAX Built-in',
        'lan' => 'Wi-Fi / LAN ESC-POS',
        'usb' => 'USB Thermal',
        'bluetooth' => 'Bluetooth',
        _ => printerType.toUpperCase(),
      };

  PrinterConfig copyWith({
    int? id,
    int? businessId,
    String? name,
    String? printerType,
    String? role,
    String? address,
    int? paperWidthMm,
    bool? isDefault,
    bool? isActive,
  }) {
    return PrinterConfig(
      id: id ?? this.id,
      businessId: businessId ?? this.businessId,
      name: name ?? this.name,
      printerType: printerType ?? this.printerType,
      role: role ?? this.role,
      address: address ?? this.address,
      paperWidthMm: paperWidthMm ?? this.paperWidthMm,
      isDefault: isDefault ?? this.isDefault,
      isActive: isActive ?? this.isActive,
    );
  }

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'business_id': businessId,
        'name': name,
        'printer_type': printerType,
        'role': role,
        'address': address,
        'paper_width_mm': paperWidthMm,
        'is_default': isDefault ? 1 : 0,
        'is_active': isActive ? 1 : 0,
      };

  factory PrinterConfig.fromMap(Map<String, dynamic> map) => PrinterConfig(
        id: map['id'] as int?,
        businessId: map['business_id'] as int,
        name: map['name'] as String,
        printerType: map['printer_type'] as String,
        role: (map['role'] as String?) ?? 'both',
        address: (map['address'] as String?) ?? '',
        paperWidthMm: (map['paper_width_mm'] as int?) ?? 58,
        isDefault: (map['is_default'] as int? ?? 0) == 1,
        isActive: (map['is_active'] as int? ?? 1) == 1,
      );
}

class SyncQueueItem {
  final int? id;
  final int businessId;
  final String entityType;
  final int entityId;
  final String clientUuid;
  final String payloadJson;
  final String status; // 'pending', 'synced', 'failed'
  final int retryCount;
  final String? lastError;
  final DateTime createdAt;

  const SyncQueueItem({
    this.id,
    required this.businessId,
    required this.entityType,
    required this.entityId,
    required this.clientUuid,
    required this.payloadJson,
    this.status = 'pending',
    this.retryCount = 0,
    this.lastError,
    required this.createdAt,
  });

  factory SyncQueueItem.fromMap(Map<String, dynamic> map) => SyncQueueItem(
        id: map['id'] as int?,
        businessId: map['business_id'] as int,
        entityType: map['entity_type'] as String,
        entityId: map['entity_id'] as int,
        clientUuid: map['client_uuid'] as String,
        payloadJson: map['payload_json'] as String,
        status: map['status'] as String,
        retryCount: (map['retry_count'] as int?) ?? 0,
        lastError: map['last_error'] as String?,
        createdAt: DateTime.parse(map['created_at'] as String),
      );
}

class ItemSalesSummary {
  final String itemName;
  final int quantitySold;
  final double revenue;

  const ItemSalesSummary({
    required this.itemName,
    required this.quantitySold,
    required this.revenue,
  });
}

class CashierSalesSummary {
  final String cashierName;
  final int orderCount;
  final double totalSales;

  const CashierSalesSummary({
    required this.cashierName,
    required this.orderCount,
    required this.totalSales,
  });
}

class ReportSummary {
  final double grossSales;
  final double totalDiscounts;
  final double netSales;
  final double taxCollected;
  final int completedOrders;
  final int refundedOrders;
  final double cashTotal;
  final double cardTotal;
  final double splitOrderTotal;
  final int splitOrderCount;
  final List<ItemSalesSummary> topItems;
  final List<CashierSalesSummary> cashierSales;

  const ReportSummary({
    required this.grossSales,
    required this.totalDiscounts,
    required this.netSales,
    required this.taxCollected,
    required this.completedOrders,
    required this.refundedOrders,
    required this.cashTotal,
    required this.cardTotal,
    required this.splitOrderTotal,
    required this.splitOrderCount,
    required this.topItems,
    required this.cashierSales,
  });
}
