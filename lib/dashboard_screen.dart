import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'services/ryft_service.dart';
import 'login_screen.dart';
import 'screens/register_screen.dart';
import 'main.dart';

class Category {
  final int id;
  final String name;
  Category({required this.id, required this.name});
  factory Category.fromJson(Map<String, dynamic> j) =>
      Category(id: j['id'] as int, name: j['name'] as String);
}

class Product {
  final int id;
  final String name;
  final String? barcode;
  final String? price;
  final int? categoryId;
  Product({
    required this.id,
    required this.name,
    this.barcode,
    this.price,
    this.categoryId,
  });
  factory Product.fromJson(Map<String, dynamic> j) => Product(
    id: j['id'] as int,
    name: j['name'] as String,
    barcode: j['barcode'] as String?,
    price: j['price']?.toString(),
    categoryId: j['category_id'] as int?,
  );
}

class CartItem {
  final int id;
  final String name;
  final String? price;
  int quantity;
  CartItem({
    required this.id,
    required this.name,
    this.price,
    this.quantity = 1,
  });
  double get unitPrice => double.tryParse(price ?? '') ?? 0.0;
  Map<String, dynamic> toHoldJson() => {
    'id': id,
    'quantity': quantity,
    'price': unitPrice,
  };
}

class PaymentMethod {
  final int id;
  final String name;
  PaymentMethod({required this.id, required this.name});
  factory PaymentMethod.fromJson(Map<String, dynamic> j) =>
      PaymentMethod(id: j['id'] as int, name: j['name'] as String);
}

