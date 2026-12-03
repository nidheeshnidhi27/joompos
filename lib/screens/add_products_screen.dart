import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

class AddProductsScreen extends StatefulWidget {
  final String token;
  const AddProductsScreen({Key? key, required this.token}) : super(key: key);

  @override
  State<AddProductsScreen> createState() => _AddProductsScreenState();
}

class _AddProductsScreenState extends State<AddProductsScreen> {
  static const String _baseUrl = 'https://retail-pos.joopos.com/api';

  final TextEditingController _productNameController = TextEditingController();
  final TextEditingController _priceController = TextEditingController();
  final TextEditingController _quantityController = TextEditingController();

  List<_CategoryItem> _categories = [];
  int? _selectedCategoryId;
  int? _selectedMenuTypeId;
  bool _isLoading = true;
  bool _isSaving = false;
  bool _isAddingCategory = false;
  String? _error;

  Map<String, String> get _headers => {
    'Authorization': 'Bearer ${widget.token}',
    'Accept': 'application/json',
  };

  Map<String, String> get _jsonHeaders => {
    ..._headers,
    'Content-Type': 'application/json',
  };

  @override
  void initState() {
    super.initState();
    _loadCategories();
  }

  @override
  void dispose() {
    _productNameController.dispose();
    _priceController.dispose();
    _quantityController.dispose();
    super.dispose();
  }

  Future<void> _loadCategories() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final response = await http.get(
        Uri.parse('$_baseUrl/categories'),
        headers: _headers,
      );

