import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class DatabaseHelper {
  static const String _dbName = 'simple_pos.db';
  static const int _dbVersion = 4;

  static DatabaseHelper? _instance;
  Database? _db;
  final String? customPath;

  DatabaseHelper._({this.customPath});

  factory DatabaseHelper() {
    _instance ??= DatabaseHelper._();
    return _instance!;
  }

  /// Creates an isolated instance (e.g. using inMemoryDatabasePath for tests).
  factory DatabaseHelper.forTest([String path = inMemoryDatabasePath]) {
    return DatabaseHelper._(customPath: path);
  }

  static bool _ffiInitialized = false;

  static void ensureInitialized() {
    if (!_ffiInitialized &&
        !kIsWeb &&
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      _ffiInitialized = true;
    }
  }

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    ensureInitialized();
    final dbPath = customPath ?? p.join(await getDatabasesPath(), _dbName);
    _db = await openDatabase(
      dbPath,
      version: _dbVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
    return _db!;
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      try {
        await db.execute(
          'ALTER TABLE items ADD COLUMN selling_price_includes_tax INTEGER NOT NULL DEFAULT 0',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE items ADD COLUMN cost_price_includes_tax INTEGER NOT NULL DEFAULT 0',
        );
      } catch (_) {}
    }
    if (oldVersion < 3) {
      try {
        await db.execute(
          "ALTER TABLE businesses ADD COLUMN timezone TEXT NOT NULL DEFAULT 'Europe/London'",
        );
      } catch (_) {}
      try {
        await db.execute(
          "ALTER TABLE businesses ADD COLUMN vat_number TEXT NOT NULL DEFAULT ''",
        );
      } catch (_) {}
    }
    if (oldVersion < 4) {
      try {
        await db.execute(
          'ALTER TABLE businesses ADD COLUMN tips_enabled INTEGER NOT NULL DEFAULT 0',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE businesses ADD COLUMN default_discount_type TEXT',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE businesses ADD COLUMN default_discount_value REAL NOT NULL DEFAULT 0.0',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE orders ADD COLUMN tip_amount REAL NOT NULL DEFAULT 0.0',
        );
      } catch (_) {}
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE businesses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        business_type TEXT NOT NULL,
        address TEXT NOT NULL DEFAULT '',
        country TEXT NOT NULL DEFAULT 'United Kingdom',
        currency_code TEXT NOT NULL DEFAULT 'GBP',
        currency_symbol TEXT NOT NULL DEFAULT '£',
        timezone TEXT NOT NULL DEFAULT 'Europe/London',
        vat_number TEXT NOT NULL DEFAULT '',
        default_tax_rate REAL NOT NULL DEFAULT 0.0,
        tips_enabled INTEGER NOT NULL DEFAULT 0,
        default_discount_type TEXT,
        default_discount_value REAL NOT NULL DEFAULT 0.0,
        kot_enabled INTEGER NOT NULL DEFAULT 0,
        kot_before_payment INTEGER NOT NULL DEFAULT 0,
        cash_enabled INTEGER NOT NULL DEFAULT 1,
        card_enabled INTEGER NOT NULL DEFAULT 1,
        split_enabled INTEGER NOT NULL DEFAULT 1,
        receipt_header TEXT NOT NULL DEFAULT '',
        receipt_footer TEXT NOT NULL DEFAULT 'Thank you for your business!',
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        business_id INTEGER NOT NULL,
        name TEXT NOT NULL,
        mobile TEXT NOT NULL,
        email TEXT NOT NULL DEFAULT '',
        password_hash TEXT NOT NULL DEFAULT '',
        pin_hash TEXT NOT NULL DEFAULT '',
        role TEXT NOT NULL DEFAULT 'cashier',
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_users_business ON users(business_id)',
    );
    await db.execute(
      'CREATE INDEX idx_users_mobile ON users(mobile)',
    );
    await db.execute(
      'CREATE INDEX idx_users_email ON users(email)',
    );

    await db.execute('''
      CREATE TABLE categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        business_id INTEGER NOT NULL,
        name TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        color_value INTEGER NOT NULL DEFAULT 4280500648,
        icon_name TEXT NOT NULL DEFAULT 'category',
        sort_order INTEGER NOT NULL DEFAULT 0,
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_categories_business ON categories(business_id)',
    );

    await db.execute('''
      CREATE TABLE items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        business_id INTEGER NOT NULL,
        category_id INTEGER NOT NULL,
        name TEXT NOT NULL,
        sku_barcode TEXT NOT NULL DEFAULT '',
        selling_price REAL NOT NULL,
        cost_price REAL,
        tax_rate REAL NOT NULL DEFAULT 0.0,
        selling_price_includes_tax INTEGER NOT NULL DEFAULT 0,
        cost_price_includes_tax INTEGER NOT NULL DEFAULT 0,
        stock_quantity INTEGER,
        image_path TEXT,
        color_value INTEGER NOT NULL DEFAULT 4279905119,
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE CASCADE,
        FOREIGN KEY (category_id) REFERENCES categories(id) ON DELETE RESTRICT
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_items_business ON items(business_id)',
    );
    await db.execute(
      'CREATE INDEX idx_items_category ON items(category_id)',
    );

    await db.execute('''
      CREATE TABLE orders (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        client_uuid TEXT NOT NULL UNIQUE,
        business_id INTEGER NOT NULL,
        order_number TEXT NOT NULL,
        receipt_number TEXT NOT NULL,
        cashier_id INTEGER,
        cashier_name TEXT NOT NULL,
        table_number TEXT NOT NULL DEFAULT '',
        subtotal REAL NOT NULL,
        discount_total REAL NOT NULL DEFAULT 0.0,
        tax_total REAL NOT NULL DEFAULT 0.0,
        tip_amount REAL NOT NULL DEFAULT 0.0,
        grand_total REAL NOT NULL,
        payment_method TEXT NOT NULL,
        payment_status TEXT NOT NULL,
        order_status TEXT NOT NULL,
        kot_printed INTEGER NOT NULL DEFAULT 0,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        notes TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_orders_business_date ON orders(business_id, created_at)',
    );

    await db.execute('''
      CREATE TABLE order_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        order_id INTEGER NOT NULL,
        item_id INTEGER,
        item_name_snapshot TEXT NOT NULL,
        unit_price_snapshot REAL NOT NULL,
        tax_rate_snapshot REAL NOT NULL,
        quantity INTEGER NOT NULL,
        item_discount REAL NOT NULL DEFAULT 0.0,
        line_tax REAL NOT NULL DEFAULT 0.0,
        line_total REAL NOT NULL,
        notes TEXT NOT NULL DEFAULT '',
        FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_order_items_order ON order_items(order_id)',
    );

    await db.execute('''
      CREATE TABLE payments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        order_id INTEGER NOT NULL,
        business_id INTEGER NOT NULL,
        transaction_ref TEXT NOT NULL UNIQUE,
        idempotency_key TEXT NOT NULL UNIQUE,
        payment_method TEXT NOT NULL,
        total_amount REAL NOT NULL,
        amount_tendered REAL NOT NULL,
        change_due REAL NOT NULL DEFAULT 0.0,
        status TEXT NOT NULL,
        provider_ref TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE CASCADE,
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_payments_order ON payments(order_id)',
    );

    await db.execute('''
      CREATE TABLE payment_allocations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        payment_id INTEGER NOT NULL,
        order_id INTEGER NOT NULL,
        tender_type TEXT NOT NULL,
        amount REAL NOT NULL,
        status TEXT NOT NULL,
        provider_ref TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY (payment_id) REFERENCES payments(id) ON DELETE CASCADE,
        FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_allocations_payment ON payment_allocations(payment_id)',
    );

    await db.execute('''
      CREATE TABLE printers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        business_id INTEGER NOT NULL,
        name TEXT NOT NULL,
        printer_type TEXT NOT NULL,
        role TEXT NOT NULL DEFAULT 'both',
        address TEXT NOT NULL DEFAULT '',
        paper_width_mm INTEGER NOT NULL DEFAULT 58,
        is_default INTEGER NOT NULL DEFAULT 0,
        is_active INTEGER NOT NULL DEFAULT 1,
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE sync_queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        business_id INTEGER NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id INTEGER NOT NULL,
        client_uuid TEXT NOT NULL UNIQUE,
        payload_json TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        retry_count INTEGER NOT NULL DEFAULT 0,
        last_error TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY (business_id) REFERENCES businesses(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE audit_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        business_id INTEGER NOT NULL,
        user_id INTEGER,
        action TEXT NOT NULL,
        details TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL
      )
    ''');
  }

  Future<void> close() async {
    if (_db != null && _db!.isOpen) {
      await _db!.close();
      _db = null;
    }
  }
}