class DashboardScreen extends StatefulWidget {
  final String token;
  final String? email;
  const DashboardScreen({Key? key, required this.token, this.email})
    : super(key: key);

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  List<Category> _categories = [];
  List<Product> _allProducts = [];
  List<Product> _visibleProducts = [];
  final List<CartItem> _cart = [];
  int? _selectedCategoryId;
  bool _loading = true;
  String? _error;
  bool _registerOpen = false;
  List<PaymentMethod> _paymentMethods = [];
  int? _selectedPaymentMethodId;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    bool hadCache = await _loadCache();
    setState(() {
      _loading = !hadCache;
      _error = null;
    });
    try {
      await _fetchCategories();
      await _fetchAllProducts();
      _applyCategoryFilter();
      await _fetchRegisterStatus();
      await _fetchPaymentMethods();
      if (!_registerOpen) {
        if (mounted) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => RegisterScreen(token: widget.token),
            ),
          );
        }
      }
    } catch (e) {
      setState(() {
        _error = 'Failed to load data.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  Map<String, String> get _headers => {
    'Authorization': 'Bearer ${widget.token}',
    'Accept': 'application/json',
  };

  Future<bool> _loadCache() async {
    final prefs = await SharedPreferences.getInstance();
    final catJson = prefs.getString('cache_categories');
    final prodJson = prefs.getString('cache_products');
    List<Category> cats = [];
    List<Product> prods = [];
    if (catJson != null && catJson.isNotEmpty) {
      final list = (jsonDecode(catJson) as List)
          .map((e) => Category.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      cats = list;
    }
    if (prodJson != null && prodJson.isNotEmpty) {
      final list = (jsonDecode(prodJson) as List)
          .map((e) => Product.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      prods = list;
    }
    if (cats.isNotEmpty && prods.isNotEmpty) {
      setState(() {
        _categories = cats;
        _allProducts = prods;
        if (_categories.isNotEmpty) {
          _selectedCategoryId = _categories.first.id;
        }
        _applyCategoryFilter();
      });
      return true;
    }
    return false;
  }

  Future<void> _fetchPaymentMethods() async {
    final uri = Uri.parse('https://retail-pos.joopos.com/api/settings');
    final res = await http.get(uri, headers: _headers);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final body = jsonDecode(res.body);
      final List<dynamic> methods = (body['payment_methods'] as List?) ?? [];
      final list = methods
          .map((e) => PaymentMethod.fromJson(e as Map<String, dynamic>))
          .toList();
      setState(() {
        _paymentMethods = list;
        if (_paymentMethods.isNotEmpty) {
          _selectedPaymentMethodId = _paymentMethods.first.id;
        }
      });
    }
  }

  Future<void> _fetchCategories() async {
    final uri = Uri.parse('https://retail-pos.joopos.com/api/categories');
    final res = await http.get(uri, headers: _headers);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final body = jsonDecode(res.body);
      final list = (body['data'] as List)
          .map((e) => Category.fromJson(e as Map<String, dynamic>))
          .toList();
      setState(() {
        _categories = list;
        if (_categories.isNotEmpty) {
          _selectedCategoryId = _categories.first.id;
        }
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'cache_categories',
        jsonEncode(
          _categories.map((c) => {'id': c.id, 'name': c.name}).toList(),
        ),
      );
    } else {
      throw Exception('Categories error');
    }
  }

  Future<void> _fetchAllProducts() async {
    final uri = Uri.parse('https://retail-pos.joopos.com/api/products');
    final res = await http.get(uri, headers: _headers);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final body = jsonDecode(res.body);
      final list = (body['data'] as List)
          .map((e) => Product.fromJson(e as Map<String, dynamic>))
          .toList();
      setState(() {
        _allProducts = list;
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'cache_products',
        jsonEncode(
          _allProducts
              .map(
                (p) => {
                  'id': p.id,
                  'name': p.name,
                  'barcode': p.barcode,
                  'price': p.price,
                  'category_id': p.categoryId,
                },
              )
              .toList(),
        ),
      );
    } else {
      throw Exception('Products error');
    }
  }

  void _applyCategoryFilter() {
    if (_selectedCategoryId == null) {
      setState(() {
        _visibleProducts = _allProducts;
      });
    } else {
      setState(() {
        _visibleProducts = _allProducts
            .where((p) => p.categoryId == _selectedCategoryId)
            .toList();
      });
    }
  }

  Future<void> _fetchRegisterStatus() async {
    final uri = Uri.parse('https://retail-pos.joopos.com/api/register/status');
    final res = await http.get(uri, headers: _headers);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final body = jsonDecode(res.body);
      setState(() {
        _registerOpen = (body['is_open'] as bool?) ?? false;
      });
    } else {
      throw Exception('Register status error');
    }
  }

  Future<void> _openRegister(double ocash, double ocard) async {
    final uri = Uri.parse('https://retail-pos.joopos.com/api/register/open');
    final res = await http.post(
      uri,
      headers: {..._headers, 'Content-Type': 'application/json'},
      body: jsonEncode({'ocash': ocash, 'ocard': ocard}),
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      setState(() {
        _registerOpen = true;
      });
    } else {
      throw Exception('Open register error');
    }
  }

  Future<void> _closeRegister() async {
    final uri = Uri.parse('https://retail-pos.joopos.com/api/register/close');
    final res = await http.post(uri, headers: _headers);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      setState(() {
        _registerOpen = false;
      });
    } else {
      throw Exception('Close register error');
    }
  }

  void _showOpenRegisterDialog() {
    final cashCtrl = TextEditingController(text: '100.00');
    final cardCtrl = TextEditingController(text: '0.00');
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) {
        return AlertDialog(
          title: const Text('Register Closed'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Please open the register to proceed.'),
              const SizedBox(height: 12),
              TextField(
                controller: cashCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Opening Cash',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: cardCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Opening Card',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
              },
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                final ocash = double.tryParse(cashCtrl.text.trim()) ?? 0.0;
                final ocard = double.tryParse(cardCtrl.text.trim()) ?? 0.0;
                try {
                  await _openRegister(ocash, ocard);
                  if (mounted) Navigator.of(context).pop();
                } catch (_) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Failed to open register')),
                    );
                  }
                }
              },
              child: const Text('Open'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _search(String query) async {
    final q = query.trim();
    if (q.isEmpty) {
      _applyCategoryFilter();
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final uri = Uri.parse(
      'https://retail-pos.joopos.com/api/products/search?query=$q',
    );
    try {
      final res = await http.get(uri, headers: _headers);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final body = jsonDecode(res.body);
        final list = (body['data'] as List)
            .map((e) => Product.fromJson(e as Map<String, dynamic>))
            .toList();
        setState(() {
          _visibleProducts = list;
        });
        if (list.length == 1) {
          _addToCart(list.first);
        }
      } else {
        setState(() {
          _error = 'Search failed (${res.statusCode}).';
        });
      }
    } catch (e) {
      setState(() {
        _error = 'Network error.';
      });
    } finally {
      setState(() {
        _loading = false;
      });
    }
  }

  void _addToCart(Product p) {
    setState(() {
      final idx = _cart.indexWhere((c) => c.id == p.id);
      if (idx >= 0) {
        _cart[idx].quantity += 1;
      } else {
        _cart.add(
          CartItem(id: p.id, name: p.name, price: p.price, quantity: 1),
        );
      }
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('Added to cart: ${p.name}')));
  }

  double get _cartTotal {
    double t = 0;
    for (final c in _cart) {
      t += c.unitPrice * c.quantity;
    }
    return t;
  }

  Future<void> _holdOrder() async {
    final nameCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Hold Order'),
        content: TextField(
          controller: nameCtrl,
          decoration: const InputDecoration(
            labelText: 'Customer Name',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final payload = {
      'customer_name': nameCtrl.text.trim().isEmpty
          ? 'Customer'
          : nameCtrl.text.trim(),
      'cart': _cart.map((c) => c.toHoldJson()).toList(),
    };
    final uri = Uri.parse('https://retail-pos.joopos.com/api/orders/hold');
    final res = await http.post(
      uri,
      headers: {..._headers, 'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      setState(() {
        _cart.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Order held and cart cleared')),
      );
      Navigator.of(context).pop();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Hold failed (${res.statusCode})')),
      );
    }
  }

  Future<void> _recallHeld() async {
    final uri = Uri.parse('https://retail-pos.joopos.com/api/orders/held');
    final res = await http.get(uri, headers: _headers);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final body = jsonDecode(res.body);
      final List<dynamic> data = body['data'] as List<dynamic>;
      await showModalBottomSheet(
        context: context,
        builder: (_) {
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Recall Orders',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemBuilder: (_, i) {
                      final it = data[i] as Map<String, dynamic>;
                      return ListTile(
                        title: Text(it['customer_name']?.toString() ?? ''),
                        subtitle: Text(it['created_at']?.toString() ?? ''),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.restore),
                              tooltip: 'Restore',
                              onPressed: () async {
                                Navigator.of(context).pop();
                                final id = it['id'] as int;
                                await _restoreHeldOrder(id);
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.close),
                              tooltip: 'Close',
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                          ],
                        ),
                        onTap: () async {
                          Navigator.of(context).pop();
                          final id = it['id'] as int;
                          await _restoreHeldOrder(id);
                        },
                      );
                    },
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemCount: data.length,
                  ),
                ),
              ],
            ),
          );
        },
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Recall list failed (${res.statusCode})')),
      );
    }
  }

  Future<bool> _placeOrder({
    String? customerPhone,
    String? customerName,
    required int paymentMethodId,
  }) async {
    final ryft = RyftService(headers: _headers);
    final payment = await ryft.startPayment(_cartTotal);
    if (!payment.approved) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            payment.message.isNotEmpty ? payment.message : 'Payment declined',
          ),
        ),
      );
      return false;
    }
    final items = _cart
        .map((c) => {'id': c.id, 'quantity': c.quantity, 'price': c.unitPrice})
        .toList();
    final payload = <String, dynamic>{
      if (customerPhone != null) 'customer_phone': customerPhone,
      if (customerName != null) 'customer_name': customerName,
      'payment_method_id': paymentMethodId,
      'items': items,
    };
    final uri = Uri.parse('https://retail-pos.joopos.com/api/orders');
    final res = await http.post(
      uri,
      headers: {..._headers, 'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      setState(() {
        _cart.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Order placed successfully')),
      );
      return true;
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Order failed (${res.statusCode})')),
      );
      return false;
    }
  }

  Future<void> _restoreHeldOrder(int id) async {
    final uri = Uri.parse(
      'https://retail-pos.joopos.com/api/orders/restore/$id',
    );
    final res = await http.post(uri, headers: _headers);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final body = jsonDecode(res.body);
      final List<dynamic> cart = body['cart'] as List<dynamic>;
      setState(() {
        _cart.clear();
        for (final e in cart) {
          final m = e as Map<String, dynamic>;
          final cid = m['id'] as int;
          final name = m['name']?.toString() ?? '';
          final qty = (m['quantity'] is String)
              ? int.tryParse(m['quantity'] as String) ?? 1
              : (m['quantity'] as int? ?? 1);
          final price = m['price']?.toString();
          _cart.add(CartItem(id: cid, name: name, price: price, quantity: qty));
        }
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Order restored to cart')));
      _showCartSheet();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Restore failed (${res.statusCode})')),
      );
    }
  }

  void _showCartSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) {
        final phoneCtrl = TextEditingController();
        final nameCtrl = TextEditingController();
        int? localSelected = _selectedPaymentMethodId;
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Container(
              decoration: const BoxDecoration(
                gradient: AppGradients.backgroundGradient,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Center(
                        child: Container(
                          width: 44,
                          height: 5,
                          decoration: BoxDecoration(
                            color: AppColors.borderPurple,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: GradientText(
                              'Cart (${_cart.length})',
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              gradient: AppGradients.menuButtonGradient,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: AppColors.accentPink.withOpacity(0.3),
                              ),
                            ),
                            child: Text(
                              '£${_cartTotal.toStringAsFixed(2)}',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 240,
                        child: _cart.isEmpty
                            ? Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: const [
                                    Icon(
                                      Icons.remove_shopping_cart,
                                      size: 42,
                                      color: AppColors.textDim,
                                    ),
                                    SizedBox(height: 10),
                                    Text(
                                      'Cart is empty',
                                      style: TextStyle(
                                        color: AppColors.textMuted,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : ListView.separated(
                                itemBuilder: (_, i) {
                                  final c = _cart[i];
                                  return Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      gradient:
                                          AppGradients.cardSurfaceGradient,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: AppColors.borderPurple,
                                      ),
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                c.name,
                                                style: const TextStyle(
                                                  color: AppColors.textPrimary,
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 14,
                                                ),
                                              ),
                                              const SizedBox(height: 6),
                                              Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Container(
                                                    decoration: BoxDecoration(
                                                      color: AppColors
                                                          .surfaceCardAlt,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            10,
                                                          ),
                                                      border: Border.all(
                                                        color: AppColors
                                                            .borderPurple,
                                                      ),
                                                    ),
                                                    child: InkWell(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            10,
                                                          ),
                                                      onTap: () {
                                                        setState(() {
                                                          if (c.quantity > 1) {
                                                            c.quantity -= 1;
                                                          } else {
                                                            _cart.removeAt(i);
                                                          }
                                                        });
                                                        setModalState(() {});
                                                      },
                                                      child: const Icon(
                                                        Icons
                                                            .keyboard_arrow_down,
                                                        size: 22,
                                                        color: AppColors
                                                            .textSecondary,
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 10),
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 12,
                                                          vertical: 4,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      gradient: AppGradients
                                                          .primaryButtonGradient,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            8,
                                                          ),
                                                    ),
                                                    child: Text(
                                                      '${c.quantity}',
                                                      style: const TextStyle(
                                                        color: Colors.white,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        fontSize: 13,
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 10),
                                                  Container(
                                                    decoration: BoxDecoration(
                                                      color: AppColors
                                                          .surfaceCardAlt,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            10,
                                                          ),
                                                      border: Border.all(
                                                        color: AppColors
                                                            .borderPurple,
                                                      ),
                                                    ),
                                                    child: InkWell(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            10,
                                                          ),
                                                      onTap: () {
                                                        setState(() {
                                                          c.quantity += 1;
                                                        });
                                                        setModalState(() {});
                                                      },
                                                      child: const Icon(
                                                        Icons.keyboard_arrow_up,
                                                        size: 22,
                                                        color: AppColors
                                                            .textSecondary,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        GradientText(
                                          '£${(c.unitPrice * c.quantity).toStringAsFixed(2)}',
                                          style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Container(
                                          decoration: BoxDecoration(
                                            color: AppColors.dangerRed
                                                .withOpacity(0.12),
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                            border: Border.all(
                                              color: AppColors.dangerRed
                                                  .withOpacity(0.3),
                                            ),
                                          ),
                                          child: InkWell(
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                            onTap: () {
                                              setState(() {
                                                _cart.removeAt(i);
                                              });
                                              setModalState(() {});
                                            },
                                            child: const Icon(
                                              Icons.close,
                                              size: 20,
                                              color: AppColors.dangerRed,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 8),
                                itemCount: _cart.length,
                              ),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        decoration: BoxDecoration(
                          gradient: AppGradients.cardSurfaceGradient,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.borderPurple),
                        ),
                        child: TextField(
                          controller: nameCtrl,
                          style: const TextStyle(color: AppColors.textPrimary),
                          decoration: InputDecoration(
                            labelText: 'Customer Name (optional)',
                            labelStyle: const TextStyle(
                              color: AppColors.textMuted,
                            ),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 14,
                            ),
                            prefixIcon: const Icon(
                              Icons.person_outline,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        decoration: BoxDecoration(
                          gradient: AppGradients.cardSurfaceGradient,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.borderPurple),
                        ),
                        child: TextField(
                          controller: phoneCtrl,
                          keyboardType: TextInputType.phone,
                          style: const TextStyle(color: AppColors.textPrimary),
                          decoration: InputDecoration(
                            labelText: 'Customer Phone (optional)',
                            labelStyle: const TextStyle(
                              color: AppColors.textMuted,
                            ),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 14,
                            ),
                            prefixIcon: const Icon(
                              Icons.phone_outlined,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (_paymentMethods.isNotEmpty)
                        SizedBox(
                          height: 48,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemBuilder: (_, i) {
                              final m = _paymentMethods[i];
                              final selected = localSelected == m.id;
                              return GestureDetector(
                                onTap: () {
                                  setModalState(() {
                                    localSelected = m.id;
                                  });
                                  setState(() {
                                    _selectedPaymentMethodId = m.id;
                                  });
                                },
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    gradient: selected
                                        ? AppGradients.primaryButtonGradient
                                        : AppGradients.cardSurfaceGradient,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: selected
                                          ? AppColors.accentPink.withOpacity(
                                              0.5,
                                            )
                                          : AppColors.borderPurple,
                                    ),
                                  ),
                                  child: Center(
                                    child: Text(
                                      m.name,
                                      style: TextStyle(
                                        color: selected
                                            ? Colors.white
                                            : AppColors.textSecondary,
                                        fontWeight: selected
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                            separatorBuilder: (_, __) =>
                                const SizedBox(width: 8),
                            itemCount: _paymentMethods.length,
                          ),
                        ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 50,
                              child: OutlinedButton(
                                onPressed: _cart.isEmpty ? null : _holdOrder,
                                style: OutlinedButton.styleFrom(
                                  side: const BorderSide(
                                    color: AppColors.borderPurple,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.pause_outlined, size: 18),
                                    SizedBox(width: 6),
                                    Text(
                                      'Hold',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: SizedBox(
                              height: 50,
                              child: OutlinedButton(
                                onPressed: _recallHeld,
                                style: OutlinedButton.styleFrom(
                                  side: const BorderSide(
                                    color: AppColors.borderPurple,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.playlist_play_rounded, size: 18),
                                    SizedBox(width: 6),
                                    Text(
                                      'Recall',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: SizedBox(
                              height: 52,
                              child: GradientElevatedButton(
                                onPressed: _cart.isEmpty
                                    ? null
                                    : () async {
                                        final pmId =
                                            localSelected ??
                                            _selectedPaymentMethodId;
                                        final ok = await _placeOrder(
                                          customerPhone:
                                              phoneCtrl.text.trim().isEmpty
                                              ? null
                                              : phoneCtrl.text.trim(),
                                          customerName:
                                              nameCtrl.text.trim().isEmpty
                                              ? null
                                              : nameCtrl.text.trim(),
                                          paymentMethodId: pmId ?? 1,
                                        );
                                        if (ok && context.mounted) {
                                          Navigator.of(context).pop();
                                        }
                                      },
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.payments_outlined,
                                      size: 20,
                                      color: Colors.white,
                                    ),
                                    SizedBox(width: 10),
                                    Text(
                                      'Pay Now',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 15,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: GradientText(
          'Sale',
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        actions: const [],
      ),
      body: GradientBackground(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'ZLZ Garage',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 26,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    RichText(
                      text: TextSpan(
                        style: const TextStyle(
                          fontSize: 30,
                          height: 1.1,
                          fontWeight: FontWeight.w800,
                        ),
                        children: [
                          const TextSpan(
                            text: 'Process a ',
                            style: TextStyle(color: AppColors.textPrimary),
                          ),
                          WidgetSpan(
                            alignment: PlaceholderAlignment.baseline,
                            baseline: TextBaseline.alphabetic,
                            child: GradientText(
                              'Terminal Payment',
                              style: const TextStyle(
                                fontSize: 30,
                                fontWeight: FontWeight.w800,
                                height: 1.1,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: RichText(
                        text: TextSpan(
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 14.5,
                            height: 1.45,
                            fontWeight: FontWeight.w400,
                          ),
                          children: [
                            const TextSpan(text: 'Enter an amount and press '),
                            TextSpan(
                              text: 'Pay Now',
                              style: TextStyle(
                                foreground: Paint()
                                  ..shader = AppGradients.primaryButtonGradient
                                      .createShader(
                                        const Rect.fromLTWH(0, 0, 200, 24),
                                      ),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const TextSpan(
                              text:
                                  '. The Joopay terminal will handle the card interaction and print its own receipt.',
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: AppGradients.cardSurfaceGradient,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.borderPurple),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.15),
                            blurRadius: 8,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: TextField(
                        controller: _searchController,
                        focusNode: _searchFocus,
                        style: const TextStyle(color: AppColors.textPrimary),
                        decoration: InputDecoration(
                          hintText: 'Scan Barcode or Search Product...',
                          hintStyle: const TextStyle(color: AppColors.textDim),
                          prefixIcon: const Icon(
                            Icons.search,
                            color: AppColors.textMuted,
                          ),
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          suffixIcon: IconButton(
                            icon: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                gradient: AppGradients.primaryButtonGradient,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.keyboard_return,
                                size: 18,
                                color: Colors.white,
                              ),
                            ),
                            tooltip: 'Enter',
                            onPressed: () => _search(_searchController.text),
                          ),
                        ),
                        onSubmitted: _search,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.surfaceCardAlt,
                      foregroundColor: AppColors.textPrimary,
                      padding: const EdgeInsets.all(12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: const BorderSide(color: AppColors.borderPurple),
                      ),
                    ),
                    icon: const Icon(Icons.refresh),
                    onPressed: _bootstrap,
                    tooltip: 'Refresh',
                  ),
                  IconButton(
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.surfaceCardAlt,
                      foregroundColor: AppColors.textPrimary,
                      padding: const EdgeInsets.all(12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: const BorderSide(color: AppColors.borderPurple),
                      ),
                    ),
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _searchController.clear();
                      _applyCategoryFilter();
                    },
                    tooltip: 'Clear',
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 56,
              child: _categories.isEmpty
                  ? const SizedBox.shrink()
                  : ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemBuilder: (_, i) {
                        final c = _categories[i];
                        final selected = c.id == _selectedCategoryId;
                        return GestureDetector(
                          onTap: () {
                            setState(() {
                              _selectedCategoryId = c.id;
                            });
                            _applyCategoryFilter();
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOut,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              gradient: selected
                                  ? AppGradients.primaryButtonGradient
                                  : AppGradients.cardSurfaceGradient,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: selected
                                    ? AppColors.accentPink.withOpacity(0.5)
                                    : AppColors.borderPurple,
                              ),
                              boxShadow: selected
                                  ? [
                                      BoxShadow(
                                        color: AppColors.primaryPurple
                                            .withOpacity(0.3),
                                        blurRadius: 10,
                                        spreadRadius: -2,
                                      ),
                                    ]
                                  : null,
                            ),
                            child: Center(
                              child: Text(
                                c.name,
                                style: TextStyle(
                                  color: selected
                                      ? Colors.white
                                      : AppColors.textSecondary,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemCount: _categories.length,
                    ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.error_outline,
                              size: 48,
                              color: AppColors.dangerRed,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 14),
                            GradientElevatedButton(
                              onPressed: _bootstrap,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.all(12),
                      child: GridView.builder(
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 260,
                              childAspectRatio: 1.55,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 12,
                            ),
                        itemCount: _visibleProducts.length,
                        itemBuilder: (_, i) {
                          final p = _visibleProducts[i];
                          return InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => _addToCart(p),
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: AppGradients.cardSurfaceGradient,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: AppColors.borderPurple,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withOpacity(0.18),
                                    blurRadius: 10,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisAlignment:
                                            MainAxisAlignment.start,
                                        children: [
                                          Text(
                                            p.name,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: AppColors.textPrimary,
                                              fontWeight: FontWeight.w700,
                                              fontSize: 14.5,
                                            ),
                                          ),
                                          const SizedBox(height: 5),
                                          if ((p.barcode ?? '').isNotEmpty)
                                            Text(
                                              p.barcode!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: AppColors.textMuted,
                                                fontSize: 12,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        gradient:
                                            AppGradients.menuButtonGradient,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: AppColors.accentPink
                                              .withOpacity(0.35),
                                        ),
                                      ),
                                      child: Text(
                                        p.price != null
                                            ? '£${p.price}'
                                            : '£0.00',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
      floatingActionButton: Container(
        decoration: BoxDecoration(
          gradient: AppGradients.primaryButtonGradient,
          borderRadius: BorderRadius.circular(999),
          boxShadow: [
            BoxShadow(
              color: AppColors.primaryPurple.withOpacity(0.5),
              blurRadius: 18,
              spreadRadius: -2,
              offset: const Offset(0, 6),
            ),
            BoxShadow(
              color: AppColors.accentOrange.withOpacity(0.4),
              blurRadius: 18,
              spreadRadius: -6,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: FloatingActionButton.extended(
          backgroundColor: Colors.transparent,
          elevation: 0,
          hoverElevation: 0,
          focusElevation: 0,
          highlightElevation: 0,
          disabledElevation: 0,
          onPressed: _showCartSheet,
          icon: const Icon(Icons.shopping_cart, color: Colors.white),
          label: GradientText(
            '£${_cartTotal.toStringAsFixed(2)}',
            gradient: const LinearGradient(
              colors: [Colors.white, Colors.white70],
            ),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
    );
  }

  Future<void> _logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('access_token');
    await prefs.remove('user_email');
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }
}