      final dynamic body = response.body.isEmpty
          ? null
          : jsonDecode(response.body);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception(_extractMessage(body, 'Failed to load categories.'));
      }

      final list = ((body as Map<String, dynamic>)['data'] as List? ?? [])
          .map((e) => _CategoryItem.fromJson(e as Map<String, dynamic>))
          .toList();

      if (!mounted) {
        return;
      }

      setState(() {
        _categories = list;
        if (_categories.isNotEmpty) {
          final selected = _categories.firstWhere(
            (item) => item.id == _selectedCategoryId,
            orElse: () => _categories.first,
          );
          _selectedCategoryId = selected.id;
          _selectedMenuTypeId = selected.menuTypeId;
        } else {
          _selectedCategoryId = null;
          _selectedMenuTypeId = null;
        }
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _showAddCategoryDialog() async {
    final controller = TextEditingController();

    await showDialog<void>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> submit() async {
              final name = controller.text.trim();
              if (name.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Enter a category name.')),
                );
                return;
              }

              setDialogState(() => _isAddingCategory = true);
              try {
                final response = await http.post(
                  Uri.parse('$_baseUrl/add_categories'),
                  headers: _jsonHeaders,
                  body: jsonEncode({'name': name}),
                );

                final dynamic body = response.body.isEmpty
                    ? null
                    : jsonDecode(response.body);

                if (response.statusCode < 200 || response.statusCode >= 300) {
                  throw Exception(
                    _extractMessage(body, 'Failed to add category.'),
                  );
                }

                if (!mounted) {
                  return;
                }

                Navigator.of(context).pop();
                await _loadCategories();

                final match = _categories.cast<_CategoryItem?>().firstWhere(
                  (item) => item?.name.toLowerCase() == name.toLowerCase(),
                  orElse: () => null,
                );
                if (match != null) {
                  setState(() {
                    _selectedCategoryId = match.id;
                    _selectedMenuTypeId = match.menuTypeId;
                  });
                }

                ScaffoldMessenger.of(this.context).showSnackBar(
                  SnackBar(
                    content: Text(
                      _extractMessage(body, 'Category added successfully.'),
                    ),
                  ),
                );
              } catch (error) {
                if (!mounted) {
                  return;
                }
                ScaffoldMessenger.of(this.context).showSnackBar(
                  SnackBar(
                    content: Text(
                      error.toString().replaceFirst('Exception: ', ''),
                    ),
                  ),
                );
              } finally {
                if (mounted) {
                  setDialogState(() => _isAddingCategory = false);
                }
              }
            }

            return AlertDialog(
              title: const Text('Add Category'),
              content: TextField(
                controller: controller,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Category Name',
                  border: OutlineInputBorder(),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: _isAddingCategory
                      ? null
                      : () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: _isAddingCategory ? null : submit,
                  child: _isAddingCategory
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Add'),
                ),
              ],
            );
          },
        );
      },
    );

    controller.dispose();
  }

  Future<void> _submitProduct() async {
    final name = _productNameController.text.trim();
    final price = int.tryParse(_priceController.text.trim());
    final quantity = int.tryParse(_quantityController.text.trim());

    if (_selectedCategoryId == null || _selectedMenuTypeId == null) {
      _showSnack('Select a category first.');
      return;
    }
    if (name.isEmpty) {
      _showSnack('Enter product name.');
      return;
    }
    if (price == null || price <= 0) {
      _showSnack('Enter a valid price.');
      return;
    }
    if (quantity == null || quantity <= 0) {
      _showSnack('Enter a valid quantity.');
      return;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      final payload = <String, Object>{
        'id': _selectedCategoryId!,
        'menu_type_id': _selectedMenuTypeId!,
        'product_name': name,
        'price': price,
        'mrp': quantity,
      };

      final response = await http.post(
        Uri.parse('$_baseUrl/products/store'),
        headers: _jsonHeaders,
        body: jsonEncode(payload),
      );

      final dynamic body = response.body.isEmpty
          ? null
          : jsonDecode(response.body);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception(_extractMessage(body, 'Failed to create product.'));
      }

      if (!mounted) {
        return;
      }

      _productNameController.clear();
      _priceController.clear();
      _quantityController.clear();
      _showSnack(_extractMessage(body, 'Product created successfully.'));
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  String _extractMessage(dynamic body, String fallback) {
    if (body is Map<String, dynamic>) {
      return body['message']?.toString() ??
          body['error']?.toString() ??
          fallback;
    }
    return fallback;
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Add Products')),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadCategories,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_error != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.red.shade200),
                      ),
                      child: Text(
                        _error!,
                        style: TextStyle(color: Colors.red.shade700),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Product Details',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 16),
                          DropdownButtonFormField<int>(
                            value: _selectedCategoryId,
                            items: _categories
                                .map(
                                  (category) => DropdownMenuItem<int>(
                                    value: category.id,
                                    child: Text(category.name),
                                  ),
                                )
                                .toList(),
                            decoration: const InputDecoration(
                              labelText: 'Category',
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (value) {
                              final selected = _categories.cast<_CategoryItem?>()
                                  .firstWhere(
                                    (item) => item?.id == value,
                                    orElse: () => null,
                                  );
                              setState(() {
                                _selectedCategoryId = value;
                                _selectedMenuTypeId = selected?.menuTypeId;
                              });
                            },
                          ),
                          const SizedBox(height: 12),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              onPressed: _isSaving ? null : _showAddCategoryDialog,
                              icon: const Icon(Icons.add),
                              label: const Text('Add New Category'),
                            ),
                          ),
                          const SizedBox(height: 16),
                          TextField(
                            controller: _productNameController,
                            decoration: const InputDecoration(
                              labelText: 'Item Name',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _priceController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Price',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _quantityController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Quantity',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 20),
                          SizedBox(
                            width: double.infinity,
                            height: 48,
                            child: ElevatedButton(
                              onPressed: _isSaving ? null : _submitProduct,
                              child: _isSaving
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text('Add Product'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _CategoryItem {
  final int id;
  final String name;
  final int menuTypeId;

  const _CategoryItem({
    required this.id,
    required this.name,
    required this.menuTypeId,
  });

  factory _CategoryItem.fromJson(Map<String, dynamic> json) {
    return _CategoryItem(
      id: json['id'] as int,
      name: json['name']?.toString() ?? 'Unnamed Category',
      menuTypeId: (json['menu_type_id'] as num?)?.toInt() ?? 4,
    );
  }
}
